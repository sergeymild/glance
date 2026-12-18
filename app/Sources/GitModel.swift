import AppKit
import Foundation

enum SyncOp: String, Sendable {
  case fetch
  case pull
  case push
}

enum GitOperation: Equatable {
  case checkout(String)
  case sync(SyncOp)
}

enum SyncAction: Equatable {
  case fetch
  case pull
  case push
  case publish
}

@MainActor
@Observable
final class GitModel {
  private(set) var branches: [BranchInfo] = []
  private(set) var branchesLoaded = false
  private(set) var worktrees: [WorktreeInfo] = []
  private(set) var sync: SyncState?
  private(set) var operation: GitOperation?
  var branchesShown = false {
    didSet {
      if branchesShown, !oldValue {
        refresh(branches: true)
      }
    }
  }
  var worktreesShown = false

  @ObservationIgnored var onChanged: (@MainActor () -> Void)?
  @ObservationIgnored var beforeRewrite: (@MainActor (GitOperation, @escaping @MainActor () -> Void) -> Void)?
  @ObservationIgnored var onFetched: (@MainActor () -> Void)?
  @ObservationIgnored var onOpenWorktree: (@MainActor (String) -> Void)?
  @ObservationIgnored var onWorktrees: (@MainActor () -> Void)?
  @ObservationIgnored private var repo: Repo?
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var refreshing = false
  @ObservationIgnored private var pending = false
  @ObservationIgnored private var fetchTask: Task<Void, Never>?
  @ObservationIgnored private var launchDone = false
  @ObservationIgnored private var key: String?
  @ObservationIgnored private var running: [String: GitOperation] = [:]
  @ObservationIgnored private var undelivered: [String: (GitOperation, String)] = [:]

  private static let fetchInterval: Duration = .seconds(30 * 60)

  var showsWorktrees: Bool {
    worktrees.count > 1 || worktreesShown
  }

  var canSync: Bool {
    sync?.remote != nil && operation == nil
  }

  var currentWorktree: WorktreeInfo? {
    worktrees.first(where: \.isCurrent)
  }

  var action: SyncAction? {
    guard let sync, sync.remote != nil, !sync.detached else { return nil }
    if sync.unborn {
      return .fetch
    }
    if sync.upstream == nil {
      return .publish
    }
    if sync.behind > 0 {
      return .pull
    }
    return sync.ahead > 0 ? .push : .fetch
  }

  func attach(_ repo: Repo?, keep: Bool = false) {
    generation += 1
    self.repo = repo
    fetchTask?.cancel()
    fetchTask = nil
    if !keep {
      branches = []
      branchesLoaded = false
      worktrees = []
      sync = nil
    }
    key = repo.map { $0.workdir() ?? $0.commonDir() }
    operation = key.flatMap { running[$0] }
    refreshing = false
    pending = false
    guard let repo, let key else { return }
    if let (op, message) = undelivered.removeValue(forKey: key) {
      alert(op, message)
    }
    refresh(branches: false)
    if LaunchArgs.current.fetchAllowed {
      scheduleFetch(repo)
    }
  }

  func refresh(branches withBranches: Bool = false) {
    guard let repo else { return }
    if refreshing {
      pending = true
      return
    }
    refreshing = true
    pending = false
    let generation = generation
    let loadBranches = withBranches || branchesShown
    Task {
      let result = await Task.detached {
        (
          try? repo.syncState(),
          try? repo.worktrees(),
          loadBranches ? try? repo.branches() : nil
        )
      }.value
      guard generation == self.generation else { return }
      refreshing = false
      if let state = result.0, state != sync {
        sync = state
      }
      if let list = result.1?.filter({ !$0.isPrunable || $0.isLocked }), list != worktrees {
        worktrees = list
        onWorktrees?()
      }
      if let list = result.2 {
        if list != branches {
          branches = list
        }
        branchesLoaded = true
      }
      if pending {
        refresh()
        return
      }
      runLaunchArgs()
    }
  }

  func toggleBranches() {
    branchesShown.toggle()
  }

  func toggleWorktrees() {
    guard worktrees.count > 1 || worktreesShown else { return }
    worktreesShown.toggle()
    if worktreesShown {
      refresh()
    }
  }

  func checkout(_ branch: BranchInfo) {
    branchesShown = false
    guard !branch.isCurrent else { return }
    if let path = branch.worktree {
      guard FileManager.default.fileExists(atPath: path) else {
        report("checkout-blocked=missing-worktree")
        alert(.checkout(branch.name), "The worktree folder is missing: \(RepositoryList.shorten(path))")
        return
      }
      onOpenWorktree?(path)
      return
    }
    checkout(name: branch.name)
  }

  func open(_ worktree: WorktreeInfo) {
    worktreesShown = false
    guard !worktree.isCurrent, !worktree.isPrunable else { return }
    onOpenWorktree?(worktree.path)
  }

  func runAction() {
    switch action {
    case .fetch:
      run(.fetch)
    case .pull:
      run(.pull)
    case .push, .publish:
      run(.push)
    case nil:
      break
    }
  }

  func run(_ op: SyncOp) {
    guard let sync, sync.remote != nil else { return }
    if op != .fetch, sync.detached || sync.unborn {
      return
    }
    perform(.sync(op))
  }

  func checkout(name: String) {
    if let branch = branches.first(where: { !$0.isRemote && $0.name == name && $0.worktree != nil }) {
      checkout(branch)
      return
    }
    perform(.checkout(name))
  }

  private func perform(_ op: GitOperation, background: Bool = false) {
    guard let key, running[key] == nil else { return }
    switch op {
    case .checkout, .sync(.pull):
      guard let beforeRewrite else {
        start(op, background: background)
        return
      }
      beforeRewrite(op) { [weak self] in
        guard let self, self.key == key else { return }
        start(op, background: background)
      }
    case .sync:
      start(op, background: background)
    }
  }

  private func start(_ op: GitOperation, background: Bool) {
    guard let repo, let key, running[key] == nil else { return }
    running[key] = op
    operation = op
    let started = ContinuousClock.now
    Task {
      let result = await Task.detached {
        Result {
          switch op {
          case .checkout(let name):
            try repo.checkout(branch: name)
          case .sync(.fetch):
            try repo.fetch()
          case .sync(.pull):
            try repo.pull()
          case .sync(.push):
            try repo.push()
          }
        }
      }.value
      running[key] = nil
      let shown = self.key == key
      if shown {
        operation = nil
      }
      report("git-op=\(Self.name(op)) ms=\(Timing.ms(since: started)) ok=\((try? result.get()) != nil)")
      if case .failure(let error) = result, !background {
        if shown {
          alert(op, Self.describe(error))
        } else {
          undelivered[key] = (op, Self.describe(error))
        }
      }
      guard shown else { return }
      switch op {
      case .checkout, .sync(.pull):
        onChanged?()
      case .sync(let sync):
        refresh()
        if sync == .fetch, (try? result.get()) != nil {
          onFetched?()
        }
      }
    }
  }

  private func scheduleFetch(_ repo: Repo) {
    fetchTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: Self.fetchInterval)
        guard let self, !Task.isCancelled, self.repo === repo else { return }
        if let key, running[key] == nil, sync?.remote != nil {
          perform(.sync(.fetch), background: true)
        }
      }
    }
  }

  private func runLaunchArgs() {
    guard !launchDone else { return }
    launchDone = true
    let args = LaunchArgs.current
    if args.showBranches {
      branchesShown = true
    }
    if args.showWorktrees, worktrees.count > 1 {
      worktreesShown = true
    }
    guard args.supportDir != nil else { return }
    if let name = args.checkout {
      checkout(name: name)
    } else if let op = args.syncOp {
      run(op)
    }
  }

  private func alert(_ op: GitOperation, _ message: String) {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = Self.failure(op)
    alert.informativeText = message
    alert.addButton(withTitle: "OK")
    if let window = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }) {
      alert.beginSheetModal(for: window)
    } else {
      alert.runModal()
    }
  }

  private static func failure(_ op: GitOperation) -> String {
    switch op {
    case .checkout(let name):
      "Couldn't switch to “\(name)”"
    case .sync(.fetch):
      "Couldn't fetch"
    case .sync(.pull):
      "Couldn't pull"
    case .sync(.push):
      "Couldn't push"
    }
  }

  static func name(_ op: GitOperation) -> String {
    switch op {
    case .checkout:
      "checkout"
    case .sync(let op):
      op.rawValue
    }
  }

  private nonisolated static func describe(_ error: any Error) -> String {
    if let error = error as? CoreError, case .Git(let message) = error {
      return message
    }
    return error.localizedDescription
  }
}

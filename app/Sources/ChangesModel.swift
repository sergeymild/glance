import Foundation

@MainActor
@Observable
final class ChangesModel {
  private(set) var changes: [WorkingChange] = []
  private(set) var listId = 0
  private(set) var revision = 0
  private(set) var loaded = false
  private(set) var error: String?
  private(set) var selectedPath: String?
  private(set) var diff: DiffDocument?
  private(set) var diffError: String?
  private(set) var filter: StatusFilter = []

  @ObservationIgnored var onFilesChanged: (@MainActor () -> Void)?
  @ObservationIgnored private var repo: Repo?
  @ObservationIgnored private var watcher: RepoWatcher?
  @ObservationIgnored private var watchedWorkdir: String?
  @ObservationIgnored private var watchedGitDirs: [String] = []
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var loading = false
  @ObservationIgnored private var pending = false
  @ObservationIgnored private var openStart: ContinuousClock.Instant?
  @ObservationIgnored private var refreshStart: ContinuousClock.Instant?
  @ObservationIgnored private var shownReported = false
  @ObservationIgnored private var diffReported = false
  @ObservationIgnored private var diffTask: Task<Void, Never>?
  @ObservationIgnored private var lastDiff: FileDiff?

  nonisolated static let workdirId = "workdir"
  private static let latency: TimeInterval = 0.3

  var visible: [WorkingChange] {
    filter.apply(changes)
  }

  var selected: WorkingChange? {
    guard let selectedPath else { return nil }
    return changes.first { $0.path == selectedPath }
  }

  nonisolated static func firstPath(_ list: [WorkingChange], filter: StatusFilter, wanted: String?) -> String? {
    let shown = filter.isEmpty ? list : list.filter { StatusKind($0.status).map(filter.contains) ?? true }
    return wanted.flatMap { w in shown.contains { $0.path == w } ? w : nil } ?? shown.first?.path
  }

  func attach(
    _ repo: Repo?,
    filter: StatusFilter = [],
    started: ContinuousClock.Instant? = nil,
    prefetched: ChangesPrefetch? = nil
  ) {
    stop()
    self.filter = filter
    diffTask?.cancel()
    generation += 1
    self.repo = repo
    changes = []
    listId += 1
    loaded = false
    loading = false
    pending = false
    error = nil
    selectedPath = nil
    diff = nil
    diffError = nil
    lastDiff = nil
    refreshStart = nil
    openStart = started
    guard let repo else { return }
    if let prefetched {
      apply(prefetched.result, first: prefetched.first)
    } else {
      load()
    }
    watch(repo, since: prefetched?.eventId)
  }

  func stop() {
    watcher?.stop()
    watcher = nil
  }

  func opened() {
    openStart = .now
  }

  func refresh() {
    guard repo != nil else { return }
    if loading {
      pending = true
      return
    }
    load()
  }

  func refreshOnFocus() {
    guard repo != nil, !loading else { return }
    load()
  }

  func setFilter(_ next: StatusFilter) {
    guard next != filter else { return }
    filter = next
    let shown = visible
    if !shown.contains(where: { $0.path == selectedPath }) {
      select(shown.first?.path)
    }
  }

  func select(_ path: String?) {
    guard path != selectedPath else { return }
    selectedPath = path
    lastDiff = nil
    diffError = nil
    loadDiff()
  }

  func listShown() {
    guard loaded else { return }
    if let start = openStart {
      openStart = nil
      report("changes-open-ms=\(Timing.ms(since: start)) files=\(changes.count)")
      if !shownReported {
        shownReported = true
        report("first-changes-ms=\(Timing.msSinceStart())")
        UICapture.schedule()
      }
    }
    if let start = refreshStart {
      refreshStart = nil
      report("changes-refresh-ms=\(Timing.ms(since: start)) files=\(changes.count)")
    }
  }

  func diffShown() {
    guard !diffReported else { return }
    diffReported = true
    report("first-diff-ms=\(Timing.msSinceStart())")
  }

  private func watch(_ repo: Repo, since: FSEventStreamEventId?) {
    let gitDir = repo.gitDir()
    let commonDir = repo.commonDir()
    let paths = [repo.workdir(), gitDir, commonDir].compactMap { $0 }
    let ignored = [gitDir, commonDir].flatMap { ["\($0)/objects", "\($0)/logs"] }
    watchedWorkdir = repo.workdir().map(RepoWatcher.resolve)
    watchedGitDirs = [gitDir, commonDir].compactMap { $0 }.map(RepoWatcher.resolve)
    watcher = RepoWatcher(
      paths: paths,
      ignored: ignored,
      latency: Self.latency,
      since: since ?? FSEventStreamEventId(kFSEventStreamEventIdSinceNow)
    ) { [weak self] changed in
      self?.changed(changed)
    }
  }

  private func changed(_ paths: [String]) {
    let started = ContinuousClock.now
    guard !paths.isEmpty, let workdir = watchedWorkdir else {
      notifyChanged(started)
      return
    }
    let gitDirs = watchedGitDirs
    let generation = generation
    Task {
      let tracked = await Task.detached { IgnoreFilter.hasTracked(paths, workdir: workdir, gitDirs: gitDirs) }.value
      guard generation == self.generation, tracked else { return }
      notifyChanged(started)
    }
  }

  private func notifyChanged(_ started: ContinuousClock.Instant) {
    if refreshStart == nil {
      refreshStart = started
    }
    refresh()
    onFilesChanged?()
  }

  private func load() {
    guard let repo else { return }
    loading = true
    pending = false
    let generation = generation
    Task {
      let result = await Task.detached { Result { try repo.workingChanges() } }.value
      guard generation == self.generation else { return }
      loading = false
      apply(result)
      if pending {
        load()
      }
    }
  }

  private func apply(_ result: Result<[WorkingChange], any Error>, first: ChangesPrefetch.First? = nil) {
    switch result {
    case .success(let list):
      error = nil
      loaded = true
      if list != changes {
        changes = list
        revision += 1
      } else {
        listShown()
      }
      let shown = filter.apply(list)
      if let selectedPath, shown.contains(where: { $0.path == selectedPath }) {
        loadDiff()
      } else {
        let wanted = selectedPath == nil ? LaunchArgs.current.file : nil
        selectedPath = Self.firstPath(list, filter: filter, wanted: wanted)
        diffError = nil
        if let first, first.path == selectedPath {
          diffTask?.cancel()
          lastDiff = first.file
          diff = first.doc
        } else {
          lastDiff = nil
          loadDiff()
        }
      }
    case .failure(let failure):
      changes = []
      revision += 1
      loaded = true
      selectedPath = nil
      diff = nil
      lastDiff = nil
      error = describe(failure)
    }
  }

  private func loadDiff() {
    diffTask?.cancel()
    guard let repo, let path = selectedPath else {
      diff = nil
      lastDiff = nil
      return
    }
    diffTask = Task {
      let last = lastDiff
      let id = Self.workdirId
      let result = await Task.detached {
        Result {
          let file = try repo.workingDiff(path: path)
          return (file, file == last ? nil : DiffDocument(file, commitId: id, path: path, repo: repo))
        }
      }.value
      guard !Task.isCancelled, selectedPath == path, self.repo === repo else { return }
      switch result {
      case .success(let (file, doc)):
        diffError = nil
        guard let doc else { return }
        lastDiff = file
        diff = doc
      case .failure(let failure):
        diff = nil
        lastDiff = nil
        diffError = describe(failure)
      }
    }
  }

  private func describe(_ error: any Error) -> String {
    if let error = error as? CoreError, case .Git(let message) = error {
      return message
    }
    return error.localizedDescription
  }
}

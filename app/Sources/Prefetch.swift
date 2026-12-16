import CoreServices
import Foundation
import Synchronization

struct Opened: Sendable {
  let repo: Repo
  let name: String
  let head: HeadInfo
  let page: [CommitSummary]
  var changes: ChangesPrefetch?
  var history: HistoryPrefetch?

  static func load(_ path: String, plan: LaunchPlan? = nil) -> Result<Opened, any Error> {
    Result {
      let repo = try Repo.open(path: path)
      var opened = Opened(repo: repo, name: repo.name(), head: try repo.head(), page: try repo.log(skip: 0, limit: pageSize))
      switch plan?.tab {
      case .changes:
        opened.changes = ChangesPrefetch.load(repo, plan: plan)
      case .review:
        opened.changes = ChangesPrefetch.load(repo, plan: nil)
      case .history:
        opened.changes = ChangesPrefetch.load(repo, plan: nil)
        opened.history = HistoryPrefetch.load(repo, id: plan?.commit ?? opened.page.first?.id, plan: plan)
      case nil:
        break
      }
      return opened
    }
  }
}

struct LaunchPlan: Sendable {
  let tab: RepoTab
  let filter: StatusFilter
  let file: String?
  let commit: String?
}

struct ChangesPrefetch: Sendable {
  struct First: Sendable {
    let path: String
    let file: FileDiff
    let doc: DiffDocument
  }

  let result: Result<[WorkingChange], any Error>
  let first: First?
  let eventId: FSEventStreamEventId

  static func load(_ repo: Repo, plan: LaunchPlan?) -> ChangesPrefetch {
    let eventId = FSEventsGetCurrentEventId()
    let result = Result { try repo.workingChanges() }
    guard let plan, case .success(let list) = result,
          let path = ChangesModel.firstPath(list, filter: plan.filter, wanted: plan.file),
          let file = try? repo.workingDiff(path: path)
    else {
      return ChangesPrefetch(result: result, first: nil, eventId: eventId)
    }
    let status = list.first { $0.path == path }?.status
    let doc = ChangesModel.editing(
      DiffDocument(file, commitId: ChangesModel.workdirId, path: path, repo: repo),
      status: status,
      workdir: repo.workdir()
    )
    return ChangesPrefetch(result: result, first: First(path: path, file: file, doc: doc), eventId: eventId)
  }
}

struct HistoryPrefetch: Sendable {
  struct First: Sendable {
    let path: String
    let doc: DiffDocument
  }

  let id: String
  let detail: CommitDetail
  let first: First?

  static func load(_ repo: Repo, id: String?, plan: LaunchPlan?) -> HistoryPrefetch? {
    guard let id, let detail = try? repo.commit(id: id) else { return nil }
    let filter = plan?.filter ?? []
    let shown = filter.isEmpty ? detail.files : detail.files.filter { filter.contains(StatusKind($0.status)) }
    guard let path = plan?.file.flatMap({ w in shown.contains { $0.path == w } ? w : nil }) ?? shown.first?.path,
          let file = try? repo.fileDiff(id: detail.id, path: path)
    else {
      return HistoryPrefetch(id: id, detail: detail, first: nil)
    }
    let doc = DiffDocument(file, commitId: detail.id, path: path, repo: repo, rev: detail.id)
    return HistoryPrefetch(id: id, detail: detail, first: First(path: path, doc: doc))
  }
}

final class Prefetch: Sendable {
  enum Taken {
    case ready(Result<Opened, any Error>)
    case pending(Task<Result<Opened, any Error>, Never>)
  }

  private struct Slot {
    let path: String
    let task: Task<Result<Opened, any Error>, Never>
    var result: Result<Opened, any Error>?
  }

  static let shared = Prefetch()
  private let slot = Mutex<Slot?>(nil)

  @MainActor
  func start() {
    let args = LaunchArgs.current
    let path: String
    let plan: LaunchPlan
    if let repo = args.repo {
      path = RepositoryList.normalize(repo)
      plan = LaunchPlan(tab: args.tab ?? .changes, filter: args.filter, file: args.file, commit: args.commit)
    } else if let last = defaults.string(forKey: lastRepoKey), !RepositoryList.isGone(last) {
      path = RepositoryList.normalize(last)
      plan = LaunchPlan(tab: .changes, filter: [], file: args.file, commit: nil)
    } else {
      return
    }
    let task = Task.detached(priority: .userInitiated) {
      let result = Opened.load(path, plan: plan)
      Prefetch.shared.finish(path, result)
      return result
    }
    slot.withLock { $0 = Slot(path: path, task: task) }
    report("prefetch-started")
  }

  var isActive: Bool {
    slot.withLock { $0 != nil }
  }

  func discard() {
    let dropped = slot.withLock { slot in
      defer { slot = nil }
      return slot != nil
    }
    guard dropped else { return }
    report("prefetch-discarded")
  }

  func take(_ path: String) -> Taken? {
    let taken = slot.withLock { slot in
      defer { slot = nil }
      return slot
    }
    guard let taken, taken.path == path else { return nil }
    guard let result = taken.result else { return .pending(taken.task) }
    return .ready(result)
  }

  private func finish(_ path: String, _ result: Result<Opened, any Error>) {
    slot.withLock { slot in
      guard slot?.path == path else { return }
      slot?.result = result
    }
  }
}

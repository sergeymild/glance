import AppKit
import Foundation

private let pageSize: UInt32 = 200
private let lastRepoKey = "lastRepo"

@MainActor
@Observable
final class RepoModel {
  private(set) var repo: Repo?
  private(set) var name = ""
  private(set) var branch: String?
  private(set) var commits: [CommitSummary] = []
  private(set) var authors: [String: [Person]] = [:]
  private(set) var selectedCommitId: String?
  private(set) var detail: CommitDetail?
  private(set) var detailError: String?
  private(set) var stats: CommitStats?
  private(set) var selectedPath: String?
  private(set) var diff: DiffDocument?
  private(set) var diffError: String?
  private(set) var errorText: String?
  private(set) var pageFailed = false

  @ObservationIgnored private var started = false
  @ObservationIgnored private var loadingPage = false
  @ObservationIgnored private var reachedEnd = false
  @ObservationIgnored private var firstCommitsReported = false
  @ObservationIgnored private var commitOpenStart: ContinuousClock.Instant?
  @ObservationIgnored private var openTask: Task<Void, Never>?
  @ObservationIgnored private var pageTask: Task<Void, Never>?
  @ObservationIgnored private var detailTask: Task<Void, Never>?
  @ObservationIgnored private var statsTask: Task<Void, Never>?
  @ObservationIgnored private var diffTask: Task<Void, Never>?

  var selectedFile: FileChange? {
    guard let detail, let selectedPath else { return nil }
    return detail.files.first { $0.path == selectedPath }
  }

  func start() {
    guard !started else { return }
    started = true
    let args = LaunchArgs.current
    if let path = args.repo {
      open(path: path, commit: args.commit, file: args.file)
      return
    }
    if let path = UserDefaults.standard.string(forKey: lastRepoKey), FileManager.default.fileExists(atPath: path) {
      open(path: path)
      return
    }
    showOpenPanel()
  }

  func showOpenPanel() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.prompt = "Open"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    open(path: url.path)
  }

  func open(path: String, commit: String? = nil, file: String? = nil) {
    openTask?.cancel()
    pageTask?.cancel()
    detailTask?.cancel()
    statsTask?.cancel()
    diffTask?.cancel()
    repo = nil
    name = ""
    branch = nil
    commits = []
    authors = [:]
    detail = nil
    detailError = nil
    stats = nil
    diff = nil
    diffError = nil
    selectedCommitId = nil
    selectedPath = nil
    errorText = nil
    reachedEnd = false
    pageFailed = false
    loadingPage = false
    openTask = Task {
      let result = await Task.detached {
        Result {
          let repo = try Repo.open(path: path)
          return (repo, repo.name(), try repo.head(), try repo.log(skip: 0, limit: pageSize))
        }
      }.value
      guard !Task.isCancelled else { return }
      switch result {
      case .success(let (repo, name, head, page)):
        self.repo = repo
        self.name = name
        branch = head.branch ?? String(head.sha.prefix(9))
        append(page)
        UserDefaults.standard.set(path, forKey: lastRepoKey)
        selectCommit(commit ?? page.first?.id, file: file)
      case .failure(let error):
        errorText = describe(error)
      }
    }
  }

  func commitsShown() {
    guard !firstCommitsReported else { return }
    firstCommitsReported = true
    report("first-commits-ms=\(Timing.msSinceStart())")
  }

  func loadMore() {
    guard let repo, !loadingPage, !reachedEnd, !pageFailed else { return }
    loadingPage = true
    let skip = UInt32(commits.count)
    pageTask = Task {
      let page = try? await Task.detached { try repo.log(skip: skip, limit: pageSize) }.value
      guard !Task.isCancelled, self.repo === repo else { return }
      loadingPage = false
      guard let page else {
        pageFailed = true
        return
      }
      append(page)
    }
  }

  func retryLoadMore() {
    pageFailed = false
    loadMore()
  }

  private func append(_ page: [CommitSummary]) {
    commits.append(contentsOf: page)
    reachedEnd = page.count < Int(pageSize)
  }

  func selectCommit(_ id: String?, file: String? = nil) {
    guard let repo, let id, id != selectedCommitId else { return }
    selectedCommitId = id
    commitOpenStart = .now
    detailTask?.cancel()
    statsTask?.cancel()
    detailTask = Task {
      let result = await Task.detached { Result { try repo.commit(id: id) } }.value
      guard !Task.isCancelled, selectedCommitId == id else { return }
      switch result {
      case .success(let detail):
        apply(detail, repo: repo, file: file)
      case .failure(let error):
        diffTask?.cancel()
        selectedCommitId = nil
        detail = nil
        stats = nil
        diff = nil
        diffError = nil
        selectedPath = nil
        detailError = describe(error)
      }
    }
  }

  private func apply(_ detail: CommitDetail, repo: Repo, file: String?) {
    let sameCommit = self.detail?.id == detail.id
    let keep = sameCommit ? selectedPath.flatMap { p in detail.files.contains { $0.path == p } ? p : nil } : nil
    selectedCommitId = detail.id
    detailError = nil
    if !sameCommit {
      stats = nil
    }
    self.detail = detail
    let people = Person.authors(name: detail.authorName, email: detail.authorEmail, body: detail.body)
    if people.count > 1, authors[detail.id] != people {
      authors[detail.id] = people
    }
    selectFile(file ?? keep ?? detail.files.first?.path, force: !sameCommit || keep == nil)
    loadStats(repo, detail.id)
  }

  func fileListShown() {
    guard let start = commitOpenStart else { return }
    commitOpenStart = nil
    report("commit-open-ms=\(Timing.ms(since: start))")
  }

  private func loadStats(_ repo: Repo, _ id: String) {
    statsTask?.cancel()
    statsTask = Task {
      let stats = try? await Task.detached { try repo.commitStats(id: id) }.value
      guard !Task.isCancelled, detail?.id == id else { return }
      self.stats = stats
    }
  }

  func selectFile(_ path: String?, force: Bool = false) {
    guard force || path != selectedPath else { return }
    selectedPath = path
    diffError = nil
    diffTask?.cancel()
    guard let repo, let path, let id = detail?.id else {
      diff = nil
      return
    }
    diffTask = Task {
      let result = await Task.detached {
        Result { DiffDocument(try repo.fileDiff(id: id, path: path), commitId: id, path: path) }
      }.value
      guard !Task.isCancelled, selectedPath == path, detail?.id == id else { return }
      switch result {
      case .success(let doc):
        diff = doc
      case .failure(let error):
        diff = nil
        diffError = describe(error)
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

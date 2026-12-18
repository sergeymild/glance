import AppKit
import CryptoKit
import Foundation

let pageSize: UInt32 = 200
let lastRepoKey = "lastRepo"
@MainActor let defaults = LaunchArgs.current.supportDir.map(defaultsSuite) ?? .standard

private func defaultsSuite(_ dir: String) -> UserDefaults {
  let hash = SHA256.hash(data: Data(dir.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
  return UserDefaults(suiteName: "org.golishnikov.glance.test.\(hash)") ?? .standard
}

@MainActor
@Observable
final class RepoModel {
  let repositories = RepositoryList()
  let changes = ChangesModel()
  let git = GitModel()
  let modules = ModuleModel()
  let editors = EditorModel()
  let review = ReviewModel()
  private(set) var tab = RepoTab.changes
  var pickerShown = false {
    didSet {
      if !pickerShown {
        repositories.cancelDirty()
      }
    }
  }
  var filterShown = false
  private(set) var historyFilter: StatusFilter = []
  private(set) var repo: Repo?
  private(set) var path: String?
  private(set) var notice: String?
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
  @ObservationIgnored private var loadedAt: ContinuousClock.Instant?
  @ObservationIgnored private var launchCommit: (id: String?, file: String?)?
  @ObservationIgnored private var headSha: String?
  @ObservationIgnored private var tabs: [String: RepoTab] = [:]
  @ObservationIgnored private var historyFilters: [String: StatusFilter] = [:]
  @ObservationIgnored private var changesFilters: [String: StatusFilter] = [:]
  @ObservationIgnored private var filterLaunchDone = false
  @ObservationIgnored private var loadingPage = false
  @ObservationIgnored private var reachedEnd = false
  @ObservationIgnored private var firstCommitsReported = false
  @ObservationIgnored private var commitOpenStart: ContinuousClock.Instant?
  @ObservationIgnored private var pickerOpenStart: ContinuousClock.Instant?
  @ObservationIgnored private var switchStart: ContinuousClock.Instant?
  @ObservationIgnored private var noticeTask: Task<Void, Never>?
  @ObservationIgnored private var openTask: Task<Void, Never>?
  @ObservationIgnored private var pageTask: Task<Void, Never>?
  @ObservationIgnored private var detailTask: Task<Void, Never>?
  @ObservationIgnored private var statsTask: Task<Void, Never>?
  @ObservationIgnored private var diffTask: Task<Void, Never>?

  init() {
    report("repo-model-created")
  }

  var selectedFile: FileChange? {
    guard let detail, let selectedPath else { return nil }
    return detail.files.first { $0.path == selectedPath }
  }

  func start() {
    guard !started else { return }
    started = true
    let args = LaunchArgs.current
    editors.file = { [weak self] in
      self?.editorFile
    }
    git.onChanged = { [weak self] in
      self?.reload()
    }
    git.beforeRewrite = { [weak self] op, proceed in
      guard let self else { return }
      changes.requestLeave(GitModel.name(op), then: proceed)
    }
    EditSteps.model = self
    git.onFetched = { [weak self] in
      self?.review.fetched()
    }
    git.onWorktrees = { [weak self] in
      self?.syncEditors()
    }
    git.onOpenWorktree = { [weak self] path in
      self?.open(path: path, started: .now)
    }
    modules.onOpen = { [weak self] path in
      self?.open(path: path, started: .now)
    }
    review.agent.onFixApplied = { [weak self] in
      self?.changes.refresh()
      self?.git.refresh()
      self?.refreshHead()
    }
    changes.onFilesChanged = { [weak self] in
      self?.git.refresh()
      self?.refreshHead()
    }
    Task {
      await repositories.load()
      if pickerShown {
        repositories.loadDirty(skipping: path.map { repositories.parent(of: $0) ?? $0 })
      }
    }
    if let path = args.repo {
      let key = RepositoryList.normalize(path)
      if let tab = args.tab {
        tabs[key] = tab
      }
      historyFilters[key] = args.filter
      changesFilters[key] = args.filter
      open(path: path, commit: args.commit, file: args.file)
    } else if let path = defaults.string(forKey: lastRepoKey) {
      if !RepositoryList.isGone(path) {
        open(path: path)
      } else {
        defaults.removeObject(forKey: lastRepoKey)
        showPicker()
      }
    } else {
      showPicker()
    }
    if args.showRepoPicker {
      showPicker()
    }
  }

  func open(url: URL) {
    guard url.scheme == "glance",
          let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
          let raw = items.first(where: { $0.name == "path" })?.value
    else {
      report("url: ignored \(url.absoluteString)")
      return
    }
    start()
    let given = RepositoryList.normalize(raw)
    guard FileManager.default.fileExists(atPath: given) else {
      report("url: missing \(given)")
      show(notice: "“\((given as NSString).lastPathComponent)” doesn't exist")
      return
    }
    let path = Self.repositoryRoot(of: given)
    let tab = items.first(where: { $0.name == "tab" })?.value.flatMap(RepoTab.init(rawValue:))
    if path == self.path, repo != nil {
      report("url: refresh \(path)")
      if let tab {
        selectTab(tab)
      }
      refresh()
      return
    }
    if let tab {
      tabs[path] = tab
    }
    report("url: open \(path)")
    open(path: path, started: .now)
  }

  private nonisolated static func repositoryRoot(of path: String) -> String {
    var url = URL(fileURLWithPath: path)
    while url.path != "/" {
      if FileManager.default.fileExists(atPath: url.appending(path: ".git").path) {
        return url.path
      }
      url.deleteLastPathComponent()
    }
    return path
  }

  func showPicker() {
    guard !pickerShown else { return }
    pickerOpenStart = .now
    pickerShown = true
    Task {
      await repositories.refresh()
      repositories.loadDirty(skipping: path.map { repositories.parent(of: $0) ?? $0 })
    }
  }

  func togglePicker() {
    if pickerShown {
      pickerShown = false
    } else {
      showPicker()
    }
  }

  func pickerAppeared() {
    guard let start = pickerOpenStart else { return }
    pickerOpenStart = nil
    report("repo-picker-open-ms=\(Timing.ms(since: start))")
  }

  func switchTo(_ item: RepositoryItem) {
    pickerShown = false
    guard item.path != path || repo == nil else { return }
    open(path: item.path, started: .now)
  }

  func addFromPicker() {
    pickerShown = false
    Task {
      showOpenPanel()
    }
  }

  func drop(_ urls: [URL]) -> Bool {
    guard let url = urls.first(where: \.hasDirectoryPath) ?? urls.first else { return false }
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
      show(notice: "Drop a folder with a git repository")
      return false
    }
    open(path: url.path, started: .now)
    return true
  }

  func importFromDesktop() {
    Task {
      let count = await repositories.importFromDesktop()
      show(notice: count == 0 ? "No new repositories in GitHub Desktop" : "Imported \(count) from GitHub Desktop")
    }
  }

  func show(notice text: String) {
    noticeTask?.cancel()
    notice = text
    noticeTask = Task {
      try? await Task.sleep(for: .seconds(4))
      guard !Task.isCancelled else { return }
      notice = nil
    }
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

  func open(path: String, commit: String? = nil, file: String? = nil, started: ContinuousClock.Instant? = nil) {
    changes.requestLeave("repo") { [weak self] in
      self?.load(path: path, commit: commit, file: file, started: started)
    }
  }

  private func load(path: String, commit: String?, file: String?, started: ContinuousClock.Instant?) {
    let path = RepositoryList.normalize(path)
    let begin = started ?? .now
    openTask?.cancel()
    switch Prefetch.shared.take(path) {
    case .ready(let result):
      openTask = nil
      opened(result, path: path, commit: commit, file: file, started: started, begin: begin)
    case .pending(let task):
      openTask = Task {
        let result = await task.value
        guard !Task.isCancelled else { return }
        opened(result, path: path, commit: commit, file: file, started: started, begin: begin)
      }
    case nil:
      openTask = Task {
        let result = await Task.detached { Opened.load(path) }.value
        guard !Task.isCancelled else { return }
        opened(result, path: path, commit: commit, file: file, started: started, begin: begin)
      }
    }
  }

  private func opened(
    _ result: Result<Opened, any Error>,
    path: String,
    commit: String?,
    file: String?,
    started: ContinuousClock.Instant?,
    begin: ContinuousClock.Instant
  ) {
    switch result {
    case .success(let opened):
      changes.requestLeave("repo") { [weak self] in
        self?.show(opened, path: path, commit: commit, file: file, started: started, begin: begin)
      }
    case .failure(let error):
      if RepositoryList.isGone(path) {
        report("open: removed missing \(path)")
        repositories.remove(path)
        if repo == nil {
          showPicker()
        }
        return
      }
      if repo == nil {
        reset()
        modules.attach(nil)
        errorText = describe(error)
      } else {
        show(notice: "“\((path as NSString).lastPathComponent)” isn't a git repository")
      }
    }
  }

  private func show(
    _ opened: Opened,
    path: String,
    commit: String?,
    file: String?,
    started: ContinuousClock.Instant?,
    begin: ContinuousClock.Instant
  ) {
    let keep = path == self.path
    reset()
    self.repo = opened.repo
    self.path = path
    self.name = opened.name
    tab = tabs[path] ?? .changes
    filterShown = false
    historyFilter = historyFilters[path] ?? []
    changes.attach(opened.repo, filter: changesFilters[path] ?? [], started: begin, prefetched: opened.changes)
    git.attach(opened.repo, keep: keep)
    syncEditors()
    modules.attach(path)
    review.attach(opened.repo, path: path, current: opened.head.branch)
    branch = opened.head.branch ?? String(opened.head.sha.prefix(9))
    headSha = opened.head.sha
    append(opened.page)
    switchStart = started
    loadedAt = .now
    defaults.set(path, forKey: lastRepoKey)
    repositories.add(path)
    if tab == .history {
      selectCommit(commit ?? opened.page.first?.id, file: file, prefetched: opened.history)
    } else if tab == .review {
      launchCommit = (commit, file)
      review.open()
    } else {
      launchCommit = (commit, file)
    }
  }

  func selectTab(_ next: RepoTab) {
    guard next != tab else { return }
    changes.requestLeave("tab") { [weak self] in
      self?.show(tab: next)
    }
  }

  private func show(tab next: RepoTab) {
    guard next != tab else { return }
    tab = next
    filterShown = false
    review.filterShown = false
    if let path {
      tabs[path] = next
    }
    if next == .review {
      review.open()
    } else if next == .changes {
      changes.opened()
      changes.refreshOnFocus()
    } else if selectedCommitId == nil, let launch = launchCommit {
      launchCommit = nil
      selectCommit(launch.id ?? commits.first?.id, file: launch.file)
    }
  }

  func setHistoryFilter(_ next: StatusFilter) {
    historyFilter = next
    if let path {
      historyFilters[path] = next
    }
    guard let detail else { return }
    let shown = next.apply(detail.files)
    if !shown.contains(where: { $0.path == selectedPath }) {
      selectFile(shown.first?.path)
    }
  }

  func setChangesFilter(_ next: StatusFilter) {
    changes.setFilter(next) { [weak self] in
      guard let self, let path else { return }
      changesFilters[path] = next
    }
  }

  func changesShown() {
    changes.listShown()
    showFilterOnLaunch()
  }

  private func showFilterOnLaunch() {
    guard LaunchArgs.current.showFilter, !filterLaunchDone else { return }
    filterLaunchDone = true
    Task {
      try? await Task.sleep(for: .milliseconds(500))
      filterShown = true
    }
  }

  func refresh() {
    changes.refresh()
    git.refresh(branches: true)
    refreshHistory()
  }

  var editorFile: String? {
    switch tab {
    case .changes: changes.selectedPath
    case .history: selectedPath
    case .review: review.repoPath == path ? review.selectedFile?.path : nil
    }
  }

  var editorRoot: String? {
    repo == nil ? nil : git.currentWorktree?.path ?? path
  }

  private func syncEditors() {
    editors.sync(root: editorRoot, repo: path)
  }

  func showInFinder() {
    guard let path else { return }
    NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
  }

  func openInTerminal() {
    guard let path else { return }
    Terminal.open(path)
  }

  func copyPath() {
    guard let path else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(path, forType: .string)
    show(notice: "Copied \(path)")
  }

  private func refreshHead() {
    guard let repo else { return }
    Task {
      let head = try? await Task.detached { try repo.head() }.value
      guard let head, self.repo === repo else { return }
      branch = head.branch ?? String(head.sha.prefix(9))
      guard head.sha != headSha else { return }
      refreshHistory()
    }
  }

  private func refreshHistory() {
    guard let repo else { return }
    Task {
      let result = await Task.detached {
        try? (repo.head(), repo.log(skip: 0, limit: pageSize))
      }.value
      guard let (head, page) = result, self.repo === repo else { return }
      branch = head.branch ?? String(head.sha.prefix(9))
      headSha = head.sha
      guard page.map(\.id) != commits.prefix(page.count).map(\.id) else { return }
      pageTask?.cancel()
      loadingPage = false
      pageFailed = false
      let known = Set(commits.map(\.id))
      let fresh = Array(page.prefix { !known.contains($0.id) })
      let rest = page.dropFirst(fresh.count)
      if !fresh.isEmpty, !rest.isEmpty, rest.map(\.id) == commits.prefix(rest.count).map(\.id) {
        commits.insert(contentsOf: fresh, at: 0)
        return
      }
      commits = []
      append(page)
      if let id = selectedCommitId, !page.contains(where: { $0.id == id }) {
        selectCommit(page.first?.id)
      }
    }
  }

  func refreshOnFocus() {
    if let loadedAt, ContinuousClock.now - loadedAt < .seconds(1) {
      return
    }
    if EditMetrics.enabled {
      report("refresh-on-focus")
    }
    changes.refreshOnFocus()
    git.refresh()
    refreshHead()
  }

  private func reload() {
    guard let path else { return }
    open(path: path)
  }

  private func reset() {
    changes.attach(nil)
    review.attach(nil, path: nil, current: nil)
    git.attach(nil, keep: true)
    pageTask?.cancel()
    detailTask?.cancel()
    statsTask?.cancel()
    diffTask?.cancel()
    repo = nil
    path = nil
    syncEditors()
    name = ""
    branch = nil
    commits = []
    authors = [:]
    headSha = nil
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
    launchCommit = nil
    loadedAt = nil
  }

  func commitsShown() {
    if let start = switchStart {
      switchStart = nil
      report("repo-switch-ms=\(Timing.ms(since: start))")
    }
    guard !firstCommitsReported else { return }
    firstCommitsReported = true
    report("first-commits-ms=\(Timing.msSinceStart())")
    UICapture.schedule()
    if let next = LaunchArgs.current.switchRepo {
      Task {
        try? await Task.sleep(for: .seconds(1))
        open(path: next, started: .now)
      }
    }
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

  func selectCommit(_ id: String?, file: String? = nil, prefetched: HistoryPrefetch? = nil) {
    guard let repo, let id, id != selectedCommitId else { return }
    selectedCommitId = id
    commitOpenStart = .now
    detailTask?.cancel()
    statsTask?.cancel()
    if let prefetched, prefetched.id == id {
      apply(prefetched.detail, repo: repo, file: file, prefetched: prefetched)
      return
    }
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

  private func apply(_ detail: CommitDetail, repo: Repo, file: String?, prefetched: HistoryPrefetch? = nil) {
    let sameCommit = self.detail?.id == detail.id
    let shown = historyFilter.apply(detail.files)
    let keep = sameCommit ? selectedPath.flatMap { p in shown.contains { $0.path == p } ? p : nil } : nil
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
    let path = file ?? keep ?? shown.first?.path
    selectFile(path, force: !sameCommit || keep == nil, prefetched: prefetched?.first.flatMap { $0.path == path ? $0.doc : nil })
    loadStats(repo, detail.id)
  }

  func fileListShown() {
    showFilterOnLaunch()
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

  func selectFile(_ path: String?, force: Bool = false, prefetched: DiffDocument? = nil) {
    guard force || path != selectedPath else { return }
    selectedPath = path
    diffError = nil
    diffTask?.cancel()
    guard let repo, let path, let id = detail?.id else {
      diff = nil
      return
    }
    let start = ContinuousClock.now
    if let prefetched {
      diff = prefetched
      report("diff-open-ms=\(Timing.ms(since: start))")
      return
    }
    diffTask = Task {
      let result = await Task.detached {
        Result { DiffDocument(try repo.fileDiff(id: id, path: path), commitId: id, path: path, repo: repo, rev: id) }
      }.value
      guard !Task.isCancelled, selectedPath == path, detail?.id == id else { return }
      switch result {
      case .success(let doc):
        diff = doc
        report("diff-open-ms=\(Timing.ms(since: start))")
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

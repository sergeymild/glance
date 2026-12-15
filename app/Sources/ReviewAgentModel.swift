import Foundation

enum ReviewAgentMode: String, CaseIterable, Sendable {
  case fix
  case comments

  var title: String {
    switch self {
    case .fix: "Fix suggestions"
    case .comments: "Comments only"
    }
  }
}

struct FindingItem: Equatable, Sendable {
  let finding: Finding
  var expanded: Bool
  var selected = false
  var applied = false
  var busy = false
  var fixReason: String?
}

struct ReviewFindingSet: Codable, Equatable, Sendable {
  var head: String
  var findings: [Finding]
  var applied: [String]?
}

struct ReviewFindingStore {
  private let url: URL

  init() {
    let base = LaunchArgs.current.supportDir.map { URL(fileURLWithPath: $0) }
      ?? URL.applicationSupportDirectory.appending(path: "Glance")
    url = base.appending(path: "ReviewFindings.json")
  }

  func load(repo: String, branch: String) -> ReviewFindingSet? {
    read()[Self.key(repo, branch)]
  }

  func save(_ set: ReviewFindingSet?, repo: String, branch: String) {
    var all = read()
    all[Self.key(repo, branch)] = set.flatMap { $0.findings.isEmpty ? nil : $0 }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? encoder.encode(all).write(to: url, options: .atomic)
  }

  private func read() -> [String: ReviewFindingSet] {
    guard let data = try? Data(contentsOf: url) else { return [:] }
    return (try? JSONDecoder().decode([String: ReviewFindingSet].self, from: data)) ?? [:]
  }

  private static func key(_ repo: String, _ branch: String) -> String {
    "\(repo)\n\(branch)"
  }
}

struct ReviewRun: Sendable {
  let repo: Repo
  let path: String
  let branch: String
  let base: String
  let head: String
}

@MainActor
@Observable
final class ReviewAgentModel {
  static let tools = ["claude", "codex"]
  static let commentsOnlyInstructions = "Write each finding as a short, neutral review comment addressed to the author of the change: state the problem and its consequence, with no greeting and no first person. Set patch to null."

  var tool = "claude"
  var level = ReviewLevel.medium
  var modelId: String?
  var mode = ReviewAgentMode.fix
  private(set) var availability: [String: AgentAvailability] = [:]
  private(set) var running = false
  private(set) var elapsed = 0
  private(set) var error: String?
  private(set) var set: ReviewFindingSet?
  private(set) var expanded: Set<String> = []
  private(set) var revealRequest: (path: String, line: Int)?
  private(set) var selected: Set<String> = []
  private(set) var applying = false
  private(set) var confirming = false
  private(set) var fixReason: String? = "Checking\u{2026}"

  @ObservationIgnored var onFixApplied: (@MainActor () -> Void)?

  @ObservationIgnored weak var review: ReviewModel?
  @ObservationIgnored private var job: Task<Void, Never>?
  @ObservationIgnored private var fixTask: Task<Void, Never>?
  @ObservationIgnored private var blockTask: Task<Void, Never>?
  @ObservationIgnored private var ticker: Task<Void, Never>?
  @ObservationIgnored private var probed = false
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var inflight = 0
  @ObservationIgnored private let store = ReviewFindingStore()
  @ObservationIgnored private var storeKey: (repo: String, branch: String)?

  init() {
    applyDefaults()
  }

  static func confinement(_ name: String) -> String {
    name == "codex"
      ? "Codex reviews run in Codex's read-only sandbox and use your own Codex configuration, MCP servers included."
      : "Claude reviews run restricted: read-only tools, no shell, and your Claude settings and MCP servers are ignored."
  }

  static func make(_ name: String) -> any ReviewAgent {
    name == "codex" ? CodexAgent() : ClaudeAgent()
  }

  var models: [AgentModel] {
    Self.make(tool).models
  }

  var findings: [Finding] {
    guard let set, let head = review?.headSha, !head.isEmpty, set.head == head else { return [] }
    return set.findings.sorted {
      ($0.severity.rank, $0.path, $0.startLine, $0.id) < ($1.severity.rank, $1.path, $1.startLine, $1.id)
    }
  }

  var applied: Set<String> {
    Set(set?.applied ?? [])
  }

  var pending: [Finding] {
    let done = applied
    return findings.filter { selected.contains($0.id) && !done.contains($0.id) }
  }

  var busy: Bool {
    inflight > 0
  }

  var canApply: Bool {
    fixReason == nil && !applying && !running && !pending.isEmpty
  }

  var staleCount: Int {
    guard let set, let head = review?.headSha, !head.isEmpty, set.head != head else { return 0 }
    return set.findings.count
  }

  var canRun: Bool {
    guard !running, !applying, review?.branch != nil, review?.base != nil, review?.headSha.isEmpty == false else { return false }
    if case .available = availability[tool] { return true }
    return false
  }

  func reason(_ name: String) -> String? {
    switch availability[name] {
    case .unavailable(let reason): reason
    case nil: "checking\u{2026}"
    default: nil
    }
  }

  func items(for path: String) -> [FindingItem] {
    let done = applied
    return findings.filter { $0.path == path }.map {
      FindingItem(
        finding: $0,
        expanded: expanded.contains($0.id),
        selected: selected.contains($0.id),
        applied: done.contains($0.id),
        busy: applying || running,
        fixReason: fixReason
      )
    }
  }

  func applyDefaults() {
    let settings = ReviewSettings.load()
    tool = Self.tools.contains(settings.agent) ? settings.agent : "claude"
    level = settings.level
    modelId = models.contains { $0.id == settings.model } ? settings.model : nil
  }

  func selectTool(_ name: String) {
    guard Self.tools.contains(name), name != tool else { return }
    tool = name
    if !models.contains(where: { $0.id == modelId }) {
      modelId = nil
    }
  }

  func probe() {
    guard !probed else { return }
    probed = true
    Task.detached(priority: .utility) {
      let removed = ReviewWorktree.cleanLeftovers()
      report("review-worktrees-clean removed=\(removed)")
    }
    Task {
      for name in Self.tools {
        availability[name] = await Self.make(name).availability()
      }
    }
  }

  func reset() {
    generation += 1
    job?.cancel()
    ticker?.cancel()
    running = false
    error = nil
    set = nil
    expanded = []
    selected = []
    applying = false
    confirming = false
    fixReason = "Checking\u{2026}"
    fixTask?.cancel()
    blockTask?.cancel()
    storeKey = nil
    revealRequest = nil
    applyDefaults()
  }

  func loadFindings() {
    guard let review, let path = review.repoPath, let branch = review.branch else { return }
    storeKey = (path, branch)
    set = store.load(repo: path, branch: branch)
    selected = []
    if staleCount > 0 {
      report("review-findings stale=\(staleCount)")
    }
    refreshFix()
  }

  func refreshFix() {
    guard let review, let path = review.repoPath, let branch = review.branch else { return }
    let head = set?.head ?? review.headSha
    blockTask?.cancel()
    blockTask = Task { [weak self] in
      let reason = await ReviewFix.blocker(path: path, branch: branch, head: head)
      guard !Task.isCancelled, let self else { return }
      if fixReason != reason {
        report("review-fix state reason=\(reason ?? "none")")
      }
      fixReason = reason
    }
  }

  func select(_ id: String) {
    guard findings.contains(where: { $0.id == id }), !applied.contains(id) else { return }
    if selected.contains(id) {
      selected.remove(id)
    } else {
      selected.insert(id)
    }
    report("review-finding select id=\(id) on=\(selected.contains(id)) total=\(selected.count)")
  }

  func select(index: Int) {
    guard findings.indices.contains(index) else {
      report("review-finding missing index=\(index)")
      return
    }
    select(findings[index].id)
  }

  func fix(_ id: String) {
    start([id])
  }

  func fix(index: Int) {
    guard findings.indices.contains(index) else {
      report("review-finding missing index=\(index)")
      return
    }
    fix(findings[index].id)
  }

  func applySelected() {
    start(pending.map(\.id))
  }

  func waitFixIdle() async {
    while applying {
      try? await Task.sleep(for: .milliseconds(20))
    }
  }

  func waitFixIdleOrConfirm() async {
    while applying && !confirming {
      try? await Task.sleep(for: .milliseconds(20))
    }
  }

  private func start(_ ids: [String]) {
    guard !applying, !running, let review, let path = review.repoPath, let branch = review.branch else { return }
    let done = applied
    let chosen = findings.filter { ids.contains($0.id) && !done.contains($0.id) }
    guard !chosen.isEmpty else { return }
    let head = set?.head ?? review.headSha
    applying = true
    error = nil
    generation += 1
    let current = generation
    let previous = fixTask
    inflight += 1
    fixTask = Task { [weak self] in
      await previous?.value
      await self?.perform(chosen, path: path, branch: branch, head: head, generation: current)
      if self?.generation == current {
        self?.applying = false
      }
      self?.inflight -= 1
    }
  }

  func shutdown() async {
    job?.cancel()
    fixTask?.cancel()
    let deadline = ContinuousClock.now + .seconds(10)
    while inflight > 0, ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(20))
    }
    report("review-agent shutdown left=\(inflight)")
  }

  private func perform(_ chosen: [Finding], path: String, branch: String, head: String, generation current: Int) async {
    func live() -> Bool {
      current == generation
    }
    if let reason = await ReviewFix.blocker(path: path, branch: branch, head: head) {
      fixReason = reason
      error = reason
      report("review-fix refused reason=\(reason)")
      return
    }
    fixReason = nil
    let files = Array(Set(chosen.flatMap(ReviewFix.paths))).sorted()
    let dirty: [String]
    do {
      dirty = try await ReviewFix.dirty(files, in: path)
    } catch {
      self.error = "\(error)"
      report("review-fix failed reason=\(error)")
      return
    }
    if !dirty.isEmpty {
      report("review-fix confirm files=\(dirty.joined(separator: ","))")
      confirming = true
      let accepted = await ReviewFixSheet.confirm(dirty)
      confirming = false
      guard accepted else {
        report("review-fix cancelled")
        return
      }
      if let reason = await ReviewFix.blocker(path: path, branch: branch, head: head) {
        fixReason = reason
        error = reason
        report("review-fix refused reason=\(reason)")
        return
      }
    }
    let before = try? await GitState.read(path)
    var patched: [String] = []
    var rest: [Finding] = []
    var unchanged: [String] = []
    for finding in chosen {
      guard let patch = finding.patch, !patch.isEmpty else {
        rest.append(finding)
        continue
      }
      switch await ReviewFix.apply(patch, for: finding, in: path) {
      case .applied:
        patched.append(finding.id)
      case .rejected(let reason):
        report("review-fix patch-rejected id=\(finding.id) reason=\(reason)")
        rest.append(finding.withoutPatch)
      case .failed:
        rest.append(finding)
      case .unchanged:
        report("review-fix patch-unchanged id=\(finding.id)")
        unchanged.append(finding.title)
      }
    }
    var viaAgent: [String] = []
    var failure: String?
    var moved = false
    var gitDirChanged = false
    var gitDirRestored = false
    var cancelled = false
    if !rest.isEmpty {
      do {
        let agent = Self.make(tool)
        if case .unavailable(let reason) = await agent.availability() {
          throw AgentError.unavailable(reason)
        }
        try await agent.fix(workdir: path, findings: rest, level: level, model: modelId)
        viaAgent = rest.map(\.id)
      } catch AgentError.headMoved {
        moved = true
      } catch AgentError.gitDirModified(let restored) {
        gitDirChanged = true
        gitDirRestored = restored
      } catch is CancellationError {
        cancelled = true
      } catch {
        failure = "\(error)"
      }
    }
    let after = await Task.detached { try? await GitState.read(path) }.value
    if let before, before != after {
      moved = true
    }
    if cancelled {
      report("review-fix cancelled moved=\(moved) git-dir-modified=\(gitDirChanged)")
    }
    if gitDirChanged {
      report("review-fix git-dir-modified")
      if live() {
        error = "The agent changed the .git directory (config, hooks or info) while fixing. "
          + (gitDirRestored ? "It was restored and nothing" : "Nothing")
          + " was marked as applied: check the working copy."
        onFixApplied?()
      }
      return
    }
    if moved {
      report("review-fix head-moved")
      if live() {
        error = "The agent moved HEAD or the branch while fixing. Nothing was marked as applied: check the history of \(branch) and the working copy."
        onFixApplied?()
      }
      return
    }
    if cancelled {
      if live() {
        onFixApplied?()
      }
      return
    }
    let succeeded = patched + viaAgent
    let failed = chosen.count - succeeded.count
    report("review-fix applied=\(patched.count) agent=\(viaAgent.count) failed=\(failed)")
    guard live() else { return }
    if var next = set, !succeeded.isEmpty {
      next.applied = Array(Set(next.applied ?? []).union(succeeded)).sorted()
      selected.subtract(succeeded)
      update(next)
    }
    if failed > 0 {
      let names = chosen.filter { !succeeded.contains($0.id) }.map(\.title).joined(separator: "; ")
      error = "Could not apply \(failed) \(failed == 1 ? "fix" : "fixes") (\(names))" + (failure.map { ": \($0)" } ?? "")
        + (unchanged.isEmpty ? "" : ". The patch for \(unchanged.joined(separator: "; ")) applied but changed nothing in the file")
    }
    onFixApplied?()
  }

  func toggle(_ id: String) {
    if expanded.contains(id) {
      expanded.remove(id)
    } else {
      expanded.insert(id)
    }
  }

  func reveal(_ finding: Finding) {
    revealRequest = (finding.path, finding.startLine)
    review?.select(finding.path)
  }

  func consumeReveal() {
    revealRequest = nil
  }

  func run() {
    guard canRun, let review, let repo = review.repository, let path = review.repoPath, let branch = review.branch, let base = review.base else { return }
    let target = ReviewRun(repo: repo, path: path, branch: branch, base: base, head: review.headSha)
    generation += 1
    let current = generation
    running = true
    error = nil
    elapsed = 0
    ticker?.cancel()
    ticker = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(1))
        guard let self, !Task.isCancelled, generation == current else { return }
        elapsed += 1
      }
    }
    let previous = job
    inflight += 1
    job = Task { [weak self] in
      await previous?.value
      await self?.perform(target, generation: current)
      self?.inflight -= 1
    }
  }

  func cancel() {
    guard running else { return }
    job?.cancel()
  }

  func waitIdle() async {
    while running {
      try? await Task.sleep(for: .milliseconds(20))
    }
  }

  func dismiss(_ id: String) {
    guard var next = set, let index = next.findings.firstIndex(where: { $0.id == id }) else { return }
    next.findings.remove(at: index)
    expanded.remove(id)
    selected.remove(id)
    update(next)
    report("review-finding dismissed id=\(id) left=\(next.findings.count)")
  }

  func toComment(_ id: String) async {
    guard let review, let finding = findings.first(where: { $0.id == id }) else { return }
    guard await addDraft(finding, review: review) else {
      report("review-finding to-comment-refused id=\(id)")
      return
    }
    dismiss(id)
    report("review-finding to-comment id=\(id)")
  }

  func dismiss(index: Int) {
    guard findings.indices.contains(index) else {
      report("review-finding missing index=\(index)")
      return
    }
    dismiss(findings[index].id)
  }

  func toComment(index: Int) async {
    guard findings.indices.contains(index) else {
      report("review-finding missing index=\(index)")
      return
    }
    await toComment(findings[index].id)
  }

  private func update(_ next: ReviewFindingSet) {
    set = next.findings.isEmpty ? nil : next
    guard let storeKey else { return }
    store.save(set, repo: storeKey.repo, branch: storeKey.branch)
  }

  private func addDraft(_ finding: Finding, review: ReviewModel) async -> Bool {
    guard
      let side = ReviewSide(rawValue: finding.side.rawValue),
      let target = await review.target(path: finding.path, side: side, start: finding.startLine, end: finding.endLine)
    else { return false }
    review.add(target, text: Self.text(finding), source: .agent)
    return true
  }

  static func text(_ finding: Finding) -> String {
    let body = finding.body.trimmingCharacters(in: .whitespacesAndNewlines)
    return body.isEmpty ? finding.title : "\(finding.title)\n\n\(body)"
  }

  private func language(_ settings: ReviewSettings, review: ReviewModel, path: String, head: String) async -> (code: String, source: String) {
    if settings.language != ReviewLanguage.auto.code {
      return (settings.language, "settings")
    }
    await review.waitLookup()
    if !review.discussions.loaded {
      _ = await review.reloadThreads(wait: true)
    }
    let notes = review.discussions.threads.flatMap { $0.notes.map(\.body) }
    if let code = ReviewLanguageGuess.code(in: notes) {
      return (code, "pr")
    }
    let log = try? await ToolRunner.run("git", ["log", "-50", "--format=%B", head], cwd: path, timeout: 30)
    if let log, log.ok, let code = ReviewLanguageGuess.code(in: [log.stdout]) {
      return (code, "commits")
    }
    return (ReviewLanguageGuess.system(), "system")
  }

  private func perform(_ target: ReviewRun, generation current: Int) async {
    let start = ContinuousClock.now
    let settings = ReviewSettings.load()
    let tool = tool
    let level = level
    let model = modelId
    let mode = mode
    report("review-agent start tool=\(tool) level=\(level.rawValue) mode=\(mode.rawValue)")
    var worktree: String?
    var outcome: Result<[Finding], any Error>
    do {
      guard let review else {
        throw AgentError.failed("no branch to review")
      }
      let repo = target.repo
      let agent = Self.make(tool)
      if case .unavailable(let reason) = await agent.availability() {
        throw AgentError.unavailable(reason)
      }
      let mergeBase = try await Task.detached { try repo.mergeBase(base: target.base, head: target.head) }.value
      let chosen = await language(settings, review: review, path: target.path, head: target.head)
      report("review-language source=\(chosen.source) code=\(chosen.code)")
      var text = settings.instructions(language: chosen.code)
      if mode == .comments {
        text = [text, Self.commentsOnlyInstructions].compactMap { $0 }.joined(separator: "\n\n")
      }
      let directory = try await Task.detached { try ReviewWorktree.add(repo: target.path, rev: target.head) }.value
      worktree = directory
      let found = try await agent.review(
        worktree: directory,
        base: mergeBase,
        head: target.head,
        level: level,
        model: model,
        instructions: text
      )
      outcome = .success(found)
    } catch {
      outcome = .failure(error)
    }
    if let worktree {
      do {
        try await Task.detached { try ReviewWorktree.remove(repo: target.path, path: worktree) }.value
        report("review-agent worktree removed")
      } catch {
        report("review-agent worktree failed reason=\(error)")
      }
    }
    let live = current == generation
    if live {
      ticker?.cancel()
      running = false
    }
    switch outcome {
    case .success(let found):
      report("review-agent done findings=\(found.count) ms=\(Timing.ms(since: start))")
      await finish(found, target: target, mode: mode)
    case .failure(let failure):
      if failure is CancellationError || Task.isCancelled {
        report("review-agent cancelled")
      } else {
        report("review-agent failed reason=\(failure)")
        if live {
          error = "\(failure)"
        }
      }
    }
  }

  private func finish(_ found: [Finding], target: ReviewRun, mode: ReviewAgentMode) async {
    guard let review else { return }
    switch mode {
    case .fix:
      let next = ReviewFindingSet(head: target.head, findings: found)
      store.save(next, repo: target.path, branch: target.branch)
      if review.repoPath == target.path, review.branch == target.branch {
        storeKey = (target.path, target.branch)
        expanded = []
        selected = []
        set = found.isEmpty ? nil : next
        report("review-findings order=\(findings.map(\.id).joined(separator: ","))")
        refreshFix()
      }
    case .comments:
      let counts = await review.adopt(found, path: target.path, branch: target.branch, base: target.base, head: target.head)
      report("review-agent drafts added=\(counts.added) outdated=\(counts.outdated)")
    }
  }
}

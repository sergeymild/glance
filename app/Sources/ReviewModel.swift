import AppKit
import Foundation

@MainActor
@Observable
final class ReviewModel {
  private static let branchesKey = "reviewBranches"

  private(set) var branches: [String] = []
  private(set) var branch: String?
  private(set) var base: String?
  private(set) var files: [FileChange] = []
  private(set) var selectedPath: String?
  private(set) var diff: DiffDocument?
  private(set) var diffError: String?
  private(set) var error: String?
  private(set) var loaded = false
  private(set) var revision = ""
  private(set) var drafts: [ReviewDraft] = []
  private(set) var composer: ReviewComposer? {
    didSet {
      if composer != oldValue {
        composerTyped = nil
      }
    }
  }
  private(set) var headSha = ""
  private(set) var reviewed: Set<String> = []
  private(set) var submitShown = false
  private(set) var filter = ReviewFilter()
  var filterShown = false
  private(set) var divergence: ReviewDivergence?
  private(set) var plan = SubmitPlan.empty
  private(set) var planning = false
  let remote = ReviewRemote()
  let discussions = ReviewDiscussions()
  let agent = ReviewAgentModel()
  @ObservationIgnored var isActive: () -> Bool = { false }

  @ObservationIgnored private var repo: Repo?
  @ObservationIgnored private var path: String?
  @ObservationIgnored private var current: String?
  @ObservationIgnored private var draftsBranch: String?
  @ObservationIgnored private var lookupBranch: String?
  @ObservationIgnored private var baseChosen = false
  @ObservationIgnored private var anchorTask: Task<Void, Never>?
  @ObservationIgnored private var lookupTask: Task<Void, Never>?
  @ObservationIgnored private var signInTask: Task<Void, Never>?
  @ObservationIgnored private let store = ReviewDraftStore()
  @ObservationIgnored private let marks = ReviewMarkStore()
  @ObservationIgnored private var refsLoaded = false
  @ObservationIgnored private var launchApplied = false
  @ObservationIgnored private var filterLaunchDone = false
  @ObservationIgnored private var openStart: ContinuousClock.Instant?
  @ObservationIgnored private var loadTask: Task<Void, Never>?
  @ObservationIgnored private var diffTask: Task<Void, Never>?
  @ObservationIgnored private var timerTask: Task<Void, Never>?
  @ObservationIgnored private var persistTask: Task<Void, Never>?
  @ObservationIgnored private var divergenceTask: Task<Void, Never>?
  @ObservationIgnored private var pendingSave: (path: String, branch: String)?
  @ObservationIgnored private var planRuns = 0
  @ObservationIgnored private var planHead = ""
  @ObservationIgnored private var shown = false
  @ObservationIgnored private var threadsStale = false
  @ObservationIgnored private var composerTyped: String?
  @ObservationIgnored private var lookedUpAt: ContinuousClock.Instant?
  @ObservationIgnored private var observers: [any NSObjectProtocol] = []

  init() {
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: ForgeAccountStore.foldersChanged, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.accountsChanged() }
    })
    observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.appActivated() }
    })
  }

  isolated deinit {
    for token in observers {
      NotificationCenter.default.removeObserver(token)
    }
  }

  var repository: Repo? {
    repo
  }

  var repoPath: String? {
    path
  }

  var selectedFile: FileChange? {
    files.first { $0.path == selectedPath }
  }

  var commentedPaths: Set<String> {
    let threads = Set(discussions.threads.compactMap { $0.position?.path })
    return readOnly ? threads : threads.union(drafts.map(\.path))
  }

  var findingPaths: Set<String> {
    readOnly ? [] : Set(agent.findings.map(\.path))
  }

  var availableFlags: [ReviewFlag] {
    readOnly ? [.comments] : ReviewFlag.allCases
  }

  var visibleFiles: [FileChange] {
    visible(files)
  }

  var flagCounts: [ReviewFlag: Int] {
    let commented = commentedPaths
    let found = findingPaths
    return [
      .comments: files.filter { commented.contains($0.path) }.count,
      .findings: files.filter { found.contains($0.path) }.count
    ]
  }

  func setFilter(_ next: ReviewFilter) {
    filter = next
    keepSelection()
  }

  private var threadsPending: Bool {
    if remote.lookup == .idle || remote.lookup == .loading { return true }
    return remote.review != nil && !discussions.loaded && discussions.failure == nil
  }

  func keepSelection() {
    if filter.flags.contains(.comments), threadsPending { return }
    let shown = visibleFiles
    if !shown.contains(where: { $0.path == selectedPath }) {
      selectFile(shown.first?.path, force: false)
    }
  }

  private func visible(_ list: [FileChange]) -> [FileChange] {
    var result = filter.status.apply(list)
    let flags = filter.flags.intersection(availableFlags)
    if flags.contains(.comments) {
      let commented = commentedPaths
      result = result.filter { commented.contains($0.path) }
    }
    if flags.contains(.findings) {
      let found = findingPaths
      result = result.filter { found.contains($0.path) }
    }
    return result
  }

  var sendable: [ReviewDraft] {
    drafts.filter { !$0.isOutdated }
  }

  var readOnly: Bool {
    guard let state = remote.review?.state.lowercased() else { return false }
    return state == "merged" || state == "closed"
  }

  var headReviewed: Bool {
    !headSha.isEmpty && reviewed.contains(headSha)
  }

  func attach(_ repo: Repo?, path: String?, current: String?) {
    flush()
    loadTask?.cancel()
    diffTask?.cancel()
    anchorTask?.cancel()
    lookupTask?.cancel()
    signInTask?.cancel()
    divergenceTask?.cancel()
    self.repo = repo
    self.path = path
    self.current = current
    branches = []
    branch = nil
    base = nil
    files = []
    selectedPath = nil
    diff = nil
    diffError = nil
    error = nil
    loaded = false
    revision = ""
    headSha = ""
    refsLoaded = false
    drafts = []
    composer = nil
    composerTyped = nil
    draftsBranch = nil
    lookupBranch = nil
    baseChosen = false
    submitShown = false
    filter = ReviewFilter()
    filterShown = false
    divergence = nil
    plan = .empty
    planning = false
    remote.reset()
    discussions.reset()
    agent.review = self
    agent.reset()
    reviewed = path.map { marks.load(repo: $0) } ?? []
    if shown {
      startTimer()
    }
  }

  func setShown(_ next: Bool) {
    guard next != shown else { return }
    shown = next
    if next {
      startTimer()
      if threadsStale {
        threadsStale = false
        Task {
          _ = await reloadThreads(wait: true)
        }
      }
    } else {
      timerTask?.cancel()
      timerTask = nil
      report("review-threads-timer stopped")
    }
  }

  func open() {
    guard let repo else { return }
    openStart = .now
    agent.probe()
    loadTask?.cancel()
    loadTask = Task {
      let refs = await Task.detached { (try? repo.branchNames(), repo.defaultBase()) }.value
      guard !Task.isCancelled, self.repo === repo else { return }
      branches = refs.0 ?? []
      if !refsLoaded {
        refsLoaded = true
        let launch = launchApplied ? LaunchArgs() : LaunchArgs.current
        launchApplied = true
        base = launch.reviewBase ?? refs.1
        baseChosen = launch.reviewBase != nil
        branch = launch.reviewBranch ?? remembered ?? current ?? branches.first
      } else if let base, !branches.contains(base) {
        self.base = refs.1
      }
      await load()
      if files.isEmpty {
        EditSteps.tableSettled()
      }
      _ = await reloadThreads(wait: true)
    }
  }

  func setBranch(_ name: String) {
    guard name != branch else { return }
    branch = name
    filter = ReviewFilter()
    if let path {
      var saved = defaults.dictionary(forKey: Self.branchesKey) as? [String: String] ?? [:]
      saved[path] = name
      defaults.set(saved, forKey: Self.branchesKey)
    }
    reload()
  }

  func setBase(_ name: String) {
    baseChosen = true
    guard name != base else { return }
    base = name
    filter = ReviewFilter()
    reload()
  }

  func select(_ next: String?) {
    selectFile(next, force: false)
  }

  func annotations(for path: String?) -> DiffAnnotations {
    guard let path else { return .empty }
    guard !readOnly else {
      return DiffAnnotations(
        drafts: [],
        composer: nil,
        remote: discussions.items(for: path).map { item in
          var shown = item
          shown.readOnly = true
          return shown
        },
        replies: [:],
        findings: []
      )
    }
    return DiffAnnotations(
      drafts: drafts.filter { $0.path == path },
      composer: composer.flatMap { $0.target.path == path ? $0 : nil },
      remote: discussions.items(for: path),
      replies: discussions.replies(for: path),
      findings: agent.items(for: path)
    )
  }

  func target(path: String, side: ReviewSide, start: Int, end: Int) async -> ReviewTarget? {
    guard let repo, let base, let branch else { return nil }
    return await Task.detached {
      guard let diff = try? repo.rangeFileDiff(base: base, head: branch, path: path) else { return nil }
      let doc = DiffDocument(diff, commitId: "", path: path)
      return doc.target(side: side, start: start, end: end) ?? doc.target(side: side, start: start, end: start)
    }.value
  }

  var composerText: String? {
    composerTyped ?? composer?.text
  }

  func compose(_ target: ReviewTarget) {
    guard !readOnly else { return }
    composerTyped = nil
    composer = ReviewComposer(target: target, editing: nil, text: "")
  }

  func cancelCompose() {
    composerTyped = nil
    composer = nil
  }

  func typeComposer(_ text: String) {
    guard composer != nil else { return }
    composerTyped = text
  }

  func edit(_ id: UUID) {
    guard !readOnly, let draft = drafts.first(where: { $0.id == id }) else { return }
    let target = ReviewTarget(
      path: draft.path,
      oldPath: draft.oldPath,
      side: draft.side,
      start: draft.start,
      end: draft.end,
      startOld: draft.startOld,
      startNew: draft.startNew,
      endOld: draft.endOld,
      endNew: draft.endNew,
      startCodeOld: draft.startCodeOld,
      startCodeNew: draft.startCodeNew,
      endCodeOld: draft.endCodeOld,
      endCodeNew: draft.endCodeNew,
      context: draft.context,
      before: draft.before ?? [],
      after: draft.after ?? []
    )
    composerTyped = nil
    composer = ReviewComposer(target: target, editing: id, text: draft.text)
  }

  func saveComposer(_ text: String) {
    guard !readOnly, let composer else { return }
    let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty else { return }
    composerTyped = nil
    self.composer = nil
    if let id = composer.editing, let index = drafts.firstIndex(where: { $0.id == id }) {
      drafts[index].text = body
      persist()
      report("review-draft edited path=\(drafts[index].path) side=\(drafts[index].side.rawValue) lines=\(drafts[index].lines)")
      return
    }
    add(composer.target, text: body, source: .user)
  }

  private func makeDraft(_ target: ReviewTarget, text: String, source: ReviewSource, head: String?, outdated: Bool? = nil) -> ReviewDraft {
    ReviewDraft(
      id: UUID(),
      path: target.path,
      oldPath: target.oldPath,
      side: target.side,
      start: target.start,
      end: target.end,
      startOld: target.startOld,
      startNew: target.startNew,
      endOld: target.endOld,
      endNew: target.endNew,
      startCodeOld: target.startCodeOld,
      startCodeNew: target.startCodeNew,
      endCodeOld: target.endCodeOld,
      endCodeNew: target.endCodeNew,
      text: text,
      source: source,
      created: Date(),
      context: target.context,
      before: target.before,
      after: target.after,
      head: head,
      outdated: outdated
    )
  }

  func add(_ target: ReviewTarget, text: String, source: ReviewSource) {
    guard !readOnly else {
      report("review-draft refused path=\(target.path) reason=read-only")
      return
    }
    let draft = makeDraft(target, text: text, source: source, head: headSha.isEmpty ? nil : headSha)
    drafts.append(draft)
    persist()
    report("review-draft added path=\(draft.path) side=\(draft.side.rawValue) lines=\(draft.lines)")
  }

  func adopt(_ found: [Finding], path: String, branch: String, base: String, head: String) async -> (added: Int, outdated: Int) {
    guard !readOnly else { return (0, 0) }
    let known = self.path == path ? repo : nil
    let targets = await Task.detached { () -> [ReviewTarget?] in
      guard let repo = known ?? (try? Repo.open(path: path)) else { return found.map { _ in nil } }
      var docs: [String: DiffDocument] = [:]
      return found.map { finding in
        guard let side = ReviewSide(rawValue: finding.side.rawValue) else { return nil }
        if docs[finding.path] == nil, let diff = try? repo.rangeFileDiff(base: base, head: head, path: finding.path) {
          docs[finding.path] = DiffDocument(diff, commitId: "", path: finding.path)
        }
        guard let doc = docs[finding.path] else { return nil }
        return doc.target(side: side, start: finding.startLine, end: finding.endLine)
          ?? doc.target(side: side, start: finding.startLine, end: finding.startLine)
      }
    }.value
    var made: [ReviewDraft] = []
    for (finding, anchored) in zip(found, targets) {
      let side = ReviewSide(rawValue: finding.side.rawValue) ?? .new
      let target = anchored ?? ReviewTarget(
        path: finding.path,
        oldPath: nil,
        side: side,
        start: finding.startLine,
        end: finding.endLine,
        startOld: side == .old ? finding.startLine : nil,
        startNew: side == .new ? finding.startLine : nil,
        endOld: side == .old ? finding.endLine : nil,
        endNew: side == .new ? finding.endLine : nil,
        startCodeOld: nil,
        startCodeNew: nil,
        endCodeOld: nil,
        endCodeNew: nil,
        context: []
      )
      made.append(makeDraft(target, text: ReviewAgentModel.text(finding), source: .agent, head: head, outdated: anchored == nil ? true : nil))
    }
    let outdated = made.filter(\.isOutdated).count
    guard !made.isEmpty else { return (0, 0) }
    if self.path == path, draftsBranch == branch {
      drafts += made
      if let repo = self.repo, self.branch == branch, !headSha.isEmpty, headSha != head {
        anchor(repo, base: base, branch: branch, head: headSha)
      }
      persist()
    } else {
      var stored = store.load(repo: path, branch: branch)
      stored += made
      store.save(stored, repo: path, branch: branch)
    }
    return (made.count, outdated)
  }

  func delete(_ id: UUID) {
    guard let index = drafts.firstIndex(where: { $0.id == id }) else { return }
    remove(at: index)
  }

  func delete(index: Int) {
    guard drafts.indices.contains(index) else {
      report("review-draft missing index=\(index)")
      return
    }
    remove(at: index)
  }

  func refuse(_ path: String, _ side: ReviewSide, _ start: Int, _ end: Int) {
    report("review-draft refused path=\(path) side=\(side.rawValue) lines=\(start == end ? "\(start)" : "\(start)-\(end)") reason=outside-one-hunk")
  }

  func comment(spec: String, text: String) async {
    await waitLookup()
    guard !readOnly else {
      report("review-draft refused spec=\(spec) reason=read-only")
      return
    }
    var parts = spec.split(separator: ":").map(String.init)
    var side = ReviewSide.new
    if parts.last == "old" {
      side = .old
      parts.removeLast()
    }
    guard parts.count == 2 else {
      report("review-draft refused spec=\(spec) reason=bad-spec")
      return
    }
    let path = parts[0]
    let bounds = parts[1].split(separator: "-").compactMap { Int($0) }
    guard let start = bounds.first, let end = bounds.last else {
      report("review-draft refused spec=\(spec) reason=bad-spec")
      return
    }
    select(path)
    for _ in 0..<250 where diff?.path != path && diffError == nil {
      try? await Task.sleep(for: .milliseconds(20))
    }
    guard let diff, diff.path == path, let target = diff.target(side: side, start: start, end: end) else {
      refuse(path, side, start, end)
      return
    }
    add(target, text: text, source: .user)
  }

  func filesShown() {
    if LaunchArgs.current.showFilter, !filterLaunchDone {
      filterLaunchDone = true
      Task {
        await waitLookup()
        try? await Task.sleep(for: .milliseconds(500))
        filterShown = true
      }
    }
    guard let start = openStart, loaded else { return }
    openStart = nil
    report("review-open-ms=\(Timing.ms(since: start))")
  }

  func reloadThreads(wait: Bool = false, settle: Bool = false) async -> Bool {
    if settle {
      await waitLookup()
    }
    guard let forge = remote.forge, let review = remote.review else { return false }
    return await discussions.load(forge, review, wait: wait)
  }

  func fetched() {
    guard shown else {
      threadsStale = true
      return
    }
    Task {
      _ = await reloadThreads(wait: true, settle: true)
      await refreshDivergence()
    }
  }

  private func startTimer() {
    timerTask?.cancel()
    let interval = LaunchArgs.current.reviewThreadsIntervalMs
    timerTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(interval))
        guard let self, !Task.isCancelled else { return }
        let active = isActive()
        report("review-threads-tick active=\(active)")
        guard active, let forge = remote.forge, remote.review != nil else { continue }
        await remote.refresh()
        closeIfReadOnly()
        guard let review = remote.review else { continue }
        _ = await discussions.load(forge, review, wait: false)
      }
    }
  }

  func toggleThread(_ id: String) {
    discussions.toggle(id)
  }

  func toggleMore(_ id: String) {
    discussions.toggleMore(id)
  }

  func openReply(_ id: String) {
    discussions.openReply(id)
  }

  func typeReply(_ id: String, _ text: String) {
    discussions.type(id, text)
  }

  func cancelReply(_ id: String) {
    discussions.closeReply(id)
  }

  func reply(index: Int, _ text: String) async -> Bool {
    for _ in 0..<250 where !discussions.threads.indices.contains(index) {
      try? await Task.sleep(for: .milliseconds(20))
    }
    guard discussions.threads.indices.contains(index) else { return false }
    return await sendReply(discussions.threads[index].id, text)
  }

  func resolve(index: Int, resolved: Bool) async -> Bool {
    for _ in 0..<250 where !discussions.threads.indices.contains(index) {
      try? await Task.sleep(for: .milliseconds(20))
    }
    guard discussions.threads.indices.contains(index) else { return false }
    return await setResolved(discussions.threads[index].id, resolved)
  }

  @discardableResult
  func sendReply(_ id: String, _ text: String) async -> Bool {
    let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard
      !readOnly,
      !body.isEmpty,
      let forge = remote.forge,
      let review = remote.review,
      let thread = discussions.threads.first(where: { $0.id == id }),
      discussions.replies[id]?.sending != true
    else { return false }
    if discussions.replies[id] == nil {
      discussions.openReply(id)
    }
    discussions.sending(id, body)
    do {
      var note = try await forge.reply(review, thread: thread, body: body)
      if note.author.isEmpty {
        note = ReviewNote(id: note.id, author: remote.viewer?.login ?? "you", body: note.body, created: note.created, updated: note.updated, html: note.html)
      }
      discussions.append(note, to: id)
      discussions.closeReply(id)
      report("review-thread reply thread=\(id) note=\(note.id)")
      return true
    } catch {
      discussions.failReply(id, "\(error)")
      report("review-thread reply-failed thread=\(id) reason=\(error)")
      return false
    }
  }

  @discardableResult
  func setResolved(_ id: String, _ resolved: Bool) async -> Bool {
    guard
      !readOnly,
      let forge = remote.forge,
      let review = remote.review,
      let thread = discussions.threads.first(where: { $0.id == id }),
      thread.resolvable,
      !discussions.busy.contains(id)
    else { return false }
    discussions.working(id)
    do {
      try await forge.setResolved(review, thread: thread, resolved: resolved)
      discussions.finish(id, resolved: resolved, error: nil)
      report("review-thread \(resolved ? "resolved" : "unresolved") thread=\(id)")
      return true
    } catch {
      discussions.finish(id, resolved: nil, error: "\(error)")
      report("review-thread resolve-failed thread=\(id) reason=\(error)")
      return false
    }
  }

  var generalThreads: [ReviewThread] {
    discussions.general
  }

  var outsideThreads: [ReviewThread] {
    discussions.outside(Set(files.map(\.path)))
  }

  private var remembered: String? {
    guard let path else { return nil }
    return (defaults.dictionary(forKey: Self.branchesKey) as? [String: String])?[path]
  }

  private func remove(at index: Int) {
    let draft = drafts.remove(at: index)
    if composer?.editing == draft.id {
      composer = nil
    }
    persist()
    report("review-draft deleted path=\(draft.path) side=\(draft.side.rawValue) lines=\(draft.lines)")
  }

  private func persist() {
    persistTask?.cancel()
    persistTask = nil
    pendingSave = nil
    guard let path, let draftsBranch else { return }
    store.save(drafts, repo: path, branch: draftsBranch)
  }

  private func persistSoon() {
    persistTask?.cancel()
    guard let path, let draftsBranch else { return }
    pendingSave = (path, draftsBranch)
    persistTask = Task {
      try? await Task.sleep(for: .milliseconds(400))
      guard !Task.isCancelled else { return }
      flush()
    }
  }

  func flush() {
    persistTask?.cancel()
    persistTask = nil
    guard let target = pendingSave else { return }
    pendingSave = nil
    guard path == target.path, draftsBranch == target.branch else { return }
    store.save(drafts, repo: target.path, branch: target.branch)
    report("review-drafts flushed count=\(drafts.count)")
  }

  private func loadDrafts(_ branch: String) {
    guard draftsBranch != branch else { return }
    flush()
    draftsBranch = branch
    composer = nil
    drafts = path.map { store.load(repo: $0, branch: branch) } ?? []
    report("review-drafts count=\(drafts.count)")
  }

  func showSubmit() {
    guard remote.review != nil, !readOnly else { return }
    persist()
    remote.prepare()
    if !submitShown {
      remote.clearPhases()
    }
    plan = SubmitPlan(comments: sendable.map(\.comment))
    planning = true
    submitShown = true
    Task {
      await preparePlan()
    }
  }

  func hideSubmit() {
    persist()
    remote.clearPhases()
    submitShown = false
  }

  var divergenceMessage: String? {
    guard let divergence else { return nil }
    let noun = remote.kind == .gitlab ? "merge request" : "pull request"
    if divergence.missing {
      return "Your local branch differs from the \(noun) and its head isn't in this repository yet: fetch, then try again."
    }
    let ahead = divergence.ahead == 1 ? "1 commit ahead" : "\(divergence.ahead) commits ahead"
    return "Your local branch differs from the \(noun): \(ahead), \(divergence.behind) behind \u{2014} comments are placed against the \(noun)'s head."
  }

  func preparePlan() async {
    planRuns += 1
    planning = true
    defer {
      planRuns -= 1
      planning = planRuns > 0
    }
    for _ in 0..<3 {
      await remote.refresh()
      closeIfReadOnly()
      guard !readOnly else { return }
      await refreshDivergence()
      if await placePlan() {
        return
      }
    }
    planHead = ""
  }

  private func placePlan() async -> Bool {
    let items = sendable
    guard let review = remote.review, let repo, let base else {
      plan = SubmitPlan(comments: items.map(\.comment))
      planHead = remote.review?.headSha ?? ""
      return true
    }
    guard let divergence else {
      plan = SubmitPlan(comments: items.map(\.comment))
      planHead = review.headSha
      return true
    }
    if divergence.missing {
      plan = SubmitPlan(unplaced: Set(items.map(\.id)), blocker: divergenceMessage)
      planHead = review.headSha
      return true
    }
    let target = review.headSha
    let reviewBase = review.baseSha
    let placed = await Task.detached {
      let from = !reviewBase.isEmpty && (try? repo.resolveRef(name: reviewBase)) != nil ? reviewBase : base
      var docs: [String: DiffDocument] = [:]
      for path in Set(items.map(\.path)) {
        if let diff = try? repo.rangeFileDiff(base: from, head: target, path: path) {
          docs[path] = DiffDocument(diff, commitId: "", path: path)
        }
      }
      var comments: [DraftComment] = []
      var missed: Set<UUID> = []
      for draft in items {
        guard let doc = docs[draft.path], let spot = ReviewAnchor.find(draft, in: doc) else {
          missed.insert(draft.id)
          continue
        }
        var moved = draft
        moved.move(to: spot, head: target)
        comments.append(moved.comment)
      }
      return (comments, missed)
    }.value
    guard remote.review?.headSha == target else { return false }
    plan = SubmitPlan(comments: placed.0, unplaced: placed.1)
    planHead = target
    report("review-plan comments=\(placed.0.count) unplaced=\(placed.1.count) pr=\(target.prefix(7)) local=\(headSha.prefix(7))")
    return true
  }

  func refreshDivergence() async {
    guard let repo, let review = remote.review, !headSha.isEmpty, review.headSha != headSha else {
      divergence = nil
      return
    }
    let local = headSha
    let other = review.headSha
    let result = await Task.detached { try? repo.divergence(local: local, other: other) }.value
    guard self.repo === repo, headSha == local, remote.review?.headSha == other else {
      divergence = nil
      return
    }
    divergence = result.map { ReviewDivergence(ahead: Int($0.ahead), behind: Int($0.behind), missing: false) }
      ?? ReviewDivergence(ahead: 0, behind: 0, missing: true)
    report("review-divergence ahead=\(divergence?.ahead ?? 0) behind=\(divergence?.behind ?? 0) missing=\(divergence?.missing ?? false)")
  }

  private func closeIfReadOnly() {
    guard readOnly else { return }
    composer = nil
    if submitShown {
      hideSubmit()
      report("review-submit-closed reason=read-only")
    }
  }

  func submit() async {
    guard !readOnly else {
      report("review-submit refused read-only")
      return
    }
    guard !planning, !remote.submitting else { return }
    let start = (path: path, branch: draftsBranch)
    let previewed = (plan: plan, head: planHead)
    await preparePlan()
    guard !planning else { return }
    guard !readOnly else {
      report("review-submit refused reason=read-only")
      return
    }
    guard plan == previewed.plan, planHead == previewed.head else {
      let noun = remote.kind == .gitlab ? "merge request" : "pull request"
      remote.error = "The \(noun) changed after the preview was shown. The preview is updated: check it and press Send again."
      report("review-submit refused reason=plan-changed")
      return
    }
    guard !readOnly, plan.blocker == nil, planHead == remote.review?.headSha, remote.canSend(comments: plan.comments.count) else { return }
    let posted = await remote.submit(plan.comments)
    applyPosted(posted, path: start.path, branch: start.branch)
    if remote.error == nil {
      submitShown = false
    }
  }

  private func applyPosted(_ posted: [String], path: String?, branch: String?) {
    guard !posted.isEmpty, let path, let branch else { return }
    if self.path == path, draftsBranch == branch {
      drafts.removeAll { posted.contains($0.id.uuidString) }
      if let editing = composer?.editing, !drafts.contains(where: { $0.id == editing }) {
        composer = nil
      }
      persist()
      return
    }
    var stored = store.load(repo: path, branch: branch)
    stored.removeAll { posted.contains($0.id.uuidString) }
    store.save(stored, repo: path, branch: branch)
  }

  func setText(_ id: UUID, _ text: String) {
    guard let index = drafts.firstIndex(where: { $0.id == id }), drafts[index].text != text else { return }
    drafts[index].text = text
    persistSoon()
  }

  func markReviewed(_ marked: Bool) {
    guard !readOnly, let path, !headSha.isEmpty, reviewed.contains(headSha) != marked else { return }
    if marked {
      reviewed.insert(headSha)
    } else {
      reviewed.remove(headSha)
    }
    marks.save(reviewed, repo: path)
    report("review-mark sha=\(headSha.prefix(7)) marked=\(marked)")
  }

  func openSubmit(_ name: String) async -> Bool {
    guard let verdict = Verdict.named(name) else { return false }
    await waitLookup()
    guard remote.review != nil else { return false }
    showSubmit()
    for _ in 0..<500 where planning {
      try? await Task.sleep(for: .milliseconds(20))
    }
    remote.choose(verdict)
    try? await Task.sleep(for: .milliseconds(150))
    return remote.verdict == verdict
  }

  private func accountsChanged() {
    guard let branch, remote.lookup != .idle else { return }
    report("review-accounts-changed")
    lookupBranch = nil
    lookup(branch, keeping: true)
  }

  private func appActivated() {
    guard let branch, case .noAccess = remote.lookup else { return }
    if let lookedUpAt, lookedUpAt.duration(to: .now) < .seconds(30) { return }
    lookupBranch = nil
    lookup(branch)
  }

  func waitLookup() async {
    for _ in 0..<500 where remote.lookup == .idle || remote.lookup == .loading {
      try? await Task.sleep(for: .milliseconds(20))
    }
  }

  func acceptSSHToken() {
    guard case .offerToken = remote.lookup, let path, let branch else { return }
    ForgeAccountStore.optInSSH(repo: path)
    lookupBranch = nil
    lookup(branch)
  }

  func signIn() {
    guard case .signIn(let host) = remote.lookup, branch != nil, !remote.signingIn else { return }
    signInTask?.cancel()
    remote.setSigningIn(true)
    signInTask = Task {
      await ForgeCloudflare.login(host: host)
      guard !Task.isCancelled else { return }
      remote.setSigningIn(false)
      guard let branch else { return }
      lookupBranch = nil
      lookup(branch)
    }
  }

  func selectAccount(_ account: ForgeAccount) {
    guard let path, let branch, remote.account != account, remote.accounts.contains(account) else { return }
    ForgeAccountStore.remember(account, repo: path)
    remote.pin(account)
    lookupBranch = nil
    lookup(branch)
  }

  private func lookup(_ branch: String, keeping: Bool = false) {
    guard let path, lookupBranch != branch else { return }
    lookupBranch = branch
    lookedUpAt = .now
    lookupTask?.cancel()
    discussions.reset(keepingState: keeping)
    divergence = nil
    lookupTask = Task {
      await remote.find(path: path, branch: branch)
      guard !Task.isCancelled, lookupBranch == branch else { return }
      if let target = remote.review?.target, !baseChosen {
        let names = ["origin/\(target)", target]
        if let next = names.first(where: { branches.contains($0) }), next != base {
          base = next
          report("review-base \(next)")
          reload()
        }
      }
      closeIfReadOnly()
      await refreshDivergence()
      _ = await reloadThreads(wait: true)
    }
  }

  private func anchor(_ repo: Repo, base: String, branch: String, head: String) {
    anchorTask?.cancel()
    var changed = false
    for index in drafts.indices where drafts[index].head == nil {
      drafts[index].head = head
      changed = true
    }
    let moved = drafts.filter { $0.head != head }
    guard !moved.isEmpty else {
      if changed {
        persist()
      }
      return
    }
    let paths = Set(moved.map(\.path))
    anchorTask = Task {
      let docs = await Task.detached {
        var found: [String: DiffDocument] = [:]
        for path in paths {
          if let diff = try? repo.rangeFileDiff(base: base, head: branch, path: path) {
            found[path] = DiffDocument(diff, commitId: "", path: path)
          }
        }
        return found
      }.value
      guard !Task.isCancelled, self.repo === repo, self.branch == branch, headSha == head else { return }
      for draft in moved {
        guard let index = drafts.firstIndex(where: { $0.id == draft.id }), drafts[index].head != head else { continue }
        if let doc = docs[draft.path], let target = ReviewAnchor.find(drafts[index], in: doc) {
          drafts[index].move(to: target, head: head)
        } else {
          drafts[index].head = head
          drafts[index].outdated = true
        }
      }
      persist()
      report("review-drafts outdated=\(drafts.filter(\.isOutdated).count)")
    }
  }

  private func reload() {
    loadTask?.cancel()
    loadTask = Task {
      await load()
    }
  }

  private func load() async {
    guard let repo else { return }
    diffTask?.cancel()
    guard let branch, let base else {
      files = []
      selectedPath = nil
      diff = nil
      error = branch == nil ? nil : "Pick a base branch to compare against."
      loaded = true
      return
    }
    loadDrafts(branch)
    lookup(branch)
    let result = await Task.detached {
      Result {
        (
          try repo.mergeBase(base: base, head: branch),
          try repo.resolveRef(name: branch),
          try repo.rangeChanges(base: base, head: branch)
        )
      }
    }.value
    guard !Task.isCancelled, self.repo === repo, self.branch == branch, self.base == base else { return }
    switch result {
    case .success(let (mergeBase, head, changes)):
      error = nil
      headSha = head
      agent.loadFindings()
      revision = "\(mergeBase)..\(head)"
      files = changes
      loaded = true
      report("review-files count=\(changes.count) base=\(mergeBase.prefix(7)) head=\(head.prefix(7))")
      let shown = visible(changes)
      let keep = shown.contains { $0.path == selectedPath } ? selectedPath : nil
      selectFile(keep ?? shown.first?.path, force: true)
      anchor(repo, base: base, branch: branch, head: head)
      divergenceTask?.cancel()
      divergenceTask = Task {
        await refreshDivergence()
      }
    case .failure(let failure):
      files = []
      selectedPath = nil
      diff = nil
      revision = ""
      error = describe(failure)
      loaded = true
    }
  }

  private func selectFile(_ path: String?, force: Bool) {
    guard force || path != selectedPath else { return }
    selectedPath = path
    diffError = nil
    diffTask?.cancel()
    guard let repo, let path, let base, let branch else {
      diff = nil
      return
    }
    let revision = revision
    let head = headSha
    diffTask = Task {
      let result = await Task.detached {
        Result {
          DiffDocument(
            try repo.rangeFileDiff(base: base, head: branch, path: path),
            commitId: revision,
            path: path,
            repo: repo,
            rev: head
          )
        }
      }.value
      guard !Task.isCancelled, selectedPath == path, self.revision == revision else { return }
      switch result {
      case .success(let doc):
        diff = doc
        report("review-diff path=\(path) rows=\(doc.rows.count)")
      case .failure(let failure):
        diff = nil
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

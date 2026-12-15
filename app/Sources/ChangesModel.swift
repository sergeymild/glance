import AppKit

@MainActor
@Observable
final class ChangesModel {
  private(set) var changes: [WorkingChange] = []
  private(set) var listId = 0
  private(set) var revision = 0
  private(set) var loaded = false
  private(set) var error: String?
  private(set) var selectedPath: String?
  @ObservationIgnored private var lostPath: String?
  private(set) var diff: DiffDocument?
  private(set) var diffError: String?
  private(set) var filter: StatusFilter = []
  private(set) var dirtyPath: String?
  private(set) var saving = false
  private(set) var leaveCancels = 0
  private(set) var editingPath: String?
  private(set) var editRevision = 0

  @ObservationIgnored var onFilesChanged: (@MainActor () -> Void)?
  @ObservationIgnored var onRefused: (@MainActor () -> Void)?
  @ObservationIgnored var onWrite: (@MainActor () -> Void)?
  @ObservationIgnored var caretLine: (@MainActor () -> Int?)?
  @ObservationIgnored var visibleLine: (@MainActor () -> Int?)?
  @ObservationIgnored private(set) var editLine: Int?
  @ObservationIgnored private(set) var editStart: ContinuousClock.Instant?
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
  @ObservationIgnored private(set) var session: EditSession?
  @ObservationIgnored private var saveAgain = false
  @ObservationIgnored private(set) var leaving = false
  @ObservationIgnored private var queuedLeave: (reason: String, action: @MainActor () -> Void, cancelled: (@MainActor () -> Void)?)?
  @ObservationIgnored private var saveWaiters: [CheckedContinuation<Void, Never>] = []
  @ObservationIgnored private var settling: Task<Bool, Never>?

  nonisolated static let workdirId = "workdir"
  private static let latency: TimeInterval = 0.3

  var visible: [WorkingChange] {
    filter.apply(changes)
  }

  var isDirty: Bool {
    dirtyPath != nil
  }

  var isEditing: Bool {
    editingPath != nil && editingPath == selectedPath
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
    requestLeave("repo") { [weak self] in
      self?.reattach(repo, filter: filter, started: started, prefetched: prefetched)
    }
  }

  private func reattach(
    _ repo: Repo?,
    filter: StatusFilter,
    started: ContinuousClock.Instant?,
    prefetched: ChangesPrefetch?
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
    lostPath = nil
    diff = nil
    diffError = nil
    lastDiff = nil
    dropCleanSession()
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

  func setFilter(_ next: StatusFilter, then done: (@MainActor () -> Void)? = nil) {
    guard next != filter else { return }
    let shown = next.apply(changes)
    guard !shown.contains(where: { $0.path == selectedPath }) else {
      filter = next
      done?()
      return
    }
    requestLeave("filter") { [weak self] in
      guard let self else { return }
      filter = next
      show(path: shown.first?.path)
      done?()
    }
  }

  func select(_ path: String?) {
    guard path != selectedPath else { return }
    requestLeave("file") { [weak self] in
      self?.show(path: path)
    }
  }

  func requestLeave(
    _ reason: String,
    then action: @escaping @MainActor () -> Void,
    cancelled: (@MainActor () -> Void)? = nil
  ) {
    if let session, !saving, !leaving {
      session.flush()
      editChanged()
    }
    guard let session, session.isDirty || saving || leaving else {
      action()
      return
    }
    report("leave reason=\(reason) path=\(session.path)")
    guard !leaving else {
      if let queued = queuedLeave {
        cancelLeave(queued.reason, queued.cancelled)
      }
      report("leave-queued reason=\(reason)")
      queuedLeave = (reason, action, cancelled)
      return
    }
    leaving = true
    Task {
      let left = await leave()
      leaving = false
      if left {
        action()
      } else {
        cancelLeave(reason, cancelled)
      }
      if let queued = queuedLeave {
        queuedLeave = nil
        requestLeave(queued.reason, then: queued.action, cancelled: queued.cancelled)
      }
    }
  }

  private func cancelLeave(_ reason: String, _ cancelled: (@MainActor () -> Void)?) {
    report("leave-cancelled reason=\(reason)")
    leaveCancels += 1
    cancelled?()
  }

  private func leave() async -> Bool {
    while saving {
      await withCheckedContinuation { saveWaiters.append($0) }
    }
    while let session {
      session.flush()
      editChanged()
      guard session.isDirty else { return true }
      guard case .failure(let error) = await write(session) else { continue }
      if let problem = Self.problem(error) {
        return await settle(session, problem)
      }
      guard await confirmDiscard(session, error) else { return false }
      discard(session)
      return true
    }
    return true
  }

  private func confirmDiscard(_ session: EditSession, _ error: any Error) async -> Bool {
    let alert = NSAlert()
    alert.messageText = "Couldn't save \((session.path as NSString).lastPathComponent)"
    alert.informativeText = error.localizedDescription
    alert.addButton(withTitle: "Stay").setAccessibilityIdentifier("diff.saveError.stay")
    let discard = alert.addButton(withTitle: "Discard Changes")
    discard.setAccessibilityIdentifier("diff.saveError.discard")
    discard.hasDestructiveAction = true
    return await present(alert) == .alertSecondButtonReturn
  }

  private func present(_ alert: NSAlert) async -> NSApplication.ModalResponse {
    if let window = Self.alertWindow {
      return await alert.beginSheetModal(for: window)
    }
    return alert.runModal()
  }

  @discardableResult
  private static func tag(_ button: NSButton, _ id: String) -> NSButton {
    button.setAccessibilityIdentifier(id)
    button.cell?.setAccessibilityIdentifier(id)
    return button
  }

  private static func problem(_ error: any Error) -> Disk? {
    switch error as? EditSaveError {
    case .changedOnDisk: .changed
    case .deleted: .deleted
    default: nil
    }
  }

  private func settle(_ session: EditSession, _ problem: Disk) async -> Bool {
    if let settling {
      return await settling.value
    }
    let task = Task { await ask(session, problem) }
    settling = task
    let settled = await task.value
    settling = nil
    return settled
  }

  private func ask(_ session: EditSession, _ problem: Disk) async -> Bool {
    let name = (session.path as NSString).lastPathComponent
    report("edit-conflict path=\(session.path) disk=\(problem == .deleted ? "deleted" : "changed")")
    let alert = NSAlert()
    if problem == .deleted {
      alert.messageText = "File was deleted"
      alert.informativeText = "\(name) was deleted on disk while you were editing it."
      Self.tag(alert.addButton(withTitle: "Recreate with My Edits"), "diff.deleted.recreate")
      let discard = alert.addButton(withTitle: "Discard Edits")
      Self.tag(discard, "diff.deleted.discard")
      discard.hasDestructiveAction = true
    } else {
      alert.messageText = "\(name) changed on disk."
      alert.informativeText = "Keep your edits and overwrite the file, or drop them and use the version on disk."
      Self.tag(alert.addButton(withTitle: "Keep My Version"), "diff.conflict.keepMine")
      let disk = alert.addButton(withTitle: "Use Disk Version")
      Self.tag(disk, "diff.conflict.useDisk")
      disk.hasDestructiveAction = true
      Self.tag(alert.addButton(withTitle: "Cancel"), "diff.conflict.cancel")
    }
    let response = await present(alert)
    guard self.session === session else { return true }
    switch response {
    case .alertFirstButtonReturn:
      report("edit-conflict-kept path=\(session.path)")
      guard case .failure(let error) = await write(session, force: true) else { return true }
      guard await confirmDiscard(session, error) else { return false }
      discard(session)
      return true
    case .alertSecondButtonReturn:
      discard(session)
      return true
    default:
      report("edit-conflict-cancelled path=\(session.path)")
      return false
    }
  }

  private func discard(_ session: EditSession) {
    report("edit-discarded path=\(session.path)")
    guard self.session === session else { return }
    self.session = nil
    editChanged()
    if leaving {
      if editingPath == session.path {
        editingPath = nil
        report("edit-mode=off path=\(session.path) discarded")
      }
    } else {
      reloadEditor(session)
    }
    lastDiff = nil
    loadDiff()
  }

  private static var alertWindow: NSWindow? {
    NSApp.mainWindow ?? NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible)
  }

  private func show(path: String?) {
    guard path != selectedPath else { return }
    dropCleanSession()
    selectedPath = path
    lostPath = nil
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
    let edited = session.map { RepoWatcher.resolve($0.url.path) }
    let touched = edited.map { paths.map(RepoWatcher.resolve).contains($0) } ?? false
    Task {
      let tracked = await Task.detached { IgnoreFilter.hasTracked(paths, workdir: workdir, gitDirs: gitDirs) }.value
      guard generation == self.generation else { return }
      if touched, let session {
        await check(session)
      }
      guard generation == self.generation, tracked || touched else { return }
      notifyChanged(started)
    }
  }

  private enum Disk {
    case same
    case changed
    case deleted
  }

  private func check(_ session: EditSession) async {
    while self.session === session, !saving {
      session.flush()
      editChanged()
      let version = session.version
      let saves = session.saves
      let url = session.url
      let expected = session.baseline.sha256
      let disk = await Task.detached { Self.disk(url, expected: expected) }.value
      guard self.session === session, !saving else { return }
      guard session.version == version, session.saves == saves else { continue }
      switch disk {
      case .same:
        return
      case .changed, .deleted:
        if session.isDirty {
          Task {
            _ = await settle(session, disk)
          }
          return
        }
        close(session)
        lastDiff = nil
        return
      }
    }
  }

  private func close(_ session: EditSession) {
    report("edit-session-closed path=\(session.path)")
    self.session = nil
    editChanged()
    reloadEditor(session)
  }

  private func reloadEditor(_ old: EditSession) {
    guard editingPath == old.path else { return }
    let line = caretLine?()
    guard selectedPath == old.path, let next = EditSession.start(url: old.url, path: old.path, hunks: []) else {
      editingPath = nil
      report("edit-mode=off path=\(old.path)")
      return
    }
    session = next
    editLine = line
    editStart = nil
    editRevision += 1
    report("edit-reopen line=\(line ?? 1)")
  }

  @discardableResult
  func beginEdit(line: Int?) -> Bool {
    let start = ContinuousClock.now
    guard let path = selectedPath, let doc = diff, doc.path == path else {
      return refuse("unavailable")
    }
    guard doc.editable, let workdir = repo?.workdir() else {
      return refuse("readonly")
    }
    if session?.path != path {
      if let session, session.isDirty {
        return refuse("other-dirty")
      }
      let url = URL(fileURLWithPath: workdir).appending(path: path)
      guard let next = EditSession.start(url: url, path: path, hunks: doc.hunks) else {
        report("edit-refused reason=stale")
        lastDiff = nil
        loadDiff()
        return false
      }
      session = next
    }
    editLine = line
    editStart = start
    editingPath = path
    editRevision += 1
    report("edit-mode=on path=\(path) line=\(line.map(String.init) ?? "-")")
    return true
  }

  func endEdit() {
    guard let path = editingPath else { return }
    requestLeave("edit") { [weak self] in
      self?.closeEditor(path)
    }
  }

  private func closeEditor(_ path: String) {
    guard editingPath == path else { return }
    editLine = caretLine?()
    editStart = nil
    editingPath = nil
    report("edit-mode=off path=\(path) line=\(editLine.map(String.init) ?? "-")")
    lastDiff = nil
    loadDiff()
  }

  func headText(path: String) async -> String? {
    guard let repo else { return nil }
    let head = changes.first { $0.path == path }?.oldPath ?? path
    return await Task.detached { (try? repo.headText(path: head)) ?? nil }.value
  }

  func toggleEdit() {
    if isEditing {
      endEdit()
    } else {
      beginEdit(line: visibleLine?())
    }
  }

  var canEdit: Bool {
    isEditing || (diff?.path == selectedPath && diff?.editable == true)
  }

  func takeEditLine() -> Int? {
    defer {
      editLine = nil
    }
    return editLine
  }

  private func refuse(_ reason: String) -> Bool {
    NSSound.beep()
    report("edit-refused reason=\(reason)")
    onRefused?()
    return false
  }

  nonisolated private static func disk(_ url: URL, expected: String) -> Disk {
    guard let data = try? Data(contentsOf: url) else {
      return FileManager.default.fileExists(atPath: url.path) ? .changed : .deleted
    }
    return EditSession.sha256(data) == expected ? .same : .changed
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
        if let selectedPath, changes.first(where: { $0.path == selectedPath })?.status != list.first(where: { $0.path == selectedPath })?.status {
          lastDiff = nil
        }
        changes = list
        revision += 1
      } else {
        listShown()
      }
      let shown = filter.apply(list)
      var restored = false
      if let lost = lostPath, shown.contains(where: { $0.path == lost }) {
        lostPath = nil
        if selectedPath != lost, session == nil, editingPath == nil {
          select(lost)
          restored = selectedPath == lost
          if EditMetrics.enabled {
            report("changes-restored path=\(lost)")
          }
        }
      }
      if let selectedPath, shown.contains(where: { $0.path == selectedPath }) {
        if !restored {
          loadDiff()
        }
      } else if let session, session.isDirty, session.path == selectedPath {
        let generation = generation
        let url = session.url
        requestLeave("file") { [weak self] in
          guard let self, generation == self.generation else { return }
          dropCleanSession()
          if FileManager.default.fileExists(atPath: url.path) {
            refresh()
          } else {
            autoselect(list, first: first)
          }
        }
      } else {
        autoselect(list, first: first)
      }
    case .failure(let failure):
      changes = []
      revision += 1
      loaded = true
      lostPath = selectedPath ?? lostPath
      selectedPath = nil
      diff = nil
      lastDiff = nil
      error = describe(failure)
    }
  }

  private func autoselect(_ list: [WorkingChange], first: ChangesPrefetch.First?) {
    let wanted = selectedPath == nil ? LaunchArgs.current.file : nil
    if EditMetrics.enabled, let selectedPath {
      report("changes-lost path=\(selectedPath)")
    }
    lostPath = selectedPath ?? lostPath
    selectedPath = Self.firstPath(list, filter: filter, wanted: wanted)
    diffError = nil
    if let first, first.path == selectedPath {
      diffTask?.cancel()
      lastDiff = first.file
      show(first.doc)
    } else {
      lastDiff = nil
      loadDiff()
    }
  }

  private func loadDiff() {
    diffTask?.cancel()
    guard let repo, let path = selectedPath else {
      diff = nil
      lastDiff = nil
      return
    }
    let status = changes.first { $0.path == path }?.status
    diffTask = Task {
      let last = lastDiff
      let id = Self.workdirId
      let result = await Task.detached {
        Result {
          let file = try repo.workingDiff(path: path)
          guard file != last else { return (file, DiffDocument?.none) }
          let doc = Self.editing(DiffDocument(file, commitId: id, path: path, repo: repo), status: status, workdir: repo.workdir())
          return (file, Optional(doc))
        }
      }.value
      guard !Task.isCancelled, selectedPath == path, self.repo === repo else { return }
      switch result {
      case .success(let (file, doc)):
        diffError = nil
        guard let doc else { return }
        lastDiff = file
        show(doc)
      case .failure(let failure):
        diff = nil
        lastDiff = nil
        diffError = describe(failure)
      }
    }
  }

  func editChanged() {
    let next = session.flatMap { $0.isDirty ? $0.path : nil }
    guard next != dirtyPath else { return }
    dirtyPath = next
    report("dirty-path=\(next ?? "none")")
  }

  func save() async {
    guard let session else { return }
    guard !saving else {
      saveAgain = true
      return
    }
    session.flush()
    editChanged()
    guard session.isDirty else {
      report("edit-save-skipped clean")
      return
    }
    if case .failure(let error) = await write(session) {
      if let problem = Self.problem(error) {
        saveAgain = false
        _ = await settle(session, problem)
        return
      }
      let alert = NSAlert()
      alert.messageText = "Couldn't save \((session.path as NSString).lastPathComponent)"
      alert.informativeText = error.localizedDescription
      if let window = Self.alertWindow {
        alert.beginSheetModal(for: window, completionHandler: nil)
      } else {
        alert.runModal()
      }
    }
    if saveAgain {
      saveAgain = false
      Task {
        await save()
      }
    }
  }

  private func write(_ session: EditSession, force: Bool = false) async -> Result<Void, any Error> {
    saving = true
    onWrite?()
    defer {
      saving = false
      let waiters = saveWaiters
      saveWaiters = []
      for waiter in waiters {
        waiter.resume()
      }
    }
    let start = ContinuousClock.now
    do {
      let saved = try await session.save(force: force)
      editChanged()
      report("edit-saved sha=\(saved.sha256)")
      report("edit-save-ms=\(Timing.ms(since: start)) lines=\(saved.lines)")
      if selectedPath == session.path {
        lastDiff = nil
        if selected?.status == .deleted {
          refresh()
        } else {
          loadDiff()
        }
      }
      return .success(())
    } catch {
      report("edit-save-failed \(error.localizedDescription)")
      return .failure(error)
    }
  }

  private func show(_ doc: DiffDocument) {
    diff = doc
  }

  nonisolated static func editing(_ doc: DiffDocument, status: WorkingStatus?, workdir: String?) -> DiffDocument {
    var doc = doc
    doc.readOnlyNote = readOnlyNote(doc, status: status, workdir: workdir)
    doc.editable = doc.readOnlyNote == nil
    return doc
  }

  nonisolated private static func readOnlyNote(_ doc: DiffDocument, status: WorkingStatus?, workdir: String?) -> String? {
    guard let status else { return "Editing unavailable" }
    switch status {
    case .new, .modified, .renamed, .copied, .untracked: break
    case .deleted: return "Editing unavailable: file is deleted"
    case .conflicted: return "Editing unavailable: file has conflicts"
    case .typeChanged: return "Editing unavailable: file type changed"
    }
    if doc.isBinary {
      return "Editing unavailable: binary file"
    }
    if doc.tooLarge || doc.total > DiffDocument.maxFullFileLines {
      return "File is too large to edit here"
    }
    if doc.rows.isEmpty {
      return status == .untracked || status == .new ? "Editing unavailable: file is empty" : "Editing unavailable: no content changes"
    }
    guard let workdir else { return "Editing unavailable" }
    let url = URL(fileURLWithPath: workdir).appending(path: doc.path)
    var info = stat()
    guard lstat(url.path, &info) == 0 else { return "Editing unavailable: file is missing" }
    switch info.st_mode & S_IFMT {
    case S_IFREG: break
    case S_IFLNK: return "Editing unavailable: file is a symlink"
    default: return "Editing unavailable: not a regular file"
    }
    guard let data = try? Data(contentsOf: url) else { return "Editing unavailable: file can't be read" }
    switch EditFormat.parse(data) {
    case .success(let format):
      return format.lines.contains { $0.utf16.count > DiffDocument.maxColumns } ? "Editing unavailable: line too long" : nil
    case .failure(.notUTF8): return "Editing unavailable: file is not UTF-8"
    case .failure(.unusualLineBreaks): return "Editing unavailable: unusual line breaks"
    }
  }

  private func dropCleanSession() {
    editingPath = nil
    guard let session, !session.isDirty else { return }
    self.session = nil
    editChanged()
  }

  private func describe(_ error: any Error) -> String {
    if let error = error as? CoreError, case .Git(let message) = error {
      return message
    }
    return error.localizedDescription
  }
}

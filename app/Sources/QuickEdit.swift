import AppKit
import UniformTypeIdentifiers

@MainActor
final class QuickEditController: NSWindowController, NSWindowDelegate {
  let url: URL
  private let line: Int
  private var loaded: EditCheck.Loaded?
  let editor = FileEditorView(idPrefix: "quickEdit")
  private var session: EditSession?
  private var lastState = ""
  private var saving = false
  private var saveAgain = false
  private var alerting = false
  private var settling = false
  private var closing = false
  private var abandoned = false
  private var answered: SaveErrorChoice?
  private var frameMs = 0
  private var barsLogged = false

  init(url: URL, line: Int = 1, loaded: EditCheck.Loaded?) {
    self.url = url
    self.loaded = loaded
    self.line = line
    let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
    let window = NSWindow(
      contentRect: NSWindow.contentRect(forFrameRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: style),
      styleMask: style,
      backing: .buffered,
      defer: false
    )
    window.contentView = editor
    window.title = url.lastPathComponent
    window.subtitle = Self.folder(of: url)
    window.isReleasedWhenClosed = false
    window.setAccessibilityIdentifier("quickEdit.window")
    if LaunchArgs.current.quiet {
      window.isRestorable = false
      window.level = MainWindowController.quietLevel
      window.collectionBehavior = [.stationary, .ignoresCycle, .canJoinAllSpaces]
    }
    window.center()
    super.init(window: window)
    window.delegate = self
  }

  required init?(coder: NSCoder) {
    nil
  }

  private static func folder(of url: URL) -> String {
    (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
  }

  @discardableResult
  func show() -> Bool {
    guard let window else { return false }
    let target = url.resolvingSymlinksInPath()
    let opened: EditSession?
    if let loaded {
      opened = EditSession.start(url: target, path: url.path, hunks: [], loaded: loaded, live: true)
    } else {
      opened = EditSession.startNew(url: target, path: url.path, live: true)
    }
    loaded = nil
    guard let session = opened else {
      report("quick-open-failed path=\(url.path)")
      return false
    }
    self.session = session
    let started = ContinuousClock.now
    if LaunchArgs.current.quiet {
      window.orderBack(nil)
    } else {
      window.makeKeyAndOrderFront(nil)
      NSApp.activate()
    }
    editor.onEdited = { [weak self] in
      self?.abandoned = false
      self?.syncEdited()
    }
    editor.onHighlighted = { [weak self] in
      report("quick-highlight-ms=\(Timing.msSinceStart() - (self?.frameMs ?? 0))")
    }
    editor.nilIsEmpty = false
    editor.loadBase = { _ in await QuickBase.headText(of: target) }
    editor.onBars = { [weak self] in self?.barsDrawn() }
    editor.attach(session, line: line, started: started)
    let delegate = NSApp.delegate as? AppDelegate
    report("quick-edit: repo-model=\(delegate?.hasModel == true ? 1 : 0) main-window=\(delegate?.hasController == true ? 1 : 0) prefetch=\(Prefetch.shared.isActive ? 1 : 0)")
    report("quick-markdown live=\(session.markdown ? 1 : 0)")
    frameMs = Timing.msSinceStart()
    report("quick-first-frame-ms=\(frameMs) epoch-ms=\(String(format: "%.1f", Date().timeIntervalSince1970 * 1000)) lines=\(session.lineCount)")
    window.representedURL = url
    logState()
    return true
  }

  var canToggleMarkdown: Bool {
    editor.canToggleMarkdown
  }

  func reveal(line: Int?) {
    guard let window else { return }
    if LaunchArgs.current.quiet {
      window.orderFront(nil)
    } else {
      window.makeKeyAndOrderFront(nil)
      NSApp.activate()
    }
    if let line {
      editor.reveal(line: line)
    }
  }

  var markdownLive: Bool {
    session?.markdown == true
  }

  func toggleMarkdown() {
    editor.toggleMarkdown()
  }

  private func barsDrawn() {
    guard !barsLogged else { return }
    barsLogged = true
    report("quick-bars-ms=\(Timing.msSinceStart() - frameMs)")
  }

  private func syncEdited() {
    guard let window, let session else { return }
    window.isDocumentEdited = session.isDirty
    logState()
  }

  func save() async {
    guard let session else { return }
    guard !alerting else {
      report("edit-save-skipped sheet=1")
      return
    }
    guard !saving else {
      saveAgain = true
      return
    }
    session.flush()
    guard session.isDirty || !session.onDisk else {
      report("edit-save-skipped clean")
      return
    }
    if let failure = await write(session) {
      saveAgain = false
      alerting = true
      Task {
        guard await ask(failure) == .discard else { return }
        discard(session)
      }
    } else if saveAgain {
      saveAgain = false
      Task {
        await save()
      }
    }
  }

  private func write(_ session: EditSession) async -> (any Error)? {
    saving = true
    let start = ContinuousClock.now
    var failure: (any Error)?
    do {
      let saved = try await session.save()
      report("edit-saved sha=\(saved.sha256)")
      report("edit-save-ms=\(Timing.ms(since: start)) lines=\(saved.lines)")
    } catch {
      report("edit-save-failed \(error.localizedDescription)")
      failure = error
    }
    saving = false
    syncEdited()
    return failure
  }

  func pending() -> Bool {
    session?.flush()
    return saving || alerting || settling || (session?.isDirty == true && !abandoned)
  }

  func settle() async -> Bool {
    while settling {
      try? await Task.sleep(for: .milliseconds(20))
    }
    settling = true
    defer { settling = false }
    let asked = alerting
    while saving || alerting {
      try? await Task.sleep(for: .milliseconds(20))
    }
    if asked, let answered {
      abandoned = answered == .discard
      return abandoned
    }
    guard let session else { return true }
    while true {
      session.flush()
      guard session.isDirty, !abandoned else { return true }
      guard let failure = await write(session) else { continue }
      saveAgain = false
      alerting = true
      guard await ask(failure) == .discard else { return false }
      abandoned = true
      return true
    }
  }

  private func ask(_ error: any Error) async -> SaveErrorChoice {
    if LaunchArgs.current.quiet {
      window?.orderFront(nil)
    } else {
      window?.makeKeyAndOrderFront(nil)
      NSApp.activate()
    }
    let choice = await EditAlerts.saveError(
      window: window,
      name: url.lastPathComponent,
      message: error.localizedDescription,
      prefix: "quickEdit.saveError"
    )
    answered = choice
    alerting = false
    return choice
  }

  private func discard(_ old: EditSession) {
    guard session === old else { return }
    let target = url.resolvingSymlinksInPath()
    let next: EditSession
    switch EditCheck.run(path: target.path, maxLines: QuickEdit.maxLines, maxBytes: QuickEdit.maxBytes) {
    case .success(let loaded):
      guard let started = EditSession.start(url: target, path: url.path, hunks: [], loaded: loaded, live: true) else {
        return discardFailed(.unreadable)
      }
      next = started
    case .failure(.missing) where !old.onDisk:
      next = EditSession.startNew(url: target, path: url.path, live: true)
    case .failure(let refusal):
      return discardFailed(refusal)
    }
    next.setMarkdown(old.markdown)
    report("edit-discarded path=\(url.path) markdown=\(next.markdown ? 1 : 0)")
    session = next
    editor.attach(next, line: nil, started: nil)
    syncEdited()
  }

  private func discardFailed(_ refusal: EditRefusal) {
    report("edit-discard-failed reason=\(refusal.rawValue)")
    guard !LaunchArgs.current.quiet else { return }
    EditAlerts.saveFailed(window: window, name: url.lastPathComponent, message: refusal.reason)
  }

  private func logState() {
    guard let window else { return }
    let frame = window.frame
    let state = "quick-window title=\(window.title) subtitle=\(window.subtitle) represented=\(window.representedURL?.path ?? "-") edited=\(window.isDocumentEdited ? 1 : 0) key=\(window.isKeyWindow ? 1 : 0) frame=\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width))x\(Int(frame.height))"
    guard state != lastState else { return }
    lastState = state
    report(state)
  }

  func windowDidBecomeKey(_ notification: Notification) {
    logState()
  }

  func windowDidResignKey(_ notification: Notification) {
    logState()
  }

  func windowDidMove(_ notification: Notification) {
    logState()
  }

  func windowDidResize(_ notification: Notification) {
    logState()
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard !closing else { return false }
    guard pending() else { return true }
    closing = true
    Task { [weak sender] in
      let proceed = await settle()
      closing = false
      if proceed {
        sender?.close()
      }
    }
    return false
  }

  func windowWillClose(_ notification: Notification) {
    report("quick-window title=\(url.lastPathComponent) closed")
    QuickEdit.closed(self)
  }
}

enum QuickBase {
  static func headText(of file: URL) async -> String? {
    await Task.detached(priority: .utility) {
      var root = file.deletingLastPathComponent()
      while !FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) {
        let parent = root.deletingLastPathComponent()
        guard parent.path != root.path else { return nil }
        root = parent
      }
      let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
      guard
        file.path.hasPrefix(prefix),
        let repo = try? Repo.open(path: root.path)
      else { return nil }
      return (try? repo.headText(path: String(file.path.dropFirst(prefix.count)))) ?? nil
    }.value
  }
}

@MainActor
enum QuickEdit {
  private static var controllers: [QuickEditController] = []
  static let maxLines = 100_000
  static let maxBytes = 16 * 1024 * 1024

  static var key: QuickEditController? {
    NSApp.keyWindow?.windowController as? QuickEditController
  }

  static var pinned: QuickEditController?

  static var dirty: [QuickEditController] {
    controllers.filter { $0.pending() }
  }

  static func pin(_ name: String) -> Bool {
    pinned = controllers.last { $0.url.lastPathComponent == name }
    return pinned != nil
  }

  static var target: QuickEditController? {
    if let pinned, controllers.contains(where: { $0 === pinned }) {
      return pinned
    }
    if let key = NSApp.keyWindow?.windowController as? QuickEditController {
      return key
    }
    return LaunchArgs.current.quiet ? controllers.last : nil
  }

  static func open(_ paths: [String]) {
    openPaths(paths) { path in
      EditCheck.run(path: path, maxLines: maxLines, maxBytes: maxBytes)
    }
  }

  static func open(_ path: String, checked: Result<EditCheck.Loaded, EditRefusal>) {
    openPaths([path]) { _ in checked }
  }

  private static func openPaths(
    _ paths: [String],
    check: (String) -> Result<EditCheck.Loaded, EditRefusal>
  ) {
    (NSApp.delegate as? AppDelegate)?.prepare()
    var opened = false
    var refusals: [(name: String, refusal: EditRefusal)] = []
    for path in paths {
      let target = split(path)
      let url = normalized(target.path)
      if let existing = controllers.first(where: { same($0.url, url) }) {
        report("quick-edit: reuse path=\(url.path) line=\(target.line ?? 0)")
        existing.reveal(line: target.line)
        continue
      }
      let loaded: EditCheck.Loaded?
      switch check(url.resolvingSymlinksInPath().path) {
      case .success(let value):
        loaded = value
      case .failure(.missing) where creatable(url.resolvingSymlinksInPath()):
        loaded = nil
      case .failure(let refusal):
        let reported = refusal == .missing && !isLink(url.resolvingSymlinksInPath()) ? EditRefusal.noFolder : refusal
        report("quick-edit: refused path=\(url.path) reason=\(reported.rawValue)")
        refusals.append((url.lastPathComponent, reported))
        continue
      }
      let controller = QuickEditController(url: url, line: target.line ?? 1, loaded: loaded)
      guard controller.show() else { continue }
      controllers.append(controller)
      opened = true
    }
    if opened {
      if refusals.isEmpty {
        DispatchQueue.main.async {
          (NSApp.delegate as? AppDelegate)?.installMenu()
          Highlighting.warmUp()
        }
      } else {
        (NSApp.delegate as? AppDelegate)?.installMenu()
        Highlighting.warmUp()
      }
      EditSteps.editorReady()
    }
    for item in refusals {
      report("quick-edit: alert id=quickEdit.refused")
      if !LaunchArgs.current.quiet {
        EditAlerts.refused(name: item.name, reason: item.refusal.reason)
      }
    }
    if !opened, controllers.isEmpty, (NSApp.delegate as? AppDelegate)?.hasController != true {
      NSApp.terminate(nil)
    }
  }

  static func openLinked(_ url: URL, anchor: String? = nil) {
    guard FileManager.default.fileExists(atPath: url.path) else {
      report("quick-edit: refused path=\(url.path) reason=\(EditRefusal.missing.rawValue)")
      if !LaunchArgs.current.quiet {
        EditAlerts.refused(name: url.lastPathComponent, reason: EditRefusal.missing.reason)
      }
      return
    }
    if media(url) {
      external(url)
      return
    }
    var line: Int?
    var checked: Result<EditCheck.Loaded, EditRefusal>?
    if let open = controllers.first(where: { same($0.url, url) }) {
      line = anchor.flatMap { open.editor.buffer?.markdownHeadingLine(anchor: $0) }.map { Int($0) }
    } else {
      let result = EditCheck.run(path: url.resolvingSymlinksInPath().path, maxLines: maxLines, maxBytes: maxBytes)
      if case .failure(.binary) = result {
        external(url)
        return
      }
      if let anchor, case .success(let loaded) = result {
        line = markdownHeadingLine(text: loaded.format.lines.joined(separator: "\n"), anchor: anchor).map { Int($0) }
      }
      checked = result
    }
    let path = line.map { "\(url.path):\($0)" } ?? url.path
    if let checked {
      open(path, checked: checked)
    } else {
      open([path])
    }
  }

  private static func external(_ url: URL) {
    if EditMetrics.enabled {
      report("md-link-open kind=external target=\(url.path)")
    } else {
      NSWorkspace.shared.open(url)
    }
  }

  private static func media(_ url: URL) -> Bool {
    guard let type = UTType(filenameExtension: url.pathExtension), !type.isDynamic else { return false }
    let media: [UTType] = [.image, .audiovisualContent, .pdf, .archive, .diskImage]
    return media.contains { type.conforms(to: $0) }
  }

  private static func same(_ a: URL, _ b: URL) -> Bool {
    let a = a.resolvingSymlinksInPath()
    let b = b.resolvingSymlinksInPath()
    if a == b {
      return true
    }
    let keys: Set<URLResourceKey> = [.fileResourceIdentifierKey, .volumeIdentifierKey]
    guard
      let x = try? a.resourceValues(forKeys: keys),
      let y = try? b.resourceValues(forKeys: keys),
      let xf = x.fileResourceIdentifier,
      let yf = y.fileResourceIdentifier,
      let xv = x.volumeIdentifier,
      let yv = y.volumeIdentifier
    else { return false }
    return xf.isEqual(yf) && xv.isEqual(yv)
  }

  static func closed(_ controller: QuickEditController) {
    controllers.removeAll { $0 === controller }
  }

  private static func isLink(_ url: URL) -> Bool {
    var info = stat()
    return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK
  }

  private static func creatable(_ url: URL) -> Bool {
    var info = stat()
    guard !isLink(url), stat(url.deletingLastPathComponent().path, &info) == 0 else { return false }
    return info.st_mode & S_IFMT == S_IFDIR
  }

  private static func split(_ path: String) -> (path: String, line: Int?) {
    let expanded = (path as NSString).expandingTildeInPath
    guard
      !FileManager.default.fileExists(atPath: expanded),
      let colon = path.lastIndex(of: ":")
    else { return (path, nil) }
    let digits = path[path.index(after: colon)...]
    guard
      !digits.isEmpty,
      digits.allSatisfy({ $0.isASCII && $0.isNumber }),
      let line = Int(digits),
      line >= 1
    else { return (path, nil) }
    return (String(path[..<colon]), line)
  }

  private static func normalized(_ path: String) -> URL {
    URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
  }
}

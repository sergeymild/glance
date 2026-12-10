import AppKit

@MainActor
enum EditSteps {
  private static var started = false
  static weak var model: RepoModel?
  static weak var pane: DiffPaneController?

  static var waiting: Bool {
    !started && !LaunchArgs.current.steps.isEmpty
  }

  static func tableSettled() {
    guard waiting else { return }
    started = true
    report("edit-objects=\((model?.changes.session == nil ? 0 : 1) + (pane?.editor == nil ? 0 : 1))")
    let steps = LaunchArgs.current.steps
    Task {
      for step in steps {
        report("edit-step=\(step.name) \(step.detail)".trimmingCharacters(in: .whitespaces))
        if step == .quitAfter {
          RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
          continue
        }
        if step == .closeWindow {
          NSApp.windows.first { $0.isVisible }?.performClose(nil)
          continue
        }
        guard await run(step) else {
          if case .editLine = step {
            report("edit-line-unavailable \(step.detail)")
            exit(3)
          }
          report("edit-step-unsupported \(step.name)")
          continue
        }
      }
      report("edit-steps-done")
    }
  }

  private static func run(_ step: EditStep) async -> Bool {
    switch step {
    case .pull, .fetch:
      guard let git = await syncedGit() else { return false }
      git.run(step == .pull ? .pull : .fetch)
      return true
    case .checkout(let name):
      guard let git = await syncedGit() else { return false }
      git.checkout(name: name)
      return true
    case .openRepo(let path):
      guard let model else { return false }
      model.open(path: path)
      return true
    case .switchTab(let name):
      guard let model, let tab = RepoTab(rawValue: name) else { return false }
      model.selectTab(tab)
      return true
    case .setFilter(let names):
      guard let model else { return false }
      model.setChangesFilter(Set(names.split(separator: ",").compactMap { StatusKind.named(String($0)) }))
      return true
    case .answer(let name):
      return await answer(name)
    case .waitMs(let ms):
      try? await Task.sleep(for: .milliseconds(ms))
      return true
    case .externalWrite(let path):
      guard let url = workdirFile(path), let handle = try? FileHandle(forWritingTo: url) else { return false }
      _ = try? handle.seekToEnd()
      try? handle.write(contentsOf: Data("external\n".utf8))
      try? handle.close()
      return true
    case .externalDelete(let path):
      guard let url = workdirFile(path) else { return false }
      return (try? FileManager.default.removeItem(at: url)) != nil
    case .capture:
      await UICapture.captureNow()
      return true
    case .toggleFullFile:
      DiffOptions.fullFile.toggle()
      return true
    case .openInEditor:
      (NSApp.delegate as? AppDelegate)?.openInEditor(nil)
      return true
    case .editLine(let line):
      guard model?.changes.beginEdit(line: line) == true else { return false }
      return await editor() != nil
    case .doubleClickLine(let line):
      guard let pane, pane.doubleClick(line: line) else { return false }
      return await editor() != nil
    case .toggleEdit:
      (NSApp.delegate as? AppDelegate)?.toggleEdit(nil)
      await settled()
      guard model?.changes.isEditing == true else { return true }
      return await editor() != nil
    case .type(let text):
      guard let editor = await editor() else { return false }
      await editor.type(text, gapMs: LaunchArgs.current.typeGapMs)
      return true
    case .escape:
      guard let editor = await editor() else { return false }
      editor.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
      await settled()
      return true
    case .undo, .redo:
      let name = step == .undo ? "undo" : "redo"
      guard let manager = pane?.editor?.session.flatMap({ _ in pane?.editor?.textView.undoManager }),
            step == .undo ? manager.canUndo : manager.canRedo
      else {
        report("\(name)-empty")
        return true
      }
      step == .undo ? manager.undo() : manager.redo()
      report("\(name)-done")
      return true
    case .find(let text):
      guard let editor = await editor() else { return false }
      FindPasteboard.useOwn(text)
      guard press("f", .command) else { return false }
      try? await Task.sleep(for: .milliseconds(300))
      report("find-bar visible=\(editor.isFindBarVisible) string=\(editor.findString)")
      return true
    case .findKey:
      guard let editor = await editor() else { return false }
      FindPasteboard.isolate()
      guard press("f", .command) else { return false }
      try? await Task.sleep(for: .milliseconds(300))
      let range = editor.textView.selectedRange()
      report(
        "find-bar visible=\(editor.isFindBarVisible) string=\(editor.findString) line=\(editor.line(of: range.location)) length=\(range.length) matches=\(editor.findMatches)"
      )
      return true
    case .findNext, .findPrevious:
      guard let editor = await editor() else { return false }
      let before = editor.textView.selectedRange()
      guard press(step == .findNext ? "g" : "G", step == .findNext ? .command : [.command, .shift]) else { return false }
      try? await Task.sleep(for: .milliseconds(200))
      let after = editor.textView.selectedRange()
      report(
        "find-selection from=\(editor.line(of: before.location)) line=\(editor.line(of: after.location)) length=\(after.length)"
      )
      return true
    case .checkHighlight:
      guard let editor = await editor() else { return false }
      report("edit-highlight-fresh=\(await editor.highlightsAreFresh() ? "ok" : "fail")")
      return true
    case .select(let text):
      guard let editor = await editor() else { return false }
      let content = editor.textView.string as NSString
      var needle = text
      var nth = 1
      if let at = text.lastIndex(of: "@"), let count = Int(text[text.index(after: at)...]) {
        needle = String(text[..<at])
        nth = count
      }
      var range = NSRange(location: NSNotFound, length: 0)
      var from = 0
      for _ in 0..<nth {
        range = content.range(of: needle, range: NSRange(location: from, length: content.length - from))
        guard range.location != NSNotFound else { return false }
        from = NSMaxRange(range)
      }
      editor.textView.setSelectedRange(range)
      return true
    case .selectLines(let value):
      let bounds = value.split(separator: "-").compactMap { Int($0) }
      guard let editor = await editor(), bounds.count == 2 else { return false }
      let start = editor.offset(ofLine: bounds[0])
      editor.textView.setSelectedRange(NSRange(location: start, length: editor.offset(ofLine: bounds[1] + 1) - start))
      return true
    case .toggleComment:
      guard let editor = await editor(), press("/", .command) else { return false }
      let range = editor.textView.selectedRange()
      report(
        "comment-selection from=\(editor.line(of: range.location)) to=\(editor.line(of: NSMaxRange(range))) length=\(range.length)"
      )
      return true
    case .checkGutter:
      guard let editor = await editor() else { return false }
      report(editor.checkGutter())
      return true
    case .save:
      guard let changes = model?.changes else { return false }
      let progress = SaveProgress()
      Task {
        await changes.save()
        progress.done = true
      }
      while !progress.done, NSApp.windows.allSatisfy({ $0.attachedSheet == nil }) {
        try? await Task.sleep(for: .milliseconds(20))
      }
      return true
    case .switchFile(let path):
      return switchFile(path)
    case .quitAfter, .closeWindow:
      return false
    }
  }

  private static func press(_ key: String, _ flags: NSEvent.ModifierFlags) -> Bool {
    guard
      let window = pane?.view.window,
      let event = NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: flags,
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        characters: key,
        charactersIgnoringModifiers: key,
        isARepeat: false,
        keyCode: ["f": 3, "/": 44][key.lowercased()] ?? 5
      )
    else { return false }
    KeyWindow.pin(window)
    report("key-event key=\(key) responder=\(window.firstResponder.map { String(describing: type(of: $0)) } ?? "-")")
    NSApp.sendEvent(event)
    return true
  }

  private static func settled() async {
    for _ in 0..<250 {
      guard let changes = model?.changes, changes.leaving || changes.saving else { return }
      guard NSApp.windows.allSatisfy({ $0.attachedSheet == nil }) else { return }
      try? await Task.sleep(for: .milliseconds(20))
    }
  }

  private static func editor() async -> FileEditorView? {
    for _ in 0..<150 {
      if let editor = pane?.editor,
         editor.session != nil,
         let changes = model?.changes,
         changes.isEditing,
         pane?.editRevision == changes.editRevision {
        return editor
      }
      try? await Task.sleep(for: .milliseconds(20))
    }
    return nil
  }

  private static func switchFile(_ path: String) -> Bool {
    guard let changes = model?.changes else { return false }
    let window = NSApp.windows.first { $0 is MainWindow }
    guard
      let list = window?.contentView.flatMap({ table(id: "changes.fileList", in: $0) }),
      let row = (list.dataSource as? FileListCoordinator)?.files.firstIndex(where: { $0.path == path })
    else {
      changes.select(path)
      return true
    }
    list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    return true
  }

  private static func table(id: String, in view: NSView) -> NSTableView? {
    if let table = view as? NSTableView, table.accessibilityIdentifier() == id {
      return table
    }
    return view.subviews.lazy.compactMap { table(id: id, in: $0) }.first
  }

  private static func workdirFile(_ path: String) -> URL? {
    LaunchArgs.current.repo.map { URL(fileURLWithPath: $0).appending(path: path) }
  }

  private static func syncedGit() async -> GitModel? {
    for _ in 0..<50 {
      if let git = model?.git, git.sync != nil {
        return git
      }
      try? await Task.sleep(for: .milliseconds(100))
    }
    return nil
  }

  private static func answer(_ name: String) async -> Bool {
    let ids = ["saveError", "conflict", "deleted"].map { "diff.\($0).\(name)" }
    for _ in 0..<50 {
      let sheets = NSApp.windows.compactMap(\.attachedSheet) + NSApp.windows.filter { $0.isVisible && $0.level == .modalPanel }
      for sheet in sheets {
        let buttons = Self.buttons(in: sheet.contentView)
        guard let button = buttons.first(where: { ids.contains($0.accessibilityIdentifier()) }) else { continue }
        let ids = buttons.map { $0.accessibilityIdentifier() }.filter { !$0.isEmpty }.sorted()
        report("edit-alert title=\(sheet.title.isEmpty ? alertTitle(sheet.contentView) : sheet.title) ids=\(ids.joined(separator: ","))")
        button.performClick(nil)
        return true
      }
      try? await Task.sleep(for: .milliseconds(100))
    }
    return false
  }

  private static func buttons(in view: NSView?) -> [NSButton] {
    guard let view else { return [] }
    return (view as? NSButton).map { [$0] } ?? view.subviews.flatMap { buttons(in: $0) }
  }

  private static func isTitle(_ text: String) -> Bool {
    text.hasPrefix("Couldn't") || text.hasSuffix("changed on disk.") || text == "File was deleted"
  }

  private static func alertTitle(_ view: NSView?) -> String {
    guard let view else { return "" }
    if let field = view as? NSTextField, Self.isTitle(field.stringValue) {
      return field.stringValue
    }
    return view.subviews.lazy.map(alertTitle).first { !$0.isEmpty } ?? ""
  }
}

@MainActor
enum KeyWindow {
  private static weak var pinned: NSWindow?
  private static var installed = false

  static func pin(_ window: NSWindow) {
    pinned = window
    guard !installed else { return }
    installed = true
    let selector = #selector(getter: NSApplication.keyWindow)
    guard let method = class_getInstanceMethod(NSApplication.self, selector) else { return }
    typealias Getter = @convention(c) (AnyObject, Selector) -> NSWindow?
    let original = unsafeBitCast(method_getImplementation(method), to: Getter.self)
    let getter: @convention(block) (AnyObject) -> NSWindow? = { app in
      MainActor.assumeIsolated { pinned } ?? original(app, selector)
    }
    method_setImplementation(method, imp_implementationWithBlock(getter))
  }
}

@MainActor
enum FindPasteboard {
  private static var own: NSPasteboard?

  static func isolate() {
    _ = own ?? install()
  }

  static func useOwn(_ text: String) {
    let board = own ?? install()
    board.clearContents()
    board.setString(text, forType: .string)
  }

  private static func install() -> NSPasteboard {
    let board = NSPasteboard.withUniqueName()
    own = board
    let selector = NSSelectorFromString("pasteboardWithName:")
    guard let method = class_getClassMethod(NSPasteboard.self, selector) else { return board }
    typealias Named = @convention(c) (AnyObject, Selector, NSString) -> NSPasteboard
    let original = unsafeBitCast(method_getImplementation(method), to: Named.self)
    let named: @convention(block) (AnyObject, NSString) -> NSPasteboard = { type, name in
      name as String == NSPasteboard.Name.find.rawValue ? board : original(type, selector, name)
    }
    method_setImplementation(method, imp_implementationWithBlock(named))
    return board
  }
}

@MainActor
private final class SaveProgress {
  var done = false
}

import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
  private var storedModel: RepoModel?
  private var controller: MainWindowController?
  private var openEventSeen = false
  private var prepared = false
  private var menuInstalled = false
  private var quitting = false

  func applicationWillFinishLaunching(_ notification: Notification) {
    _ = Timing.processStart
    if let dir = LaunchArgs.current.supportDir {
      try? "\(ProcessInfo.processInfo.processIdentifier)".write(
        toFile: dir + "/glance.pid",
        atomically: true,
        encoding: .utf8
      )
    }
    signal(SIGPIPE, SIG_IGN)
    Task.detached(priority: .utility) { _ = gitToolsPath() }
    DispatchQueue.main.async { [self] in
      prepare()
      if LaunchArgs.current.edits.isEmpty {
        installMenu()
      }
    }
  }

  var model: RepoModel {
    if let storedModel {
      return storedModel
    }
    let created = RepoModel()
    storedModel = created
    return created
  }

  var hasModel: Bool {
    storedModel != nil
  }

  var hasController: Bool {
    controller != nil
  }

  func prepare() {
    guard !prepared else { return }
    prepared = true
    NSWindow.allowsAutomaticWindowTabbing = false
    Appearance.start()
    Themes.start()
    report("core=\(coreVersion())")
  }

  func installMenu() {
    guard !menuInstalled else { return }
    menuInstalled = true
    NSApp.mainMenu = MainMenu.build(target: self)
  }

  func startMain() {
    guard controller == nil else { return }
    prepare()
    installMenu()
    model.start()
    let controller = MainWindowController(model: model)
    self.controller = controller
    report("main-window-created")
    controller.show()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    let edits = LaunchArgs.current.edits
    if !edits.isEmpty {
      report("edit-args=\(edits.count)")
    }
    if !edits.isEmpty {
      QuickEdit.open(edits)
    } else if !openEventSeen {
      DispatchQueue.main.async { [self] in
        startMain()
      }
    }
    UICapture.enable()
    UICapture.scheduleIdle()
    ForgeProbe.startIfRequested()
    AgentProbe.startIfRequested()
    SettingsController.startIfRequested()
    guard LaunchArgs.current.dumpMenu else { return }
    Task {
      try? await Task.sleep(for: .seconds(2))
      MenuDump.run()
    }
  }

  func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls {
      if url.isFileURL {
        openEventSeen = true
        report("url: file \(url.path)")
        startMain()
      } else {
        startMain()
        model.open(url: url)
      }
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    true
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard !quitting else { return .terminateLater }
    quitting = true
    storedModel?.review.flush()
    Task {
      let proceed = await settleAll()
      if proceed {
        await storedModel?.review.agent.shutdown()
      }
      quitting = false
      NSApp.reply(toApplicationShouldTerminate: proceed)
    }
    return .terminateLater
  }

  private func settleAll() async -> Bool {
    while true {
      for item in QuickEdit.dirty {
        guard await item.settle() else {
          report("quit-cancelled window=\(item.url.lastPathComponent)")
          return false
        }
      }
      guard await settleRepo() else { return false }
      if QuickEdit.dirty.isEmpty {
        return true
      }
    }
  }

  private func settleRepo() async -> Bool {
    guard let controller else { return true }
    return await withCheckedContinuation { next in
      let ready = controller.settleEdits("quit") { proceed in
        next.resume(returning: proceed)
      }
      if ready {
        next.resume(returning: true)
      }
    }
  }

  private static let repoActions: [Selector] = [
    #selector(showBranches), #selector(refresh), #selector(openTerminal), #selector(showFinder), #selector(copyPath),
    #selector(toggleCommitFiles), #selector(save), #selector(toggleEdit), #selector(openInEditor),
    #selector(push), #selector(pull), #selector(fetch), #selector(openRepo), #selector(switchRepo),
    #selector(importDesktop), #selector(showChanges), #selector(showHistory), #selector(toggleFullFile),
    #selector(toggleCleanFile), #selector(nextChange), #selector(prevChange), #selector(openProjectEditor),
    #selector(chooseEditor)
  ]

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    if item.action == #selector(save), let quick = QuickEdit.key {
      return quick.editor.session.map { $0.isDirty || !$0.onDisk } == true
    }
    if !hasModel, let action = item.action, Self.repoActions.contains(action) {
      if action == #selector(openTerminal) {
        item.title = "Open in \(Terminal.name)"
      }
      return false
    }
    switch item.action {
    case #selector(chooseEditor):
      return model.editors.root != nil
    case #selector(openProjectEditor):
      item.title = model.editors.primary.map { "Open in \($0.app.name)" } ?? "Open in Editor"
      return model.repo != nil && model.editors.primary != nil
    case #selector(showBranches), #selector(refresh), #selector(openTerminal), #selector(showFinder), #selector(copyPath):
      if item.action == #selector(openTerminal) {
        item.title = "Open in \(Terminal.name)"
      }
      return model.repo != nil
    case #selector(toggleSidebar):
      item.title = controller?.sidebarCollapsed == true ? "Show Sidebar" : "Hide Sidebar"
      return controller != nil
    case #selector(toggleCommitFiles):
      item.title = controller?.commitFilesCollapsed == true ? "Show Commit Files" : "Hide Commit Files"
      return controller != nil && model.tab == .history && model.detail != nil
    case #selector(toggleFullFile):
      item.state = DiffOptions.fullFile ? .on : .off
      return DiffPaneController.active?.cleanActive != true
    case #selector(toggleCleanFile):
      item.state = DiffPaneController.active?.cleanChecked == true ? .on : .off
      return DiffPaneController.active?.cleanAvailable == true
    case #selector(nextChange):
      return DiffPaneController.active?.navState.canNext == true
    case #selector(prevChange):
      return DiffPaneController.active?.navState.canPrev == true
    case #selector(save):
      return model.tab == .changes && model.changes.isDirty
    case #selector(toggleEdit):
      item.state = model.changes.isEditing ? .on : .off
      return model.tab == .changes && model.changes.canEdit
    case #selector(toggleMarkdown):
      let live = QuickEdit.target?.markdownLive == true
      item.title = live ? "Show Markdown Source" : "Show Formatted Markdown"
      return QuickEdit.target?.canToggleMarkdown == true
    case #selector(openInEditor):
      return canOpenInEditor
    case #selector(push), #selector(pull), #selector(fetch):
      return model.git.canSync
    default:
      return true
    }
  }

  @objc func openRepo(_ sender: Any?) {
    model.showOpenPanel()
  }

  @objc func save(_ sender: Any?) {
    if let quick = QuickEdit.key {
      Task {
        await quick.save()
      }
      return
    }
    Task {
      await model.changes.save()
    }
  }

  @objc func toggleMarkdown(_ sender: Any?) {
    QuickEdit.target?.toggleMarkdown()
  }

  @objc func toggleEdit(_ sender: Any?) {
    guard model.tab == .changes else { return }
    model.changes.toggleEdit()
  }

  private var canOpenInEditor: Bool {
    model.tab == .changes && model.changes.selected.map { $0.status != .deleted } == true
  }

  @objc func openInEditor(_ sender: Any?) {
    guard canOpenInEditor, let root = model.path, let path = model.changes.selectedPath else { return }
    let url = URL(fileURLWithPath: root).appending(path: path)
    model.changes.requestLeave("open") {
      report("open-external path=\(url.path)")
      if !LaunchArgs.current.logOpenExternal {
        NSWorkspace.shared.open(url)
      }
    }
  }

  @objc func openSettings(_ sender: Any?) {
    SettingsController.show()
  }

  @objc func switchRepo(_ sender: Any?) {
    model.togglePicker()
  }

  @objc func importDesktop(_ sender: Any?) {
    model.importFromDesktop()
  }

  @objc func closeAll(_ sender: Any?) {
    for window in NSApp.windows {
      if window is MainWindow || window.windowController is QuickEditController {
        window.performClose(nil)
      } else {
        window.close()
      }
    }
  }

  @objc func showChanges(_ sender: Any?) {
    model.selectTab(.changes)
  }

  @objc func showHistory(_ sender: Any?) {
    model.selectTab(.history)
  }

  @objc func showReview(_ sender: Any?) {
    model.selectTab(.review)
  }

  @objc func toggleSidebar(_ sender: Any?) {
    controller?.toggleSidebar()
  }

  @objc func toggleCommitFiles(_ sender: Any?) {
    controller?.toggleCommitFiles()
  }

  @objc func toggleFullFile(_ sender: Any?) {
    DiffOptions.fullFile.toggle()
  }

  @objc func toggleCleanFile(_ sender: Any?) {
    DiffOptions.cleanFile.toggle()
  }

  @objc func nextChange(_ sender: Any?) {
    DiffPaneController.active?.goChange(.next)
  }

  @objc func prevChange(_ sender: Any?) {
    DiffPaneController.active?.goChange(.prev)
  }

  @objc func showBranches(_ sender: Any?) {
    model.git.toggleBranches()
  }

  @objc func push(_ sender: Any?) {
    model.git.run(.push)
  }

  @objc func pull(_ sender: Any?) {
    model.git.run(.pull)
  }

  @objc func fetch(_ sender: Any?) {
    model.git.run(.fetch)
  }

  @objc func refresh(_ sender: Any?) {
    model.refresh()
  }

  @objc func openTerminal(_ sender: Any?) {
    model.openInTerminal()
  }

  @objc func showFinder(_ sender: Any?) {
    model.showInFinder()
  }

  @objc func copyPath(_ sender: Any?) {
    model.copyPath()
  }

  @objc func chooseEditor(_ sender: Any?) {}

  @objc func openProjectEditor(_ sender: Any?) {
    model.editors.openPrimary()
  }
}

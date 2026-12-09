import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
  let model = RepoModel()
  private var controller: MainWindowController?

  func applicationWillFinishLaunching(_ notification: Notification) {
    _ = Timing.processStart
    signal(SIGPIPE, SIG_IGN)
    Task.detached(priority: .utility) { _ = gitToolsPath() }
    NSWindow.allowsAutomaticWindowTabbing = false
    Appearance.start()
    Themes.start()
    report("core=\(coreVersion())")
    NSApp.mainMenu = MainMenu.build(target: self)
    let controller = MainWindowController(model: model)
    self.controller = controller
    model.start()
    controller.show()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    UICapture.enable()
    UICapture.scheduleIdle()
    guard LaunchArgs.current.dumpMenu else { return }
    Task {
      try? await Task.sleep(for: .seconds(2))
      MenuDump.run()
    }
  }

  func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls {
      model.open(url: url)
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    true
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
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
      return true
    case #selector(push), #selector(pull), #selector(fetch):
      return model.git.canSync
    default:
      return true
    }
  }

  @objc func openRepo(_ sender: Any?) {
    model.showOpenPanel()
  }

  @objc func switchRepo(_ sender: Any?) {
    model.togglePicker()
  }

  @objc func importDesktop(_ sender: Any?) {
    model.importFromDesktop()
  }

  @objc func closeAll(_ sender: Any?) {
    for window in NSApp.windows {
      window.close()
    }
  }

  @objc func showChanges(_ sender: Any?) {
    model.selectTab(.changes)
  }

  @objc func showHistory(_ sender: Any?) {
    model.selectTab(.history)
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
}

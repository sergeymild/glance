import AppKit
import SwiftUI

@main
struct GlanceApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  @State private var model = RepoModel()

  var body: some Scene {
    Window("Glance", id: "main") {
      ContentView(model: model)
        .task { model.start() }
        .onOpenURL { model.open(url: $0) }
    }
    .defaultSize(width: 1440, height: 900)
    .commands {
      CommandGroup(replacing: .newItem) {
        Button("Open…") { model.showOpenPanel() }
          .keyboardShortcut("o")
        Button("Switch Repository…") { model.togglePicker() }
          .keyboardShortcut("t")
        Divider()
        Button("Import from GitHub Desktop") { model.importFromDesktop() }
      }
      CommandGroup(before: .sidebar) {
        Button("Changes") { model.selectTab(.changes) }
          .keyboardShortcut("1")
        Button("History") { model.selectTab(.history) }
          .keyboardShortcut("2")
        Button("Show Branches") { model.git.toggleBranches() }
          .keyboardShortcut("b")
          .disabled(model.repo == nil)
        Divider()
      }
      CommandMenu("Repository") {
        Button("Push") { model.git.run(.push) }
          .keyboardShortcut("p")
          .disabled(!model.git.canSync)
        Button("Pull") { model.git.run(.pull) }
          .keyboardShortcut("p", modifiers: [.command, .shift])
          .disabled(!model.git.canSync)
        Button("Fetch") { model.git.run(.fetch) }
          .keyboardShortcut("t", modifiers: [.command, .shift])
          .disabled(!model.git.canSync)
        Button("Refresh") { model.refresh() }
          .keyboardShortcut("r")
          .disabled(model.repo == nil)
        Divider()
        Button("Open in \(Terminal.name)") { model.openInTerminal() }
          .keyboardShortcut("`", modifiers: .control)
          .disabled(model.repo == nil)
        Button("Show in Finder") { model.showInFinder() }
          .keyboardShortcut("f", modifiers: [.command, .shift])
          .disabled(model.repo == nil)
        Button("Copy Path") { model.copyPath() }
          .disabled(model.repo == nil)
      }
    }
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationWillFinishLaunching(_ notification: Notification) {
    _ = Timing.processStart
    signal(SIGPIPE, SIG_IGN)
    Task.detached(priority: .utility) { _ = gitToolsPath() }
    NSWindow.allowsAutomaticWindowTabbing = false
    switch LaunchArgs.current.appearance {
    case "dark":
      NSApp.appearance = NSAppearance(named: .darkAqua)
    case "light":
      NSApp.appearance = NSAppearance(named: .aqua)
    default:
      break
    }
    report("core=\(coreVersion())")
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    guard LaunchArgs.current.dumpMenu else { return }
    Task {
      try? await Task.sleep(for: .seconds(2))
      MenuDump.run()
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    true
  }
}

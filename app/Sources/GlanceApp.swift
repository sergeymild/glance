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
    }
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationWillFinishLaunching(_ notification: Notification) {
    _ = Timing.processStart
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

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    true
  }
}

import AppKit
import UniformTypeIdentifiers

enum Terminal {
  static let fallback = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")

  static var app: URL {
    let types = [UTType.unixExecutable, UTType("com.apple.terminal.shell-script")].compactMap { $0 }
    return types.lazy.compactMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }.first ?? fallback
  }

  static var name: String {
    app.deletingPathExtension().lastPathComponent
  }

  static func open(_ path: String) {
    NSWorkspace.shared.open(
      [URL(fileURLWithPath: path, isDirectory: true)],
      withApplicationAt: app,
      configuration: NSWorkspace.OpenConfiguration()
    )
  }
}

@MainActor
enum MenuDump {
  static func run() {
    report("terminal=\(Terminal.app.path)")
    for item in NSApp.mainMenu?.items ?? [] {
      dump(item, depth: 0)
    }
  }

  private static func dump(_ item: NSMenuItem, depth: Int) {
    guard !item.isHidden else { return }
    let indent = String(repeating: "  ", count: depth)
    if item.isSeparatorItem {
      report("menu: \(indent)---")
      return
    }
    var line = "menu: \(indent)\(item.title)"
    let key = shortcut(item)
    if !key.isEmpty {
      line += "  \(key)"
    }
    if depth > 0, !item.isEnabled {
      line += "  (disabled)"
    }
    report(line)
    item.submenu?.update()
    for child in item.submenu?.items ?? [] {
      dump(child, depth: depth + 1)
    }
  }

  private static func shortcut(_ item: NSMenuItem) -> String {
    guard !item.keyEquivalent.isEmpty else { return "" }
    let mask = item.keyEquivalentModifierMask
    var result = ""
    if mask.contains(.control) {
      result += "⌃"
    }
    if mask.contains(.option) {
      result += "⌥"
    }
    if mask.contains(.shift) || item.keyEquivalent != item.keyEquivalent.lowercased() {
      result += "⇧"
    }
    if mask.contains(.command) {
      result += "⌘"
    }
    return result + item.keyEquivalent.uppercased()
  }
}

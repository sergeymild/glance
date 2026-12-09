import AppKit

private struct ThemeFile: Decodable {
  let id: String
  let name: String
  let appearance: String
  let colors: [String: String]
}

struct ThemeEntry {
  let id: String
  let name: String
  let dark: Bool
}

@MainActor
enum Themes {
  static let lightKey = "lightThemeID"
  static let darkKey = "darkThemeID"
  static let lightDefault = "merino-light"
  static let darkDefault = "whitby-bay"
  static let builtIn = [
    ThemeEntry(id: lightDefault, name: "Merino Light", dark: false),
    ThemeEntry(id: darkDefault, name: "Whitby Bay", dark: true)
  ]

  private static var custom: [Bool: [String: NSColor]] = [:]

  static var directory: URL {
    let base = LaunchArgs.current.supportDir.map { URL(fileURLWithPath: $0) }
      ?? URL.applicationSupportDirectory.appending(path: "Glance")
    return base.appending(path: "Themes")
  }

  static func currentID(dark: Bool) -> String {
    defaults.string(forKey: dark ? darkKey : lightKey) ?? (dark ? darkDefault : lightDefault)
  }

  static func fallbackID(dark: Bool) -> String {
    dark ? darkDefault : lightDefault
  }

  static func color(_ name: String, dark: Bool) -> NSColor? {
    custom[dark]?[name]
  }

  static func start() {
    if let id = LaunchArgs.current.themeSwitch {
      Task {
        try? await Task.sleep(for: .seconds(0.8))
        if let entry = files().first(where: { $0.1.id == id })?.1 {
          select(id, dark: entry.dark)
        }
      }
    }
    if let id = LaunchArgs.current.theme {
      use(id)
      return
    }
    for dark in [false, true] {
      apply(currentID(dark: dark), dark: dark)
    }
  }

  static func entries(dark: Bool) -> [ThemeEntry] {
    let ids = Set(builtIn.map(\.id))
    return builtIn.filter { $0.dark == dark } + files().filter { $0.1.dark == dark && !ids.contains($0.1.id) }.map(\.1)
  }

  static func select(_ id: String, dark: Bool) {
    defaults.set(id, forKey: dark ? darkKey : lightKey)
    apply(id, dark: dark)
    redraw()
  }

  static func openFolder() {
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    NSWorkspace.shared.open(directory)
  }

  private static func use(_ id: String) {
    if let file = files().first(where: { $0.1.id == id }) {
      apply(id, dark: file.1.dark)
    } else if let builtIn = builtIn.first(where: { $0.id == id }) {
      custom[builtIn.dark] = nil
    }
  }

  private static func apply(_ id: String, dark: Bool) {
    guard let file = files().first(where: { $0.1.id == id && $0.1.dark == dark }) else {
      custom[dark] = nil
      return
    }
    custom[dark] = colors(file.0.colors)
  }

  private static func files() -> [(ThemeFile, ThemeEntry)] {
    let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
    var result: [(ThemeFile, ThemeEntry)] = []
    for url in urls where url.pathExtension == "json" {
      guard
        let data = try? Data(contentsOf: url),
        let file = try? JSONDecoder().decode(ThemeFile.self, from: data)
      else { continue }
      let entry = ThemeEntry(id: file.id, name: file.name, dark: file.appearance == "dark")
      result.append((file, entry))
    }
    return result.sorted { $0.1.name < $1.1.name }
  }

  private static func colors(_ raw: [String: String]) -> [String: NSColor] {
    var result: [String: NSColor] = [:]
    for (name, value) in raw {
      guard let color = parse(value) else { continue }
      result[name] = color
    }
    return result
  }

  private static func parse(_ value: String) -> NSColor? {
    let hex = value.hasPrefix("#") ? String(value.dropFirst()) : value
    guard hex.count == 6 || hex.count == 8, let number = UInt64(hex, radix: 16) else { return nil }
    let rgb = hex.count == 8 ? number >> 8 : number
    let alpha = hex.count == 8 ? CGFloat(number & 0xFF) / 255 : 1
    return Theme.rgb(UInt32(rgb)).withAlphaComponent(alpha)
  }

  static func redraw() {
    for window in NSApp.windows {
      redraw(window.contentView)
    }
  }

  private static func redraw(_ view: NSView?) {
    guard let view else { return }
    view.viewDidChangeEffectiveAppearance()
    view.needsDisplay = true
    for child in view.subviews {
      redraw(child)
    }
  }
}

@MainActor
final class ThemeMenu: NSObject, NSMenuDelegate {
  static let shared = ThemeMenu()

  func items() -> [NSMenuItem] {
    [
      submenu("Light Theme", dark: false),
      submenu("Dark Theme", dark: true),
      NSMenuItem(title: "Open Themes Folder", action: #selector(openFolder), keyEquivalent: "").targeting(self)
    ]
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    let dark = menu.title == "Dark Theme"
    menu.removeAllItems()
    let entries = Themes.entries(dark: dark)
    let saved = Themes.currentID(dark: dark)
    let current = entries.contains { $0.id == saved } ? saved : Themes.fallbackID(dark: dark)
    for entry in entries {
      let item = NSMenuItem(title: entry.name, action: #selector(choose), keyEquivalent: "").targeting(self)
      item.representedObject = entry.id
      item.tag = dark ? 1 : 0
      item.state = entry.id == current ? .on : .off
      menu.addItem(item)
    }
  }

  @objc private func choose(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    Themes.select(id, dark: sender.tag == 1)
  }

  @objc private func openFolder(_ sender: Any?) {
    Themes.openFolder()
  }

  private func submenu(_ title: String, dark: Bool) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    let menu = NSMenu(title: title)
    menu.delegate = self
    item.submenu = menu
    return item
  }
}

private extension NSMenuItem {
  func targeting(_ target: AnyObject) -> NSMenuItem {
    self.target = target
    return self
  }
}

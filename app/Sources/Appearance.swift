import AppKit

@MainActor
enum Appearance: String, CaseIterable {
  case system
  case light
  case dark

  static let key = "appearance"

  var title: String {
    switch self {
    case .system: "System"
    case .light: "Light"
    case .dark: "Dark"
    }
  }

  var appearance: NSAppearance? {
    switch self {
    case .system: nil
    case .light: NSAppearance(named: .aqua)
    case .dark: NSAppearance(named: .darkAqua)
    }
  }

  static var saved: Appearance {
    defaults.string(forKey: key).flatMap(Appearance.init(rawValue:)) ?? .system
  }

  static var current: Appearance {
    LaunchArgs.current.appearance.flatMap(Appearance.init(rawValue:)) ?? saved
  }

  static func start() {
    NSApp.appearance = current.appearance
  }

  static func select(_ next: Appearance) {
    defaults.set(next.rawValue, forKey: key)
    report("appearance=\(next.rawValue)")
    NSApp.appearance = next.appearance
    Themes.redraw()
  }
}

@MainActor
final class AppearanceMenu: NSObject, NSMenuDelegate {
  static let shared = AppearanceMenu()
  private var selected = Appearance.current

  func item() -> NSMenuItem {
    let item = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
    let menu = NSMenu(title: "Appearance")
    menu.delegate = self
    for appearance in Appearance.allCases {
      let entry = NSMenuItem(title: appearance.title, action: #selector(choose), keyEquivalent: "")
      entry.target = self
      entry.representedObject = appearance.rawValue
      menu.addItem(entry)
    }
    menuNeedsUpdate(menu)
    item.submenu = menu
    return item
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    for entry in menu.items {
      entry.state = entry.representedObject as? String == selected.rawValue ? .on : .off
    }
  }

  @objc private func choose(_ sender: NSMenuItem) {
    guard let next = (sender.representedObject as? String).flatMap(Appearance.init(rawValue:)) else { return }
    selected = next
    Appearance.select(next)
  }
}

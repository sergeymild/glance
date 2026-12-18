import AppKit
import Observation

struct EditorScan: Sendable {
  let suggestions: [Suggestion]
  let installed: [String: EditorApp]
}

@MainActor
@Observable
final class EditorModel: NSObject {
  private(set) var root: String?
  private(set) var matching: [EditorEntry] = []
  private(set) var others: [EditorEntry] = []
  private(set) var scanned: String?
  private(set) var remembered: String?
  @ObservationIgnored private var repo: String?
  @ObservationIgnored var file: (@MainActor () -> String?)?
  @ObservationIgnored private var cache: [String: EditorScan] = [:]

  var primary: EditorEntry? {
    let all = matching + others
    if let remembered {
      if let hit = all.first(where: { $0.key == remembered }) {
        return hit
      }
      let id = remembered.split(separator: ":", maxSplits: 1).first.map(String.init)
      if let hit = all.first(where: { $0.app.id == id }) {
        return hit
      }
    }
    return matching.first ?? others.first
  }

  func sync(root: String?, repo: String?) {
    guard root != self.root || repo != self.repo else { return }
    self.root = root
    self.repo = repo
    remembered = repo.flatMap { defaults.string(forKey: Self.rememberKey($0)) }
    matching = []
    others = []
    scanned = nil
    guard let root else { return }
    if let cached = cache[root] {
      apply(cached, root: root)
    }
    let custom = defaults.stringArray(forKey: Editors.customKey) ?? []
    let delay = LaunchArgs.current.editorScanDelayMs
    Task {
      let found = await Task.detached {
        if delay > 0 {
          try? await Task.sleep(for: .milliseconds(delay))
        }
        return EditorScan(
          suggestions: ProjectScan.suggestions(root: root),
          installed: Editors.installed(custom: custom)
        )
      }.value
      guard self.root == root else { return }
      cache[root] = found
      apply(found, root: root)
    }
  }

  func open(_ entry: EditorEntry) {
    if let repo {
      defaults.set(entry.key, forKey: Self.rememberKey(repo))
    }
    remembered = entry.key
    var urls = [entry.url]
    if let url = fileURL(root: entry.root) {
      urls.append(url)
    }
    let strategy = Editors.open(urls, with: entry.app)
    report("open-editor app=\(entry.app.id) strategy=\(strategy.name) " + urls.map { "url=\(Editors.logPath($0))" }.joined(separator: " "))
  }

  private func fileURL(root: String) -> URL? {
    guard let path = file?() else { return nil }
    let url = URL(fileURLWithPath: root, isDirectory: true).appending(path: path)
    var isDir: ObjCBool = false
    guard
      FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
      !isDir.boolValue
    else {
      return nil
    }
    return url
  }

  func openPrimary() {
    guard let primary else { return }
    open(primary)
  }

  func entry(key: String) -> EditorEntry? {
    (matching + others).first { $0.key == key }
  }

  func menu() -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    fill(menu)
    return menu
  }

  func dump() {
    report("editor-menu root=\(root ?? "") scanned=\(scanned != nil) primary=\(primary?.key ?? "")")
    for entry in matching {
      report("editor-menu match id=\(itemId(entry, in: matching)) title=\(entry.title) url=\(entry.url.path)")
    }
    for entry in others {
      report("editor-menu other id=\(itemId(entry, in: others)) title=\(entry.title) url=\(entry.url.path)")
    }
  }

  private func apply(_ scan: EditorScan, root: String) {
    let installed = scan.installed
    var next: [EditorEntry] = []
    for suggestion in scan.suggestions {
      guard let app = installed[suggestion.editor] else { continue }
      let entry = EditorEntry(app: app, root: root, sub: suggestion.sub)
      if !next.contains(entry) {
        next.append(entry)
      }
    }
    let used = Set(next.map(\.app.id))
    let rest = Editors.catalog.compactMap { installed[$0.key] }
      + installed.filter { $0.key.hasPrefix("custom:") }.values.sorted { $0.name < $1.name }
    var more: [EditorEntry] = []
    for app in rest where !used.contains(app.id) && !more.contains(where: { $0.app.id == app.id }) {
      more.append(EditorEntry(app: app, root: root, sub: ""))
    }
    if next != matching {
      matching = next
    }
    if more != others {
      others = more
    }
    scanned = root
  }

  func fill(_ menu: NSMenu) {
    for entry in matching {
      menu.addItem(item(entry, in: matching))
    }
    if !matching.isEmpty, !others.isEmpty {
      menu.addItem(.separator())
    }
    for entry in others {
      menu.addItem(item(entry, in: others))
    }
    if !matching.isEmpty || !others.isEmpty {
      menu.addItem(.separator())
    }
    let other = NSMenuItem(title: "Other…", action: #selector(chooseOther), keyEquivalent: "")
    other.target = self
    other.setAccessibilityIdentifier("editor.other")
    menu.addItem(other)
  }

  private func item(_ entry: EditorEntry, in list: [EditorEntry]) -> NSMenuItem {
    let item = NSMenuItem(title: entry.title, action: #selector(pick), keyEquivalent: "")
    item.target = self
    item.representedObject = entry.key
    item.setAccessibilityIdentifier(itemId(entry, in: list))
    item.image = entry.app.icon
    item.state = entry == primary ? .on : .off
    return item
  }

  private func itemId(_ entry: EditorEntry, in list: [EditorEntry]) -> String {
    let several = list.filter { $0.app.id == entry.app.id }.count > 1
    return several ? "editor.\(entry.app.id).\(entry.sub)" : "editor.\(entry.app.id)"
  }

  @objc private func pick(_ sender: NSMenuItem) {
    guard let key = sender.representedObject as? String, let entry = entry(key: key) else { return }
    open(entry)
  }

  @objc private func chooseOther(_ sender: Any?) {
    guard root != nil else { return }
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.application]
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    guard panel.runModal() == .OK, let url = panel.url, let app = Editors.app(at: url) else { return }
    add(app)
    if let entry = (matching + others).first(where: { $0.app.id == app.id }) {
      open(entry)
    }
  }

  func add(_ app: EditorApp) {
    guard let root else { return }
    var custom = defaults.stringArray(forKey: Editors.customKey) ?? []
    if !custom.contains(app.url.path) {
      custom.append(app.url.path)
      defaults.set(custom, forKey: Editors.customKey)
      cache = [:]
    }
    if !(matching + others).contains(where: { $0.app.id == app.id }) {
      others.append(EditorEntry(app: app, root: root, sub: ""))
    }
  }

  private static func rememberKey(_ repo: String) -> String {
    "editors.last.\(repo)"
  }
}

@MainActor
final class EditorSubmenu: NSObject, NSMenuDelegate {
  static let shared = EditorSubmenu()

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    guard let delegate = NSApp.delegate as? AppDelegate, delegate.hasModel else { return }
    delegate.model.editors.fill(menu)
  }

  func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>, action: UnsafeMutablePointer<Selector?>) -> Bool {
    false
  }
}

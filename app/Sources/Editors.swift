import AppKit

enum EditorOpen: Sendable, Hashable {
  case workspace
  case jetbrains
  case xcode
  case cli(String)

  var name: String {
    switch self {
    case .workspace: "workspace"
    case .jetbrains: "jetbrains"
    case .xcode: "xcode"
    case .cli: "cli"
    }
  }
}

struct EditorSpec: Sendable {
  let key: String
  let name: String
  let ids: [String]
  var open = EditorOpen.workspace

  func app(id: String, url: URL) -> EditorApp {
    EditorApp(id: id, name: name, url: url, open: open)
  }
}

struct EditorApp: Sendable, Hashable {
  let id: String
  let name: String
  let url: URL
  var open = EditorOpen.workspace

  @MainActor
  var icon: NSImage {
    if let cached = EditorIcons.cache[id] {
      return cached
    }
    let image = NSWorkspace.shared.icon(forFile: url.path)
    image.size = NSSize(width: 16, height: 16)
    EditorIcons.cache[id] = image
    return image
  }
}

@MainActor
enum EditorIcons {
  static var cache: [String: NSImage] = [:]
}

struct EditorEntry: Sendable, Hashable {
  let app: EditorApp
  let root: String
  let sub: String

  var key: String {
    sub.isEmpty ? app.id : "\(app.id):\(sub)"
  }

  var url: URL {
    let base = URL(fileURLWithPath: root, isDirectory: true)
    return sub.isEmpty ? base : base.appending(path: sub)
  }

  var title: String {
    sub.isEmpty ? app.name : "\(app.name) — \(sub)"
  }
}

enum Editors {
  static let catalog = [
    EditorSpec(
      key: "vscode",
      name: "VS Code",
      ids: ["com.microsoft.VSCode"],
      open: .cli("Contents/Resources/app/bin/code")
    ),
    EditorSpec(
      key: "insiders",
      name: "VS Code Insiders",
      ids: ["com.microsoft.VSCodeInsiders"],
      open: .cli("Contents/Resources/app/bin/code-insiders")
    ),
    EditorSpec(
      key: "cursor",
      name: "Cursor",
      ids: ["com.todesktop.230313mzl4w4u92"],
      open: .cli("Contents/Resources/app/bin/cursor")
    ),
    EditorSpec(
      key: "zed",
      name: "Zed",
      ids: ["dev.zed.Zed"],
      open: .cli("Contents/MacOS/cli")
    ),
    EditorSpec(
      key: "sublime",
      name: "Sublime Text",
      ids: ["com.sublimetext.4"],
      open: .cli("Contents/SharedSupport/bin/subl")
    ),
    EditorSpec(
      key: "webstorm",
      name: "WebStorm",
      ids: ["com.jetbrains.WebStorm"],
      open: .jetbrains
    ),
    EditorSpec(
      key: "idea",
      name: "IntelliJ IDEA",
      ids: ["com.jetbrains.intellij", "com.jetbrains.intellij.ce"],
      open: .jetbrains
    ),
    EditorSpec(
      key: "pycharm",
      name: "PyCharm",
      ids: ["com.jetbrains.pycharm", "com.jetbrains.pycharm.ce"],
      open: .jetbrains
    ),
    EditorSpec(
      key: "rustrover",
      name: "RustRover",
      ids: ["com.jetbrains.rustrover"],
      open: .jetbrains
    ),
    EditorSpec(
      key: "goland",
      name: "GoLand",
      ids: ["com.jetbrains.goland"],
      open: .jetbrains
    ),
    EditorSpec(
      key: "android",
      name: "Android Studio",
      ids: ["com.google.android.studio"],
      open: .jetbrains
    ),
    EditorSpec(
      key: "xcode",
      name: "Xcode",
      ids: ["com.apple.dt.Xcode"],
      open: .xcode
    ),
    EditorSpec(
      key: "fleet",
      name: "Fleet",
      ids: ["com.jetbrains.fleet"]
    )
  ]

  static let customKey = "editors.custom"
  static let xcodeLaunchWait = Duration.seconds(3)

  static func installed(custom: [String]) -> [String: EditorApp] {
    var result: [String: EditorApp] = [:]
    let fake = LaunchArgs.current.fakeEditors
    let fakeDir = LaunchArgs.current.fakeEditorsDir ?? "/Applications"
    for spec in catalog {
      if let fake {
        if let id = spec.ids.first(where: fake.contains) {
          let url = URL(fileURLWithPath: fakeDir).appending(path: "\(spec.name).app")
          result[spec.key] = spec.app(id: id, url: url)
        }
        continue
      }
      for id in spec.ids {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
          result[spec.key] = spec.app(id: id, url: url)
          break
        }
      }
    }
    for path in custom {
      if let app = app(at: URL(fileURLWithPath: path)) {
        result["custom:\(app.id)"] = app
      }
    }
    return result
  }

  static func logPath(_ url: URL) -> String {
    url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path
  }

  static func open(_ urls: [URL], with app: URL) {
    Task {
      _ = await workspace(urls, with: app)
    }
  }

  static func open(_ urls: [URL], with app: EditorApp) -> EditorOpen {
    var strategy = app.open
    if case .cli(let path) = strategy, !available(app.url.appending(path: path)) {
      strategy = .workspace
    }
    let used = strategy
    Task {
      guard let error = await run(urls, with: app, strategy: used) else { return }
      await fail(app, error)
    }
    return used
  }

  static func app(at url: URL) -> EditorApp? {
    guard let bundle = Bundle(url: url) else { return nil }
    let name = url.deletingPathExtension().lastPathComponent
    let id = bundle.bundleIdentifier ?? url.path
    let open = catalog.first { $0.ids.contains(id) }?.open ?? .workspace
    return EditorApp(id: id, name: name, url: url, open: open)
  }

  private static func available(_ cli: URL) -> Bool {
    let args = LaunchArgs.current
    if args.fakeEditors != nil, args.fakeEditorsDir == nil {
      return true
    }
    return FileManager.default.isExecutableFile(atPath: cli.path)
  }

  private static func run(_ urls: [URL], with app: EditorApp, strategy: EditorOpen) async -> String? {
    switch strategy {
    case .workspace:
      return await workspace(urls, with: app.url)
    case .jetbrains:
      return await jetbrains(urls, with: app.url)
    case .xcode:
      return await xcode(urls, with: app)
    case .cli(let path):
      let cli = app.url.appending(path: path)
      if await exec(cli, urls) {
        return nil
      }
      report("open-editor-fallback app=\(app.id) from=cli")
      return await workspace(urls, with: app.url)
    }
  }

  @MainActor
  private static func fail(_ app: EditorApp, _ error: String) {
    guard !LaunchArgs.current.logOpenExternal else { return }
    let alert = NSAlert()
    alert.messageText = "Couldn't open in \(app.name)"
    alert.informativeText = error
    alert.runModal()
  }

  private static func configuration(arguments: [String] = [], newInstance: Bool = false) -> NSWorkspace.OpenConfiguration {
    let config = NSWorkspace.OpenConfiguration()
    config.arguments = arguments
    config.createsNewApplicationInstance = newInstance
    return config
  }

  private static func workspace(_ urls: [URL], with app: URL) async -> String? {
    guard !LaunchArgs.current.logOpenExternal else {
      report("open-external workspace app=\(logPath(app)) " + args(urls))
      return nil
    }
    do {
      _ = try await NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: configuration())
      return nil
    } catch {
      report("open-editor-error workspace app=\(logPath(app)) error=\(error)")
      return error.localizedDescription
    }
  }

  private static func jetbrains(_ urls: [URL], with app: URL) async -> String? {
    guard !LaunchArgs.current.logOpenExternal else {
      report("open-external jetbrains app=\(logPath(app)) new-instance=1 " + args(urls))
      return nil
    }
    do {
      let config = configuration(arguments: urls.map(\.path), newInstance: true)
      _ = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
      return nil
    } catch {
      report("open-editor-error jetbrains app=\(logPath(app)) error=\(error)")
      return error.localizedDescription
    }
  }

  private static func running(_ id: String) -> Bool {
    if let fake = LaunchArgs.current.fakeRunningEditors {
      return fake.contains(id)
    }
    return !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
  }

  private static func xcode(_ urls: [URL], with app: EditorApp) async -> String? {
    let cold = !running(app.id)
    if let error = await workspace(Array(urls.prefix(1)), with: app.url) {
      return error
    }
    guard urls.count > 1 else { return nil }
    report("open-external xcode wait=\(cold ? "cold" : "warm")")
    if cold, !LaunchArgs.current.logOpenExternal {
      try? await Task.sleep(for: xcodeLaunchWait)
    }
    return await workspace(Array(urls.dropFirst()), with: app.url)
  }

  private static func exec(_ cli: URL, _ urls: [URL]) async -> Bool {
    guard !LaunchArgs.current.logOpenExternal else {
      report("open-external cli exec=\(logPath(cli)) " + args(urls))
      return true
    }
    let process = Process()
    process.executableURL = cli
    process.arguments = urls.map(\.path)
    process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("VSCODE_") }
    return await withCheckedContinuation { done in
      process.terminationHandler = { finished in
        if finished.terminationStatus != 0 {
          report("open-editor-error cli exec=\(logPath(cli)) status=\(finished.terminationStatus)")
        }
        done.resume(returning: finished.terminationStatus == 0)
      }
      do {
        try process.run()
      } catch {
        report("open-editor-error cli exec=\(logPath(cli)) error=\(error)")
        done.resume(returning: false)
      }
    }
  }

  private static func args(_ urls: [URL]) -> String {
    urls.map { "arg=\(logPath($0))" }.joined(separator: " ")
  }
}

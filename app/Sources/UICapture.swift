import AppKit
import ApplicationServices

@MainActor
enum UICapture {
  private static var scheduled = false

  static func enable() {
    let args = LaunchArgs.current
    guard args.dumpAx != nil else { return }
    let app = AXUIElementCreateApplication(getpid())
    AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
  }

  static func schedule() {
    let args = LaunchArgs.current
    guard !scheduled, args.snapshot != nil || args.dumpAx != nil else { return }
    scheduled = true
    Task {
      try? await Task.sleep(for: .seconds(1.5))
      run(args)
    }
  }

  static func scheduleIdle() {
    let args = LaunchArgs.current
    guard args.snapshot != nil || args.dumpAx != nil else { return }
    Task {
      try? await Task.sleep(for: .seconds(2))
      schedule()
    }
  }

  private static func run(_ args: LaunchArgs) {
    let windows = NSApp.windows.filter { $0.isVisible }
    guard let main = windows.first(where: { $0.canBecomeMain }) else { return }
    let popovers = windows.filter { $0 !== main && !$0.canBecomeMain && $0.className.contains("Popover") }
    for popover in popovers {
      report("popover-window-id=\(popover.windowNumber)")
    }
    if let path = args.snapshot {
      snapshot(main, to: path)
    }
    if let path = args.dumpAx {
      var warm: [String] = []
      dump(main, depth: 0, into: &warm)
      Task {
        try? await Task.sleep(for: .seconds(1))
        write(path, [main] + popovers)
      }
    }
  }

  private static func write(_ path: String, _ windows: [NSWindow]) {
    var lines: [String] = []
    for window in windows {
      dump(window, depth: 0, into: &lines)
    }
    try? lines.joined(separator: "\n").appending("\n").write(toFile: path, atomically: true, encoding: .utf8)
    report("dump-ax=\(path)")
  }

  private static func snapshot(_ window: NSWindow, to path: String) {
    guard
      let view = window.contentView?.superview ?? window.contentView,
      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
    else { return }
    view.cacheDisplay(in: view.bounds, to: rep)
    guard let data = rep.representation(using: .png, properties: [:]) else { return }
    try? data.write(to: URL(fileURLWithPath: path))
    report("snapshot=\(path)")
  }

  private static func dump(_ element: Any, depth: Int, into lines: inout [String]) {
    guard let object = element as? NSObject else { return }
    func value(_ key: String) -> Any? {
      object.responds(to: Selector(key)) ? object.value(forKey: key) : nil
    }
    let role = value("accessibilityRole") as? String ?? "-"
    let id = value("accessibilityIdentifier") as? String ?? ""
    let label = value("accessibilityLabel") as? String ?? ""
    let f = (value("accessibilityFrame") as? NSValue)?.rectValue ?? .zero
    let frame = "\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))"
    let enabled = value("isAccessibilityEnabled") as? Bool ?? true
    let current = (value("accessibilityValue") as? String).map { " value=\($0)" } ?? ""
    let indent = String(repeating: "  ", count: depth)
    lines.append("\(indent)\(role) id=\(id) label=\(label) frame=\(frame) enabled=\(enabled)\(current)")
    for child in value("accessibilityChildren") as? [Any] ?? [] {
      dump(child, depth: depth + 1, into: &lines)
    }
  }
}

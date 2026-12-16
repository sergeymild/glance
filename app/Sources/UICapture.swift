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
    guard !scheduled, args.snapshot != nil || args.dumpAx != nil, !args.steps.contains(.capture) else { return }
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

  static func captureNow(to prefix: String? = nil) async {
    await Task.yield()
    let args = LaunchArgs.current
    let windows = NSApp.windows.filter { $0.isVisible }
    guard let main = target(in: windows) else { return }
    let popovers = windows.filter { $0 !== main && !$0.canBecomeMain && $0.className.contains("Popover") }
    let snapshotPath = prefix.map { "\($0).png" } ?? args.snapshot
    let axPath = prefix.map { "\($0).ax.txt" } ?? args.dumpAx
    for popover in popovers {
      let f = popover.frame
      let c = popover.contentView?.frame ?? .zero
      report("popover-frame=\(f.minX),\(f.minY) \(f.width)x\(f.height) content=\(c.minX),\(c.minY) \(c.width)x\(c.height)")
    }
    if let path = snapshotPath {
      snapshot(main, popovers: popovers, to: path)
    }
    if let path = axPath {
      var warm: [String] = []
      dump(main, depth: 0, into: &warm)
      try? await Task.sleep(for: .seconds(1))
      write(path, [main] + [main.attachedSheet].compactMap { $0 } + popovers)
    }
  }

  private static func target(in windows: [NSWindow]) -> NSWindow? {
    windows.first { $0 is MainWindow }
      ?? QuickEdit.target?.window.flatMap { window in windows.first { $0 === window } }
      ?? windows.first { $0.canBecomeMain }
  }

  private static func run(_ args: LaunchArgs) {
    let windows = NSApp.windows.filter { $0.isVisible }
    guard let main = target(in: windows) else { return }
    let popovers = windows.filter { $0 !== main && !$0.canBecomeMain && $0.className.contains("Popover") }
    for popover in popovers {
      report("popover-window-id=\(popover.windowNumber)")
    }
    if let path = args.snapshot {
      snapshot(main, popovers: popovers, to: path)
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

  private static func snapshot(_ window: NSWindow, popovers: [NSWindow], to path: String) {
    guard
      let view = window.contentView?.superview ?? window.contentView,
      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
    else { return }
    view.cacheDisplay(in: view.bounds, to: rep)
    if
      let sheet = window.attachedSheet,
      let sheetView = sheet.contentView?.superview ?? sheet.contentView,
      let sheetRep = sheetView.bitmapImageRepForCachingDisplay(in: sheetView.bounds),
      let context = NSGraphicsContext(bitmapImageRep: rep)
    {
      sheetView.cacheDisplay(in: sheetView.bounds, to: sheetRep)
      let origin = NSPoint(x: sheet.frame.minX - window.frame.minX, y: sheet.frame.minY - window.frame.minY)
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = context
      let rect = NSRect(origin: origin, size: sheetView.bounds.size)
      sheet.effectiveAppearance.performAsCurrentDrawingAppearance {
        NSColor.windowBackgroundColor.setFill()
        rect.fill()
      }
      sheetRep.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
      NSGraphicsContext.restoreGraphicsState()
    }
    for popover in popovers {
      draw(popover, over: window, into: rep)
    }
    guard let data = rep.representation(using: .png, properties: [:]) else { return }
    try? data.write(to: URL(fileURLWithPath: path))
    report("snapshot=\(path)")
  }

  private static func draw(_ popover: NSWindow, over window: NSWindow, into rep: NSBitmapImageRep) {
    guard
      let view = popover.contentView,
      let popRep = view.bitmapImageRepForCachingDisplay(in: view.bounds),
      let context = NSGraphicsContext(bitmapImageRep: rep)
    else { return }
    view.cacheDisplay(in: view.bounds, to: popRep)
    let origin = NSPoint(x: popover.frame.minX - window.frame.minX, y: popover.frame.minY - window.frame.minY)
    let rect = NSRect(origin: origin, size: view.bounds.size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    popover.effectiveAppearance.performAsCurrentDrawingAppearance {
      NSColor.windowBackgroundColor.setFill()
      rect.fill()
    }
    popRep.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
    NSGraphicsContext.restoreGraphicsState()
  }

  private static let legacyNames = [
    "accessibilityRole": "AXRole",
    "accessibilityIdentifier": "AXIdentifier",
    "accessibilityLabel": "AXDescription",
    "accessibilityValue": "AXValue",
    "accessibilityChildren": "AXChildren",
  ]

  private static func dump(_ element: Any, depth: Int, into lines: inout [String]) {
    guard let object = element as? NSObject else { return }
    func value(_ key: String) -> Any? {
      if object.responds(to: Selector(key)) {
        return object.value(forKey: key)
      }
      let legacy = NSSelectorFromString("accessibilityAttributeValue:")
      guard let name = legacyNames[key], object.responds(to: legacy) else { return nil }
      return object.perform(legacy, with: name)?.takeUnretainedValue()
    }
    let role = value("accessibilityRole") as? String ?? "-"
    let id = value("accessibilityIdentifier") as? String ?? ""
    let label = value("accessibilityLabel") as? String ?? ""
    let f = (value("accessibilityFrame") as? NSValue)?.rectValue ?? .zero
    let frame = "\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))"
    let enabled = value("isAccessibilityEnabled") as? Bool ?? true
    let raw = value("accessibilityValue")
    let text = (raw as? String) ?? (raw as? NSNumber)?.stringValue
    let current = text.map { " value=\($0.replacingOccurrences(of: "\n", with: "\\n"))" } ?? ""
    let help = (value("accessibilityHelp") as? String).flatMap { $0.isEmpty ? nil : " help=\($0)" } ?? ""
    let selected = (object as? NSTableView).map { " selectedRow=\($0.selectedRow)" } ?? ""
    let indent = String(repeating: "  ", count: depth)
    lines.append("\(indent)\(role) id=\(id) label=\(label) frame=\(frame) enabled=\(enabled)\(current)\(help)\(selected)")
    for child in value("accessibilityChildren") as? [Any] ?? [] {
      dump(child, depth: depth + 1, into: &lines)
    }
  }
}

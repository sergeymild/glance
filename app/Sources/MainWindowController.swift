import AppKit

@MainActor
final class MainWindow: NSWindow {
  private let toggle = IconButton(symbol: "sidebar.left", label: "Toggle Sidebar", id: "sidebar.toggle")

  func attachToggle(target: AnyObject) {
    toggle.target = target
    toggle.action = #selector(NSSplitViewController.toggleSidebar(_:))
    standardWindowButton(.closeButton)?.superview?.addSubview(toggle)
    placeControls()
  }

  override func layoutIfNeeded() {
    super.layoutIfNeeded()
    placeControls()
  }

  func placeControls() {
    let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
    guard
      let close = standardWindowButton(.closeButton),
      let bar = close.superview,
      let container = bar.superview,
      !styleMask.contains(.fullScreen)
    else { return }
    let height = Metrics.titlebarHeight
    let frame = NSRect(x: 0, y: self.frame.height - height, width: self.frame.width, height: height)
    if container.frame != frame {
      container.frame = frame
      bar.frame = container.bounds
    }
    let top = { (centerY: CGFloat, size: CGFloat) -> CGFloat in
      bar.isFlipped ? centerY - size / 2 : height - centerY - size / 2
    }
    for (index, type) in buttons.enumerated() {
      guard let button = standardWindowButton(type) else { continue }
      let size = button.frame.size
      button.setFrameOrigin(
        NSPoint(
          x: Metrics.lightsLeft + Metrics.lightsStep * CGFloat(index) + 6 - size.width / 2,
          y: top(Metrics.lightsCenterY, size.height)
        )
      )
    }
    let y = bar.isFlipped ? Metrics.toggleY : height - Metrics.toggleY - Metrics.toggleHeight
    toggle.frame = NSRect(x: Metrics.toggleX, y: y, width: Metrics.toggleWidth, height: Metrics.toggleHeight)
  }
}

@MainActor
private final class LeaveState {
  var synchronous = true
  var ready = false
}

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
  private let model: RepoModel
  private let split: RootSplitController
  private var reported = false

  var sidebarCollapsed: Bool {
    split.collapsed
  }

  init(model: RepoModel) {
    self.model = model
    let split = RootSplitController(model: model)
    self.split = split
    let window = MainWindow(
      contentRect: NSRect(x: 0, y: 0, width: Metrics.windowWidth, height: Metrics.windowHeight),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    window.contentViewController = split
    window.title = "Glance"
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isReleasedWhenClosed = false
    if LaunchArgs.current.quiet {
      window.isRestorable = false
      window.level = Self.quietLevel
      window.collectionBehavior = [.stationary, .ignoresCycle, .canJoinAllSpaces]
      window.setContentSize(Self.quietSize)
      window.center()
    } else {
      window.setContentSize(NSSize(width: Metrics.windowWidth, height: Metrics.windowHeight))
      window.center()
      window.setFrameAutosaveName("main")
    }
    window.attachToggle(target: split)
    super.init(window: window)
    window.delegate = self
  }

  required init?(coder: NSCoder) {
    nil
  }

  var commitFilesCollapsed: Bool {
    split.commitFilesCollapsed
  }

  func toggleSidebar() {
    split.toggleSidebar(nil)
  }

  func toggleCommitFiles() {
    split.toggleCommitFiles()
  }

  func settleEdits(_ reason: String, done: @escaping @MainActor (Bool) -> Void) -> Bool {
    let state = LeaveState()
    model.changes.requestLeave(reason) {
      if state.synchronous {
        state.ready = true
      } else {
        done(true)
      }
    } cancelled: {
      done(false)
    }
    state.synchronous = false
    return state.ready
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    settleEdits("close") { [weak sender] proceed in
      if proceed {
        sender?.close()
      }
    }
  }

  func windowWillClose(_ notification: Notification) {
    model.review.flush()
    model.review.setShown(false)
    model.changes.stop()
  }

  func windowDidResize(_ notification: Notification) {
    (window as? MainWindow)?.placeControls()
  }

  func windowDidExitFullScreen(_ notification: Notification) {
    (window as? MainWindow)?.placeControls()
  }

  private static let quietSize = NSSize(width: 1200, height: 800)
  static let quietLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)

  func show() {
    guard let window else { return }
    if LaunchArgs.current.quiet {
      window.orderBack(nil)
    } else {
      window.makeKeyAndOrderFront(nil)
    }
    guard !reported else { return }
    reported = true
    DispatchQueue.main.async {
      report("window-id=\(window.windowNumber)")
      Highlighting.warmUp()
    }
  }
}

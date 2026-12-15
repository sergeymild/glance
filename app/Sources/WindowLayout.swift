import AppKit

@MainActor
enum Motion {
  static let duration: TimeInterval = 0.2

  static var reduced: Bool {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }
}

@MainActor
final class Tween: NSObject {
  private var link: CADisplayLink?
  private let begin = CACurrentMediaTime()
  private let frame: (CGFloat) -> Void
  private let done: () -> Void

  init(view: NSView, frame: @escaping (CGFloat) -> Void, done: @escaping () -> Void) {
    self.frame = frame
    self.done = done
    super.init()
    let link = view.displayLink(target: self, selector: #selector(tick))
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  func cancel() {
    link?.invalidate()
    link = nil
  }

  @objc private func tick(_ link: CADisplayLink) {
    let t = min(1, (CACurrentMediaTime() - begin) / Motion.duration)
    let eased = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
    frame(CGFloat(eased))
    if t >= 1 {
      cancel()
      done()
    }
  }
}

@MainActor
final class SidebarSplitView: NSSplitView {
  override var dividerThickness: CGFloat {
    0
  }

  override func drawDivider(in rect: NSRect) {}

  var onCollapse: (() -> Void)?

  var gap: NSRect {
    guard arrangedSubviews.count > 1, !arrangedSubviews[0].isHidden, arrangedSubviews[0].frame.width > 0 else { return .zero }
    return NSRect(x: arrangedSubviews[1].frame.minX, y: 0, width: Metrics.cardInset, height: bounds.height)
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    let local = convert(point, from: superview)
    if gap.contains(local) {
      return self
    }
    return super.hitTest(point)
  }

  override func mouseDown(with event: NSEvent) {
    guard gap.contains(convert(event.locationInWindow, from: nil)), let window else {
      super.mouseDown(with: event)
      return
    }
    let start = event.locationInWindow.x
    let width = arrangedSubviews[0].frame.width
    NSCursor.resizeLeftRight.push()
    defer { NSCursor.pop() }
    while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
      if next.type == .leftMouseUp {
        break
      }
      let target = width + next.locationInWindow.x - start
      if target < Metrics.sidebarMin / 2 {
        onCollapse?()
        break
      }
      setPosition(target, ofDividerAt: 0)
    }
  }

  override func resetCursorRects() {
    super.resetCursorRects()
    if !gap.isEmpty {
      addCursorRect(gap, cursor: .resizeLeftRight)
    }
  }

  override func layout() {
    super.layout()
    window?.invalidateCursorRects(for: self)
  }

  override func accessibilityChildren() -> [Any]? {
    let children = super.accessibilityChildren()
    tagSplitters(children, id: "sidebar.divider")
    return children
  }
}

extension NSSplitView {
  func tagSplitters(_ children: [Any]?, id: String) {
    for case let child as NSAccessibilityProtocol in children ?? [] {
      if child.accessibilityRole() == .splitter {
        child.setAccessibilityIdentifier(id)
      }
    }
  }
}

@MainActor
final class RootSplitController: NSSplitViewController {
  private let sidebar: SidebarController
  private let content: ContentController
  private let sidebarItem: NSSplitViewItem
  private var positioned = false

  var collapsed: Bool {
    sidebarItem.isCollapsed
  }

  var commitFilesCollapsed: Bool {
    content.commitFilesCollapsed
  }

  func toggleCommitFiles() {
    content.toggleCommitFiles()
  }

  override func toggleSidebar(_ sender: Any?) {
    let next = !sidebarItem.isCollapsed
    guard !Motion.reduced else {
      sidebarItem.isCollapsed = next
      return
    }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Motion.duration
      context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      context.allowsImplicitAnimation = true
      content.collapsed = next
      sidebarItem.animator().isCollapsed = next
    }
  }

  init(model: RepoModel) {
    sidebar = SidebarController(model: model)
    content = ContentController(model: model)
    sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
    super.init(nibName: nil, bundle: nil)
    let split = SidebarSplitView()
    split.isVertical = true
    split.dividerStyle = .thin
    splitView = split
    split.onCollapse = { [weak self] in self?.sidebarItem.animator().isCollapsed = true }
    sidebarItem.minimumThickness = Metrics.sidebarMin
    sidebarItem.maximumThickness = Metrics.sidebarMax
    sidebarItem.canCollapse = true
    sidebarItem.allowsFullHeightLayout = true
    addSplitViewItem(sidebarItem)
    let contentItem = NSSplitViewItem(viewController: content)
    contentItem.allowsFullHeightLayout = true
    addSplitViewItem(contentItem)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func viewDidLayout() {
    super.viewDidLayout()
    if !positioned, splitView.bounds.width > 0 {
      restore()
    }
    content.collapsed = sidebarItem.isCollapsed
  }

  override func splitViewDidResizeSubviews(_ notification: Notification) {
    super.splitViewDidResizeSubviews(notification)
    guard positioned else { return }
    defaults.set(sidebarItem.isCollapsed, forKey: Self.collapsedKey)
    let width = sidebar.view.frame.width
    if !sidebarItem.isCollapsed, width >= Metrics.sidebarMin {
      defaults.set(Double(width), forKey: Self.widthKey)
    }
  }

  private func restore() {
    let saved = defaults.double(forKey: Self.widthKey)
    let width = saved > 0 ? min(max(saved, Metrics.sidebarMin), Metrics.sidebarMax) : Metrics.sidebarWidth
    splitView.setPosition(width, ofDividerAt: 0)
    if defaults.bool(forKey: Self.collapsedKey) || LaunchArgs.current.collapse == "sidebar" {
      sidebarItem.isCollapsed = true
    }
    positioned = true
  }

  private static let widthKey = "sidebarWidth"
  private static let collapsedKey = "sidebarCollapsed"
}

@MainActor
final class ContentController: NSViewController {
  private let model: RepoModel
  private var headerLeading: NSLayoutConstraint?
  private var body: NSView?
  private var history: HistoryDetail?
  private var review: ReviewDetail?
  private var focusedAt: ContinuousClock.Instant?

  var commitFilesCollapsed: Bool {
    history?.collapsed ?? HistoryDetail.initialCollapsed
  }

  var collapsed = false {
    didSet {
      guard collapsed != oldValue else { return }
      let inset = collapsed ? Metrics.collapsedHeaderInset : 0
      if NSAnimationContext.current.allowsImplicitAnimation {
        headerLeading?.animator().constant = inset
      } else {
        headerLeading?.constant = inset
      }
    }
  }

  init(model: RepoModel) {
    self.model = model
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func loadView() {
    let effect = Backdrop()
    let card = CardView()
    effect.addSubview(card)
    let header = CardHeader(model: model)
    let hair = HairView()
    let bodyController = CardBodyController(model: model)
    addChild(bodyController)
    let body = bodyController.view
    let notice = NoticeView(model: model)
    self.body = body
    card.onDrop = { [model] urls in model.drop(urls) }
    card.content.addSubview(body)
    card.content.addSubview(header)
    card.content.addSubview(hair)
    card.content.addSubview(notice)
    let inset = Metrics.cardInset
    let headerLeading = header.leadingAnchor.constraint(
      equalTo: card.content.leadingAnchor,
      constant: collapsed ? Metrics.collapsedHeaderInset : 0
    )
    self.headerLeading = headerLeading
    NSLayoutConstraint.activate([
      card.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: inset),
      card.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -inset),
      card.topAnchor.constraint(equalTo: effect.topAnchor, constant: inset),
      card.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -inset),
      headerLeading,
      header.trailingAnchor.constraint(equalTo: card.content.trailingAnchor),
      header.topAnchor.constraint(equalTo: card.content.topAnchor),
      header.heightAnchor.constraint(equalToConstant: Metrics.headerHeight),
      hair.leadingAnchor.constraint(equalTo: card.content.leadingAnchor),
      hair.trailingAnchor.constraint(equalTo: card.content.trailingAnchor),
      hair.topAnchor.constraint(equalTo: header.bottomAnchor),
      hair.heightAnchor.constraint(equalToConstant: Metrics.cardBorder),
      body.leadingAnchor.constraint(equalTo: card.content.leadingAnchor),
      body.trailingAnchor.constraint(equalTo: card.content.trailingAnchor),
      body.topAnchor.constraint(equalTo: hair.bottomAnchor),
      body.bottomAnchor.constraint(equalTo: card.content.bottomAnchor),
      notice.leadingAnchor.constraint(equalTo: body.leadingAnchor),
      notice.trailingAnchor.constraint(equalTo: body.trailingAnchor),
      notice.topAnchor.constraint(equalTo: body.topAnchor),
      notice.bottomAnchor.constraint(equalTo: body.bottomAnchor)
    ])
    view = effect
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    if LaunchArgs.current.tab == .history {
      showHistory()
    }
    if LaunchArgs.current.tab == .review {
      showReview()
    }
    observe { [weak self] in self?.syncHistory() }
    observe { [weak self] in self?.syncTitle() }
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(windowBecameKey),
      name: NSWindow.didBecomeKeyNotification,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(appBecameActive),
      name: NSApplication.didBecomeActiveNotification,
      object: nil
    )
  }

  @objc private func appBecameActive(_ notification: Notification) {
    let active = NSApp.mainWindow ?? NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible)
    guard let window = view.window, window === active else { return }
    focused()
  }

  @objc private func windowBecameKey(_ notification: Notification) {
    guard let window = notification.object as? NSWindow, window === view.window, window.canBecomeMain else { return }
    focused()
  }

  private func focused() {
    if let focusedAt, ContinuousClock.now - focusedAt < .milliseconds(500) {
      return
    }
    focusedAt = .now
    model.refreshOnFocus()
  }

  func toggleCommitFiles() {
    history?.toggleFiles()
  }

  private func syncHistory() {
    if model.tab == .history {
      showHistory()
    }
    history?.view.isHidden = !(model.tab == .history && model.detail != nil)
    if model.tab == .review {
      showReview()
    }
    review?.view.isHidden = model.tab != .review || model.repo == nil
  }

  private func showReview() {
    guard review == nil, let body else { return }
    let next = ReviewDetail(model: model)
    addChild(next)
    let host = next.view
    host.isHidden = true
    body.superview?.addSubview(host, positioned: .above, relativeTo: body)
    NSLayoutConstraint.activate([
      host.leadingAnchor.constraint(equalTo: body.leadingAnchor),
      host.trailingAnchor.constraint(equalTo: body.trailingAnchor),
      host.topAnchor.constraint(equalTo: body.topAnchor),
      host.bottomAnchor.constraint(equalTo: body.bottomAnchor)
    ])
    review = next
  }

  private func showHistory() {
    guard history == nil, let body else { return }
    let next = HistoryDetail(model: model)
    addChild(next)
    let host = next.view
    host.isHidden = true
    body.superview?.addSubview(host, positioned: .above, relativeTo: body)
    NSLayoutConstraint.activate([
      host.leadingAnchor.constraint(equalTo: body.leadingAnchor),
      host.trailingAnchor.constraint(equalTo: body.trailingAnchor),
      host.topAnchor.constraint(equalTo: body.topAnchor),
      host.bottomAnchor.constraint(equalTo: body.bottomAnchor)
    ])
    history = next
  }

  override func viewDidAppear() {
    super.viewDidAppear()
    syncTitle()
  }

  private func syncTitle() {
    let name = model.name
    view.window?.title = name.isEmpty ? "Glance" : name
  }
}

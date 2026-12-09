import AppKit

@MainActor
final class MarkRow: NSView {
  private let onClick: () -> Void
  private let hoverable: Bool
  private let current: Bool
  private var hovering = false {
    didSet {
      needsDisplay = true
    }
  }

  static let height: CGFloat = 30

  init(
    id: String,
    label: String,
    value: String,
    current: Bool,
    hoverable: Bool,
    tooltip: String?,
    views: [NSView],
    onClick: @escaping () -> Void
  ) {
    self.onClick = onClick
    self.hoverable = hoverable
    self.current = current
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    toolTip = tooltip
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityEnabled(true)
    setAccessibilityIdentifier(id)
    setAccessibilityLabel(label)
    setAccessibilityValue(value)
    setAccessibilitySelected(current)

    let check = NSImageView()
    check.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
    check.contentTintColor = Theme.accent
    check.alphaValue = current ? 1 : 0
    check.setAccessibilityElement(false)
    check.widthAnchor.constraint(equalToConstant: 16).isActive = true
    let stack = NSStackView(views: [check] + views)
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = 6
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: Self.height),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor)
    ])
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError()
  }

  override func draw(_ dirtyRect: NSRect) {
    guard hovering, hoverable else { return }
    Theme.rowHover.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
  }

  override func mouseEntered(with event: NSEvent) {
    hovering = true
  }

  override func mouseExited(with event: NSEvent) {
    hovering = false
  }

  override func mouseUp(with event: NSEvent) {
    guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    onClick()
  }

  override func accessibilityPerformPress() -> Bool {
    onClick()
    return true
  }

  static func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = Theme.text) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.lineBreakMode = .byTruncatingMiddle
    field.setAccessibilityElement(false)
    return field
  }
}

@MainActor
class MarkListController: NSViewController {
  private let width: CGFloat
  private let maxHeight: CGFloat
  private let listId: String
  private let stack = NSStackView()
  private let scroll = NSScrollView()

  init(width: CGFloat, maxHeight: CGFloat, listId: String) {
    self.width = width
    self.maxHeight = maxHeight
    self.listId = listId
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError()
  }

  override func loadView() {
    let root = PopoverView(frame: NSRect(x: 0, y: 0, width: width, height: 60))
    root.setAccessibilityIdentifier(listId)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 0
    stack.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
    stack.translatesAutoresizingMaskIntoConstraints = false
    let document = FlippedView()
    document.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(stack)
    scroll.documentView = document
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.verticalScrollElasticity = .none
    scroll.frame = root.bounds
    scroll.autoresizingMask = [.width, .height]
    root.addSubview(scroll)
    NSLayoutConstraint.activate([
      document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
      document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
      document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
      stack.topAnchor.constraint(equalTo: document.topAnchor),
      stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
      stack.bottomAnchor.constraint(equalTo: document.bottomAnchor)
    ])
    view = root
    preferredContentSize = root.frame.size
  }

  func show(_ rows: [MarkRow]) {
    for old in stack.arrangedSubviews {
      stack.removeArrangedSubview(old)
      old.removeFromSuperview()
    }
    for row in rows {
      stack.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -12).isActive = true
    }
    let height = min(CGFloat(rows.count) * MarkRow.height + 12, maxHeight)
    preferredContentSize = NSSize(width: width, height: height)
  }
}

private final class FlippedView: NSView {
  override var isFlipped: Bool {
    true
  }
}

@MainActor
final class WorktreeListController: MarkListController {
  private let git: GitModel

  init(git: GitModel) {
    self.git = git
    super.init(width: 480, maxHeight: 440, listId: "worktrees.list")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError()
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    observe { [weak self] in
      self?.reload()
    }
  }

  private func reload() {
    show(git.worktrees.map { row($0) })
  }

  private func row(_ worktree: WorktreeInfo) -> MarkRow {
    let name = (worktree.path as NSString).lastPathComponent
    let shortPath = RepositoryList.shorten(worktree.path)
    let branch = worktree.branch ?? String(worktree.headSha.prefix(9))
    let prunable = worktree.isPrunable
    let title = MarkRow.label(name, weight: .semibold, color: prunable ? Theme.faint : Theme.text)
    title.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    let path = MarkRow.label(shortPath, size: 12, color: Theme.muted)
    path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    path.setContentHuggingPriority(.defaultLow, for: .horizontal)
    var views: [NSView] = [title, path]
    if worktree.isLocked {
      let lock = NSImageView()
      lock.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 10, weight: .regular))
      lock.contentTintColor = Theme.muted
      lock.toolTip = "Locked"
      lock.setAccessibilityElement(false)
      lock.setContentHuggingPriority(.required, for: .horizontal)
      views.append(lock)
    }
    if prunable {
      let warning = NSImageView()
      warning.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 11, weight: .regular))
      warning.contentTintColor = Theme.muted
      warning.setAccessibilityElement(false)
      let missing = MarkRow.label("Missing", size: 12, color: Theme.muted)
      missing.setContentCompressionResistancePriority(.required, for: .horizontal)
      views += [warning, missing]
    }
    let branchLabel = MarkRow.label(branch, size: 12, color: Theme.muted)
    branchLabel.alignment = .right
    branchLabel.setContentCompressionResistancePriority(.defaultHigh - 1, for: .horizontal)
    branchLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 160).isActive = true
    views.append(branchLabel)
    return MarkRow(
      id: "worktrees.row",
      label: "\(name), \(shortPath), \(branch)",
      value: "",
      current: worktree.isCurrent,
      hoverable: !prunable,
      tooltip: nil,
      views: views,
      onClick: { [git] in git.open(worktree) }
    )
  }
}

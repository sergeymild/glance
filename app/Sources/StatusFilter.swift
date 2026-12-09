import AppKit

enum StatusKind: Int, CaseIterable, Hashable, Sendable {
  case new
  case modified
  case deleted
  case renamed
  case copied
  case untracked

  static let committed: [StatusKind] = [.new, .modified, .deleted, .renamed, .copied]

  var label: String {
    switch self {
    case .new: "New files"
    case .modified: "Modified files"
    case .deleted: "Deleted files"
    case .renamed: "Renamed files"
    case .copied: "Copied files"
    case .untracked: "Untracked files"
    }
  }

  static func named(_ name: String) -> StatusKind? {
    allCases.first { "\($0)" == name }
  }

  init(_ status: FileStatus) {
    switch status {
    case .added: self = .new
    case .modified, .typeChanged: self = .modified
    case .deleted: self = .deleted
    case .renamed: self = .renamed
    case .copied: self = .copied
    }
  }

  init?(_ status: WorkingStatus) {
    switch status {
    case .new: self = .new
    case .modified, .typeChanged: self = .modified
    case .deleted: self = .deleted
    case .renamed: self = .renamed
    case .copied: self = .copied
    case .untracked: self = .untracked
    case .conflicted: return nil
    }
  }
}

typealias StatusFilter = Set<StatusKind>

@MainActor
extension Set where Element == StatusKind {
  var mask: Int {
    reduce(0) { $0 | 1 << $1.rawValue }
  }

  func apply<Item: FileItem>(_ files: [Item]) -> [Item] {
    guard !isEmpty else { return files }
    return files.filter { file in
      file.kind.map(contains) ?? true
    }
  }

  func toggled(_ kind: StatusKind) -> StatusFilter {
    var next = self
    if next.remove(kind) == nil {
      next.insert(kind)
    }
    return next
  }

  static func counts<Item: FileItem>(_ files: [Item]) -> [StatusKind: Int] {
    var counts: [StatusKind: Int] = [:]
    for file in files {
      guard let kind = file.kind else { continue }
      counts[kind, default: 0] += 1
    }
    return counts
  }
}

func changedFilesTitle(total: Int, visible: Int, filter: StatusFilter, loaded: Bool) -> String {
  guard loaded else { return "" }
  let noun = total == 1 ? "file" : "files"
  return filter.isEmpty ? "\(total) changed \(noun)" : "\(visible) of \(total) changed \(noun)"
}

@MainActor
extension StatusKind {
  var badge: StatusBadge {
    switch self {
    case .new: StatusBadge(WorkingStatus.new)
    case .modified: StatusBadge(WorkingStatus.modified)
    case .deleted: StatusBadge(WorkingStatus.deleted)
    case .renamed: StatusBadge(WorkingStatus.renamed)
    case .copied: StatusBadge(WorkingStatus.copied)
    case .untracked: StatusBadge(WorkingStatus.untracked)
    }
  }
}

@MainActor
final class FilterPopoverController: NSViewController {
  static let width: CGFloat = 244
  private static let rowHeight: CGFloat = 30
  private static let inset: CGFloat = 8
  private static let captionHeight: CGFloat = 26

  private let kinds: [StatusKind]
  private let onChange: @MainActor (StatusFilter) -> Void
  private let onClose: @MainActor () -> Void
  private var counts: [StatusKind: Int]
  private var filter: StatusFilter
  private let caption = NSTextField(labelWithString: "Filter Options")
  private var rows: [StatusKind: FilterRow] = [:]
  private let clear = FilterRow()
  private let root = FilterRoot()

  init(
    kinds: [StatusKind],
    counts: [StatusKind: Int],
    filter: StatusFilter,
    onChange: @escaping @MainActor (StatusFilter) -> Void,
    onClose: @escaping @MainActor () -> Void
  ) {
    self.kinds = kinds
    self.counts = counts
    self.filter = filter
    self.onChange = onChange
    self.onClose = onClose
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    nil
  }

  static func size(kinds: Int, active: Bool) -> NSSize {
    let clearHeight = active ? rowHeight + 4 : 0
    let height = inset + captionHeight + CGFloat(kinds) * rowHeight + clearHeight + inset
    return NSSize(width: width, height: height)
  }

  override func loadView() {
    root.setAccessibilityIdentifier("filter.popover")
    root.setAccessibilityRole(.group)
    caption.font = .systemFont(ofSize: 12)
    caption.textColor = Theme.muted
    root.addSubview(caption)
    for kind in kinds {
      let row = FilterRow()
      row.kind = .check(kind)
      row.identifier = NSUserInterfaceItemIdentifier("filter.\(kind)")
      row.setAccessibilityIdentifier("filter.\(kind)")
      row.onPress = { [weak self] in
        guard let self else { return }
        onChange(filter.toggled(kind))
      }
      rows[kind] = row
      root.addSubview(row)
    }
    clear.kind = .clear
    clear.setAccessibilityIdentifier("filter.clear")
    clear.onPress = { [weak self] in
      self?.onChange([])
      self?.onClose()
    }
    root.addSubview(clear)
    view = root
    refresh()
  }

  func update(counts: [StatusKind: Int], filter: StatusFilter) {
    self.counts = counts
    self.filter = filter
    refresh()
  }

  private func refresh() {
    guard isViewLoaded else { return }
    let size = Self.size(kinds: kinds.count, active: !filter.isEmpty)
    preferredContentSize = size
    root.frame = NSRect(origin: .zero, size: size)
    let width = size.width - Self.inset * 2
    caption.frame = NSRect(x: Self.inset + 6, y: Self.inset + 4, width: width - 12, height: 16)
    var y = Self.inset + Self.captionHeight
    for kind in kinds {
      let count = counts[kind] ?? 0
      let on = filter.contains(kind)
      let row = rows[kind]
      row?.frame = NSRect(x: Self.inset, y: y, width: width, height: Self.rowHeight)
      row?.state = FilterRowState(on: on, count: count, enabled: count > 0 || on)
      y += Self.rowHeight
    }
    clear.isHidden = filter.isEmpty
    clear.frame = NSRect(x: Self.inset, y: y + 4, width: width, height: Self.rowHeight)
    clear.state = FilterRowState(on: false, count: 0, enabled: true)
  }
}

private final class FilterRoot: PopoverView {
  override var isFlipped: Bool {
    true
  }

  override func isAccessibilityElement() -> Bool {
    true
  }
}

struct FilterRowState: Equatable {
  var on: Bool
  var count: Int
  var enabled: Bool
}

@MainActor
private final class FilterRow: NSView {
  enum Kind {
    case check(StatusKind)
    case clear
  }

  var kind = Kind.clear {
    didSet { configure() }
  }
  var state = FilterRowState(on: false, count: 0, enabled: true) {
    didSet {
      configure()
      needsDisplay = true
    }
  }
  var onPress: @MainActor () -> Void = {}
  private var hovered = false {
    didSet { needsDisplay = true }
  }
  private var area: NSTrackingArea?

  override var isFlipped: Bool {
    true
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  override func isAccessibilityElement() -> Bool {
    true
  }

  override func accessibilityPerformPress() -> Bool {
    press()
    return true
  }

  private var title: String {
    switch kind {
    case .check(let kind): kind.label
    case .clear: "Clear filters"
    }
  }

  private func configure() {
    switch kind {
    case .check:
      setAccessibilityRole(.checkBox)
      setAccessibilityValue(state.on ? 1 : 0)
      setAccessibilityLabel("\(title) (\(state.count))")
    case .clear:
      setAccessibilityRole(.button)
      setAccessibilityLabel(title)
    }
    setAccessibilityEnabled(state.enabled)
  }

  private func press() {
    guard state.enabled else { return }
    onPress()
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let area {
      removeTrackingArea(area)
    }
    let next = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self
    )
    addTrackingArea(next)
    area = next
  }

  override func mouseEntered(with event: NSEvent) {
    hovered = true
  }

  override func mouseExited(with event: NSEvent) {
    hovered = false
  }

  override func mouseUp(with event: NSEvent) {
    guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    press()
  }

  override func draw(_ dirtyRect: NSRect) {
    if hovered && state.enabled {
      Theme.rowHover.setFill()
      NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
    }
    let alpha: CGFloat = state.enabled ? 1 : 0.45
    switch kind {
    case .check(let status):
      drawBox(NSRect(x: 8, y: (bounds.height - 16) / 2, width: 16, height: 16), alpha: alpha)
      status.badge.draw(in: NSRect(x: 34, y: (bounds.height - 18) / 2, width: 18, height: 18))
      drawText(status.label, at: 60, color: Theme.text.withAlphaComponent(alpha), weight: .regular)
      let count = "\(state.count)"
      let attributes = textAttributes(Theme.muted.withAlphaComponent(alpha), .regular)
      let size = (count as NSString).size(withAttributes: attributes)
      (count as NSString).draw(
        at: NSPoint(x: bounds.width - 12 - size.width, y: (bounds.height - size.height) / 2),
        withAttributes: attributes
      )
    case .clear:
      drawText(title, at: 10, color: Theme.accent, weight: .medium)
    }
  }

  private func drawBox(_ rect: NSRect, alpha: CGFloat) {
    let path = NSBezierPath(roundedRect: rect, xRadius: 4.5, yRadius: 4.5)
    if state.on {
      Theme.accent.withAlphaComponent(alpha).setFill()
      path.fill()
      let check = NSBezierPath()
      check.move(to: NSPoint(x: rect.minX + 4, y: rect.midY + 0.5))
      check.line(to: NSPoint(x: rect.minX + 7, y: rect.midY + 3.5))
      check.line(to: NSPoint(x: rect.maxX - 3.5, y: rect.midY - 3))
      check.lineWidth = 1.7
      check.lineCapStyle = .round
      check.lineJoinStyle = .round
      NSColor.white.setStroke()
      check.stroke()
    } else {
      path.lineWidth = 1
      Theme.faint.withAlphaComponent(alpha).setStroke()
      NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4).stroke()
    }
  }

  private func textAttributes(_ color: NSColor, _ weight: NSFont.Weight) -> [NSAttributedString.Key: Any] {
    [.font: NSFont.systemFont(ofSize: 13, weight: weight), .foregroundColor: color]
  }

  private func drawText(_ text: String, at x: CGFloat, color: NSColor, weight: NSFont.Weight) {
    let attributes = textAttributes(color, weight)
    let size = (text as NSString).size(withAttributes: attributes)
    (text as NSString).draw(
      at: NSPoint(x: x, y: (bounds.height - size.height) / 2),
      withAttributes: attributes
    )
  }
}

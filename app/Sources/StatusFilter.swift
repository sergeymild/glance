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

enum ReviewFlag: Int, CaseIterable, Hashable, Sendable {
  case comments
  case findings

  var label: String {
    switch self {
    case .comments: "With comments"
    case .findings: "With findings"
    }
  }

  var symbol: String {
    switch self {
    case .comments: "bubble.left"
    case .findings: "sparkles"
    }
  }

  static func named(_ name: String) -> ReviewFlag? {
    allCases.first { "\($0)" == name }
  }
}

struct ReviewFilter: Equatable, Sendable {
  var status: StatusFilter = []
  var flags: Set<ReviewFlag> = []

  var isEmpty: Bool {
    status.isEmpty && flags.isEmpty
  }

  var count: Int {
    status.count + flags.count
  }

  @MainActor
  var mask: Int {
    status.mask | flags.reduce(0) { $0 | 1 << ($1.rawValue + 16) }
  }
}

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

  private static let flagGap: CGFloat = 6

  private let kinds: [StatusKind]
  private let flags: [ReviewFlag]
  private let onChange: @MainActor (StatusFilter) -> Void
  private let onFlagChange: @MainActor (Set<ReviewFlag>) -> Void
  private let onClose: @MainActor () -> Void
  private var counts: [StatusKind: Int]
  private var filter: StatusFilter
  private var flagCounts: [ReviewFlag: Int]
  private var flagFilter: Set<ReviewFlag>
  private let caption = NSTextField(labelWithString: "Filter Options")
  private var rows: [StatusKind: FilterRow] = [:]
  private var flagRows: [ReviewFlag: FilterRow] = [:]
  private let clear = FilterRow()
  private let root = FilterRoot()

  init(
    kinds: [StatusKind],
    counts: [StatusKind: Int],
    filter: StatusFilter,
    flags: [ReviewFlag] = [],
    flagCounts: [ReviewFlag: Int] = [:],
    flagFilter: Set<ReviewFlag> = [],
    onChange: @escaping @MainActor (StatusFilter) -> Void,
    onFlagChange: @escaping @MainActor (Set<ReviewFlag>) -> Void = { _ in },
    onClose: @escaping @MainActor () -> Void
  ) {
    self.kinds = kinds
    self.flags = flags
    self.counts = counts
    self.filter = filter
    self.flagCounts = flagCounts
    self.flagFilter = flagFilter
    self.onChange = onChange
    self.onFlagChange = onFlagChange
    self.onClose = onClose
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    nil
  }

  static func size(kinds: Int, flags: Int = 0, active: Bool) -> NSSize {
    let clearHeight = active ? rowHeight + 4 : 0
    let gap = flags > 0 ? flagGap : 0
    let height = inset + captionHeight + CGFloat(kinds + flags) * rowHeight + gap + clearHeight + inset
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
    for flag in flags {
      let row = FilterRow()
      row.kind = .flag(flag)
      row.identifier = NSUserInterfaceItemIdentifier("filter.\(flag)")
      row.setAccessibilityIdentifier("filter.\(flag)")
      row.onPress = { [weak self] in
        guard let self else { return }
        var next = flagFilter
        if next.remove(flag) == nil {
          next.insert(flag)
        }
        onFlagChange(next)
      }
      flagRows[flag] = row
      root.addSubview(row)
    }
    clear.kind = .clear
    clear.setAccessibilityIdentifier("filter.clear")
    clear.onPress = { [weak self] in
      self?.onChange([])
      self?.onFlagChange([])
      self?.onClose()
    }
    root.addSubview(clear)
    view = root
    refresh()
  }

  func update(
    counts: [StatusKind: Int],
    filter: StatusFilter,
    flagCounts: [ReviewFlag: Int] = [:],
    flagFilter: Set<ReviewFlag> = []
  ) {
    self.counts = counts
    self.filter = filter
    self.flagCounts = flagCounts
    self.flagFilter = flagFilter
    refresh()
  }

  private func refresh() {
    guard isViewLoaded else { return }
    let active = !filter.isEmpty || !flagFilter.isEmpty
    let size = Self.size(kinds: kinds.count, flags: flags.count, active: active)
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
    if !flags.isEmpty {
      y += Self.flagGap
    }
    for flag in flags {
      let count = flagCounts[flag] ?? 0
      let on = flagFilter.contains(flag)
      let row = flagRows[flag]
      row?.frame = NSRect(x: Self.inset, y: y, width: width, height: Self.rowHeight)
      row?.state = FilterRowState(on: on, count: count, enabled: count > 0 || on)
      y += Self.rowHeight
    }
    clear.isHidden = !active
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
    case flag(ReviewFlag)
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
    case .flag(let flag): flag.label
    case .clear: "Clear filters"
    }
  }

  private func configure() {
    switch kind {
    case .check, .flag:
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
      drawCount(alpha: alpha)
    case .flag(let flag):
      drawBox(NSRect(x: 8, y: (bounds.height - 16) / 2, width: 16, height: 16), alpha: alpha)
      drawSymbol(flag.symbol, in: NSRect(x: 34, y: (bounds.height - 18) / 2, width: 18, height: 18), alpha: alpha)
      drawText(flag.label, at: 60, color: Theme.text.withAlphaComponent(alpha), weight: .regular)
      drawCount(alpha: alpha)
    case .clear:
      drawText(title, at: 10, color: Theme.accent, weight: .medium)
    }
  }

  private func drawCount(alpha: CGFloat) {
    let count = "\(state.count)"
    let attributes = textAttributes(Theme.muted.withAlphaComponent(alpha), .regular)
    let size = (count as NSString).size(withAttributes: attributes)
    (count as NSString).draw(
      at: NSPoint(x: bounds.width - 12 - size.width, y: (bounds.height - size.height) / 2),
      withAttributes: attributes
    )
  }

  private func drawSymbol(_ name: String, in rect: NSRect, alpha: CGFloat) {
    let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
    guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    else { return }
    let tint = Theme.muted.withAlphaComponent(alpha)
    let tinted = NSImage(size: image.size, flipped: false) { frame in
      image.draw(in: frame)
      tint.set()
      frame.fill(using: .sourceIn)
      return true
    }
    let target = NSRect(
      x: rect.midX - image.size.width / 2,
      y: rect.midY - image.size.height / 2,
      width: image.size.width,
      height: image.size.height
    )
    tinted.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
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

import AppKit

@MainActor
protocol FileItem {
  var path: String { get }
  var oldPath: String? { get }
  var octicon: Octicon { get }
  var badge: StatusBadge { get }
  var statusColor: NSColor { get }
  var statusName: String { get }
  var renamed: Bool { get }
  var kind: StatusKind? { get }
}

extension FileChange: FileItem {
  var octicon: Octicon {
    Octicon.status(status)
  }

  var badge: StatusBadge {
    StatusBadge(status)
  }

  var statusColor: NSColor {
    Palette.status(status)
  }

  var statusName: String {
    String(describing: status)
  }

  var renamed: Bool {
    status == .renamed
  }

  var kind: StatusKind? {
    StatusKind(status)
  }
}

extension WorkingChange: FileItem {
  var octicon: Octicon {
    Octicon.status(status)
  }

  var badge: StatusBadge {
    StatusBadge(status)
  }

  var statusColor: NSColor {
    Palette.status(status)
  }

  var statusName: String {
    String(describing: status)
  }

  var renamed: Bool {
    status == .renamed
  }

  var kind: StatusKind? {
    StatusKind(status)
  }
}

@MainActor
final class FileListCoordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
  weak var table: NSTableView?
  var listId: String?
  var revision = 0
  var files: [any FileItem] = []
  private(set) var dirtyPath: String?
  var onSelect: @MainActor (String) -> Void = { _ in }
  let sidebar: Bool
  private var syncing = false
  private static var focused = false
  private static let maxStepChanges = 1000

  init(sidebar: Bool = false) {
    self.sidebar = sidebar
    super.init()
  }

  func makeScroll(tableId: String) -> NSScrollView {
    let table = FocusTable()
    table.headerView = nil
    table.style = .plain
    table.rowHeight = 30
    table.intercellSpacing = .zero
    table.usesAutomaticRowHeights = false
    table.allowsEmptySelection = true
    table.backgroundColor = sidebar ? .clear : Palette.background
    table.focusRingType = .none
    table.gridStyleMask = []
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("file"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.dataSource = self
    table.delegate = self
    table.setAccessibilityIdentifier(tableId)
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = !sidebar
    scroll.backgroundColor = Palette.background
    self.table = table
    return scroll
  }

  func update(
    listId: String,
    revision: Int,
    files: [any FileItem],
    selectedPath: String?,
    dirtyPath: String? = nil,
    onSelect: @escaping @MainActor (String) -> Void,
    onShown: @escaping @MainActor () -> Void
  ) {
    self.onSelect = onSelect
    let previousDirty = self.dirtyPath
    self.dirtyPath = dirtyPath
    if self.listId != listId {
      self.listId = listId
      self.revision = revision
      self.files = files
      table?.reloadData()
      table?.scrollRowToVisible(0)
      select(selectedPath)
      DispatchQueue.main.async {
        onShown()
        self.focusOnce()
      }
      return
    }
    if self.revision != revision {
      self.revision = revision
      apply(files)
      select(selectedPath)
      DispatchQueue.main.async {
        onShown()
      }
      return
    }
    if previousDirty != dirtyPath {
      let rows = IndexSet([previousDirty, dirtyPath].compactMap { path in files.firstIndex { $0.path == path } })
      table?.reloadData(forRowIndexes: rows, columnIndexes: [0])
    }
    select(selectedPath)
  }

  func focusOnce() {
    guard !Self.focused, let table, let window = table.window else { return }
    Self.focused = true
    window.makeFirstResponder(table)
  }

  func apply(_ new: [any FileItem]) {
    let old = files
    files = new
    guard let table else { return }
    syncing = true
    defer { syncing = false }
    let oldPaths = old.map(\.path)
    let newPaths = new.map(\.path)
    let common = Set(oldPaths).intersection(newPaths).count
    guard
      !old.isEmpty,
      !new.isEmpty,
      old.count + new.count - 2 * common <= Self.maxStepChanges
    else {
      let origin = table.enclosingScrollView?.contentView.bounds.origin ?? .zero
      table.reloadData()
      table.scroll(origin)
      return
    }
    var removed = IndexSet()
    var inserted = IndexSet()
    for change in newPaths.difference(from: oldPaths) {
      switch change {
      case .remove(let offset, _, _):
        removed.insert(offset)
      case .insert(let offset, _, _):
        inserted.insert(offset)
      }
    }
    if !removed.isEmpty || !inserted.isEmpty {
      table.beginUpdates()
      table.removeRows(at: removed, withAnimation: [])
      table.insertRows(at: inserted, withAnimation: [])
      table.endUpdates()
    }
    let byPath = Dictionary(old.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
    var changed = IndexSet()
    for (index, item) in new.enumerated() where !inserted.contains(index) {
      guard let before = byPath[item.path] else { continue }
      if before.oldPath != item.oldPath || before.statusName != item.statusName {
        changed.insert(index)
      }
    }
    if !changed.isEmpty {
      table.reloadData(forRowIndexes: changed, columnIndexes: [0])
    }
  }

  func select(_ path: String?) {
    guard let table else { return }
    let row = path.flatMap { p in files.firstIndex { $0.path == p } } ?? -1
    guard row != table.selectedRow else { return }
    syncing = true
    if row >= 0 {
      table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
      table.scrollRowToVisible(row)
    } else {
      table.deselectAll(nil)
    }
    syncing = false
  }

  func numberOfRows(in tableView: NSTableView) -> Int {
    files.count
  }

  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
    let id = NSUserInterfaceItemIdentifier(sidebar ? "sidebarFileRowView" : "fileRowView")
    return tableView.makeView(withIdentifier: id, owner: nil) as? ListRowView
      ?? ListRowView(id, style: sidebar ? .sidebarFile : .file)
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    let id = NSUserInterfaceItemIdentifier("fileRow")
    let cell = tableView.makeView(withIdentifier: id, owner: nil) as? FileCell ?? FileCell(id)
    cell.item = files[row]
    cell.dirty = files[row].path == dirtyPath
    return cell
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    guard !syncing, let table, table.selectedRow >= 0, table.selectedRow < files.count else { return }
    onSelect(files[table.selectedRow].path)
  }
}

final class FocusTable: NSTableView {
  var focused: Bool {
    window?.isKeyWindow == true && window?.firstResponder === self
  }

  override func layout() {
    super.layout()
    sizeLastColumnToFit()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    NotificationCenter.default.removeObserver(self)
    guard let window else { return }
    if let clip = enclosingScrollView?.contentView {
      clip.postsBoundsChangedNotifications = true
      NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
    }
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      NotificationCenter.default.addObserver(self, selector: #selector(keyChanged), name: name, object: window)
    }
  }

  @objc private func scrolled(_ notification: Notification) {
    enumerateAvailableRowViews { rowView, _ in
      (rowView as? ListRowView)?.refreshHover()
    }
  }

  @objc private func keyChanged(_ notification: Notification) {
    refreshRows()
  }

  override func becomeFirstResponder() -> Bool {
    let result = super.becomeFirstResponder()
    refreshRows()
    return result
  }

  override func resignFirstResponder() -> Bool {
    let result = super.resignFirstResponder()
    refreshRows()
    return result
  }

  private func refreshRows() {
    enumerateAvailableRowViews { rowView, _ in
      rowView.needsDisplay = true
      rowView.subviews.forEach { $0.needsDisplay = true }
    }
  }
}

final class ListRowView: NSTableRowView {
  enum Style {
    case file
    case sidebarFile
    case commit
  }

  let style: Style
  private var hovered = false

  init(_ id: NSUserInterfaceItemIdentifier, style: Style) {
    self.style = style
    super.init(frame: .zero)
    identifier = id
  }

  required init?(coder: NSCoder) {
    fatalError()
  }

  override var isFlipped: Bool {
    true
  }

  override var isSelected: Bool {
    didSet {
      guard oldValue != isSelected else { return }
      needsDisplay = true
      subviews.forEach { $0.needsDisplay = true }
    }
  }

  var inset: CGFloat {
    style == .file ? 8 : 10
  }

  var active: Bool {
    isSelected && ((superview as? FocusTable)?.focused ?? false)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas {
      removeTrackingArea(area)
    }
    addTrackingArea(
      NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
    )
  }

  func refreshHover() {
    var next = false
    if let window {
      next = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }
    guard next != hovered else { return }
    hovered = next
    needsDisplay = true
  }

  override func mouseEntered(with event: NSEvent) {
    refreshHover()
  }

  override func mouseExited(with event: NSEvent) {
    refreshHover()
  }

  override func viewDidMoveToSuperview() {
    super.viewDidMoveToSuperview()
    refreshHover()
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    hovered = false
    needsDisplay = true
  }

  override func drawBackground(in dirtyRect: NSRect) {
    if style == .file {
      Palette.background.setFill()
      bounds.fill()
    }
  }

  override func drawSelection(in dirtyRect: NSRect) {}

  override func draw(_ dirtyRect: NSRect) {
    drawBackground(in: dirtyRect)
    drawRow()
  }

  private func drawRow() {
    let rect = NSRect(x: inset, y: 0, width: bounds.width - inset * 2, height: bounds.height)
    let path = NSBezierPath(roundedRect: rect, xRadius: Metrics.rowRadius, yRadius: Metrics.rowRadius)
    if active {
      Theme.rowSelectedFocused.setFill()
      path.fill()
    } else if isSelected, style != .file {
      NSGraphicsContext.saveGraphicsState()
      let shadow = NSShadow()
      shadow.shadowColor = Self.shadow
      shadow.shadowOffset = NSSize(width: 0, height: -1)
      shadow.shadowBlurRadius = 2
      shadow.set()
      Theme.rowSelected.setFill()
      path.fill()
      NSGraphicsContext.restoreGraphicsState()
      let line = NSBezierPath(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), xRadius: Metrics.rowRadius - 0.25, yRadius: Metrics.rowRadius - 0.25)
      line.lineWidth = 0.5
      Theme.rowSelectedBorder.setStroke()
      line.stroke()
    } else if isSelected {
      Theme.rowSelectedInCard.setFill()
      path.fill()
    } else if hovered {
      Theme.rowHover.setFill()
      path.fill()
    }
  }

  private static let shadow = Theme.color(light: (0x000000, 0.07), dark: (0x000000, 0.35))
}

@MainActor
struct StatusBadge {
  let symbol: String
  let name: String
  let color: NSColor
  let fill: NSColor

  private static var images: [String: NSImage] = [:]

  private static let green = (
    Palette.statusAdded,
    Theme.color(light: (0x1F8A3B, 0.13), dark: (0x3FB950, 0.18))
  )
  private static let yellow = (
    Palette.statusModified,
    Theme.color(light: (0xC48C06, 0.16), dark: (0xD9A40B, 0.2))
  )
  private static let red = (
    Palette.statusDeleted,
    Theme.color(light: (0xCF2C36, 0.13), dark: (0xF0606A, 0.2))
  )
  private static let blue = (
    Palette.statusRenamed,
    Theme.color(light: (0x0A66D6, 0.12), dark: (0x58A6FF, 0.18))
  )

  private init(_ symbol: String, _ name: String, _ tone: (NSColor, NSColor)) {
    self.symbol = symbol
    self.name = name
    color = tone.0
    fill = tone.1
  }

  init(_ status: WorkingStatus) {
    switch status {
    case .new: self.init("plus", "Added", Self.green)
    case .untracked: self.init("plus", "Untracked", Self.green)
    case .copied: self.init("plus", "Copied", Self.green)
    case .modified: self.init("pencil", "Modified", Self.yellow)
    case .typeChanged: self.init("pencil", "Type changed", Self.yellow)
    case .deleted: self.init("minus", "Deleted", Self.red)
    case .renamed: self.init("arrow.right", "Renamed", Self.blue)
    case .conflicted: self.init("exclamationmark", "Conflicted", (.white, Palette.statusConflicted))
    }
  }

  init(_ status: FileStatus) {
    switch status {
    case .added: self.init("plus", "Added", Self.green)
    case .copied: self.init("plus", "Copied", Self.green)
    case .modified: self.init("pencil", "Modified", Self.yellow)
    case .typeChanged: self.init("pencil", "Type changed", Self.yellow)
    case .deleted: self.init("minus", "Deleted", Self.red)
    case .renamed: self.init("arrow.right", "Renamed", Self.blue)
    }
  }

  private var image: NSImage? {
    let key = "\(symbol)|\(NSAppearance.currentDrawing().name.rawValue)"
    if let cached = Self.images[key] {
      return cached
    }
    let configuration = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)
      .applying(.init(paletteColors: [color]))
    let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(configuration)
    Self.images[key] = image
    return image
  }

  func draw(in rect: NSRect) {
    fill.setFill()
    NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
    guard let image else { return }
    let size = image.size
    image.draw(
      in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height),
      from: .zero,
      operation: .sourceOver,
      fraction: 1,
      respectFlipped: true,
      hints: nil
    )
  }
}

private final class FileCell: NSView, NSViewToolTipOwner {
  var item: (any FileItem)? {
    didSet {
      if let item {
        let path = item.path as NSString
        folder = (path.deletingLastPathComponent)
        name = path.lastPathComponent
        pathToolTip = item.oldPath.map { "\($0) → \(item.path)" } ?? item.path
        setAccessibilityLabel(item.path)
        setAccessibilityValue(item.badge.name)
      }
      needsDisplay = true
    }
  }

  var dirty = false {
    didSet {
      dot.isHidden = !dirty
      needsLayout = true
      needsDisplay = true
    }
  }

  private let dot = DirtyDotView(id: "changes.dirtyDot", label: "Unsaved changes")
  private var folder = ""
  private var name = ""
  private var pathToolTip = ""

  private static let font = NSFont.systemFont(ofSize: 13)
  private static let paragraph: NSParagraphStyle = {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    return style
  }()

  init(_ id: NSUserInterfaceItemIdentifier) {
    super.init(frame: .zero)
    identifier = id
    setAccessibilityElement(true)
    setAccessibilityRole(.cell)
    setAccessibilityIdentifier("commit.fileRow")
    dot.isHidden = true
    addSubview(dot)
  }

  required init?(coder: NSCoder) {
    fatalError()
  }

  override var isFlipped: Bool {
    true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func layout() {
    super.layout()
    removeAllToolTips()
    addToolTip(bounds, owner: self, userData: nil)
    let inset = (superview as? ListRowView)?.inset ?? 8
    let size = DirtyDotView.size
    dot.frame = NSRect(x: bounds.width - inset - 10 - size, y: (bounds.height - size) / 2, width: size, height: size)
    needsDisplay = true
  }

  private var badgeRect: NSRect {
    let inset = (superview as? ListRowView)?.inset ?? 8
    return NSRect(x: inset + 10, y: (bounds.height - 18) / 2, width: 18, height: 18)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let item else { return }
    let inset = (superview as? ListRowView)?.inset ?? 8
    let h = bounds.height
    let badgeX = inset + 10
    item.badge.draw(in: badgeRect)
    let textX = badgeX + 18 + 8
    let available = max(0, bounds.width - inset - 10 - textX - (dirty ? DirtyDotView.size + 8 : 0))
    let lineH = ceil(Self.font.ascender - Self.font.descender)
    let y = floor((h - lineH) / 2)
    let nameWidth = ceil((name as NSString).size(withAttributes: [.font: Self.font]).width)
    Self.draw(name, Theme.text, NSRect(x: textX, y: y, width: min(nameWidth, available), height: lineH))
    let room = available - nameWidth - 8
    guard !folder.isEmpty, room >= 24 else { return }
    Self.draw(folder, Theme.muted, NSRect(x: textX + nameWidth + 8, y: y, width: room, height: lineH))
  }

  nonisolated func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
    MainActor.assumeIsolated {
      badgeRect.contains(point) ? item?.badge.name ?? "" : pathToolTip
    }
  }

  private static func draw(_ text: String, _ color: NSColor, _ rect: NSRect) {
    NSAttributedString(
      string: text,
      attributes: [.font: font, .paragraphStyle: paragraph, .foregroundColor: color]
    ).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
  }
}

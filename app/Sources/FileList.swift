import AppKit
import SwiftUI

struct FilePane: View {
  @Bindable var model: RepoModel
  let detail: CommitDetail

  var body: some View {
    let visible = model.historyFilter.apply(detail.files)
    VStack(spacing: 0) {
      FilterHeader(
        files: detail.files,
        visible: visible.count,
        kinds: StatusKind.committed,
        filter: model.historyFilter,
        loaded: true,
        countId: "commit.fileCount",
        shown: $model.filterShown,
        onChange: { model.setHistoryFilter($0) }
      )
      if visible.isEmpty && !detail.files.isEmpty {
        NoMatches()
      } else {
        FileListView(
          listId: detail.id,
          revision: model.historyFilter.mask,
          files: visible,
          selectedPath: model.selectedPath,
          onSelect: { model.selectFile($0) },
          onShown: { model.fileListShown() }
        )
      }
    }
    .background(Color(nsColor: Palette.background))
  }
}

struct NoMatches: View {
  var body: some View {
    Text("No files match the filter")
      .font(.system(size: 12))
      .foregroundStyle(Color(nsColor: Palette.secondaryText))
      .multilineTextAlignment(.center)
      .padding(10)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color(nsColor: Palette.background))
  }
}

struct PaneHeader<Content: View>: View {
  let border: NSColor
  @ViewBuilder let content: Content

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        content
      }
      .font(.system(size: 12))
      .padding(.horizontal, 10)
      .frame(height: 29)
      .frame(maxWidth: .infinity)
      .background(Color(nsColor: Palette.header))
      Color(nsColor: border)
        .frame(height: 1)
    }
  }
}

@MainActor
protocol FileItem {
  var path: String { get }
  var oldPath: String? { get }
  var octicon: Octicon { get }
  var statusColor: NSColor { get }
  var statusName: String { get }
  var renamed: Bool { get }
  var kind: StatusKind? { get }
}

extension FileChange: FileItem {
  var octicon: Octicon {
    Octicon.status(status)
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

struct FileListView<Item: FileItem>: NSViewRepresentable {
  let listId: String
  var revision = 0
  let files: [Item]
  let selectedPath: String?
  var tableId = "commit.fileList"
  let onSelect: @MainActor (String) -> Void
  let onShown: @MainActor () -> Void

  func makeCoordinator() -> FileListCoordinator {
    FileListCoordinator()
  }

  func makeNSView(context: Context) -> NSScrollView {
    let table = FocusTable()
    table.headerView = nil
    table.style = .plain
    table.rowHeight = 29
    table.intercellSpacing = .zero
    table.usesAutomaticRowHeights = false
    table.allowsEmptySelection = true
    table.backgroundColor = Palette.background
    table.gridStyleMask = []
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("file"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.dataSource = context.coordinator
    table.delegate = context.coordinator
    table.setAccessibilityIdentifier(tableId)
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = true
    scroll.backgroundColor = Palette.background
    context.coordinator.table = table
    return scroll
  }

  func updateNSView(_ nsView: NSScrollView, context: Context) {
    let c = context.coordinator
    c.onSelect = onSelect
    if c.listId != listId {
      c.listId = listId
      c.revision = revision
      c.files = files
      c.table?.reloadData()
      c.table?.scrollRowToVisible(0)
      c.select(selectedPath)
      DispatchQueue.main.async {
        onShown()
        c.focusOnce()
      }
      return
    }
    if c.revision != revision {
      c.revision = revision
      c.apply(files)
      c.select(selectedPath)
      DispatchQueue.main.async {
        onShown()
      }
      return
    }
    c.select(selectedPath)
  }
}

@MainActor
final class FileListCoordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
  weak var table: NSTableView?
  var listId: String?
  var revision = 0
  var files: [any FileItem] = []
  var onSelect: @MainActor (String) -> Void = { _ in }
  private var syncing = false
  private static var focused = false
  private static let maxStepChanges = 1000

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
    let id = NSUserInterfaceItemIdentifier("fileRowView")
    return tableView.makeView(withIdentifier: id, owner: nil) as? ListRowView ?? ListRowView(id, style: .file)
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    let id = NSUserInterfaceItemIdentifier("fileRow")
    let cell = tableView.makeView(withIdentifier: id, owner: nil) as? FileCell ?? FileCell(id)
    cell.item = files[row]
    return cell
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    guard !syncing, let table, table.selectedRow >= 0, table.selectedRow < files.count else { return }
    onSelect(files[table.selectedRow].path)
  }
}

final class FocusTable: NSTableView {
  var focused: Bool {
    window?.firstResponder === self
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
    case commit
  }

  let style: Style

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

  var active: Bool {
    style == .file && isSelected && ((superview as? FocusTable)?.focused ?? false)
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
    let h = bounds.height
    if isSelected {
      let fill: NSColor = switch style {
      case .file: active ? Palette.selectedActive : Palette.selected
      case .commit: Palette.sidebarSelected
      }
      fill.setFill()
      NSRect(x: 0, y: 0, width: bounds.width, height: h - 1).fill()
    }
    (style == .file ? Palette.border : Palette.sidebarSeparator).setFill()
    NSRect(x: 0, y: h - 1, width: bounds.width, height: 1).fill()
  }
}

private final class FileCell: NSView {
  var item: (any FileItem)? {
    didSet {
      layoutKey = nil
      if let item {
        let path = item.path as NSString
        let dir = path.deletingLastPathComponent
        folder = dir.isEmpty ? "" : dir + "/"
        name = path.lastPathComponent
        toolTip = item.oldPath.map { "\($0) → \(item.path)" } ?? item.path
        setAccessibilityLabel(item.path)
      }
      needsDisplay = true
    }
  }

  private var folder = ""
  private var name = ""
  private var layoutKey: CGFloat?
  private var fitted = ""

  private static let font = NSFont.systemFont(ofSize: 12)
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

  override func draw(_ dirtyRect: NSRect) {
    guard let item else { return }
    let active = (superview as? ListRowView)?.active ?? false
    let h = bounds.height - 1
    let iconX = bounds.width - 10 - 16
    OcticonRenderer.draw(
      item.octicon,
      in: NSRect(x: iconX, y: 5, width: 16, height: 16),
      color: active ? Palette.selectedActiveText : item.statusColor
    )
    let available = max(0, iconX - 8 - 10)
    if layoutKey != available {
      layoutKey = available
      fitted = Self.fit(folder, max(0, available - Self.width(name)))
    }
    let text = NSMutableAttributedString(
      string: fitted,
      attributes: [
        .font: Self.font,
        .paragraphStyle: Self.paragraph,
        .foregroundColor: active ? Palette.selectedActiveText : Palette.secondaryText,
      ]
    )
    text.append(NSAttributedString(
      string: name,
      attributes: [
        .font: Self.font,
        .paragraphStyle: Self.paragraph,
        .foregroundColor: active ? Palette.selectedActiveText : Palette.text,
      ]
    ))
    let lineH = ceil(Self.font.ascender - Self.font.descender)
    text.draw(
      with: NSRect(x: 10, y: floor((h - lineH) / 2) - 0.5, width: available, height: lineH),
      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
    )
  }

  private static func width(_ s: String) -> CGFloat {
    ceil((s as NSString).size(withAttributes: [.font: font]).width)
  }

  private static func fit(_ folder: String, _ room: CGFloat) -> String {
    guard !folder.isEmpty, width(folder) > room else { return folder }
    let chars = Array(folder)
    let tail = 1
    var lo = 0
    var hi = chars.count - tail
    while lo < hi {
      let keep = (lo + hi + 1) / 2
      let candidate = String(chars[0..<keep]) + "…" + String(chars[(chars.count - tail)...])
      if width(candidate) <= room {
        lo = keep
      } else {
        hi = keep - 1
      }
    }
    guard lo > 0 else { return width("…/") <= room ? "…/" : "" }
    return String(chars[0..<lo]) + "…" + String(chars[(chars.count - tail)...])
  }
}

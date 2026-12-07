import AppKit
import SwiftUI

struct FilePane: View {
  let model: RepoModel
  let detail: CommitDetail

  var body: some View {
    VStack(spacing: 0) {
      PaneHeader(border: Palette.border) {
        Text(verbatim: detail.files.count == 1 ? "1 changed file" : "\(detail.files.count) changed files")
          .foregroundStyle(Color(nsColor: Palette.text))
          .lineLimit(1)
          .frame(maxWidth: .infinity)
          .accessibilityIdentifier("commit.fileCount")
        FilterButton()
      }
      FileListView(
        commitId: detail.id,
        files: detail.files,
        selectedPath: model.selectedPath,
        onSelect: { model.selectFile($0) },
        onShown: { model.fileListShown() }
      )
    }
    .background(Color(nsColor: Palette.background))
  }
}

private struct FilterButton: View {
  var body: some View {
    HStack(spacing: 0) {
      OcticonView(icon: .filter, color: Palette.text)
      OcticonView(icon: .triangleDown, color: Palette.text)
    }
    .padding(.leading, 11)
    .padding(.trailing, 6)
    .frame(height: 24)
    .background(Color(nsColor: Palette.buttonBackground), in: .rect(cornerRadius: 6))
    .overlay {
      RoundedRectangle(cornerRadius: 6)
        .strokeBorder(Color(nsColor: Palette.buttonBorder), lineWidth: 1)
    }
    .accessibilityHidden(true)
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

private struct FileListView: NSViewRepresentable {
  let commitId: String
  let files: [FileChange]
  let selectedPath: String?
  let onSelect: @MainActor (String) -> Void
  let onShown: @MainActor () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator()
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
    table.setAccessibilityIdentifier("commit.fileList")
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
    guard c.commitId != commitId else {
      c.select(selectedPath)
      return
    }
    c.commitId = commitId
    c.files = files
    c.table?.reloadData()
    c.table?.scrollRowToVisible(0)
    c.select(selectedPath)
    DispatchQueue.main.async {
      onShown()
      c.focusOnce()
    }
  }

  @MainActor
  final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    weak var table: NSTableView?
    var commitId: String?
    var files: [FileChange] = []
    var onSelect: @MainActor (String) -> Void = { _ in }
    private var syncing = false
    private static var focused = false

    func focusOnce() {
      guard !Self.focused, let table, let window = table.window else { return }
      Self.focused = true
      window.makeFirstResponder(table)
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
      cell.change = files[row]
      return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
      guard !syncing, let table, table.selectedRow >= 0, table.selectedRow < files.count else { return }
      onSelect(files[table.selectedRow].path)
    }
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
  var change: FileChange? {
    didSet {
      layoutKey = nil
      if let change {
        let path = change.path as NSString
        let dir = path.deletingLastPathComponent
        folder = dir.isEmpty ? "" : dir + "/"
        name = path.lastPathComponent
        toolTip = change.oldPath.map { "\($0) → \(change.path)" } ?? change.path
        setAccessibilityLabel(change.path)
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
    guard let change else { return }
    let active = (superview as? ListRowView)?.active ?? false
    let h = bounds.height - 1
    let iconX = bounds.width - 10 - 16
    OcticonRenderer.draw(
      Octicon.status(change.status),
      in: NSRect(x: iconX, y: 5, width: 16, height: 16),
      color: active ? Palette.selectedActiveText : Palette.status(change.status)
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

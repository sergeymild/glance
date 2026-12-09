import AppKit
import SwiftUI

struct DiffPane: View {
  let file: (any FileItem)?
  let path: String?
  let diff: DiffDocument?
  let error: String?

  var body: some View {
    VStack(spacing: 0) {
      PaneHeader(border: Palette.diffBorder) {
        if let path {
          HStack(spacing: 4) {
            if let old = file?.oldPath, old != path {
              PathText(path: old)
              Text(verbatim: "→")
                .foregroundStyle(Color(nsColor: Palette.secondaryText))
            }
            PathText(path: path)
          }
          .accessibilityIdentifier("diff.path")
        }
        Spacer(minLength: 5)
        if path != nil {
          HStack(spacing: 0) {
            OcticonView(icon: .gear, color: Palette.text)
            OcticonView(icon: .triangleDown, color: Palette.text)
          }
          .padding(.trailing, 5)
          .accessibilityHidden(true)
          if let file {
            OcticonView(icon: file.octicon, color: file.statusColor)
              .accessibilityLabel(file.statusName)
          }
        }
      }
      content
    }
  }

  @ViewBuilder
  private var content: some View {
    if let error {
      DiffMessage(text: error)
    } else if let diff, diff.tooLarge {
      DiffMessage(text: "The diff is too large to be displayed.")
    } else if let diff, diff.isBinary {
      DiffMessage(text: "This binary file has changed.")
    } else if let diff, diff.rows.isEmpty {
      DiffMessage(text: file?.renamed == true ? "The file was renamed but not changed" : "No content changes found")
    } else if let diff {
      DiffTableView(document: diff)
    } else {
      Color(nsColor: Palette.background)
    }
  }
}

private struct DiffMessage: View {
  let text: String

  var body: some View {
    Text(text)
      .font(.system(size: 12))
      .foregroundStyle(Color(nsColor: Palette.secondaryText))
      .multilineTextAlignment(.center)
      .textSelection(.enabled)
      .padding(20)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color(nsColor: Palette.background))
      .accessibilityIdentifier("diff.message")
  }
}

struct PathText: View {
  let path: String

  var body: some View {
    let folder = (path as NSString).deletingLastPathComponent
    let name = (path as NSString).lastPathComponent
    let dir = Text(folder.isEmpty ? "" : folder + "/").foregroundStyle(Color(nsColor: Palette.secondaryText))
    Text("\(dir)\(Text(name).foregroundStyle(Color(nsColor: Palette.text)))")
      .lineLimit(1)
      .truncationMode(.head)
  }
}

struct OcticonView: View {
  let icon: Octicon
  let color: NSColor

  var body: some View {
    Image(nsImage: OcticonRenderer.image(icon))
      .renderingMode(.template)
      .foregroundStyle(Color(nsColor: color))
      .frame(width: 16, height: 16)
  }
}

@MainActor
enum DiffMetrics {
  static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
  static let lineHeight: CGFloat = 20
  static let hunkHeight: CGFloat = 23
  static let bothHeight: CGFloat = 45
  static let charWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
  static let fontHeight = ceil(font.ascender - font.descender)

  static func numberWidth(_ digits: Int) -> CGFloat {
    CGFloat(max(digits, 3) * 10 + 5)
  }

  static func gutterWidth(_ digits: Int) -> CGFloat {
    2 * numberWidth(digits) + 1
  }

  static func textX(_ digits: Int) -> CGFloat {
    gutterWidth(digits) + 5 * charWidth
  }

  static func width(_ doc: DiffDocument) -> CGFloat {
    ceil(textX(doc.digits) + CGFloat(doc.columns) * charWidth + 10)
  }

  static func height(_ row: DiffDocument.Row) -> CGFloat {
    switch row {
    case .hunk(_, .both, _): bothHeight
    case .hunk: hunkHeight
    case .line: lineHeight
    }
  }

  static let noNewlineAttributes: [NSAttributedString.Key: Any] = [
    .font: NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask),
    .foregroundColor: Palette.noNewlineText,
  ]

  static let noNewlineLabel = " No newline at end of file" as NSString

  static let noNewlineWidth = ceil(4 + 16 + noNewlineLabel.size(withAttributes: noNewlineAttributes).width)

  static let paragraph: NSParagraphStyle = {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byClipping
    style.tabStops = []
    style.defaultTabInterval = charWidth * 4
    return style
  }()
}

private struct DiffTableView: NSViewRepresentable {
  let document: DiffDocument

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeNSView(context: Context) -> NSScrollView {
    let table = NSTableView()
    table.headerView = nil
    table.style = .plain
    table.rowHeight = DiffMetrics.lineHeight
    table.intercellSpacing = .zero
    table.usesAutomaticRowHeights = false
    table.selectionHighlightStyle = .none
    table.gridStyleMask = []
    table.backgroundColor = Palette.background
    table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    table.allowsColumnResizing = false
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("line"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.dataSource = context.coordinator
    table.delegate = context.coordinator
    table.setAccessibilityIdentifier("diff.view")
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = true
    scroll.backgroundColor = Palette.background
    context.coordinator.table = table
    return scroll
  }

  func updateNSView(_ nsView: NSScrollView, context: Context) {
    let c = context.coordinator
    guard c.document?.id != document.id, let table = c.table else { return }
    let samePlace = c.document?.path == document.path && c.document?.commitId == document.commitId
    c.task?.cancel()
    c.task = nil
    c.document = document
    c.cache.removeAll()
    c.resize()
    table.reloadData()
    if !samePlace {
      table.scroll(.zero)
    }
    c.autoExpand()
  }

  @MainActor
  final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    weak var table: NSTableView?
    var document: DiffDocument?
    var cache: [Int: DiffText] = [:]
    var task: Task<Void, Never>?
    private var autoExpanded = false
    private var busy = false

    func resize() {
      guard let document, let table, let column = table.tableColumns.first else { return }
      var width = DiffMetrics.width(document)
      for (index, row) in document.rows.enumerated() {
        guard case .line(let line) = row, line.noNewline else { continue }
        let text = text(index, row)
        width = max(width, ceil(DiffMetrics.textX(document.digits) + text.width + DiffMetrics.noNewlineWidth + 10))
      }
      column.minWidth = width
      column.width = max(width, table.enclosingScrollView?.contentSize.width ?? width)
    }

    func press(_ button: ExpandButton) {
      guard let table else { return }
      let row = table.row(for: button)
      guard row >= 0 else { return }
      task = Task {
        await expand(row, button.direction)
      }
    }

    func autoExpand() {
      let count = LaunchArgs.current.expand
      guard count > 0, !autoExpanded else { return }
      autoExpanded = true
      task = Task {
        for _ in 0..<count {
          guard let document, let row = document.rows.firstIndex(where: Self.expandable) else { return }
          guard case .hunk(_, let expansion, _) = document.rows[row] else { return }
          await expand(row, expansion == .down ? .down : .up)
          guard !Task.isCancelled else { return }
        }
      }
    }

    private static func expandable(_ row: DiffDocument.Row) -> Bool {
      guard case .hunk(_, let expansion, _) = row else { return false }
      return expansion != .none
    }

    private func expand(_ row: Int, _ direction: DiffDocument.Direction) async {
      guard !busy, let document, let source = document.source, document.rows.indices.contains(row) else { return }
      guard case .hunk(_, let expansion, let index) = document.rows[row] else { return }
      let target: (Int, DiffDocument.Direction)? = switch expansion {
      case .none: nil
      case .up, .short: (index, .up)
      case .down: (index, .down)
      case .both: direction == .down ? (index - 1, .down) : (index, .up)
      }
      guard let target, let request = document.request(target.0, target.1) else { return }
      let start = ContinuousClock.now
      busy = true
      defer {
        busy = false
      }
      let lines = await Task.detached {
        try? source.repo.fileLines(id: source.rev, path: source.path, side: .new, start: UInt32(request.start), count: UInt32(request.count))
      }.value
      guard !Task.isCancelled, let lines, var next = self.document, next.id == document.id else { return }
      next.expand(request, lines: lines.lines, total: lines.total)
      apply(next, anchor: row)
      report("diff-expand-ms=\(Timing.ms(since: start)) lines=\(lines.lines.count)")
    }

    private func apply(_ next: DiffDocument, anchor: Int) {
      guard let table, let old = document else { return }
      let clip = table.enclosingScrollView?.contentView
      let offset = table.rect(ofRow: anchor).minY - (clip?.bounds.minY ?? 0)
      let a = old.rows
      let b = next.rows
      var prefix = 0
      while prefix < a.count, prefix < b.count, Self.same(a[prefix], b[prefix]) {
        prefix += 1
      }
      var suffix = 0
      while suffix < a.count - prefix, suffix < b.count - prefix, Self.same(a[a.count - 1 - suffix], b[b.count - 1 - suffix]) {
        suffix += 1
      }
      let delta = b.count - a.count
      var changed = IndexSet()
      for i in 0..<prefix where Self.differs(a[i], b[i]) {
        changed.insert(i)
      }
      for i in (a.count - suffix)..<a.count where Self.differs(a[i], b[i + delta]) {
        changed.insert(i + delta)
      }
      let mapped = anchor < prefix ? anchor : anchor >= a.count - suffix ? anchor + delta : prefix
      document = next
      cache.removeAll()
      table.beginUpdates()
      table.removeRows(at: IndexSet(prefix..<(a.count - suffix)), withAnimation: [])
      table.insertRows(at: IndexSet(prefix..<(b.count - suffix)), withAnimation: [])
      table.endUpdates()
      if !changed.isEmpty {
        table.noteHeightOfRows(withIndexesChanged: changed)
        table.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integer: 0))
      }
      if old.digits != next.digits {
        table.reloadData()
      }
      resize()
      guard let clip, let scroll = table.enclosingScrollView else { return }
      let y = table.rect(ofRow: min(mapped, b.count - 1)).minY - offset
      let bounds = clip.constrainBoundsRect(NSRect(origin: NSPoint(x: clip.bounds.minX, y: y), size: clip.bounds.size))
      clip.scroll(to: bounds.origin)
      scroll.reflectScrolledClipView(clip)
    }

    private static func same(_ a: DiffDocument.Row, _ b: DiffDocument.Row) -> Bool {
      switch (a, b) {
      case (.hunk, .hunk):
        true
      case (.line(let x), .line(let y)):
        x.kind == y.kind && x.oldNo == y.oldNo && x.newNo == y.newNo
      default:
        false
      }
    }

    private static func differs(_ a: DiffDocument.Row, _ b: DiffDocument.Row) -> Bool {
      guard case .hunk(let x, let e, _) = a, case .hunk(let y, let f, _) = b else { return false }
      return x != y || e != f
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
      document?.rows.count ?? 0
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
      guard let document else { return DiffMetrics.lineHeight }
      return DiffMetrics.height(document.rows[row])
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
      guard let document else { return nil }
      let id = NSUserInterfaceItemIdentifier("diffLine")
      let view = tableView.makeView(withIdentifier: id, owner: nil) as? DiffLineView ?? DiffLineView(id)
      view.digits = document.digits
      view.row = document.rows[row]
      view.text = text(row, document.rows[row])
      view.last = row == document.rows.count - 1
      view.onPress = { [weak self] in self?.press($0) }
      view.needsDisplay = true
      return view
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
      false
    }

    func text(_ index: Int, _ row: DiffDocument.Row) -> DiffText {
      if let cached = cache[index] {
        return cached
      }
      let text = DiffText(row)
      cache[index] = text
      return text
    }
  }
}

@MainActor
private struct DiffText {
  let string: NSAttributedString
  let tabs: Bool
  let width: CGFloat

  init(_ row: DiffDocument.Row) {
    switch row {
    case .hunk(let header, _, _):
      string = Self.make(header, color: Palette.hunkText)
      tabs = header.contains("\t")
      width = 0
    case .line(let line):
      let color = line.kind == .removed ? Palette.removedText : Palette.diffText
      let s = Self.make(line.text, color: color)
      let length = s.length
      for token in line.tokens {
        let start = Int(token.range.start)
        guard start < length, let syntax = Palette.syntax(token.kind) else { continue }
        s.addAttribute(.foregroundColor, value: syntax, range: NSRange(location: start, length: min(Int(token.range.length), length - start)))
      }
      let word: NSColor? = switch line.kind {
      case .added: Palette.addedWord
      case .removed: Palette.removedWord
      case .context: nil
      }
      if let word, !line.highlights.isEmpty {
        for r in line.highlights {
          let start = Int(r.start)
          guard start < length else { continue }
          s.addAttribute(.backgroundColor, value: word, range: NSRange(location: start, length: min(Int(r.length), length - start)))
        }
      }
      string = s
      tabs = line.text.contains("\t")
      width = line.noNewline ? ceil(s.size().width) : 0
    }
  }

  private static func make(_ text: String, color: NSColor) -> NSMutableAttributedString {
    let ns = text as NSString
    let clipped = ns.length > DiffDocument.maxColumns ? ns.substring(to: DiffDocument.maxColumns) : text
    return NSMutableAttributedString(
      string: clipped,
      attributes: [.font: DiffMetrics.font, .foregroundColor: color, .paragraphStyle: DiffMetrics.paragraph]
    )
  }
}

private final class DiffLineView: NSView {
  var row: DiffDocument.Row? {
    didSet {
      layoutButtons()
    }
  }
  var digits = 3
  var text: DiffText?
  var last = false
  var onPress: ((ExpandButton) -> Void)?
  private var buttons: [ExpandButton] = []

  init(_ id: NSUserInterfaceItemIdentifier) {
    super.init(frame: .zero)
    identifier = id
  }

  required init?(coder: NSCoder) {
    fatalError()
  }

  override var isFlipped: Bool {
    true
  }

  override var isOpaque: Bool {
    true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    layoutButtons()
  }

  private func layoutButtons() {
    let specs: [(Octicon, DiffDocument.Direction, CGFloat, CGFloat)] = switch row {
    case .some(.hunk(_, .up, _)): [(.foldUp, .up, 0, DiffMetrics.hunkHeight)]
    case .some(.hunk(_, .down, _)): [(.foldDown, .down, 0, DiffMetrics.hunkHeight)]
    case .some(.hunk(_, .short, _)): [(.fold, .up, 0, DiffMetrics.hunkHeight)]
    case .some(.hunk(_, .both, _)): [(.foldDown, .down, 0, 22), (.foldUp, .up, 22, DiffMetrics.bothHeight - 22)]
    default: []
    }
    while buttons.count < specs.count {
      let button = ExpandButton()
      addSubview(button)
      buttons.append(button)
    }
    let width = DiffMetrics.gutterWidth(digits)
    for (i, button) in buttons.enumerated() {
      guard i < specs.count else {
        button.isHidden = true
        continue
      }
      let (icon, direction, y, h) = specs[i]
      button.isHidden = false
      button.configure(icon: icon, direction: direction, short: icon == .fold)
      button.frame = NSRect(x: 0, y: y, width: width, height: h)
      button.onPress = { [weak self] in self?.onPress?($0) }
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let row else { return }
    let numberW = DiffMetrics.numberWidth(digits)
    let gutterW = DiffMetrics.gutterWidth(digits)
    let textX = DiffMetrics.textX(digits)
    let h = bounds.height
    let y = floor((h - DiffMetrics.fontHeight) / 2)

    switch row {
    case .hunk:
      Palette.hunkLine.setFill()
      bounds.fill()
      Palette.hunkGutter.setFill()
      NSRect(x: 0, y: 0, width: gutterW, height: h).fill()
      if last {
        Palette.diffBorder.setFill()
        NSRect(x: 0, y: h - 1, width: bounds.width, height: 1).fill()
      }
      drawText(x: textX, y: floor((h - DiffMetrics.fontHeight) / 2) - 1, dirtyRect: dirtyRect)

    case .line(let line):
      let (lineColor, gutterColor, borderColor, marker, markerColor): (NSColor, NSColor, NSColor, String, NSColor) = switch line.kind {
      case .added: (Palette.addedLine, Palette.addedGutter, Palette.addedBorder, "+", Palette.addedText)
      case .removed: (Palette.removedLine, Palette.removedGutter, Palette.removedBorder, "-", Palette.removedText)
      case .context: (Palette.background, Palette.diffGutter, Palette.diffBorder, "", Palette.diffText)
      }
      lineColor.setFill()
      bounds.fill()
      gutterColor.setFill()
      NSRect(x: 0, y: 0, width: gutterW, height: h).fill()
      borderColor.setFill()
      NSRect(x: numberW - 0.5, y: 0, width: 1, height: h).fill()
      NSRect(x: gutterW - 1, y: 0, width: 1, height: h).fill()
      if let old = line.oldNo {
        drawNumber(old, right: numberW - 5.5, y: y - 0.5)
      }
      if let new = line.newNo {
        drawNumber(new, right: gutterW - 6, y: y - 0.5)
      }
      if !marker.isEmpty {
        let attrs: [NSAttributedString.Key: Any] = [.font: DiffMetrics.font, .foregroundColor: markerColor]
        (marker as NSString).draw(at: NSPoint(x: gutterW + 2 * DiffMetrics.charWidth, y: y), withAttributes: attrs)
      }
      drawText(x: textX, y: y, dirtyRect: dirtyRect)
      if line.noNewline {
        drawNoNewline(x: textX + (text?.width ?? 0), y: y)
      }
    }
  }

  private func drawNoNewline(x: CGFloat, y: CGFloat) {
    let left = x + 4
    OcticonRenderer.draw(.noNewline, in: NSRect(x: left, y: floor((bounds.height - 8) / 2) - 0.5, width: 16, height: 16), color: Palette.noNewlineIcon)
    DiffMetrics.noNewlineLabel.draw(at: NSPoint(x: left + 16, y: y), withAttributes: DiffMetrics.noNewlineAttributes)
  }

  private func drawNumber(_ n: UInt32, right: CGFloat, y: CGFloat) {
    let s = String(n) as NSString
    let attrs: [NSAttributedString.Key: Any] = [.font: DiffMetrics.font, .foregroundColor: Palette.lineNumber]
    let w = CGFloat(s.length) * DiffMetrics.charWidth
    s.draw(at: NSPoint(x: right - w, y: y), withAttributes: attrs)
  }

  private func drawText(x: CGFloat, y: CGFloat, dirtyRect: NSRect) {
    guard let text, text.string.length > 0 else { return }
    let s = text.string
    let cw = DiffMetrics.charWidth
    if s.length > 1000, !text.tabs {
      let first = max(0, Int(floor((dirtyRect.minX - x) / cw)) - 1)
      let end = min(s.length, Int(ceil((dirtyRect.maxX - x) / cw)) + 1)
      guard first < end else { return }
      let part = s.attributedSubstring(from: NSRange(location: first, length: end - first))
      let px = x + CGFloat(first) * cw
      part.draw(with: NSRect(x: px, y: y, width: CGFloat(end - first + 1) * cw, height: DiffMetrics.fontHeight), options: [.usesLineFragmentOrigin])
      return
    }
    s.draw(with: NSRect(x: x, y: y, width: bounds.width - x, height: DiffMetrics.fontHeight), options: [.usesLineFragmentOrigin])
  }
}

final class ExpandButton: NSView {
  private(set) var direction = DiffDocument.Direction.up
  var onPress: ((ExpandButton) -> Void)?
  private var icon = Octicon.foldUp
  private var hover = false
  private var tracking: NSTrackingArea?

  override var isFlipped: Bool {
    true
  }

  func configure(icon: Octicon, direction: DiffDocument.Direction, short: Bool) {
    self.icon = icon
    self.direction = direction
    hover = false
    let title = short ? "Expand All" : direction == .up ? "Expand Up" : "Expand Down"
    toolTip = title
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(title)
    setAccessibilityIdentifier(direction == .up ? "diff.expandUp" : "diff.expandDown")
    needsDisplay = true
  }

  override func accessibilityPerformPress() -> Bool {
    onPress?(self)
    return true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking {
      removeTrackingArea(tracking)
    }
    let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
    addTrackingArea(area)
    tracking = area
  }

  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .pointingHand)
  }

  override func mouseEntered(with event: NSEvent) {
    hover = true
    needsDisplay = true
  }

  override func mouseExited(with event: NSEvent) {
    hover = false
    needsDisplay = true
  }

  override func mouseDown(with event: NSEvent) {}

  override func mouseUp(with event: NSEvent) {
    guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    onPress?(self)
  }

  override func draw(_ dirtyRect: NSRect) {
    if hover {
      Palette.expandHover.setFill()
      bounds.fill()
    }
    let rect = NSRect(x: floor(bounds.width / 2 - 8), y: 5, width: 16, height: 16)
    OcticonRenderer.draw(icon, in: rect, color: hover ? Palette.expandHoverIcon : Palette.hunkText)
  }
}

@MainActor
enum Highlighting {
  private static var started = false

  static func warmUp() {
    guard !started else { return }
    started = true
    Task.detached(priority: .background) {
      let start = ContinuousClock.now
      warmUpHighlighting()
      report("highlight-warmup-ms=\(Timing.ms(since: start))")
    }
  }
}

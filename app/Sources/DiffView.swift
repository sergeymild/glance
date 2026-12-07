import AppKit
import SwiftUI

struct DiffPane: View {
  let file: FileChange?
  let path: String?
  let diff: DiffDocument?
  let error: String?

  var body: some View {
    VStack(spacing: 0) {
      PaneHeader(border: Palette.diffBorder) {
        if let path {
          PathText(path: path)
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
            OcticonView(icon: Octicon.status(file.status), color: Palette.status(file.status))
              .accessibilityLabel(String(describing: file.status))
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
    } else if let diff, diff.isBinary {
      DiffMessage(text: "This binary file has changed.")
    } else if let diff, diff.rows.isEmpty {
      DiffMessage(text: file?.status == .renamed ? "The file was renamed but not changed" : "No content changes found")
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
    case .hunk(_, .both): bothHeight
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
    guard c.document?.id != document.id, let table = c.table, let column = table.tableColumns.first else { return }
    c.document = document
    c.cache.removeAll()
    var width = DiffMetrics.width(document)
    for (index, row) in document.rows.enumerated() {
      guard case .line(let line) = row, line.noNewline else { continue }
      let text = c.text(index, row)
      width = max(width, ceil(DiffMetrics.textX(document.digits) + text.width + DiffMetrics.noNewlineWidth + 10))
    }
    column.minWidth = width
    column.width = max(width, nsView.contentSize.width)
    table.reloadData()
    table.scroll(.zero)
  }

  @MainActor
  final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    weak var table: NSTableView?
    var document: DiffDocument?
    var cache: [Int: DiffText] = [:]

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
      view.row = document.rows[row]
      view.digits = document.digits
      view.text = text(row, document.rows[row])
      view.last = row == document.rows.count - 1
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
    case .hunk(let header, _):
      string = Self.make(header, color: Palette.hunkText)
      tabs = header.contains("\t")
      width = 0
    case .line(let line):
      let color = line.kind == .removed ? Palette.removedText : Palette.diffText
      let s = Self.make(line.text, color: color)
      let word: NSColor? = switch line.kind {
      case .added: Palette.addedWord
      case .removed: Palette.removedWord
      case .context: nil
      }
      if let word, !line.highlights.isEmpty {
        let length = s.length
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
  var row: DiffDocument.Row?
  var digits = 3
  var text: DiffText?
  var last = false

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

  override func draw(_ dirtyRect: NSRect) {
    guard let row else { return }
    let numberW = DiffMetrics.numberWidth(digits)
    let gutterW = DiffMetrics.gutterWidth(digits)
    let textX = DiffMetrics.textX(digits)
    let h = bounds.height
    let y = floor((h - DiffMetrics.fontHeight) / 2)

    switch row {
    case .hunk(_, let expansion):
      Palette.hunkLine.setFill()
      bounds.fill()
      Palette.hunkGutter.setFill()
      NSRect(x: 0, y: 0, width: gutterW, height: h).fill()
      let iconX = floor(gutterW / 2 - 8)
      switch expansion {
      case .none:
        break
      case .up:
        OcticonRenderer.draw(.foldUp, in: NSRect(x: iconX, y: 5, width: 16, height: 16), color: Palette.hunkText)
      case .down:
        OcticonRenderer.draw(.foldDown, in: NSRect(x: iconX, y: 5, width: 16, height: 16), color: Palette.hunkText)
      case .short:
        OcticonRenderer.draw(.fold, in: NSRect(x: iconX, y: 5, width: 16, height: 16), color: Palette.hunkText)
      case .both:
        OcticonRenderer.draw(.foldDown, in: NSRect(x: iconX, y: 5, width: 16, height: 16), color: Palette.hunkText)
        OcticonRenderer.draw(.foldUp, in: NSRect(x: iconX, y: 27, width: 16, height: 16), color: Palette.hunkText)
      }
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

import AppKit

private struct RenderStyle {
  var bold = false
  var italic = false
  var mono = false
  var strike = false
  var link: URL?
  var scale: CGFloat = 1
  var indent: CGFloat = 0
  var first: CGFloat?
  var quoted = false
  var pre = false
  var before: CGFloat = 0
  var after: CGFloat = 6
  var tab: CGFloat?
}

@MainActor
private final class HTMLRenderer {
  private static let voids: Set<String> = ["br", "hr", "img", "input", "meta", "link", "wbr", "col"]
  private static let skipped: Set<String> = ["script", "style", "head", "title", "template"]
  private static let blocks: Set<String> = [
    "p", "div", "section", "article", "header", "footer", "ul", "ol", "li", "blockquote", "pre",
    "h1", "h2", "h3", "h4", "h5", "h6", "details", "summary", "table", "tr", "dl", "dt", "dd", "figure"
  ]
  private static let entities = [
    "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}", "ndash": "\u{2013}",
    "mdash": "\u{2014}", "hellip": "\u{2026}", "copy": "\u{00A9}", "middot": "\u{00B7}", "bull": "\u{2022}"
  ]

  let size: CGFloat
  var buffers = [NSMutableAttributedString()]
  var style = RenderStyle()
  var stack: [(tag: String, style: RenderStyle)] = []
  var lists: [(ordered: Bool, count: Int)] = []
  var rows: [[NSMutableAttributedString]] = []
  var tables = 0
  var pending: [NSMutableAttributedString] = []

  init(size: CGFloat) {
    self.size = size
  }

  var out: NSMutableAttributedString {
    buffers[buffers.count - 1]
  }

  var tail: unichar {
    out.length == 0 ? 10 : out.mutableString.character(at: out.length - 1)
  }

  var atLineStart: Bool {
    tail == 10
  }

  func font(_ style: RenderStyle) -> NSFont {
    let points = (size * style.scale).rounded()
    if style.mono {
      return .monospacedSystemFont(ofSize: points - 1, weight: style.bold ? .semibold : .regular)
    }
    let base = NSFont.systemFont(ofSize: points, weight: style.bold ? .semibold : .regular)
    return style.italic ? NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask) : base
  }

  func paragraph(_ style: RenderStyle) -> NSParagraphStyle {
    let result = NSMutableParagraphStyle()
    result.firstLineHeadIndent = style.first ?? style.indent
    result.headIndent = style.indent
    result.paragraphSpacing = style.after
    result.paragraphSpacingBefore = style.before
    if let tab = style.tab {
      result.tabStops = [NSTextTab(textAlignment: .left, location: tab)]
    }
    return result
  }

  func attributes(_ style: RenderStyle) -> [NSAttributedString.Key: Any] {
    var result: [NSAttributedString.Key: Any] = [
      .font: font(style),
      .foregroundColor: style.quoted ? Theme.muted : Theme.text,
      .paragraphStyle: paragraph(style)
    ]
    if style.mono {
      result[.backgroundColor] = Theme.field
    }
    if style.strike {
      result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
    }
    if let link = style.link {
      result[.link] = link
      result[.foregroundColor] = Theme.accent
      result[.underlineStyle] = NSUnderlineStyle.single.rawValue
    }
    return result
  }

  func breakLine() {
    guard !atLineStart else { return }
    out.append(NSAttributedString(string: "\n", attributes: attributes(style)))
  }

  func append(_ text: String, collapse: Bool = true) {
    var value = text
    if collapse && !style.pre {
      var result = ""
      var space = tail == 10 || tail == 32 || tail == 0x2028
      for character in text {
        if character == " " || character == "\n" || character == "\t" || character == "\r" {
          if !space { result.append(" ") }
          space = true
        } else {
          result.append(character)
          space = false
        }
      }
      value = result
    }
    if style.pre {
      value = value.replacingOccurrences(of: "\n", with: "\u{2028}")
    }
    guard !value.isEmpty else { return }
    out.append(NSAttributedString(string: value, attributes: attributes(style)))
  }

  static func decode(_ text: Substring) -> String {
    guard text.contains("&") else { return String(text) }
    var result = ""
    var rest = text
    while let amp = rest.firstIndex(of: "&") {
      result += rest[..<amp]
      let after = rest.index(after: amp)
      guard let semi = rest[after...].prefix(10).firstIndex(of: ";") else {
        result.append("&")
        rest = rest[after...]
        continue
      }
      let name = rest[after..<semi]
      var value: String?
      if name.hasPrefix("#x") || name.hasPrefix("#X") {
        value = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
      } else if name.hasPrefix("#") {
        value = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
      } else {
        value = entities[String(name)]
      }
      if let value {
        result += value
        rest = rest[rest.index(after: semi)...]
      } else {
        result.append("&")
        rest = rest[after...]
      }
    }
    return result + rest
  }

  static func attribute(_ name: String, in tag: Substring) -> String? {
    var rest = tag
    let needle = name + "="
    while let found = rest.range(of: needle, options: .caseInsensitive) {
      let before = found.lowerBound == rest.startIndex ? " " : rest[rest.index(before: found.lowerBound)]
      let after = rest[found.upperBound...]
      rest = after
      guard before == " " || before == "\n" || before == "\t" else { continue }
      guard let quote = after.first else { return nil }
      if quote == "\"" || quote == "'" {
        let body = after.dropFirst()
        guard let end = body.firstIndex(of: quote) else { return nil }
        return decode(body[..<end])
      }
      return decode(after.prefix(while: { !$0.isWhitespace && $0 != ">" }))
    }
    return nil
  }

  static func url(_ text: String?) -> URL? {
    guard
      let text = text?.trimmingCharacters(in: .whitespaces),
      let url = URL(string: text),
      let scheme = url.scheme?.lowercased(),
      ["http", "https", "mailto"].contains(scheme)
    else { return nil }
    return url
  }

  func open(_ tag: String, _ raw: Substring) {
    if tag == "td" || tag == "th" || tag == "tr", let cell = stack.last(where: { $0.tag == "td" || $0.tag == "th" || $0.tag == "table" })?.tag, cell != "table" {
      close(cell)
    }
    switch tag {
    case "br":
      out.append(NSAttributedString(string: "\u{2028}", attributes: attributes(style)))
      return
    case "hr":
      breakLine()
      var rule = style
      rule.quoted = true
      out.append(NSAttributedString(string: String(repeating: "\u{2500}", count: 24) + "\n", attributes: attributes(rule)))
      return
    case "img":
      let alt = Self.attribute("alt", in: raw)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      var image = style
      if let link = Self.url(Self.attribute("src", in: raw)) {
        image.link = link
      }
      let saved = style
      style = image
      append("[\(alt.isEmpty ? "image" : alt)]", collapse: false)
      style = saved
      return
    case "input":
      let kind = Self.attribute("type", in: raw)?.lowercased()
      if kind == "checkbox" {
        append(raw.range(of: "checked", options: .caseInsensitive) != nil ? "\u{2611} " : "\u{2610} ", collapse: false)
      }
      return
    default:
      break
    }
    if Self.voids.contains(tag) {
      return
    }
    stack.append((tag, style))
    if Self.blocks.contains(tag) {
      breakLine()
    }
    switch tag {
    case "b", "strong": style.bold = true
    case "i", "em", "cite", "dfn": style.italic = true
    case "code", "kbd", "samp", "tt": style.mono = true
    case "s", "del", "strike": style.strike = true
    case "a": style.link = Self.url(Self.attribute("href", in: raw))
    case "h1", "h2", "h3", "h4", "h5", "h6":
      style.bold = true
      style.scale = ["h1": 1.45, "h2": 1.3, "h3": 1.15][tag] ?? 1
      style.before = 4
      style.after = 4
    case "pre":
      style.pre = true
      style.mono = true
    case "blockquote":
      style.quoted = true
      style.indent += 14
    case "summary":
      style.bold = true
    case "ul", "ol":
      lists.append((tag == "ol", 0))
      style.indent += 18
      style.first = nil
      style.after = 2
    case "li":
      guard !lists.isEmpty else { break }
      lists[lists.count - 1].count += 1
      let depth = CGFloat(lists.count)
      let marker = lists[lists.count - 1].ordered ? "\(lists[lists.count - 1].count)." : "\u{2022}"
      style.after = 2
      style.first = depth * 18 - 14
      style.indent = depth * 18 + 2
      style.tab = depth * 18 + 2
      let saved = style
      append(marker + "\t", collapse: false)
      style = saved
      style.first = nil
    case "table":
      tables += 1
      if tables == 1 {
        rows = []
      }
    case "tr":
      if tables == 1 {
        rows.append([])
      }
    case "td", "th":
      if tag == "th" {
        style.bold = true
      }
      if tables == 1 {
        buffers.append(NSMutableAttributedString())
        style.after = 0
        pending.append(out)
      }
    default:
      break
    }
  }

  func finishCell() {
    guard tables == 1, let cell = pending.popLast() else { return }
    buffers.removeLast()
    while cell.length > 0, cell.mutableString.character(at: cell.length - 1) == 10 {
      cell.deleteCharacters(in: NSRange(location: cell.length - 1, length: 1))
    }
    if !rows.isEmpty {
      rows[rows.count - 1].append(cell)
    }
  }

  func close(_ tag: String) {
    guard let index = stack.lastIndex(where: { $0.tag == tag }) else { return }
    for entry in stack[(index + 1)...].reversed() where entry.tag == "td" || entry.tag == "th" {
      finishCell()
    }
    if tag == "pre" {
      while out.length > 0, out.mutableString.character(at: out.length - 1) == 0x2028 {
        out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1))
      }
    }
    if Self.blocks.contains(tag) {
      breakLine()
    }
    switch tag {
    case "td", "th":
      finishCell()
    case "table":
      tables -= 1
      if tables == 0 {
        style = stack[index].style
        emitTable()
      }
    case "ul", "ol":
      if !lists.isEmpty { lists.removeLast() }
    default:
      break
    }
    style = stack[index].style
    stack.removeSubrange(index...)
  }

  func emitTable() {
    let columns = rows.map(\.count).max() ?? 0
    guard columns > 0 else { return }
    breakLine()
    let table = NSTextTable()
    table.numberOfColumns = columns
    table.layoutAlgorithm = .automaticLayoutAlgorithm
    table.collapsesBorders = true
    table.setContentWidth(100, type: .percentageValueType)
    for (row, cells) in rows.enumerated() {
      for column in 0..<columns {
        let block = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
        block.setWidth(1, type: .absoluteValueType, for: .border)
        block.setBorderColor(Theme.cardEdge)
        block.setWidth(4, type: .absoluteValueType, for: .padding)
        let text = column < cells.count ? cells[column] : NSMutableAttributedString()
        if text.length == 0 {
          text.append(NSAttributedString(string: " ", attributes: attributes(style)))
        }
        text.append(NSAttributedString(string: "\n", attributes: attributes(style)))
        let para = NSMutableParagraphStyle()
        para.textBlocks = [block]
        para.paragraphSpacing = 0
        text.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: text.length))
        out.append(text)
      }
    }
    let gap = NSMutableParagraphStyle()
    gap.paragraphSpacing = 0
    out.append(NSAttributedString(string: "\n", attributes: [.font: font(style), .paragraphStyle: gap]))
  }

  func run(_ html: String) -> NSAttributedString {
    var rest = Substring(html)
    while !rest.isEmpty {
      guard let lt = rest.firstIndex(of: "<") else {
        append(Self.decode(rest))
        break
      }
      if lt > rest.startIndex {
        append(Self.decode(rest[..<lt]))
      }
      rest = rest[lt...]
      if rest.hasPrefix("<!--") {
        rest = rest.range(of: "-->").map { rest[$0.upperBound...] } ?? ""
        continue
      }
      let next = rest.dropFirst().first
      guard let next, next.isLetter || next == "/" || next == "!" || next == "?" else {
        append("<")
        rest = rest.dropFirst()
        continue
      }
      guard let gt = rest.firstIndex(of: ">") else {
        append(Self.decode(rest))
        break
      }
      let raw = rest[rest.index(after: rest.startIndex)..<gt]
      rest = rest[rest.index(after: gt)...]
      if raw.hasPrefix("!") || raw.hasPrefix("?") {
        continue
      }
      let closing = raw.hasPrefix("/")
      let name = String(raw.drop(while: { $0 == "/" }).prefix(while: { !$0.isWhitespace && $0 != "/" })).lowercased()
      if closing {
        close(name)
      } else if Self.skipped.contains(name) {
        if let end = rest.range(of: "</\(name)", options: .caseInsensitive), let stop = rest[end.upperBound...].firstIndex(of: ">") {
          rest = rest[rest.index(after: stop)...]
        } else {
          rest = ""
        }
      } else {
        open(name, raw)
        if raw.hasSuffix("/") && !Self.voids.contains(name) {
          close(name)
        }
      }
    }
    while let last = stack.last {
      close(last.tag)
    }
    let result = buffers[0]
    while result.length > 0, [10, 32, 0x2028].contains(result.mutableString.character(at: result.length - 1)) {
      result.deleteCharacters(in: NSRange(location: result.length - 1, length: 1))
    }
    return result
  }
}

@MainActor
enum ReviewRender {
  static let cap: CGFloat = 12
  static let slack: CGFloat = 1.25

  struct Plan {
    let text: NSAttributedString
    let height: CGFloat
    let long: Bool
  }

  static var expandedNotes: Set<String> = []

  private static var texts: [String: NSAttributedString] = [:]
  private static var heights: [String: CGFloat] = [:]

  static func rich(_ note: ReviewNote) -> Bool {
    ReviewMarkup.needsRich(note.body)
  }

  static func text(_ note: ReviewNote, size: CGFloat) -> NSAttributedString {
    let key = "\(note.id)|\(note.updated)|\(note.body.hashValue)|\(note.html?.hashValue ?? 0)|\(size)"
    if let found = texts[key] {
      return found
    }
    if texts.count > 600 {
      texts = [:]
      heights = [:]
    }
    let start = ContinuousClock.now
    let html = note.html ?? ReviewMarkup.html(fromMarkdown: note.body)
    let result = HTMLRenderer(size: size).run(html)
    texts[key] = result
    report("review-markup-ms=\(Timing.preciseMs(since: start))")
    return result
  }

  static func plain(_ note: ReviewNote) -> String {
    guard rich(note) else { return note.body }
    return text(note, size: 13).string
      .replacingOccurrences(of: "\n", with: " ")
      .replacingOccurrences(of: "\u{2028}", with: " ")
  }

  private static func measure(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
    let storage = NSTextStorage(attributedString: text)
    let manager = NSLayoutManager()
    let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    manager.addTextContainer(container)
    storage.addLayoutManager(manager)
    manager.ensureLayout(for: container)
    return ceil(manager.usedRect(for: container).height)
  }

  static func plan(_ note: ReviewNote, width: CGFloat, size: CGFloat, expanded: Bool) -> Plan {
    let body = text(note, size: size)
    let key = "\(note.id)|\(note.updated)|\(note.body.hashValue)|\(note.html?.hashValue ?? 0)|\(size)|\(Int(width))"
    let full: CGFloat
    if let found = heights[key] {
      full = found
    } else {
      full = measure(body, width: width)
      heights[key] = full
    }
    let limit = ceil(size * 1.3 * cap)
    let long = full > limit * slack
    return Plan(text: body, height: long && !expanded ? limit : full, long: long)
  }
}

@MainActor
final class ReviewRichText: NSTextView {
  init(text: NSAttributedString, width: CGFloat, height: CGFloat) {
    let storage = NSTextStorage(attributedString: text)
    let manager = NSLayoutManager()
    let container = NSTextContainer(size: NSSize(width: width, height: height))
    container.lineFragmentPadding = 0
    manager.addTextContainer(container)
    storage.addLayoutManager(manager)
    super.init(frame: NSRect(x: 0, y: 0, width: width, height: height), textContainer: container)
    isEditable = false
    isSelectable = true
    drawsBackground = false
    textContainerInset = .zero
    isVerticallyResizable = false
    isHorizontallyResizable = false
    isRichText = true
    linkTextAttributes = [
      .foregroundColor: Theme.accent,
      .underlineStyle: NSUnderlineStyle.single.rawValue,
      .cursor: NSCursor.pointingHand
    ]
    setAccessibilityIdentifier("review.markup")
    setAccessibilityLabel("Comment")
    var links: [String] = []
    text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, _, _ in
      if let url = value as? URL {
        links.append(url.absoluteString)
      }
    }
    if !links.isEmpty {
      setAccessibilityHelp("Links: " + links.joined(separator: " "))
    }
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func scrollWheel(with event: NSEvent) {
    nextResponder?.scrollWheel(with: event)
  }
}

@MainActor
final class ReviewRichBlock: NSView {
  private let note: ReviewNote
  private let noteKey: String
  private let size: CGFloat
  private var expanded: Bool
  private var plan: ReviewRender.Plan?
  private var shown: ReviewRichText?
  private var measured: CGFloat = 0
  private let toggle = NSButton(title: "Show more", target: nil, action: nil)

  init(note: ReviewNote, scope: String, size: CGFloat) {
    self.note = note
    self.size = size
    noteKey = "\(scope)|\(note.id)"
    expanded = ReviewRender.expandedNotes.contains(noteKey)
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    toggle.target = self
    toggle.action = #selector(togglePressed)
    toggle.isBordered = false
    toggle.setAccessibilityIdentifier("review.markup.more")
    toggle.cell?.setAccessibilityIdentifier("review.markup.more")
    toggle.isHidden = true
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var isFlipped: Bool {
    true
  }

  override var intrinsicContentSize: NSSize {
    guard let plan else { return NSSize(width: NSView.noIntrinsicMetric, height: size * 1.3) }
    return NSSize(width: NSView.noIntrinsicMetric, height: plan.height + (plan.long ? 20 : 0))
  }

  override func layout() {
    super.layout()
    let width = floor(bounds.width)
    guard width > 0, width != measured || plan == nil else { return }
    measured = width
    build(width: width)
    invalidateIntrinsicContentSize()
  }

  private func build(width: CGFloat) {
    let next = ReviewRender.plan(note, width: width, size: size, expanded: expanded)
    plan = next
    shown?.removeFromSuperview()
    let view = ReviewRichText(text: next.text, width: width, height: next.height)
    view.frame = NSRect(x: 0, y: 0, width: width, height: next.height)
    addSubview(view)
    shown = view
    toggle.isHidden = !next.long
    toggle.attributedTitle = NSAttributedString(
      string: expanded ? "Show less" : "Show more",
      attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: Theme.accent]
    )
    toggle.sizeToFit()
    toggle.frame.origin = NSPoint(x: 0, y: next.height + 2)
    if toggle.superview == nil {
      addSubview(toggle)
    }
  }

  @objc private func togglePressed() {
    expanded.toggle()
    if expanded {
      ReviewRender.expandedNotes.insert(noteKey)
    } else {
      ReviewRender.expandedNotes.remove(noteKey)
    }
    measured = 0
    needsLayout = true
  }
}

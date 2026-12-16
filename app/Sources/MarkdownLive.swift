import AppKit

extension NSAttributedString.Key {
  static let mdStale = NSAttributedString.Key("glance.mdStale")
  static let mdHide = NSAttributedString.Key("glance.mdHide")
  static let mdBullet = NSAttributedString.Key("glance.mdBullet")
  static let mdGhost = NSAttributedString.Key("glance.mdGhost")
  static let mdTask = NSAttributedString.Key("glance.mdTask")
  static let mdQuote = NSAttributedString.Key("glance.mdQuote")
  static let mdCode = NSAttributedString.Key("glance.mdCode")
  static let mdCodeBlock = NSAttributedString.Key("glance.mdCodeBlock")
  static let mdRule = NSAttributedString.Key("glance.mdRule")
  static let mdLink = NSAttributedString.Key("glance.mdLink")
  static let mdNumber = NSAttributedString.Key("glance.mdNumber")
}

@MainActor
enum MarkdownStyle {
  struct Bits {
    static let strong: UInt32 = 1
    static let emphasis: UInt32 = 1 << 1
    static let strike: UInt32 = 1 << 2
    static let code: UInt32 = 1 << 3
    static let link: UInt32 = 1 << 4
    static let url: UInt32 = 1 << 5
    static let hide: UInt32 = 1 << 6
    static let marker: UInt32 = 1 << 7
    static let ghost: UInt32 = 1 << 8
    static let bullet: UInt32 = 1 << 9
    static let task: UInt32 = 1 << 10
    static let checked: UInt32 = 1 << 11
    static let done: UInt32 = 1 << 12
    static let quote: UInt32 = 1 << 13
    static let codeBlock: UInt32 = 1 << 14
    static let rule: UInt32 = 1 << 15
    static let table: UInt32 = 1 << 16
    static let tableHead: UInt32 = 1 << 17
    static let number: UInt32 = 1 << 18
    static let headingShift: UInt32 = 20
  }

  private struct Key: Hashable {
    let style: UInt32
    let token: TokenKind?
    let pad: UInt32
  }

  static let bodySize: CGFloat = 14
  static let codeSize: CGFloat = 12.5
  static let maxWidth: CGFloat = 760
  static let codeInset: CGFloat = 14
  static let quoteInset: CGFloat = 18
  static let quoteStep: CGFloat = 10
  static let body = NSFont.systemFont(ofSize: bodySize)
  static let mono = NSFont.monospacedSystemFont(ofSize: codeSize, weight: .regular)
  static let monoWidth = ("0" as NSString).size(withAttributes: [.font: mono]).width
  static let headingSizes: [CGFloat] = [26, 21, 17.5, 15.5, 14, 13]

  static let marker = Theme.token("mdMarker", light: (0x1F2328, 0.32), dark: (0xF7F7EE, 0.3))
  static let codeBackground = Theme.token("mdCode", light: (0x000000, 0.05), dark: (0xFFFFFF, 0.07))
  static let blockBackground = Theme.token("mdBlock", light: 0xF6F7F9, dark: 0x30323F)
  static let blockBorder = Theme.token("mdBlockBorder", light: (0x000000, 0.06), dark: (0xFFFFFF, 0.06))
  static let quoteBar = Theme.token("mdQuoteBar", light: (0x0667D8, 0.35), dark: (0xB696F7, 0.45))
  static let rule = Theme.token("mdRule", light: (0x000000, 0.12), dark: (0xFFFFFF, 0.14))
  static let tableLine = Theme.token("mdTableLine", light: (0x000000, 0.14), dark: (0xFFFFFF, 0.16))
  static let tableHead = Theme.token("mdTableHead", light: (0x000000, 0.32), dark: (0xFFFFFF, 0.36))

  static let paragraph: NSParagraphStyle = {
    let style = NSMutableParagraphStyle()
    style.lineHeightMultiple = 1.22
    style.paragraphSpacing = 1
    return style
  }()

  static var base: [NSAttributedString.Key: Any] {
    [
      .font: body,
      .foregroundColor: Theme.text,
      .paragraphStyle: paragraph
    ]
  }

  static var stale: [NSAttributedString.Key: Any] {
    var attributes = base
    attributes[.mdStale] = true
    return attributes
  }

  private static var cache: [Key: [NSAttributedString.Key: Any]] = [:]

  static func attributes(_ run: MdRun) -> [NSAttributedString.Key: Any] {
    let key = Key(style: run.style, token: run.token, pad: run.pad)
    if let hit = cache[key] {
      return hit
    }
    let made = make(key)
    cache[key] = made
    return made
  }

  private static func make(_ key: Key) -> [NSAttributedString.Key: Any] {
    let style = key.style
    let has = { (bit: UInt32) in style & bit != 0 }
    let level = Int((style >> Bits.headingShift) & 7)
    let monospaced = has(Bits.code) || has(Bits.codeBlock) || has(Bits.table)
    var size = monospaced ? codeSize : bodySize
    var weight: NSFont.Weight = .regular
    if level > 0 {
      size = headingSizes[level - 1] * (monospaced ? 0.9 : 1)
      weight = level <= 2 ? .bold : .semibold
    }
    if has(Bits.strong) || has(Bits.tableHead) {
      weight = .bold
    }
    var font = monospaced
      ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
      : NSFont.systemFont(ofSize: size, weight: weight)
    if has(Bits.emphasis) {
      font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
    }
    var color: NSColor = level == 6 ? Theme.muted : Theme.text
    if has(Bits.done) || has(Bits.quote) || has(Bits.strike) {
      color = Theme.muted
    }
    if has(Bits.link) {
      color = Theme.accent
    }
    if let token = key.token, let syntax = Palette.syntax(token) {
      color = syntax
    }
    if has(Bits.bullet) {
      color = Theme.muted
    }
    if has(Bits.hide) || has(Bits.marker) {
      color = marker
    }
    if has(Bits.ghost) {
      color = .clear
    }
    var out: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: color,
      .paragraphStyle: paragraph(level: level, code: has(Bits.codeBlock), quote: has(Bits.quote), table: has(Bits.table))
    ]
    if has(Bits.strike) {
      out[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
      out[.strikethroughColor] = Theme.muted
    }
    if key.pad > 0 {
      out[.kern] = CGFloat(key.pad) * monoWidth
    }
    let flags: [(UInt32, NSAttributedString.Key)] = [
      (Bits.hide, .mdHide),
      (Bits.bullet, .mdBullet),
      (Bits.ghost, .mdGhost),
      (Bits.quote, .mdQuote),
      (Bits.code, .mdCode),
      (Bits.codeBlock, .mdCodeBlock),
      (Bits.rule, .mdRule),
      (Bits.link, .mdLink),
      (Bits.number, .mdNumber),
      (Bits.table, .mdTable)
    ]
    for (bit, name) in flags where has(bit) {
      out[name] = true
    }
    if has(Bits.task) {
      out[.mdTask] = has(Bits.checked)
    }
    return out
  }

  private static var paragraphs: [Int: NSParagraphStyle] = [:]

  private static func paragraph(level: Int, code: Bool, quote: Bool, table: Bool) -> NSParagraphStyle {
    let key = level * 8 + (code ? 1 : 0) + (quote ? 2 : 0) + (table ? 4 : 0)
    if let hit = paragraphs[key] {
      return hit
    }
    let style = NSMutableParagraphStyle()
    style.setParagraphStyle(paragraph)
    if level > 0 {
      style.lineHeightMultiple = 1.1
      style.paragraphSpacingBefore = level <= 2 ? 10 : 6
      style.paragraphSpacing = level <= 2 ? 4 : 2
    }
    if code {
      style.lineHeightMultiple = 1.18
      style.paragraphSpacing = 0
      style.firstLineHeadIndent = codeInset
      style.headIndent = codeInset
      style.tailIndent = -codeInset
    }
    if quote {
      style.firstLineHeadIndent = quoteInset
      style.headIndent = quoteInset
    }
    if table {
      style.paragraphSpacing = 0
    }
    paragraphs[key] = style
    return style
  }
}

final class MarkdownLayoutManager: NSLayoutManager {
  struct Colors {
    let block: NSColor
    let border: NSColor
    let quote: NSColor
    let rule: NSColor
    let code: NSColor
    let accent: NSColor
    let box: NSColor
    let grid: NSColor
    let head: NSColor
    let step: CGFloat
  }

  nonisolated(unsafe) var markdown = false
  nonisolated(unsafe) var revealed = NSRange(location: NSNotFound, length: 0)
  nonisolated(unsafe) var tables: [MarkdownTableBlock] = []
  nonisolated(unsafe) var findText = ""
  nonisolated(unsafe) var folding = false
  nonisolated(unsafe) var monoDrawn = 0
  nonisolated(unsafe) var counting = false

  override func processEditing(
    for textStorage: NSTextStorage,
    edited editMask: NSTextStorageEditActions,
    range newCharRange: NSRange,
    changeInLength delta: Int,
    invalidatedRange invalidatedCharRange: NSRange
  ) {
    if !folding {
      forget(edited: newCharRange, delta: delta)
    }
    super.processEditing(for: textStorage, edited: editMask, range: newCharRange, changeInLength: delta, invalidatedRange: invalidatedCharRange)
  }

  override func showCGGlyphs(
    _ glyphs: UnsafePointer<CGGlyph>,
    positions: UnsafePointer<CGPoint>,
    count glyphCount: Int,
    font: NSFont,
    textMatrix: CGAffineTransform,
    attributes: [NSAttributedString.Key: Any] = [:],
    in graphicsContext: CGContext
  ) {
    if counting, font.isFixedPitch {
      monoDrawn += glyphCount
    }
    super.showCGGlyphs(
      glyphs,
      positions: positions,
      count: glyphCount,
      font: font,
      textMatrix: textMatrix,
      attributes: attributes,
      in: graphicsContext
    )
  }

  override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
    if markdown, let storage = textStorage, let container = textContainers.first {
      let colors = MainActor.assumeIsolated {
        Colors(
          block: MarkdownStyle.blockBackground,
          border: MarkdownStyle.blockBorder,
          quote: MarkdownStyle.quoteBar,
          rule: MarkdownStyle.rule,
          code: MarkdownStyle.codeBackground,
          accent: Theme.accent,
          box: Theme.muted.withAlphaComponent(0.7),
          grid: MarkdownStyle.tableLine,
          head: MarkdownStyle.tableHead,
          step: MarkdownStyle.quoteStep
        )
      }
      let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
      drawBlocks(storage, container: container, chars: chars, origin: origin, colors: colors)
      drawInline(storage, container: container, chars: chars, origin: origin, colors: colors)
      drawTables(storage, container: container, chars: chars, origin: origin, colors: colors)
    }
    super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
  }

  override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
    guard markdown, glyphsToShow.length > 0 else {
      super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
      return
    }
    let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
    var from = glyphsToShow.location
    let end = NSMaxRange(glyphsToShow)
    for block in tableBlocks(in: chars) where foldedGrid(block) != nil {
      let folded = glyphRange(forCharacterRange: block.range, actualCharacterRange: nil)
      let stop = min(folded.location, end)
      if stop > from {
        super.drawGlyphs(forGlyphRange: NSRange(location: from, length: stop - from), at: origin)
      }
      from = max(from, NSMaxRange(folded))
    }
    if from < end {
      super.drawGlyphs(forGlyphRange: NSRange(location: from, length: end - from), at: origin)
    }
  }

  func isRevealed(_ range: NSRange) -> Bool {
    revealed.location != NSNotFound && NSIntersectionRange(range, revealed).length > 0
  }

  private func fragments(_ range: NSRange, _ body: (NSRect) -> Void) {
    let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
    withoutActuallyEscaping(body) { body in
      enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, _, _ in
        body(rect)
      }
    }
  }

  private func quoteDepth(_ storage: NSTextStorage, at index: Int) -> Int {
    guard index >= 0, index < storage.length, let value = storage.attribute(.mdQuote, at: index, effectiveRange: nil) else {
      return 0
    }
    return value as? Int ?? 1
  }

  private func drawQuotes(_ storage: NSTextStorage, chars: NSRange, origin: NSPoint, colors: Colors) {
    let text = storage.mutableString
    guard chars.length > 0, NSMaxRange(chars) <= text.length else { return }
    let span = text.lineRange(for: chars)
    var lines: [(range: NSRange, depth: Int)] = []
    var at = span.location
    while at < NSMaxRange(span) {
      let line = text.lineRange(for: NSRange(location: at, length: 0))
      at = NSMaxRange(line)
      lines.append((line, quoteDepth(storage, at: line.location)))
    }
    let deepest = lines.map(\.depth).max() ?? 0
    guard deepest > 0 else { return }
    let before = span.location > 0 ? text.lineRange(for: NSRange(location: span.location - 1, length: 0)) : nil
    let after = NSMaxRange(span) < text.length ? NSMaxRange(span) : nil
    colors.quote.setFill()
    for level in 0..<deepest {
      var index = 0
      while index < lines.count {
        guard lines[index].depth > level else {
          index += 1
          continue
        }
        let first = index
        while index < lines.count, lines[index].depth > level {
          index += 1
        }
        let last = index - 1
        var rect = NSRect.null
        for line in lines[first...last] {
          var start = line.range.location
          while start < NSMaxRange(line.range), !isRevealed(line.range), storage.attribute(.mdHide, at: start, effectiveRange: nil) != nil {
            start += 1
          }
          fragments(NSRange(location: start, length: NSMaxRange(line.range) - start)) { rect = rect.union($0) }
        }
        guard !rect.isNull else { continue }
        var top = round(rect.minY + origin.y)
        var bottom = round(rect.maxY + origin.y)
        if first == 0, let before, quoteDepth(storage, at: before.location) > level {
          top -= 8
        }
        if last == lines.count - 1, let after, quoteDepth(storage, at: after) > level {
          bottom += 8
        }
        NSBezierPath(
          roundedRect: NSRect(x: origin.x + 4 + CGFloat(level) * colors.step, y: top, width: 3, height: bottom - top),
          xRadius: 1.5,
          yRadius: 1.5
        ).fill()
      }
    }
  }

  private func drawBlocks(_ storage: NSTextStorage, container: NSTextContainer, chars: NSRange, origin: NSPoint, colors: Colors) {
    let width = container.size.width
    storage.enumerateAttribute(.mdCodeBlock, in: chars) { value, range, _ in
      guard value != nil else { return }
      var rect = NSRect.null
      fragments(range) { rect = rect.union($0) }
      guard !rect.isNull else { return }
      var full = NSRange()
      let window = NSRange(location: max(0, range.location - 1), length: min(storage.length, NSMaxRange(range) + 1) - max(0, range.location - 1))
      _ = storage.attribute(.mdCodeBlock, at: range.location, longestEffectiveRange: &full, in: window)
      let openTop = full.location < range.location
      let openBottom = NSMaxRange(full) > NSMaxRange(range)
      var box = NSRect(x: origin.x + 2, y: rect.minY + origin.y, width: width - 4, height: rect.height)
      if openTop {
        box.origin.y -= 8
        box.size.height += 8
      }
      if openBottom {
        box.size.height += 8
      }
      let path = NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7)
      colors.block.setFill()
      path.fill()
      colors.border.setStroke()
      path.lineWidth = 1
      path.stroke()
    }
    drawQuotes(storage, chars: chars, origin: origin, colors: colors)
    storage.enumerateAttribute(.mdRule, in: chars) { value, range, _ in
      guard value != nil, !isRevealed(range) else { return }
      colors.rule.setFill()
      fragments(range) { rect in
        NSRect(x: origin.x + 4, y: floor(rect.midY + origin.y), width: width - 8, height: 1).fill()
      }
    }
  }

  private func drawInline(_ storage: NSTextStorage, container: NSTextContainer, chars: NSRange, origin: NSPoint, colors: Colors) {
    storage.enumerateAttribute(.mdCode, in: chars) { value, range, _ in
      guard value != nil, grid(at: range.location) == nil else { return }
      let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      colors.code.setFill()
      enumerateEnclosingRects(
        forGlyphRange: glyphs,
        withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
        in: container
      ) { rect, _ in
        let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? NSFont.systemFont(ofSize: 12)
        let height = ceil(font.ascender - font.descender) + 3
        let box = NSRect(
          x: rect.minX + origin.x - 3,
          y: rect.maxY + origin.y - height - (rect.height - height) / 2 + 1,
          width: rect.width + 6,
          height: height
        )
        NSBezierPath(roundedRect: box.offsetBy(dx: 0, dy: -1), xRadius: 4, yRadius: 4).fill()
      }
    }
    storage.enumerateAttribute(.mdTask, in: chars) { value, range, _ in
      guard let checked = value as? Bool, !isRevealed(range) else { return }
      let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      let rect = boundingRect(forGlyphRange: glyphs, in: container)
      let line = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
      let baseline = line.minY + location(forGlyphAt: glyphs.location).y
      let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? NSFont.systemFont(ofSize: 14)
      let side: CGFloat = 14
      let box = NSRect(
        x: rect.minX + origin.x + (rect.width - side) / 2,
        y: baseline + origin.y - font.xHeight / 2 - side / 2,
        width: side,
        height: side
      )
      let path = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
      if checked {
        colors.accent.setFill()
        path.fill()
        let tick = NSBezierPath()
        tick.move(to: NSPoint(x: box.minX + 3.5, y: box.midY))
        tick.line(to: NSPoint(x: box.minX + 6, y: box.maxY - 3.5))
        tick.line(to: NSPoint(x: box.maxX - 3.2, y: box.minY + 3.8))
        tick.lineWidth = 1.8
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        NSColor.white.setStroke()
        tick.stroke()
      } else {
        colors.box.setStroke()
        path.lineWidth = 1.3
        let inner = NSBezierPath(roundedRect: box.insetBy(dx: 0.65, dy: 0.65), xRadius: 3.5, yRadius: 3.5)
        inner.lineWidth = 1.3
        inner.stroke()
      }
    }
  }
}

@MainActor
final class MarkdownStyler: NSObject, NSLayoutManagerDelegate {
  weak var textView: NSTextView?
  var onLink: ((Int) -> Bool)?
  private var revealedStart = NSNotFound
  private var renumbering = false
  private var removedBreak = false
  nonisolated(unsafe) private var bulletGlyphs: [NSFont: CGGlyph] = [:]

  init(textView: NSTextView) {
    self.textView = textView
    super.init()
  }

  private var storage: NSTextStorage? {
    textView?.textStorage
  }

  private var manager: MarkdownLayoutManager? {
    textView?.layoutManager as? MarkdownLayoutManager
  }

  private func caretLines() -> NSRange {
    guard let textView, let storage else { return NSRange(location: NSNotFound, length: 0) }
    let text = storage.mutableString
    let selection = textView.selectedRange()
    guard NSMaxRange(selection) <= text.length else { return NSRange(location: NSNotFound, length: 0) }
    return text.lineRange(for: selection)
  }

  func reset() {
    revealedStart = NSNotFound
    manager?.revealed = NSRange(location: NSNotFound, length: 0)
  }

  func caretMoved() {
    guard let manager, let storage else { return }
    let lines = caretLines()
    let old = manager.revealed
    guard lines.location != revealedStart else {
      manager.revealed = lines
      syncTables(in: old, lines, length: storage.length)
      return
    }
    revealedStart = lines.location
    manager.revealed = lines
    for range in [old, lines] where range.location != NSNotFound && NSMaxRange(range) <= storage.length {
      refresh(range)
    }
    syncTables(in: old, lines, length: storage.length)
  }

  private func syncTables(in first: NSRange, _ second: NSRange, length: Int) {
    for range in [first, second] where range.location != NSNotFound && NSMaxRange(range) <= length {
      syncTables(in: range)
    }
  }

  func findChanged(_ text: String) {
    guard let manager, let storage, manager.findText != text else { return }
    manager.findText = text
    syncTables(in: NSRange(location: 0, length: storage.length))
  }

  private func refresh(_ range: NSRange) {
    guard let manager, let storage, range.length > 0 else { return }
    manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
    if NSIntersectionRange(range, manager.revealed).length > 0 {
      storage.enumerateAttribute(.mdGhost, in: range) { value, ghost, _ in
        guard value != nil else { return }
        manager.addTemporaryAttribute(.foregroundColor, value: MarkdownStyle.marker, forCharacterRange: ghost)
      }
    }
    manager.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
    manager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
    manager.invalidateDisplay(forCharacterRange: range)
  }

  func apply(_ range: NSRange, _ runs: [MdRun]) {
    guard let storage, NSMaxRange(range) <= storage.length else { return }
    storage.beginEditing()
    storage.setAttributes(MarkdownStyle.base, range: range)
    for run in runs {
      let span = NSRange(location: Int(run.range.start), length: Int(run.range.length))
      guard NSMaxRange(span) <= storage.length else { continue }
      storage.setAttributes(MarkdownStyle.attributes(run), range: span)
    }
    hang(range)
    storage.endEditing()
    if let manager {
      syncTables(in: range, restyled: true)
      if NSIntersectionRange(range, manager.revealed).length > 0 {
        refresh(manager.revealed)
      }
    }
  }

  private func syncTables(in range: NSRange, restyled: Bool = false) {
    guard let manager, let storage else { return }
    for block in manager.tableBlocks(in: range) {
      let grid = manager.foldedGrid(block)
      let mode: NSLineBreakMode = grid != nil ? .byClipping : .byWordWrapping
      let shape = grid.map { $0.widths + $0.heights } ?? []
      let current = (storage.attribute(.paragraphStyle, at: block.range.location, effectiveRange: nil) as? NSParagraphStyle)?.lineBreakMode
      if current != mode || block.laidOut != shape {
        setMode(mode, in: block.range)
        relayout(block.range)
        block.laidOut = shape
      } else if restyled {
        let part = NSIntersectionRange(range, block.range)
        setMode(mode, in: part)
        relayout(part)
      }
    }
  }

  private func relayout(_ range: NSRange) {
    guard let manager else { return }
    manager.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
    manager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
    manager.invalidateDisplay(forCharacterRange: range)
  }

  private func setMode(_ mode: NSLineBreakMode, in range: NSRange) {
    guard let manager, let storage, range.length > 0 else { return }
    manager.folding = true
    defer { manager.folding = false }
    storage.beginEditing()
    storage.enumerateAttribute(.paragraphStyle, in: range) { value, run, _ in
      guard let style = value as? NSParagraphStyle,
            style.lineBreakMode != mode,
            let copy = style.mutableCopy() as? NSMutableParagraphStyle
      else { return }
      copy.lineBreakMode = mode
      storage.addAttribute(.paragraphStyle, value: copy, range: run)
    }
    storage.endEditing()
  }

  private func complete(_ range: NSRange, _ buffer: EditBuffer) {
    guard let storage, range.length > 0 else { return }
    let text = storage.mutableString
    func table(_ at: Int) -> Bool {
      storage.attribute(.mdTable, at: at, effectiveRange: nil) != nil
    }
    func open(_ line: NSRange) -> Bool {
      storage.attribute(.mdStale, at: line.location, effectiveRange: nil) != nil
        && !text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var start = range.location
    var end = NSMaxRange(range)
    if table(range.location) {
      while start > 0 {
        let before = text.lineRange(for: NSRange(location: start - 1, length: 0))
        guard open(before) else { break }
        start = before.location
      }
    }
    if table(text.lineRange(for: NSRange(location: end - 1, length: 0)).location) {
      while end < text.length {
        let after = text.lineRange(for: NSRange(location: end, length: 0))
        guard open(after) else { break }
        end = NSMaxRange(after)
      }
    }
    guard start < range.location || end > NSMaxRange(range) else { return }
    let span = NSRange(location: start, length: end - start)
    guard let runs = buffer.markdownRuns(start: UInt32(span.location), length: UInt32(span.length)) else { return }
    apply(span, runs)
  }

  private func hang(_ range: NSRange) {
    guard let storage else { return }
    let text = storage.mutableString
    var at = range.location
    while at < NSMaxRange(range) {
      let line = text.lineRange(for: NSRange(location: at, length: 0))
      at = NSMaxRange(line)
      hang(line: line, text)
    }
  }

  private func hang(line: NSRange, _ text: NSMutableString) {
    guard let storage else { return }
    var end = 0
    text.getLineStart(nil, end: nil, contentsEnd: &end, for: line)
    let content = NSRange(location: line.location, length: end - line.location)
    guard content.length > 0 else { return }
    let code = storage.attribute(.mdCodeBlock, at: line.location, effectiveRange: nil) != nil
    let source = text.substring(with: content) as NSString
    var depth = 0
    var rest = 0
    if storage.attribute(.mdQuote, at: line.location, effectiveRange: nil) != nil {
      depth = 1
      if let m = Self.quote?.firstMatch(in: source as String, range: NSRange(location: 0, length: source.length)) {
        depth = max(1, source.substring(with: m.range).filter { $0 == ">" }.count)
        rest = m.range.length
      }
    }
    var width: CGFloat = 0
    let tail = source.substring(from: rest) as NSString
    if !code, let m = Self.list?.firstMatch(in: tail as String, range: NSRange(location: 0, length: tail.length)) {
      let marker = line.location + rest + m.range(at: 2).location
      let task = m.range(at: 6).location != NSNotFound
      let bullet = storage.attribute(.mdBullet, at: marker, effectiveRange: nil) != nil
      let ghost = task && storage.attribute(.mdGhost, at: marker, effectiveRange: nil) != nil
      let number = storage.attribute(.mdNumber, at: marker, effectiveRange: nil) != nil
      if bullet || ghost || number {
        var prefix = tail.substring(with: m.range) as NSString
        if bullet {
          prefix = prefix.replacingCharacters(in: m.range(at: 2), with: "\u{2022}") as NSString
        }
        let measured = prefix.replacingOccurrences(of: "\t", with: "    ")
        width = (measured as NSString).size(withAttributes: [.font: MarkdownStyle.body]).width
      }
    }
    guard depth > 0 || width > 0 else { return }
    let base = depth > 0 ? MarkdownStyle.quoteInset + CGFloat(depth - 1) * MarkdownStyle.quoteStep : 0
    let current = storage.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle
    let style = NSMutableParagraphStyle()
    style.setParagraphStyle(current ?? MarkdownStyle.paragraph)
    style.firstLineHeadIndent = base
    style.headIndent = base + width
    storage.addAttribute(.paragraphStyle, value: style, range: line)
    if depth > 0 {
      storage.addAttribute(.mdQuote, value: depth, range: line)
    }
  }

  func markStale(_ range: NSRange) {
    guard let storage, range.length > 0, NSMaxRange(range) <= storage.length else { return }
    storage.addAttribute(.mdStale, value: true, range: range)
  }

  func staleLines(in range: NSRange) -> NSRange? {
    guard let storage, NSMaxRange(range) <= storage.length else { return nil }
    var found: NSRange?
    storage.enumerateAttribute(.mdStale, in: range) { value, stale, _ in
      guard value != nil else { return }
      found = found.map { NSUnionRange($0, stale) } ?? stale
    }
    return found.map { storage.mutableString.lineRange(for: $0) }
  }

  func styleVisible(_ buffer: EditBuffer, visible: () -> NSRange) -> Bool {
    var styled = false
    for _ in 0..<4 {
      guard let stale = staleLines(in: visible()),
            let runs = buffer.markdownRuns(start: UInt32(stale.location), length: UInt32(stale.length))
      else { break }
      apply(stale, runs)
      complete(stale, buffer)
      styled = true
    }
    return styled
  }

  nonisolated func layoutManager(
    _ layoutManager: NSLayoutManager,
    shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
    properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
    characterIndexes charIndexes: UnsafePointer<Int>,
    font aFont: NSFont,
    forGlyphRange glyphRange: NSRange
  ) -> Int {
    generate(layoutManager, glyphs, props, charIndexes, aFont, glyphRange)
  }

  nonisolated private func generate(
    _ layoutManager: NSLayoutManager,
    _ glyphs: UnsafePointer<CGGlyph>,
    _ props: UnsafePointer<NSLayoutManager.GlyphProperty>,
    _ charIndexes: UnsafePointer<Int>,
    _ font: NSFont,
    _ glyphRange: NSRange
  ) -> Int {
    let count = glyphRange.length
    guard count > 0, let storage = layoutManager.textStorage else { return 0 }
    let first = charIndexes[0]
    let last = charIndexes[count - 1]
    guard last < storage.length else { return 0 }
    let span = NSRange(location: first, length: last - first + 1)
    var touched = false
    storage.enumerateAttributes(in: span) { attributes, _, stop in
      if attributes[.mdHide] != nil || attributes[.mdBullet] != nil {
        touched = true
        stop.pointee = true
      }
    }
    guard touched else { return 0 }
    let revealed = (layoutManager as? MarkdownLayoutManager)?.revealed ?? NSRange(location: NSNotFound, length: 0)
    var nextGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: count))
    var nextProps = Array(UnsafeBufferPointer(start: props, count: count))
    for i in 0..<count {
      let index = charIndexes[i]
      if revealed.location != NSNotFound, NSLocationInRange(index, revealed) {
        continue
      }
      let attributes = storage.attributes(at: index, effectiveRange: nil)
      if attributes[.mdHide] != nil {
        nextProps[i] = .null
      } else if attributes[.mdBullet] != nil {
        nextGlyphs[i] = bullet(font)
      }
    }
    layoutManager.setGlyphs(nextGlyphs, properties: nextProps, characterIndexes: charIndexes, font: font, forGlyphRange: glyphRange)
    return count
  }

  nonisolated func layoutManager(
    _ layoutManager: NSLayoutManager,
    shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
    lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
    baselineOffset: UnsafeMutablePointer<CGFloat>,
    in textContainer: NSTextContainer,
    forGlyphRange glyphRange: NSRange
  ) -> Bool {
    guard glyphRange.length > 0, let manager = layoutManager as? MarkdownLayoutManager else { return false }
    let index = layoutManager.characterIndexForGlyph(at: glyphRange.location)
    guard let grid = manager.grid(at: index) else { return false }
    let height = grid.lineHeight(grid.line(at: index))
    lineFragmentRect.pointee.size.height = height
    lineFragmentUsedRect.pointee.size.height = min(lineFragmentUsedRect.pointee.size.height, height)
    baselineOffset.pointee = floor(height * 0.8)
    return true
  }

  nonisolated private func bullet(_ font: NSFont) -> CGGlyph {
    if let hit = bulletGlyphs[font] {
      return hit
    }
    var glyph: CGGlyph = 0
    var char: UniChar = 0x2022
    CTFontGetGlyphsForCharacters(font, &char, &glyph, 1)
    bulletGlyphs[font] = glyph
    return glyph
  }

  private static let list = try? NSRegularExpression(pattern: "^([ \\t]*)([-*+]|(\\d+)([.)]))([ \\t]+)(\\[[ xX]\\][ \\t]+)?")
  private static let quote = try? NSRegularExpression(pattern: "^([ \\t]*(?:>[ \\t]?)+)")

  private func replace(_ range: NSRange, with text: String) -> Bool {
    guard let textView, let storage, textView.shouldChangeText(in: range, replacementString: text) else { return false }
    storage.replaceCharacters(in: range, with: text)
    textView.didChangeText()
    return true
  }

  private struct Fence {
    let char: Character
    let count: Int
    let bare: Bool
    let ticked: Bool
  }

  private func fence(_ line: String) -> Fence? {
    let trimmed = line.drop { $0 == " " || $0 == "\t" }
    guard let char = trimmed.first, char == "`" || char == "~" else { return nil }
    let run = trimmed.prefix { $0 == char }
    guard run.count >= 3 else { return nil }
    let rest = trimmed.dropFirst(run.count)
    return Fence(
      char: char,
      count: run.count,
      bare: rest.allSatisfy { $0 == " " || $0 == "\t" },
      ticked: rest.contains("`")
    )
  }

  private func inFence(through end: Int, _ buffer: EditBuffer?) -> Bool {
    guard let storage else { return false }
    let from = buffer.map { Int($0.markdownAnchor(offset: UInt32(end))) } ?? 0
    guard from <= end else { return false }
    var open: Fence?
    storage.mutableString.enumerateSubstrings(in: NSRange(location: from, length: end - from), options: .byLines) { line, _, _, _ in
      guard let line, let found = self.fence(line) else { return }
      if let current = open {
        if found.char == current.char, found.count >= current.count, found.bare {
          open = nil
        }
      } else if !(found.char == "`" && found.ticked) {
        open = found
      }
    }
    return open != nil
  }

  func newline(_ buffer: EditBuffer?) -> Bool {
    guard let textView, let storage else { return false }
    let selection = textView.selectedRange()
    let text = storage.mutableString
    let line = text.lineRange(for: NSRange(location: selection.location, length: 0))
    var contentEnd = 0
    text.getLineStart(nil, end: nil, contentsEnd: &contentEnd, for: line)
    let content = NSRange(location: line.location, length: contentEnd - line.location)
    let source = text.substring(with: content)
    if inFence(through: contentEnd, buffer) {
      let indent = String(source.prefix { $0 == " " || $0 == "\t" })
      guard !indent.isEmpty else { return false }
      textView.insertText("\n" + indent, replacementRange: selection)
      return true
    }
    var prefix = ""
    var prefixLength = 0
    var numbered = false
    if let m = Self.list?.firstMatch(in: source, range: NSRange(location: 0, length: content.length)) {
      let ns = source as NSString
      let indent = ns.substring(with: m.range(at: 1))
      let space = ns.substring(with: m.range(at: 5))
      var marker = ns.substring(with: m.range(at: 2))
      if m.range(at: 3).location != NSNotFound, let number = Int(ns.substring(with: m.range(at: 3))) {
        marker = "\(number + 1)\(ns.substring(with: m.range(at: 4)))"
        numbered = true
      }
      let task = m.range(at: 6).location == NSNotFound ? "" : "[ ] "
      prefix = indent + marker + space + task
      prefixLength = m.range.length
    } else if let m = Self.quote?.firstMatch(in: source, range: NSRange(location: 0, length: content.length)) {
      prefix = (source as NSString).substring(with: m.range(at: 1))
      prefixLength = m.range.length
    } else {
      return false
    }
    guard selection.location >= line.location + prefixLength else { return false }
    if prefixLength == content.length && selection.length == 0 {
      guard replace(content, with: "") else { return true }
      textView.setSelectedRange(NSRange(location: content.location, length: 0))
      return true
    }
    textView.undoManager?.beginUndoGrouping()
    textView.insertText("\n" + prefix, replacementRange: selection)
    if numbered {
      renumber(at: textView.selectedRange().location)
    }
    textView.undoManager?.endUndoGrouping()
    return true
  }

  private struct Item {
    let number: NSRange
    let value: Int
  }

  private func item(_ line: String, _ at: Int) -> (indent: Int, item: Item?)? {
    let ns = line as NSString
    guard ns.length > 0, !line.allSatisfy({ $0 == " " || $0 == "\t" }) else { return nil }
    let indent = line.prefix { $0 == " " || $0 == "\t" }.utf16.count
    guard let m = Self.list?.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
          m.range(at: 3).location != NSNotFound,
          let value = Int(ns.substring(with: m.range(at: 3)))
    else { return (indent, nil) }
    return (indent, Item(number: NSRange(location: at + m.range(at: 3).location, length: m.range(at: 3).length), value: value))
  }

  func renumber(at location: Int) {
    guard let textView, let storage, !renumbering else { return }
    let text = storage.mutableString
    guard location <= text.length else { return }
    let anchor = text.lineRange(for: NSRange(location: location, length: 0))
    func parse(_ range: NSRange) -> (indent: Int, item: Item?)? {
      var end = 0
      text.getLineStart(nil, end: nil, contentsEnd: &end, for: range)
      return item(text.substring(with: NSRange(location: range.location, length: end - range.location)), range.location)
    }
    guard let base = parse(anchor), let own = base.item else { return }
    var items = [own]
    var at = anchor.location
    while at > 0 {
      let range = text.lineRange(for: NSRange(location: at - 1, length: 0))
      at = range.location
      guard let found = parse(range), found.indent >= base.indent else { break }
      if found.indent == base.indent {
        guard let entry = found.item else { break }
        items.insert(entry, at: 0)
      }
    }
    at = NSMaxRange(anchor)
    while at < text.length {
      let range = text.lineRange(for: NSRange(location: at, length: 0))
      at = NSMaxRange(range)
      guard let found = parse(range), found.indent >= base.indent else { break }
      if found.indent == base.indent {
        guard let entry = found.item else { break }
        items.append(entry)
      }
    }
    let first = items[0].value
    let changes = items.enumerated().filter { $1.value != first + $0 }
    guard !changes.isEmpty else { return }
    renumbering = true
    defer { renumbering = false }
    textView.undoManager?.beginUndoGrouping()
    var caret = textView.selectedRange()
    for (index, entry) in changes.reversed() {
      let digits = "\(first + index)"
      guard replace(entry.number, with: digits) else { continue }
      if NSMaxRange(entry.number) <= caret.location {
        caret.location += digits.utf16.count - entry.number.length
      }
    }
    textView.setSelectedRange(caret)
    textView.undoManager?.endUndoGrouping()
  }

  func willChange(_ range: NSRange, _ replacement: String) {
    guard !renumbering, let storage, NSMaxRange(range) <= storage.length else { return }
    let removed = storage.mutableString.substring(with: range).filter { $0 == "\n" }.count
    removedBreak = removed > replacement.filter { $0 == "\n" }.count
  }

  func changed() {
    guard removedBreak, !renumbering, let textView else { return }
    removedBreak = false
    renumber(at: textView.selectedRange().location)
  }

  func indent(back: Bool, _ buffer: EditBuffer?) -> Bool {
    guard let textView, let storage else { return false }
    let selection = textView.selectedRange()
    let text = storage.mutableString
    let last = selection.length > 0 ? NSMaxRange(selection) - 1 : selection.location
    let lines = NSUnionRange(
      text.lineRange(for: NSRange(location: selection.location, length: 0)),
      text.lineRange(for: NSRange(location: last, length: 0))
    )
    guard !inFence(through: NSMaxRange(lines), buffer) else { return false }
    var result = ""
    var matched = false
    var firstDelta = 0
    var total = 0
    var first = true
    text.enumerateSubstrings(in: lines, options: [.byLines, .substringNotRequired]) { _, _, enclosing, _ in
      let source = text.substring(with: enclosing)
      var edited = source
      var delta = 0
      if let m = Self.list?.firstMatch(in: source, range: NSRange(location: 0, length: (source as NSString).length)) {
        matched = true
        let unit = m.range(at: 3).location == NSNotFound ? 2 : m.range(at: 2).length + m.range(at: 5).length
        if back {
          let lead = (source as NSString).substring(with: m.range(at: 1))
          let removed = lead.hasPrefix("\t") ? 1 : min(unit, lead.prefix { $0 == " " }.count)
          delta = -removed
          edited = String(source.dropFirst(removed))
        } else {
          delta = unit
          edited = String(repeating: " ", count: unit) + source
        }
      }
      if first {
        firstDelta = delta
        first = false
      }
      total += delta
      result += edited
    }
    guard matched else { return false }
    guard total != 0, replace(lines, with: result) else { return true }
    let start = max(lines.location, selection.location + firstDelta)
    let end = max(start, NSMaxRange(selection) + total)
    textView.setSelectedRange(NSRange(location: start, length: end - start))
    return true
  }

  func toggleTask(at index: Int) -> Bool {
    guard let storage, index < storage.length else { return false }
    var range = NSRange()
    guard let checked = storage.attribute(.mdTask, at: index, effectiveRange: &range) as? Bool, range.length == 3 else {
      return false
    }
    return replace(NSRange(location: range.location + 1, length: 1), with: checked ? " " : "x")
  }

  func click(_ event: NSEvent) -> Bool {
    guard let textView, let manager, let container = textView.textContainer else { return false }
    let point = textView.convert(event.locationInWindow, from: nil)
    let origin = textView.textContainerOrigin
    let local = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
    var fraction: CGFloat = 0
    let glyph = manager.glyphIndex(for: local, in: container, fractionOfDistanceThroughGlyph: &fraction)
    let index = manager.characterIndexForGlyph(at: glyph)
    guard let storage, index < storage.length else { return false }
    if let hit = manager.cell(at: local, in: container) {
      let offset = hit.grid.offset(row: hit.row, column: hit.column, at: hit.point)
      if event.modifierFlags.contains(.command), offset.character < storage.length,
         storage.attribute(.mdLink, at: offset.character, effectiveRange: nil) != nil {
        return onLink?(offset.character) == true
      }
      textView.window?.makeFirstResponder(textView)
      textView.setSelectedRange(NSRange(location: min(offset.caret, storage.length), length: 0))
      return true
    }
    let rect = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
    guard rect.insetBy(dx: -2, dy: -2).contains(local) else { return false }
    if storage.attribute(.mdTask, at: index, effectiveRange: nil) != nil,
       !NSLocationInRange(index, manager.revealed) {
      return toggleTask(at: index)
    }
    if event.modifierFlags.contains(.command), storage.attribute(.mdLink, at: index, effectiveRange: nil) != nil {
      return onLink?(index) == true
    }
    return false
  }
}

@MainActor
enum MarkdownLive {
  static func applies(to path: String) -> Bool {
    guard !LaunchArgs.current.markdownPlain else { return false }
    let ext = (path as NSString).pathExtension.lowercased()
    return ext == "md" || ext == "markdown"
  }
}

@MainActor
enum MarkdownLink {
  enum Target {
    case url(URL)
    case file(URL, anchor: String?)
    case anchor(String)
  }

  static func resolve(_ target: String, from path: String) -> Target? {
    let target = target.trimmingCharacters(in: .whitespaces)
    guard !target.isEmpty else { return nil }
    if let url = URL(string: target), let scheme = url.scheme?.lowercased() {
      switch scheme {
      case "http", "https", "mailto": return .url(url)
      case "file": return .file(URL(fileURLWithPath: url.path).standardizedFileURL, anchor: nil)
      default: return nil
      }
    }
    let hash = target.firstIndex(of: "#")
    let anchor = hash.map { String(target[target.index(after: $0)...]).removingPercentEncoding ?? String(target[target.index(after: $0)...]) }
    let bare = target[..<(hash ?? target.endIndex)].prefix { $0 != "?" }
    guard !bare.isEmpty else {
      return anchor.flatMap { $0.isEmpty ? nil : .anchor($0) }
    }
    let decoded = String(bare).removingPercentEncoding ?? String(bare)
    if decoded.hasPrefix("~/") || decoded == "~" {
      return .file(URL(fileURLWithPath: (decoded as NSString).expandingTildeInPath).standardizedFileURL, anchor: anchor)
    }
    let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
    return .file(URL(fileURLWithPath: decoded, relativeTo: folder).standardizedFileURL, anchor: anchor)
  }

  static func open(_ target: String, from path: String, in editor: FileEditorView) -> Bool {
    guard let resolved = resolve(target, from: path) else { return false }
    switch resolved {
    case .url(let url):
      if EditMetrics.enabled {
        report("md-link-open kind=url target=\(url.absoluteString)")
      } else {
        NSWorkspace.shared.open(url)
      }
    case .file(let url, let anchor):
      if EditMetrics.enabled {
        report("md-link-open kind=file target=\(url.path)")
      }
      QuickEdit.openLinked(url, anchor: anchor)
    case .anchor(let name):
      let line = editor.buffer?.markdownHeadingLine(anchor: name).map { Int($0) }
      if EditMetrics.enabled {
        report("md-link-open kind=anchor target=\(name) line=\(line ?? 0)")
      }
      guard let line else { return false }
      editor.reveal(line: line)
    }
    return true
  }
}

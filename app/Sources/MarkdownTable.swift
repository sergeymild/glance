import AppKit

extension NSAttributedString.Key {
  static let mdTable = NSAttributedString.Key("glance.mdTable")
}

struct MarkdownTable {
  enum Align {
    case left
    case center
    case right
  }

  let aligns: [Align]
  let rows: [[NSRange]]
  let lines: [Int]

  static func parse(_ lines: [String]) -> MarkdownTable? {
    guard lines.count >= 2 else { return nil }
    let head = cells(lines[0])
    let marks = cells(lines[1])
    guard !head.isEmpty, head.count == marks.count else { return nil }
    let separator = lines[1] as NSString
    var aligns: [Align] = []
    for range in marks {
      guard let align = align(separator.substring(with: range)) else { return nil }
      aligns.append(align)
    }
    var rows = [head]
    var numbers = [0]
    for index in 2..<lines.count {
      rows.append(cells(lines[index]))
      numbers.append(index)
    }
    return MarkdownTable(aligns: aligns, rows: rows, lines: numbers)
  }

  static func cells(_ line: String) -> [NSRange] {
    let text = line as NSString
    var cuts: [Int] = []
    var ticks = false
    for index in 0..<text.length {
      let char = text.character(at: index)
      if char == 0x60 {
        ticks.toggle()
      } else if char == 0x7C, !ticks, index == 0 || text.character(at: index - 1) != 0x5C {
        cuts.append(index)
      }
    }
    var starts = [0] + cuts.map { $0 + 1 }
    var ends = cuts + [text.length]
    if let first = cuts.first, blank(text, 0, first) {
      starts.removeFirst()
      ends.removeFirst()
    }
    if let last = cuts.last, !starts.isEmpty, blank(text, last + 1, text.length) {
      starts.removeLast()
      ends.removeLast()
    }
    return zip(starts, ends).map { trimmed(text, $0, $1) }
  }

  private static func align(_ text: String) -> Align? {
    var core = Substring(text)
    let left = core.hasPrefix(":")
    if left {
      core = core.dropFirst()
    }
    let right = core.hasSuffix(":")
    if right {
      core = core.dropLast()
    }
    guard !core.isEmpty, core.allSatisfy({ $0 == "-" }) else { return nil }
    if left && right {
      return .center
    }
    return right ? .right : .left
  }

  private static func space(_ char: unichar) -> Bool {
    char == 0x20 || char == 0x09
  }

  private static func blank(_ text: NSString, _ from: Int, _ to: Int) -> Bool {
    (from..<max(from, to)).allSatisfy { space(text.character(at: $0)) }
  }

  private static func trimmed(_ text: NSString, _ from: Int, _ to: Int) -> NSRange {
    var start = from
    var end = max(from, to)
    while start < end, space(text.character(at: start)) {
      start += 1
    }
    while end > start, space(text.character(at: end - 1)) {
      end -= 1
    }
    return NSRange(location: start, length: end - start)
  }
}


final class MarkdownGrid: @unchecked Sendable {
  static let hpad: CGFloat = 10
  static let vpad: CGFloat = 6
  static let gap: CGFloat = 8
  static let rule: CGFloat = 1

  let limit: CGFloat
  private let lineStarts: [Int]
  var shift = 0
  let aligns: [MarkdownTable.Align]
  let cells: [[NSAttributedString]]
  let maps: [[[Int]]]
  let anchors: [[Int]]
  let lines: [Int]
  let widths: [CGFloat]
  let heights: [CGFloat]
  let edges: [CGFloat]

  init(
    limit: CGFloat,
    lineStarts: [Int],
    aligns: [MarkdownTable.Align],
    cells: [[NSAttributedString]],
    maps: [[[Int]]],
    anchors: [[Int]],
    lines: [Int],
    widths: [CGFloat],
    heights: [CGFloat]
  ) {
    self.limit = limit
    self.lineStarts = lineStarts
    self.aligns = aligns
    self.cells = cells
    self.maps = maps
    self.anchors = anchors
    self.lines = lines
    self.widths = widths
    self.heights = heights
    var edges: [CGFloat] = [0]
    for width in widths {
      edges.append(edges[edges.count - 1] + width)
    }
    self.edges = edges
  }

  var width: CGFloat {
    edges[edges.count - 1]
  }

  func line(at index: Int) -> Int {
    var low = 0
    var high = lineStarts.count
    while low < high {
      let mid = (low + high) / 2
      if lineStarts[mid] + shift <= index {
        low = mid + 1
      } else {
        high = mid
      }
    }
    return max(0, low - 1)
  }

  func start(_ line: Int) -> Int {
    lineStarts[line] + shift
  }

  var lineCount: Int {
    lineStarts.count
  }

  func row(ofLine line: Int) -> Int {
    line == 0 ? 0 : max(0, line - 1)
  }

  func lineHeight(_ line: Int) -> CGFloat {
    var height = line == 1 ? Self.rule : heights[row(ofLine: line)]
    if line == 0 {
      height += Self.gap
    }
    if line == lineCount - 1 {
      height += Self.gap
    }
    return height
  }

  var headBold: Bool {
    guard let cell = cells.first?.first(where: { $0.length > 0 }) else { return false }
    let font = cell.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
    return font?.fontDescriptor.symbolicTraits.contains(.bold) == true
  }

  func column(at x: CGFloat) -> Int? {
    guard x >= 0, x < width else { return nil }
    return edges.lastIndex { $0 <= x }.map { min($0, widths.count - 1) }
  }

  func offset(row: Int, column: Int, at point: NSPoint) -> (caret: Int, character: Int) {
    let cell = cells[row][column]
    let map = maps[row][column]
    guard cell.length > 0, let last = map.last else { return (anchors[row][column] + shift, anchors[row][column] + shift) }
    let storage = NSTextStorage(attributedString: cell)
    let layout = NSLayoutManager()
    let container = NSTextContainer(size: NSSize(width: widths[column] - 2 * Self.hpad, height: CGFloat.greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    layout.addTextContainer(container)
    storage.addLayoutManager(layout)
    var fraction: CGFloat = 0
    let index = layout.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
    guard index < map.count else { return (last + 1 + shift, last + shift) }
    return (map[index] + shift + (fraction >= 0.5 ? 1 : 0), map[index] + shift)
  }

  struct Look: Sendable {
    let bodySize: CGFloat
    let codeSize: CGFloat
    let text: NSColor
    let code: NSColor

    @MainActor
    static var current: Look {
      Look(
        bodySize: MarkdownStyle.bodySize,
        codeSize: MarkdownStyle.codeSize,
        text: Theme.text,
        code: MarkdownStyle.codeBackground
      )
    }
  }

  private struct Piece {
    var char: unichar
    var attributes: [NSAttributedString.Key: Any]
    var group: Int
    var source: Int
  }

  static func make(
    table: MarkdownTable,
    storage: NSTextStorage,
    starts: [Int],
    limit: CGFloat,
    look: Look
  ) -> MarkdownGrid {
    let count = table.aligns.count
    var cells: [[NSAttributedString]] = []
    var maps: [[[Int]]] = []
    var anchors: [[Int]] = []
    for (row, ranges) in table.rows.enumerated() {
      let base = starts[table.lines[row]]
      var made: [NSAttributedString] = []
      var mapped: [[Int]] = []
      var anchored: [Int] = []
      for column in 0..<count {
        let range = column < ranges.count
          ? NSRange(location: base + ranges[column].location, length: ranges[column].length)
          : NSRange(location: base, length: 0)
        let built = cell(storage, range: range, head: row == 0, align: table.aligns[column], look: look)
        made.append(built.text)
        mapped.append(built.map)
        anchored.append(range.location)
      }
      cells.append(made)
      maps.append(mapped)
      anchors.append(anchored)
    }
    let sizes = cells.map { $0.map(natural) }
    let widths = columns(cells, sizes: sizes, count: count, limit: limit)
    let floor = lineHeight(look)
    var heights: [CGFloat] = []
    for (index, row) in cells.enumerated() {
      var tallest = floor
      for (column, text) in row.enumerated() {
        let room = widths[column] - 2 * hpad
        let size = sizes[index][column]
        tallest = max(tallest, size.width <= room ? size.height : measure(text, width: room))
      }
      heights.append(tallest + 2 * vpad)
    }
    return MarkdownGrid(
      limit: limit,
      lineStarts: starts,
      aligns: table.aligns,
      cells: cells,
      maps: maps,
      anchors: anchors,
      lines: table.lines,
      widths: widths,
      heights: heights
    )
  }

  private static func paragraph(_ align: MarkdownTable.Align) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.lineHeightMultiple = 1.15
    style.lineBreakMode = .byWordWrapping
    switch align {
    case .left: style.alignment = .left
    case .center: style.alignment = .center
    case .right: style.alignment = .right
    }
    return style
  }

  private static func lineHeight(_ look: Look) -> CGFloat {
    let sample = NSAttributedString(
      string: "Ag",
      attributes: [.font: NSFont.systemFont(ofSize: look.bodySize), .paragraphStyle: paragraph(.left)]
    )
    return measure(sample, width: 1000)
  }

  private static func measure(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
    ceil(text.boundingRect(
      with: NSSize(width: max(1, width), height: CGFloat.greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin]
    ).height)
  }

  private static func natural(_ text: NSAttributedString) -> CGSize {
    let size = text.boundingRect(
      with: NSSize(width: 100_000, height: CGFloat.greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin]
    )
    return CGSize(width: ceil(size.width) + 1, height: ceil(size.height))
  }

  private static func cell(
    _ storage: NSTextStorage,
    range: NSRange,
    head: Bool,
    align: MarkdownTable.Align,
    look: Look
  ) -> (text: NSAttributedString, map: [Int]) {
    let text = storage.mutableString
    var pieces: [Piece] = []
    var group = 0
    if range.length > 0 {
      storage.enumerateAttributes(in: range) { attributes, span, _ in
        guard attributes[.mdHide] == nil else { return }
        group += 1
        let traits = (attributes[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
        let bold = head || traits.contains(.bold)
        let code = attributes[.mdCode] != nil
        let weight: NSFont.Weight = bold ? .bold : .regular
        var font = code
          ? NSFont.monospacedSystemFont(ofSize: look.codeSize, weight: weight)
          : NSFont.systemFont(ofSize: look.bodySize, weight: weight)
        if traits.contains(.italic) {
          font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        var made: [NSAttributedString.Key: Any] = [
          .font: font,
          .foregroundColor: attributes[.foregroundColor] ?? look.text,
          .paragraphStyle: paragraph(align)
        ]
        if let strike = attributes[.strikethroughStyle] {
          made[.strikethroughStyle] = strike
          made[.strikethroughColor] = attributes[.strikethroughColor]
        }
        if code {
          made[.backgroundColor] = look.code
          made[.mdCode] = true
        }
        if attributes[.mdLink] != nil {
          made[.mdLink] = true
        }
        for source in span.location..<NSMaxRange(span) {
          pieces.append(Piece(char: text.character(at: source), attributes: made, group: group, source: source))
        }
      }
    }
    var kept: [Piece] = []
    for (index, piece) in pieces.enumerated() {
      if piece.char == 0x5C, index + 1 < pieces.count, pieces[index + 1].char == 0x7C {
        continue
      }
      kept.append(piece)
    }
    if let ticks = try? NSRegularExpression(pattern: "`([^`]+)`") {
      let plain = String(utf16CodeUnits: kept.map(\.char), count: kept.count)
      let weight: NSFont.Weight = head ? .bold : .regular
      for match in ticks.matches(in: plain, range: NSRange(location: 0, length: kept.count)).reversed() {
        guard kept[match.range.location].attributes[.mdCode] == nil else { continue }
        let inner = match.range(at: 1)
        group += 1
        for index in inner.location..<NSMaxRange(inner) {
          kept[index].attributes[.font] = NSFont.monospacedSystemFont(ofSize: look.codeSize, weight: weight)
          kept[index].attributes[.backgroundColor] = look.code
          kept[index].attributes[.mdCode] = true
          kept[index].group = group
        }
        kept.remove(at: NSMaxRange(match.range) - 1)
        kept.remove(at: match.range.location)
      }
    }
    let out = NSMutableAttributedString()
    var at = 0
    while at < kept.count {
      var end = at + 1
      while end < kept.count, kept[end].group == kept[at].group {
        end += 1
      }
      let chars = kept[at..<end].map(\.char)
      out.append(NSAttributedString(string: String(utf16CodeUnits: chars, count: chars.count), attributes: kept[at].attributes))
      at = end
    }
    return (out, kept.map(\.source))
  }

  private static func longest(_ text: NSAttributedString) -> CGFloat {
    guard text.length > 0, let words = try? NSRegularExpression(pattern: "\\S+") else { return 0 }
    var widest: CGFloat = 0
    for match in words.matches(in: text.string, range: NSRange(location: 0, length: text.length)) {
      widest = max(widest, natural(text.attributedSubstring(from: match.range)).width)
    }
    return widest
  }

  private static func columns(_ cells: [[NSAttributedString]], sizes: [[CGSize]], count: Int, limit: CGFloat) -> [CGFloat] {
    var wanted = [CGFloat](repeating: 2 * hpad, count: count)
    for row in sizes {
      for (column, size) in row.enumerated() {
        wanted[column] = max(wanted[column], size.width + 2 * hpad)
      }
    }
    let total = wanted.reduce(0, +)
    guard total > limit else { return wanted }
    var least = [CGFloat](repeating: 2 * hpad, count: count)
    for row in cells {
      for (column, text) in row.enumerated() {
        least[column] = max(least[column], longest(text) + 2 * hpad)
      }
    }
    least = zip(least, wanted).map { min($0, $1) }
    let floors = least.reduce(0, +)
    if floors >= limit {
      return least.map { floor($0 * limit / floors) }
    }
    let room = total - floors
    let extra = limit - floors
    return zip(least, wanted).map { floor($0 + ($1 - $0) * extra / room) }
  }
}

final class MarkdownTableBlock {
  var range: NSRange
  var grid: MarkdownGrid?
  var invalid = false
  var laidOut: [CGFloat] = []
  var found: (text: String, hit: Bool)?

  init(range: NSRange) {
    self.range = range
  }
}

extension MarkdownLayoutManager {
  func block(at index: Int) -> MarkdownTableBlock? {
    guard let storage = textStorage, index >= 0, index < storage.length,
          storage.attribute(.mdTable, at: index, effectiveRange: nil) != nil
    else { return nil }
    if let hit = cachedBlock(at: index) {
      return hit
    }
    let text = storage.mutableString
    let own = text.lineRange(for: NSRange(location: index, length: 0))
    var start = own.location
    var end = NSMaxRange(own)
    while start > 0 {
      let before = text.lineRange(for: NSRange(location: start - 1, length: 0))
      guard storage.attribute(.mdTable, at: before.location, effectiveRange: nil) != nil else { break }
      start = before.location
    }
    while end < text.length {
      let after = text.lineRange(for: NSRange(location: end, length: 0))
      guard storage.attribute(.mdTable, at: after.location, effectiveRange: nil) != nil else { break }
      end = NSMaxRange(after)
    }
    let made = MarkdownTableBlock(range: NSRange(location: start, length: end - start))
    tables.removeAll { NSIntersectionRange($0.range, made.range).length > 0 }
    tables.insert(made, at: insertion(of: made.range.location))
    return made
  }

  private func insertion(of location: Int) -> Int {
    var low = 0
    var high = tables.count
    while low < high {
      let mid = (low + high) / 2
      if tables[mid].range.location < location {
        low = mid + 1
      } else {
        high = mid
      }
    }
    return low
  }

  private func cachedBlock(at index: Int) -> MarkdownTableBlock? {
    var low = 0
    var high = tables.count
    while low < high {
      let mid = (low + high) / 2
      if NSMaxRange(tables[mid].range) <= index {
        low = mid + 1
      } else {
        high = mid
      }
    }
    guard low < tables.count, NSLocationInRange(index, tables[low].range) else { return nil }
    return tables[low]
  }

  func forget(edited range: NSRange, delta: Int) {
    guard !tables.isEmpty else { return }
    let before = NSRange(location: max(0, range.location - 1), length: max(0, range.length - delta) + 2)
    tables = tables.compactMap { block in
      if block.range.location <= NSMaxRange(before), NSMaxRange(block.range) >= before.location {
        return nil
      }
      if delta != 0, block.range.location >= NSMaxRange(before) {
        block.range.location += delta
        block.grid?.shift += delta
        block.found = nil
      }
      return block
    }
  }

  func tableBlocks(in range: NSRange) -> [MarkdownTableBlock] {
    guard let storage = textStorage, range.length > 0, NSMaxRange(range) <= storage.length else { return [] }
    var blocks: [MarkdownTableBlock] = []
    storage.enumerateAttribute(.mdTable, in: range) { value, run, _ in
      guard value != nil else { return }
      if let last = blocks.last, NSMaxRange(last.range) > run.location {
        return
      }
      if let found = block(at: run.location) {
        blocks.append(found)
      }
    }
    return blocks
  }

  func isFolded(_ block: MarkdownTableBlock) -> Bool {
    guard markdown, !isRevealed(block.range) else { return false }
    return !hasFind(block)
  }

  private func hasFind(_ block: MarkdownTableBlock) -> Bool {
    guard !findText.isEmpty, let storage = textStorage, NSMaxRange(block.range) <= storage.length else { return false }
    if let cached = block.found, cached.text == findText {
      return cached.hit
    }
    let hit = storage.mutableString.range(of: findText, options: .caseInsensitive, range: block.range).location != NSNotFound
    block.found = (findText, hit)
    return hit
  }

  func gridFor(_ block: MarkdownTableBlock) -> MarkdownGrid? {
    guard !block.invalid, let storage = textStorage, let container = textContainers.first,
          NSMaxRange(block.range) <= storage.length
    else { return nil }
    let limit = max(120, container.size.width - 2 * container.lineFragmentPadding)
    if let hit = block.grid, hit.limit == limit {
      return hit
    }
    var lines: [String] = []
    var starts: [Int] = []
    storage.mutableString.enumerateSubstrings(in: block.range, options: [.byLines]) { line, _, enclosing, _ in
      lines.append(line ?? "")
      starts.append(enclosing.location)
    }
    guard let table = MarkdownTable.parse(lines) else {
      block.invalid = true
      return nil
    }
    let look = MainActor.assumeIsolated { MarkdownGrid.Look.current }
    let made = MarkdownGrid.make(table: table, storage: storage, starts: starts, limit: limit, look: look)
    block.grid = made
    return made
  }

  func foldedGrid(_ block: MarkdownTableBlock) -> MarkdownGrid? {
    isFolded(block) ? gridFor(block) : nil
  }

  func grid(at index: Int) -> MarkdownGrid? {
    guard markdown, let block = block(at: index) else { return nil }
    return foldedGrid(block)
  }

  func drawTables(_ storage: NSTextStorage, container: NSTextContainer, chars: NSRange, origin: NSPoint, colors: Colors) {
    for block in tableBlocks(in: chars) {
      guard let grid = foldedGrid(block) else { continue }
      let first = max(chars.location, block.range.location)
      let last = min(NSMaxRange(chars), NSMaxRange(block.range)) - 1
      guard last >= first else { continue }
      drawGrid(grid, lines: grid.line(at: first)...grid.line(at: last), container: container, origin: origin, colors: colors)
    }
  }

  private func drawGrid(_ grid: MarkdownGrid, lines: ClosedRange<Int>, container: NSTextContainer, origin: NSPoint, colors: Colors) {
    let rows = grid.cells.count
    func fragmentTop(_ line: Int) -> CGFloat {
      lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: grid.start(line)), effectiveRange: nil).minY + origin.y
    }
    func top(_ row: Int) -> CGFloat {
      round(fragmentTop(grid.lines[row]) + (row == 0 ? MarkdownGrid.gap : 0))
    }
    let visible = grid.lines.indices.filter { lines.contains(grid.lines[$0]) }
    guard let firstRow = visible.first, let lastRow = visible.last else { return }
    let left = round(origin.x + container.lineFragmentPadding)
    let edges = grid.edges.map { left + $0 }
    let first = top(firstRow)
    let headLine = grid.lineCount > 1 && lines.contains(1) ? round(fragmentTop(1)) : nil
    let bottom = rows > 1 || lastRow != rows - 1 ? top(lastRow) + grid.heights[lastRow] : (headLine ?? top(0) + grid.heights[0]) + MarkdownGrid.rule
    let thin = NSBezierPath()
    for (index, edge) in edges.enumerated() {
      let x = index == edges.count - 1 ? edge - 1 : edge
      thin.appendRect(NSRect(x: x, y: first, width: 1, height: bottom - first))
    }
    let wide = edges[edges.count - 1] - left
    if firstRow == 0 {
      thin.appendRect(NSRect(x: left, y: first, width: wide, height: 1))
    }
    if lastRow == rows - 1 && rows > 1 {
      thin.appendRect(NSRect(x: left, y: bottom - 1, width: wide, height: 1))
    }
    for row in max(2, firstRow)...max(2, lastRow) where row <= lastRow {
      thin.appendRect(NSRect(x: left, y: top(row), width: wide, height: 1))
    }
    colors.grid.setFill()
    thin.fill()
    if let headLine {
      colors.head.setFill()
      for column in 0..<grid.widths.count {
        NSRect(x: edges[column] + 1, y: headLine, width: grid.widths[column] - 1, height: MarkdownGrid.rule).fill()
      }
    }
    for row in firstRow...lastRow {
      let y = top(row)
      for column in 0..<grid.widths.count {
        let cell = grid.cells[row][column]
        guard cell.length > 0 else { continue }
        let rect = NSRect(
          x: edges[column] + MarkdownGrid.hpad,
          y: y + MarkdownGrid.vpad,
          width: grid.widths[column] - 2 * MarkdownGrid.hpad,
          height: grid.heights[row] - 2 * MarkdownGrid.vpad
        )
        cell.draw(with: rect, options: [.usesLineFragmentOrigin])
      }
    }
  }

  func cell(at local: NSPoint, in container: NSTextContainer) -> (grid: MarkdownGrid, row: Int, column: Int, point: NSPoint)? {
    guard let storage = textStorage, storage.length > 0 else { return nil }
    let glyph = glyphIndex(for: local, in: container, fractionOfDistanceThroughGlyph: nil)
    let index = characterIndexForGlyph(at: glyph)
    guard let block = block(at: index) ?? block(at: max(0, index - 1)),
          let grid = foldedGrid(block)
    else { return nil }
    let line = grid.line(at: index)
    guard line != 1 || grid.cells.count > 1 else { return nil }
    let fragment = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: grid.start(line)), effectiveRange: nil)
    guard local.y >= fragment.minY, local.y < fragment.maxY else { return nil }
    let x = local.x - textContainers[0].lineFragmentPadding
    guard let column = grid.column(at: x) else { return nil }
    let row = grid.row(ofLine: line)
    let top = fragment.minY + (row == 0 ? MarkdownGrid.gap : 0) + MarkdownGrid.vpad
    let point = NSPoint(x: x - grid.edges[column] - MarkdownGrid.hpad, y: local.y - top)
    return (grid, row, column, point)
  }

  func cellCenter(row: Int, column: Int, end: Bool, in container: NSTextContainer) -> NSPoint? {
    guard let storage = textStorage, storage.length > 0 else { return nil }
    for block in tableBlocks(in: NSRange(location: 0, length: storage.length)) {
      guard let grid = foldedGrid(block), row < grid.cells.count, column < grid.widths.count else { continue }
      let line = grid.lines[row]
      let fragment = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: grid.start(line)), effectiveRange: nil)
      let y = fragment.minY + (row == 0 ? MarkdownGrid.gap : 0) + MarkdownGrid.vpad + 6
      let x = container.lineFragmentPadding + (end ? grid.edges[column + 1] - MarkdownGrid.hpad - 2 : grid.edges[column] + MarkdownGrid.hpad + 4)
      return NSPoint(x: x, y: y)
    }
    return nil
  }

  private static func tagged(_ cell: NSAttributedString) -> String {
    var out = ""
    cell.enumerateAttributes(in: NSRange(location: 0, length: cell.length)) { attributes, run, _ in
      let traits = (attributes[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
      var tags: [String] = []
      if traits.contains(.bold) {
        tags.append("b")
      }
      if traits.contains(.italic) {
        tags.append("i")
      }
      if traits.contains(.monoSpace) {
        tags.append("c")
      }
      if attributes[.mdLink] != nil {
        tags.append("a")
      }
      if attributes[.strikethroughStyle] != nil {
        tags.append("s")
      }
      let text = cell.attributedSubstring(from: run).string
      out += tags.isEmpty ? text : "<\(tags.joined())>\(text)</>"
    }
    return out
  }

  func tableDump(mono: Int) -> String {
    guard let storage = textStorage, let container = textContainers.first else { return "" }
    ensureLayout(forCharacterRange: NSRange(location: 0, length: storage.length))
    let pad = container.lineFragmentPadding
    var out = ""
    for block in tableBlocks(in: NSRange(location: 0, length: storage.length)) {
      guard let grid = gridFor(block) else { continue }
      let glyph = glyphIndexForCharacter(at: block.range.location)
      let style = storage.attribute(.paragraphStyle, at: block.range.location, effectiveRange: nil) as? NSParagraphStyle
      let last = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: NSMaxRange(block.range) - 1), effectiveRange: nil)
      let first = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
      var fragments = 0
      enumerateLineFragments(forGlyphRange: glyphRange(forCharacterRange: block.range, actualCharacterRange: nil)) { _, _, _, _, _ in
        fragments += 1
      }
      let line = (storage.string as NSString).substring(to: block.range.location).filter { $0 == "\n" }.count + 1
      var lines = 0
      storage.mutableString.enumerateSubstrings(in: block.range, options: [.byLines, .substringNotRequired]) { _, _, _, _ in
        lines += 1
      }
      out += "table line=\(line)"
      out += " shown=\(isFolded(block) ? 1 : 0)"
      out += " clipped=\(style?.lineBreakMode == .byClipping ? 1 : 0)"
      out += " rows=\(grid.cells.count) cols=\(grid.widths.count)"
      out += " aligns=" + grid.aligns.map { $0 == .left ? "l" : $0 == .center ? "c" : "r" }.joined(separator: ",")
      out += " head=\(grid.headBold ? "bold" : "plain")"
      out += String(format: " right=%.1f limit=%.1f height=%.1f", pad + grid.width, container.size.width - pad, last.maxY - first.minY)
      out += " lines=\(lines) fragments=\(fragments) mono=\(mono)"
      out += "\n"
      for (index, row) in grid.cells.enumerated() {
        out += "row \(index) " + row.map(Self.tagged).joined(separator: " | ") + "\n"
      }
    }
    return out
  }
}

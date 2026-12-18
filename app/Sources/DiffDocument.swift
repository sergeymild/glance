import Foundation

struct DiffDocument: Sendable {
  enum Expansion: Sendable {
    case none
    case up
    case down
    case short
    case both
  }

  enum Direction: Sendable {
    case up
    case down
  }

  enum Row: Sendable {
    case hunk(String, Expansion, Int)
    case line(DiffLine)
    case editor(ReviewComposer)
    case thread(ReviewDraft)
    case remote(RemoteThreadItem)
    case reply(ReplyItem)
    case finding(FindingItem)
  }

  struct Source: Sendable {
    let repo: Repo
    let rev: String?
    let path: String
  }

  struct Request: Sendable {
    let hunk: Int
    let direction: Direction
    let start: Int
    let count: Int
  }

  static let maxColumns = 20_000
  static let noNewlineColumns = 30
  static let step = 20

  static func columns(of line: DiffLine) -> Int {
    let text = min(line.text.utf16.count + line.text.count(where: { $0 == "\t" }) * 3, maxColumns)
    return line.noNewline ? text + noNewlineColumns : text
  }

  let id = UUID()
  let commitId: String
  let path: String
  let oldPath: String?
  let isBinary: Bool
  let tooLarge: Bool
  let source: Source?
  private(set) var hunks: [Hunk]
  private(set) var total: Int
  private(set) var rows: [Row] = []
  private(set) var columns = 0
  private(set) var digits = 3
  private let bottom: Bool
  private(set) var annotations = DiffAnnotations.empty
  private var marked: Set<Int> = []
  private(set) var isFull = false
  private(set) var clean = false
  var editable = false
  var readOnlyNote: String?

  init(_ diff: FileDiff, commitId: String, path: String, repo: Repo? = nil, rev: String? = nil) {
    self.commitId = commitId
    self.path = path
    oldPath = diff.oldPath
    isBinary = diff.isBinary
    tooLarge = diff.tooLarge
    source = repo.map { Source(repo: $0, rev: rev, path: diff.path) }
    hunks = diff.hunks
    total = Int(diff.newLineCount)
    if let last = diff.hunks.last {
      bottom = last.oldLines > 0 && last.newLines > 0
    } else {
      bottom = false
    }
    layout()
  }

  mutating func annotate(_ next: DiffAnnotations) {
    annotations = next
    layout()
  }

  func isMarked(_ line: DiffLine) -> Bool {
    guard !marked.isEmpty else { return false }
    if let number = line.newNo, marked.contains(Self.key(.new, Int(number))) {
      return true
    }
    if let number = line.oldNo, marked.contains(Self.key(.old, Int(number))) {
      return true
    }
    return false
  }

  func target(side: ReviewSide, start: Int, end: Int) -> ReviewTarget? {
    guard start <= end else { return nil }
    for hunk in hunks {
      let inside = hunk.lines.filter { line in
        Self.number(line, side).map { (start...end).contains($0) } ?? false
      }
      guard
        let first = inside.first(where: { Self.number($0, side) == start }),
        let last = inside.first(where: { Self.number($0, side) == end })
      else { continue }
      let firstCode = Self.counters(hunk, first)
      let lastCode = Self.counters(hunk, last)
      let sided = hunk.lines.filter { Self.number($0, side) != nil }
      let from = sided.firstIndex { Self.number($0, side) == start } ?? 0
      let to = sided.firstIndex { Self.number($0, side) == end } ?? from
      return ReviewTarget(
        path: path,
        oldPath: oldPath,
        side: side,
        start: start,
        end: end,
        startOld: first.oldNo.map { Int($0) },
        startNew: first.newNo.map { Int($0) },
        endOld: last.oldNo.map { Int($0) },
        endNew: last.newNo.map { Int($0) },
        startCodeOld: firstCode.0,
        startCodeNew: firstCode.1,
        endCodeOld: lastCode.0,
        endCodeNew: lastCode.1,
        context: inside.map(\.text),
        before: sided[max(0, from - ReviewAnchor.neighbours)..<from].map(\.text),
        after: sided[min(sided.count, to + 1)..<min(sided.count, to + 1 + ReviewAnchor.neighbours)].map(\.text)
      )
    }
    return nil
  }

  private static func counters(_ hunk: Hunk, _ target: DiffLine) -> (Int?, Int?) {
    var old = Int(hunk.oldStart)
    var new = Int(hunk.newStart)
    for line in hunk.lines {
      if let number = line.oldNo {
        old = Int(number)
      }
      if let number = line.newNo {
        new = Int(number)
      }
      if line.oldNo == target.oldNo && line.newNo == target.newNo {
        return (old, new)
      }
      if line.oldNo != nil {
        old += 1
      }
      if line.newNo != nil {
        new += 1
      }
    }
    return (nil, nil)
  }

  static func number(_ line: DiffLine, _ side: ReviewSide) -> Int? {
    (side == .old ? line.oldNo : line.newNo).map { Int($0) }
  }

  private static func spot(_ position: ThreadPosition, _ newNos: [Int], _ oldNos: [Int]) -> (side: ReviewSide, number: Int, exact: Bool)? {
    let sides: [(ReviewSide, Int?, [Int])] = position.side == .new
      ? [(.new, position.newLine, newNos), (.old, position.oldLine, oldNos)]
      : [(.old, position.oldLine, oldNos), (.new, position.newLine, newNos)]
    for (side, number, numbers) in sides {
      if let number, numbers.contains(number) {
        return (side, number, true)
      }
    }
    for (side, number, numbers) in sides {
      if let number, let nearest = numbers.min(by: { abs($0 - number) < abs($1 - number) }) {
        return (side, nearest, false)
      }
    }
    return nil
  }

  private static func key(_ side: ReviewSide, _ number: Int) -> Int {
    number * 2 + (side == .old ? 1 : 0)
  }

  func request(_ index: Int, _ direction: Direction) -> Request? {
    guard hunks.indices.contains(index) else { return nil }
    let hunk = hunks[index]
    let newStart = Int(hunk.newStart)
    var from: Int
    var to: Int
    switch direction {
    case .up:
      from = newStart - Self.step
      to = newStart
      if index > 0 {
        let previous = hunks[index - 1]
        from = max(from, Int(previous.newStart + previous.newLines))
      }
    case .down:
      from = newStart + Int(hunk.newLines)
      to = from + Self.step
      if index < hunks.count - 1 {
        to = min(to, Int(hunks[index + 1].newStart))
      }
    }
    from = max(from, 1)
    to = min(to, total + 1)
    guard to > from else { return nil }
    return Request(hunk: index, direction: direction, start: from, count: to - from)
  }

  mutating func expand(_ request: Request, lines: [HighlightedLine], total: UInt32) {
    guard hunks.indices.contains(request.hunk), !lines.isEmpty else { return }
    let index = request.hunk
    let hunk = hunks[index]
    let n = UInt32(lines.count)
    let up = request.direction == .up
    let highlighted = hunks.contains { $0.lines.contains { !$0.tokens.isEmpty } }
    let added = lines.enumerated().map { i, line in
      let offset = UInt32(i)
      return DiffLine(
        kind: .context,
        oldNo: up ? hunk.oldStart - n + offset : hunk.oldStart + hunk.oldLines + offset,
        newNo: up ? hunk.newStart - n + offset : hunk.newStart + hunk.newLines + offset,
        text: line.text,
        highlights: [],
        tokens: highlighted ? line.tokens : [],
        noNewline: line.noNewline
      )
    }
    var updated = Hunk(
      header: "",
      oldStart: up ? hunk.oldStart - n : hunk.oldStart,
      oldLines: hunk.oldLines + n,
      newStart: up ? hunk.newStart - n : hunk.newStart,
      newLines: hunk.newLines + n,
      lines: up ? added + hunk.lines : hunk.lines + added
    )
    var range = index...index
    if up, index > 0 {
      let previous = hunks[index - 1]
      if previous.newStart + previous.newLines == updated.newStart {
        updated = Self.merge(previous, updated)
        range = (index - 1)...index
      }
    } else if !up, index < hunks.count - 1 {
      let next = hunks[index + 1]
      if updated.newStart + updated.newLines == next.newStart {
        updated = Self.merge(updated, next)
        range = index...(index + 1)
      }
    }
    updated.header = Self.header(updated)
    hunks.replaceSubrange(range, with: [updated])
    self.total = Int(total)
    layout()
  }

  static let maxFullFileLines = 20_000

  var fullFileTooLarge: Bool {
    total > Self.maxFullFileLines
  }

  var canFill: Bool {
    !isFull && !tooLarge && !fullFileTooLarge && !isBinary && source != nil && !hunks.isEmpty
  }

  private func matches(_ lines: [HighlightedLine]) -> Bool {
    hunks.allSatisfy { hunk in
      hunk.lines.allSatisfy { line in
        guard line.kind != .removed, let newNo = line.newNo else { return true }
        let index = Int(newNo) - 1
        return lines.indices.contains(index) && lines[index].text == line.text
      }
    }
  }

  var canClean: Bool {
    canFill && total > 0
  }

  mutating func fill(lines: [HighlightedLine], total: UInt32, clean: Bool) {
    guard canFill, total > 0, lines.count == Int(total), clean || matches(lines) else { return }
    let highlighted = hunks.contains { $0.lines.contains { !$0.tokens.isEmpty } }
    var result: [DiffLine] = []
    result.reserveCapacity(lines.count + 64)
    var oldNext = 1
    var newNext = 1
    func context(_ count: Int) {
      for _ in 0..<max(0, count) where newNext <= lines.count {
        let line = lines[newNext - 1]
        result.append(
          DiffLine(
            kind: .context,
            oldNo: clean ? nil : UInt32(oldNext),
            newNo: UInt32(newNext),
            text: line.text,
            highlights: [],
            tokens: highlighted ? line.tokens : [],
            noNewline: line.noNewline
          )
        )
        oldNext += 1
        newNext += 1
      }
    }
    if clean {
      context(lines.count)
      for hunk in hunks {
        for line in hunk.lines where line.kind == .added {
          guard
            let newNo = line.newNo,
            result.indices.contains(Int(newNo) - 1),
            result[Int(newNo) - 1].text == line.text
          else { continue }
          result[Int(newNo) - 1].kind = .added
          result[Int(newNo) - 1].highlights = line.highlights
        }
      }
    } else {
      for hunk in hunks {
        guard let first = hunk.lines.first else { continue }
        if let newNo = first.newNo {
          context(Int(newNo) - newNext)
        } else if let oldNo = first.oldNo {
          context(Int(oldNo) - oldNext)
        }
        for line in hunk.lines {
          result.append(line)
          if let oldNo = line.oldNo {
            oldNext = Int(oldNo) + 1
          }
          if let newNo = line.newNo {
            newNext = Int(newNo) + 1
          }
        }
      }
      context(lines.count - newNext + 1)
    }
    hunks = [
      Hunk(
        header: "",
        oldStart: 1,
        oldLines: clean ? 0 : UInt32(oldNext - 1),
        newStart: 1,
        newLines: UInt32(lines.count),
        lines: result
      )
    ]
    self.total = lines.count
    isFull = true
    self.clean = clean
    layout()
  }

  private static func merge(_ a: Hunk, _ b: Hunk) -> Hunk {
    Hunk(
      header: "",
      oldStart: a.oldStart,
      oldLines: a.oldLines + b.oldLines,
      newStart: a.newStart,
      newLines: a.newLines + b.newLines,
      lines: a.lines + b.lines
    )
  }

  private static func header(_ hunk: Hunk) -> String {
    "@@ -\(hunk.oldStart),\(hunk.oldLines) +\(hunk.newStart),\(hunk.newLines) @@"
  }

  private mutating func layout() {
    var rows: [Row] = []
    rows.reserveCapacity(hunks.reduce(1) { $0 + $1.lines.count + 1 })
    var columns = 0
    var maxNo: UInt32 = 0
    var previous: Hunk?
    var after: [Int: [Row]] = [:]
    var marked: Set<Int> = []
    if !annotations.remote.isEmpty {
      var newNos: [Int] = []
      var oldNos: [Int] = []
      for hunk in hunks {
        for line in hunk.lines {
          if let number = line.newNo {
            newNos.append(Int(number))
          }
          if let number = line.oldNo {
            oldNos.append(Int(number))
          }
        }
      }
      for item in annotations.remote {
        guard let position = item.thread.position, let spot = Self.spot(position, newNos, oldNos) else { continue }
        var shown = item
        shown.outdated = item.outdated || !spot.exact
        let key = Self.key(spot.side, spot.number)
        after[key, default: []].append(.remote(shown))
        if let reply = annotations.replies[item.thread.id] {
          after[key, default: []].append(.reply(reply))
        }
        marked.insert(key)
      }
    }
    for item in annotations.findings {
      let finding = item.finding
      after[Self.key(ReviewSide(rawValue: finding.side.rawValue) ?? .new, finding.endLine), default: []].append(.finding(item))
    }
    for draft in annotations.drafts {
      var row = Row.thread(draft)
      if let composer = annotations.composer, composer.editing == draft.id {
        row = .editor(composer)
      }
      after[Self.key(draft.side, draft.end), default: []].append(row)
      for number in draft.start...draft.end {
        marked.insert(Self.key(draft.side, number))
      }
    }
    if let composer = annotations.composer {
      let target = composer.target
      if composer.editing == nil {
        after[Self.key(target.side, target.end), default: []].append(.editor(composer))
      }
      for number in target.start...target.end {
        marked.insert(Self.key(target.side, number))
      }
    }
    self.marked = marked
    for (index, hunk) in hunks.enumerated() {
      if !isFull {
        rows.append(.hunk(hunk.header, Self.expansion(hunk, previous), index))
        columns = max(columns, hunk.header.utf16.count)
      }
      maxNo = max(maxNo, hunk.oldStart + hunk.oldLines, hunk.newStart + hunk.newLines)
      for line in hunk.lines {
        rows.append(.line(line))
        if !after.isEmpty {
          if let number = line.newNo, let extra = after[Self.key(.new, Int(number))] {
            rows.append(contentsOf: extra)
          }
          if let number = line.oldNo, let extra = after[Self.key(.old, Int(number))] {
            rows.append(contentsOf: extra)
          }
        }
        columns = max(columns, Self.columns(of: line))
        maxNo = max(maxNo, line.oldNo ?? 0, line.newNo ?? 0)
      }
      previous = hunk
    }
    if !isFull, bottom, let last = hunks.last, Int(last.newStart + last.newLines) - 1 < total {
      rows.append(.hunk("", .down, hunks.count - 1))
    }
    self.rows = rows
    self.columns = min(columns, Self.maxColumns + Self.noNewlineColumns)
    digits = max(3, String(maxNo).count)
  }

  private static func expansion(_ hunk: Hunk, _ previous: Hunk?) -> Expansion {
    guard let previous else {
      return hunk.oldStart > 1 && hunk.newStart > 1 ? .up : .none
    }
    let distance = Int(hunk.oldStart) - Int(previous.oldStart) - Int(previous.oldLines)
    return distance <= step ? .short : .both
  }
}

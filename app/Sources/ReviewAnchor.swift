import Foundation

enum ReviewAnchor {
  static let neighbours = 2

  static func find(_ draft: ReviewDraft, in doc: DiffDocument) -> ReviewTarget? {
    let count = draft.context.count
    guard count > 0 else { return nil }
    let before = draft.before ?? []
    let after = draft.after ?? []
    var shapes = [(before.count, after.count)]
    if !before.isEmpty, !after.isEmpty {
      shapes += [(before.count, 0), (0, after.count)]
    }
    if before.count > 1 {
      shapes.append((1, 0))
    }
    if after.count > 1 {
      shapes.append((0, 1))
    }
    for (b, a) in shapes where count + b + a >= 2 {
      let pattern = Array(before.suffix(b)) + draft.context + Array(after.prefix(a))
      let partial = b != before.count || a != after.count
      if partial, !substantial(pattern) { continue }
      if let first = search(pattern, offset: b, count: count, draft: draft, doc: doc, unique: partial) {
        return doc.target(side: draft.side, start: first, end: first + count - 1)
      }
    }
    return nil
  }

  private static func substantial(_ pattern: [String]) -> Bool {
    pattern.joined().filter { $0.isLetter || $0.isNumber }.count >= 4
  }

  private static func search(_ pattern: [String], offset: Int, count: Int, draft: ReviewDraft, doc: DiffDocument, unique: Bool) -> Int? {
    var found: [Int] = []
    for hunk in doc.hunks {
      let lines = hunk.lines.filter { DiffDocument.number($0, draft.side) != nil }
      guard lines.count >= pattern.count else { continue }
      for from in 0...(lines.count - pattern.count) {
        guard
          let first = DiffDocument.number(lines[from + offset], draft.side),
          (0..<pattern.count).allSatisfy({ lines[from + $0].text == pattern[$0] })
        else { continue }
        found.append(first)
      }
    }
    if unique, found.count != 1 {
      return nil
    }
    let ranked = found.sorted { abs($0 - draft.start) < abs($1 - draft.start) }
    guard let best = ranked.first else { return nil }
    if ranked.count > 1, abs(ranked[1] - draft.start) == abs(best - draft.start) {
      return nil
    }
    return best
  }
}

extension ReviewDraft {
  mutating func move(to target: ReviewTarget, head: String) {
    start = target.start
    end = target.end
    startOld = target.startOld
    startNew = target.startNew
    endOld = target.endOld
    endNew = target.endNew
    startCodeOld = target.startCodeOld
    startCodeNew = target.startCodeNew
    endCodeOld = target.endCodeOld
    endCodeNew = target.endCodeNew
    context = target.context
    before = target.before
    after = target.after
    self.head = head
    outdated = nil
  }

  var comment: DraftComment {
    let first = LineEnd(oldLine: startOld, newLine: startNew, codeOld: startCodeOld, codeNew: startCodeNew)
    let last = LineEnd(oldLine: endOld, newLine: endNew, codeOld: endCodeOld, codeNew: endCodeNew)
    return DraftComment(
      id: id.uuidString,
      path: path,
      oldPath: oldPath,
      start: start == end ? nil : first,
      end: last,
      body: text
    )
  }
}

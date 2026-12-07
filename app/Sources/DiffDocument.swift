import Foundation

struct DiffDocument: Sendable {
  enum Expansion: Sendable {
    case none
    case up
    case down
    case short
    case both
  }

  enum Row: Sendable {
    case hunk(String, Expansion)
    case line(DiffLine)
  }

  static let maxColumns = 20_000
  static let noNewlineColumns = 30

  static func columns(of line: DiffLine) -> Int {
    let text = min(line.text.utf16.count + line.text.count(where: { $0 == "\t" }) * 3, maxColumns)
    return line.noNewline ? text + noNewlineColumns : text
  }

  let id = UUID()
  let commitId: String
  let path: String
  let isBinary: Bool
  let rows: [Row]
  let columns: Int
  let digits: Int

  init(_ diff: FileDiff, commitId: String, path: String) {
    self.commitId = commitId
    self.path = path
    isBinary = diff.isBinary
    var rows: [Row] = []
    var columns = 0
    var maxNo: UInt32 = 0
    var previous: Hunk?
    for hunk in diff.hunks {
      rows.append(.hunk(hunk.header, Self.expansion(hunk, previous)))
      columns = max(columns, hunk.header.utf16.count)
      maxNo = max(maxNo, hunk.oldStart + hunk.oldLines, hunk.newStart + hunk.newLines)
      for line in hunk.lines {
        rows.append(.line(line))
        columns = max(columns, Self.columns(of: line))
        maxNo = max(maxNo, line.oldNo ?? 0, line.newNo ?? 0)
      }
      previous = hunk
    }
    if let last = diff.hunks.last, last.oldLines > 0, last.newLines > 0, last.newStart + last.newLines - 1 < diff.newLineCount {
      rows.append(.hunk("", .down))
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
    return distance <= 20 ? .short : .both
  }
}

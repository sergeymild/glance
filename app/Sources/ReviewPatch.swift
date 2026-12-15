import Foundation

enum ReviewPatch {
  static func check(_ patch: String, allowed: [String]) -> String? {
    let lines = patch.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    var current: String?
    var oldRemaining = 0
    var newRemaining = 0
    var seenHunk = false
    for line in lines {
      if oldRemaining > 0 || newRemaining > 0 {
        if line.hasPrefix("\\") { continue }
        switch line.first ?? " " {
        case " ": oldRemaining -= 1; newRemaining -= 1
        case "-": oldRemaining -= 1
        case "+": newRemaining -= 1
        default: return "malformed hunk"
        }
        if oldRemaining < 0 || newRemaining < 0 { return "malformed hunk" }
        continue
      }
      if line.hasPrefix("\\") || line.isEmpty { continue }
      if line.hasPrefix("@@") {
        guard current != nil, let counts = hunkCounts(line) else { return "malformed hunk header" }
        oldRemaining = counts.old
        newRemaining = counts.new
        seenHunk = true
        continue
      }
      if line.hasPrefix("diff --git ") {
        current = nil
        let names = line.dropFirst("diff --git ".count)
        guard !names.contains("\"") else { return "quoted path" }
        guard let range = names.range(of: " b/") else { return "malformed header" }
        let old = String(names[..<range.lowerBound].dropFirst(2))
        let new = String(names[range.upperBound...])
        for path in [old, new] {
          if let reason = reject(path, allowed: allowed) { return reason }
        }
        continue
      }
      if line.hasPrefix("--- ") || line.hasPrefix("+++ ") {
        var name = String(line.dropFirst(4))
        if let tab = name.firstIndex(of: "\t") { name = String(name[..<tab]) }
        if name == "/dev/null" { continue }
        guard !name.contains("\"") else { return "quoted path" }
        guard name.hasPrefix("a/") || name.hasPrefix("b/") else { return "unexpected path prefix" }
        let path = String(name.dropFirst(2))
        if let reason = reject(path, allowed: allowed) { return reason }
        current = path
        continue
      }
      if let reason = rejectHeader(line) { return reason }
    }
    if oldRemaining > 0 || newRemaining > 0 { return "truncated hunk" }
    guard seenHunk else { return "no hunks" }
    return nil
  }

  private static func hunkCounts(_ line: String) -> (old: Int, new: Int)? {
    let parts = line.split(separator: " ")
    guard parts.count >= 3, parts[0] == "@@", parts[1].hasPrefix("-"), parts[2].hasPrefix("+") else { return nil }
    func count(_ part: Substring) -> Int? {
      let pieces = part.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
      guard Int(pieces[0]) != nil else { return nil }
      return pieces.count > 1 ? Int(pieces[1]) : 1
    }
    guard let old = count(parts[1]), let new = count(parts[2]) else { return nil }
    return (old, new)
  }

  private static func rejectHeader(_ line: String) -> String? {
    if line.hasPrefix("index ") { return nil }
    if line.hasPrefix("new file mode ") {
      return line == "new file mode 100644" ? nil : "file mode \(line.dropFirst("new file mode ".count))"
    }
    if line.hasPrefix("deleted file mode ") {
      return line == "deleted file mode 100644" ? nil : "file mode \(line.dropFirst("deleted file mode ".count))"
    }
    if line.hasPrefix("old mode ") || line.hasPrefix("new mode ") { return "mode change" }
    if line.hasPrefix("Binary files") || line.hasPrefix("GIT binary patch") { return "binary patch" }
    if line.hasPrefix("rename ") || line.hasPrefix("copy ") || line.hasPrefix("similarity ") || line.hasPrefix("dissimilarity ") {
      return "rename or copy"
    }
    return "unexpected line"
  }

  private static func reject(_ path: String, allowed: [String]) -> String? {
    guard !path.isEmpty, !path.hasPrefix("/") else { return "absolute path \(path)" }
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    if parts.contains("..") { return "path with .. \(path)" }
    if parts.contains(where: { $0.lowercased() == ".git" }) { return "path inside .git \(path)" }
    guard allowed.contains(path) else { return "path outside the finding: \(path)" }
    return nil
  }
}

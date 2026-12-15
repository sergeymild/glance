import Foundation

enum ReviewMarkup {
  private static let marks = Set("*_`#<>[|~&".utf8)
  static let inputLimit = 100_000

  static func needsRich(_ body: String) -> Bool {
    if body.utf8.contains(where: { marks.contains($0) }) {
      return true
    }
    return body.split(separator: "\n", omittingEmptySubsequences: true).contains { line in
      let text = line.drop(while: { $0 == " " })
      return text.hasPrefix("- ") || text.hasPrefix("+ ") || (text.first?.isNumber ?? false) && text.contains(". ")
    }
  }

  static func stripComments(_ text: String) -> String {
    var result = ""
    var rest = Substring(text)
    while let open = rest.range(of: "<!--") {
      result += rest[..<open.lowerBound]
      guard let close = rest.range(of: "-->", range: open.upperBound..<rest.endIndex) else {
        rest = ""
        break
      }
      rest = rest[close.upperBound...]
    }
    return result + rest
  }

  static func escape(_ text: String) -> String {
    text
      .replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
  }

  private static let item = try? NSRegularExpression(pattern: #"^(\s*)([-*+]|\d+\.)\s+(.*)$"#)

  static func inline(_ text: String) -> String {
    InlineScanner(text).html()
  }

  private static func isRuler(_ line: String) -> Bool {
    let parts = cells(line)
    guard !parts.isEmpty else { return false }
    return parts.allSatisfy { cell in
      var body = Substring(cell)
      if body.first == ":" {
        body = body.dropFirst()
      }
      if body.last == ":" {
        body = body.dropLast()
      }
      return body.count >= 3 && body.allSatisfy { $0 == "-" }
    }
  }

  private static func cells(_ line: String) -> [String] {
    var parts = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    if parts.first == "" { parts.removeFirst() }
    if parts.last == "" { parts.removeLast() }
    return parts
  }

  static func html(fromMarkdown source: String) -> String {
    let text = source.utf8.count > Self.inputLimit ? String(decoding: source.utf8.prefix(Self.inputLimit), as: UTF8.self) : source
    let lines = stripComments(text).replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    var out = ""
    var paragraph: [String] = []
    var list: String?
    var index = 0
    func close() {
      if !paragraph.isEmpty {
        out += "<p>" + paragraph.map(inline).joined(separator: "<br>") + "</p>"
        paragraph = []
      }
      if let open = list {
        out += "</\(open)>"
        list = nil
      }
    }
    while index < lines.count {
      let line = lines[index]
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      index += 1
      if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
        close()
        var code: [String] = []
        while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(String(trimmed.prefix(3))) {
          code.append(lines[index])
          index += 1
        }
        index += 1
        out += "<pre><code>\(escape(code.joined(separator: "\n")))</code></pre>"
      } else if trimmed.isEmpty {
        close()
      } else if trimmed.hasPrefix("<") {
        close()
        out += line
      } else if trimmed.hasPrefix("#"), let level = Optional(trimmed.prefix(while: { $0 == "#" }).count), level <= 6, trimmed.dropFirst(level).first == " " {
        close()
        out += "<h\(level)>\(inline(trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces)))</h\(level)>"
      } else if trimmed.count >= 3, trimmed.allSatisfy({ $0 == "-" }) || trimmed.allSatisfy({ $0 == "*" }) {
        close()
        out += "<hr>"
      } else if trimmed.hasPrefix(">") {
        close()
        out += "<blockquote>\(inline(trimmed.dropFirst().trimmingCharacters(in: .whitespaces)))</blockquote>"
      } else if line.contains("|"), index < lines.count, isRuler(lines[index]) {
        close()
        out += "<table><thead><tr>" + cells(line).map { "<th>\(inline($0))</th>" }.joined() + "</tr></thead><tbody>"
        index += 1
        while index < lines.count, lines[index].contains("|") {
          out += "<tr>" + cells(lines[index]).map { "<td>\(inline($0))</td>" }.joined() + "</tr>"
          index += 1
        }
        out += "</tbody></table>"
      } else if let item, let match = item.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
        let marker = Range(match.range(at: 2), in: line), let body = Range(match.range(at: 3), in: line)
      {
        if !paragraph.isEmpty {
          close()
        }
        let tag = line[marker].hasSuffix(".") ? "ol" : "ul"
        if list != tag {
          close()
          out += "<\(tag)>"
          list = tag
        }
        out += "<li>\(inline(String(line[body])))</li>"
      } else {
        if list != nil {
          close()
        }
        paragraph.append(trimmed)
      }
    }
    close()
    return out
  }
}

private struct InlineScanner {
  private enum Delimiter {
    case strongStar
    case strongUnder
    case emStar
    case emUnder
    case strike
  }

  private let chars: [Character]
  private let codes: [Int: (html: String, source: String)]
  private let nextBracket: [Int]
  private let nextParen: [Int]

  init(_ text: String) {
    var chars: [Character] = []
    var codes: [Int: (html: String, source: String)] = [:]
    var rest = Substring(text.filter { $0 != "\u{1}" })
    while let open = rest.firstIndex(of: "`") {
      let after = rest.index(after: open)
      guard let close = rest[after...].firstIndex(of: "`") else { break }
      chars.append(contentsOf: rest[..<open])
      let code = String(rest[after..<close])
      codes[chars.count] = ("<code>\(ReviewMarkup.escape(code))</code>", "`\(code)`")
      chars.append("\u{1}")
      rest = rest[rest.index(after: close)...]
    }
    chars.append(contentsOf: rest)
    var brackets = [Int](repeating: chars.count, count: chars.count + 1)
    var parens = brackets
    for index in stride(from: chars.count - 1, through: 0, by: -1) {
      brackets[index] = chars[index] == "]" ? index : brackets[index + 1]
      parens[index] = chars[index] == ")" ? index : parens[index + 1]
    }
    self.chars = chars
    self.codes = codes
    nextBracket = brackets
    nextParen = parens
  }

  func html() -> String {
    render(0, chars.count)
  }

  private func isWord(_ char: Character) -> Bool {
    char.isLetter || char.isNumber || char == "_"
  }

  private func raw(_ low: Int, _ high: Int) -> String {
    var result = ""
    for index in low..<high {
      result += codes[index]?.source ?? String(chars[index])
    }
    return result
  }

  private func attribute(_ low: Int, _ high: Int) -> String {
    raw(low, high)
      .replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "\"", with: "&quot;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
  }

  private func repeated(_ mark: Character, from start: Int, _ high: Int) -> Int? {
    var index = start
    while index + 1 < high {
      if chars[index] == mark, chars[index + 1] == mark {
        return index
      }
      index += 1
    }
    return nil
  }

  private func single(_ mark: Character, from start: Int, _ high: Int) -> Int? {
    var index = start
    while index < high {
      guard chars[index] == mark else {
        index += 1
        continue
      }
      let before = chars[index - 1]
      let after = index + 1 < chars.count ? chars[index + 1] : nil
      if !before.isWhitespace, before != mark, after.map({ $0 != mark && !isWord($0) }) ?? true {
        return index
      }
      index += 1
    }
    return nil
  }

  private func link(_ start: Int, _ high: Int, image: Bool) -> (html: String, end: Int)? {
    let open = image ? start + 1 : start
    let close = nextBracket[open + 1]
    guard close < high, close > open + (image ? 0 : 1), close + 1 < high, chars[close + 1] == "(" else { return nil }
    let from = close + 2
    let end = nextParen[from]
    guard end < high, from < end, !chars[from].isWhitespace else { return nil }
    var stop = from
    while stop < end, !chars[stop].isWhitespace {
      stop += 1
    }
    if image {
      return ("<img alt=\"\(attribute(open + 1, close))\" src=\"\(attribute(from, stop))\">", end + 1)
    }
    return ("<a href=\"\(attribute(from, stop))\">\(render(open + 1, close))</a>", end + 1)
  }

  private func render(_ low: Int, _ high: Int) -> String {
    var out = ""
    var failed: [Delimiter: Int] = [:]
    var index = low
    func close(_ kind: Delimiter, from start: Int, search: () -> Int?) -> Int? {
      if let known = failed[kind], start >= known {
        return nil
      }
      let found = search()
      if found == nil {
        failed[kind] = start
      }
      return found
    }
    while index < high {
      let char = chars[index]
      if let code = codes[index] {
        out += code.html
        index += 1
        continue
      }
      let before = index > 0 ? chars[index - 1] : nil
      let next = index + 1 < chars.count ? chars[index + 1] : nil
      if char == "!", next == "[", let found = link(index, high, image: true) {
        out += found.html
        index = found.end
        continue
      }
      if char == "[", let found = link(index, high, image: false) {
        out += found.html
        index = found.end
        continue
      }
      if char == "*" || char == "_" || char == "~" {
        let strongKind: Delimiter = char == "*" ? .strongStar : char == "_" ? .strongUnder : .strike
        let tag = char == "~" ? "del" : "strong"
        if next == char, let end = close(strongKind, from: index + 3, search: { repeated(char, from: index + 3, high) }) {
          out += "<\(tag)>\(render(index + 2, end))</\(tag)>"
          index = end + 2
          continue
        }
      }
      if char == "*" || char == "_" {
        let kind: Delimiter = char == "*" ? .emStar : .emUnder
        let opens = before.map { $0 != char && !isWord($0) } ?? true
        if opens, let next, !next.isWhitespace, next != char, let end = close(kind, from: index + 2, search: { single(char, from: index + 2, high) }) {
          out += "<em>\(render(index + 1, end))</em>"
          index = end + 1
          continue
        }
      }
      switch char {
      case "&": out += "&amp;"
      case "<": out += "&lt;"
      case ">": out += "&gt;"
      default: out.append(char)
      }
      index += 1
    }
    return out
  }
}

actor ReviewHTMLCache {
  static let shared = ReviewHTMLCache()

  private struct Entry: Codable {
    var updated: String
    var html: String
    var used: Double
  }

  private static let limit = 3000
  private static let entryBytes = 64 * 1024
  private static let totalBytes = 8 * 1024 * 1024
  private static let fileBytes = 32 * 1024 * 1024
  private static let retry = Duration.seconds(300)
  private static let touch = 60.0

  private let url: URL
  private var entries: [String: Entry]?
  private var oversized: [String: Entry] = [:]
  private var failures: [String: (updated: String, at: ContinuousClock.Instant)] = [:]
  private var dirty = false

  init() {
    let base = LaunchArgs.current.supportDir.map { URL(fileURLWithPath: $0) }
      ?? URL.applicationSupportDirectory.appending(path: "Glance")
    url = base.appending(path: "ReviewHTML.json")
  }

  func html(_ key: String, _ updated: String) async -> String? {
    _ = load()
    let now = Date().timeIntervalSince1970
    if let entry = entries?[key], entry.updated == updated {
      entries?[key]?.used = now
      if now - entry.used > Self.touch {
        dirty = true
      }
      return entry.html
    }
    guard let entry = oversized[key], entry.updated == updated else { return nil }
    oversized[key]?.used = now
    return entry.html
  }

  func store(_ key: String, _ updated: String, _ html: String) {
    failures[key] = nil
    let entry = Entry(updated: updated, html: html, used: Date().timeIntervalSince1970)
    if html.utf8.count > Self.entryBytes {
      oversized[key] = entry
      var bytes = oversized.values.reduce(0) { $0 + $1.html.utf8.count }
      for (name, old) in oversized.sorted(by: { $0.value.used < $1.value.used }) where bytes > Self.totalBytes {
        oversized[name] = nil
        bytes -= old.html.utf8.count
      }
      return
    }
    _ = load()
    entries?[key] = entry
    dirty = true
  }

  func failed(_ key: String, _ updated: String) {
    failures[key] = (updated, .now)
  }

  func holding(_ key: String, _ updated: String) -> Bool {
    guard let failure = failures[key], failure.updated == updated else { return false }
    return failure.at.duration(to: .now) < Self.retry
  }

  func save() {
    guard dirty, var all = entries else { return }
    dirty = false
    var bytes = all.values.reduce(0) { $0 + $1.html.utf8.count }
    if all.count > Self.limit || bytes > Self.totalBytes {
      for (key, entry) in all.sorted(by: { $0.value.used < $1.value.used }) {
        guard all.count > Self.limit || bytes > Self.totalBytes else { break }
        all[key] = nil
        bytes -= entry.html.utf8.count
      }
      entries = all
    }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? JSONEncoder().encode(all).write(to: url, options: .atomic)
  }

  private func load() -> [String: Entry] {
    if let entries { return entries }
    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    let all = size > Self.fileBytes
      ? [:]
      : (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    entries = all
    return all
  }
}

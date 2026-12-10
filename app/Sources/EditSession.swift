import AppKit
import CryptoKit

enum EditSaveError: LocalizedError {
  case changedOnDisk
  case deleted
  case unreadable

  var errorDescription: String? {
    switch self {
    case .changedOnDisk: "The file changed on disk."
    case .deleted: "The file was deleted."
    case .unreadable: "The file can't be read."
    }
  }
}

@MainActor
enum EditorStyle {
  static let paragraph: NSParagraphStyle = {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byClipping
    style.tabStops = []
    style.defaultTabInterval = DiffMetrics.charWidth * 4
    style.minimumLineHeight = DiffMetrics.lineHeight
    style.maximumLineHeight = DiffMetrics.lineHeight
    return style
  }()

  static let baselineOffset: CGFloat = {
    let top = floor((DiffMetrics.lineHeight - DiffMetrics.fontHeight) / 2)
    return DiffMetrics.lineHeight - DiffMetrics.fontHeight - top
  }()

  static var attributes: [NSAttributedString.Key: Any] {
    [
      .font: DiffMetrics.font,
      .foregroundColor: Theme.text,
      .paragraphStyle: paragraph,
      .baselineOffset: baselineOffset
    ]
  }
}

@MainActor
final class EditSession: NSObject, NSTextStorageDelegate {
  struct Baseline {
    var format: EditFormat
    var text: NSString
    var sha256: String
    var posixPermissions: Int?
  }

  struct Saved {
    let sha256: String
    let lines: Int
  }

  let path: String
  let url: URL
  let storage: NSTextStorage
  let history = UndoManager()
  var onEdit: ((NSRange, Int) -> Void)?
  private(set) var baseline: Baseline
  private(set) var version = 0
  private(set) var saves = 0
  private(set) var isDirty = false
  private var parts: [String]
  private var eols: [EOL]
  private let bom: Bool
  private var touched: (start: Int, tail: Int)?

  var format: EditFormat {
    if parts.last == "" {
      return EditFormat(lines: Array(parts.dropLast()), eols: eols, bom: bom)
    }
    return EditFormat(lines: parts, eols: eols, bom: bom)
  }

  var lineCount: Int {
    parts.count
  }

  private init(path: String, url: URL, format: EditFormat, data: Data, permissions: Int?) {
    self.path = path
    self.url = url
    bom = format.bom
    parts = format.trailingNewline ? format.lines + [""] : format.lines
    eols = format.eols
    let text = parts.joined(separator: "\n")
    storage = NSTextStorage(string: text, attributes: EditorStyle.attributes)
    baseline = Baseline(
      format: format,
      text: text as NSString,
      sha256: Self.sha256(data),
      posixPermissions: permissions
    )
    super.init()
    storage.delegate = self
  }

  static func start(url: URL, path: String, hunks: [Hunk]) -> EditSession? {
    guard
      let data = try? Data(contentsOf: url),
      case .success(let format) = EditFormat.parse(data),
      matches(hunks, lines: format.lines)
    else { return nil }
    let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
    let permissions = (attributes?[.posixPermissions] as? NSNumber)?.intValue
    return EditSession(path: path, url: url, format: format, data: data, permissions: permissions)
  }

  private static func matches(_ hunks: [Hunk], lines: [String]) -> Bool {
    hunks.allSatisfy { hunk in
      hunk.lines.allSatisfy { line in
        guard line.kind != .removed, let newNo = line.newNo else { return true }
        let index = Int(newNo) - 1
        return lines.indices.contains(index) && EditFormat.matches(coreLine: line.text, line: lines[index], first: index == 0)
      }
    }
  }

  nonisolated func textStorage(
    _ textStorage: NSTextStorage,
    didProcessEditing editedMask: NSTextStorageEditActions,
    range editedRange: NSRange,
    changeInLength delta: Int
  ) {
    guard editedMask.contains(.editedCharacters) else { return }
    MainActor.assumeIsolated {
      edited(editedRange, delta: delta)
    }
  }

  private func edited(_ range: NSRange, delta: Int) {
    let start = range.location
    let tail = max(0, storage.length - NSMaxRange(range))
    if let touched {
      self.touched = (min(touched.start, start), min(touched.tail, tail))
    } else {
      touched = (start, tail)
    }
    version += 1
    isDirty = storage.length != baseline.text.length || !storage.mutableString.isEqual(baseline.text)
    onEdit?(range, delta)
  }

  func flush() {
    guard let edit = touched else { return }
    touched = nil
    let raw = storage.string
    if storage.mutableString.isEqual(baseline.text) {
      parts = baseline.format.trailingNewline ? baseline.format.lines + [""] : baseline.format.lines
      eols = baseline.format.eols
      return
    }
    let string = EditFormat.normalizedBreaks(raw)
    let span = string.utf16.count == raw.utf16.count ? edit : (start: 0, tail: 0)
    let next = string.components(separatedBy: "\n")
    let old = parts
    let units = Array(string.utf16)
    let start = min(span.start, units.count)
    let head = units[..<start].count { $0 == 0x0A }
    let after = units[max(start, units.count - span.tail)...].count { $0 == 0x0A }
    let lineStart = units[..<start].lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
    var low = head
    var oldEnd = old.count - after
    var newEnd = next.count - after
    if low > oldEnd || low > newEnd {
      low = 0
      oldEnd = old.count
      newEnd = next.count
    }
    func matchSuffix() {
      while oldEnd > low, newEnd > low, Self.same(old[oldEnd - 1], next[newEnd - 1]) {
        oldEnd -= 1
        newEnd -= 1
      }
    }
    func matchPrefix() {
      while low < oldEnd, low < newEnd, Self.same(old[low], next[low]) {
        low += 1
      }
    }
    if start == lineStart {
      matchSuffix()
      matchPrefix()
    } else {
      matchPrefix()
      matchSuffix()
    }
    let dominant = format.dominantEOL
    var nextEols: [EOL] = []
    nextEols.reserveCapacity(max(0, next.count - 1))
    for index in 0..<max(0, next.count - 1) {
      let source: Int? = if index < low {
        index
      } else if index >= newEnd {
        index - newEnd + oldEnd
      } else {
        index < oldEnd ? index : nil
      }
      nextEols.append(source.flatMap { eols.indices.contains($0) ? eols[$0] : nil } ?? dominant)
    }
    parts = next
    eols = nextEols
  }

  func save(force: Bool = false) async throws -> Saved {
    flush()
    saves += 1
    let snapshot = format
    let text = storage.mutableString.copy() as? NSString ?? ""
    let expected = force ? nil : baseline.sha256
    let fallback = baseline.posixPermissions
    let url = url
    let written = try await Task.detached {
      try Self.write(snapshot.bytes(), to: url, expected: expected, permissions: fallback)
    }.value
    baseline = Baseline(format: snapshot, text: text, sha256: written.sha256, posixPermissions: written.permissions)
    isDirty = !storage.mutableString.isEqual(baseline.text)
    return Saved(sha256: written.sha256, lines: snapshot.lines.count)
  }

  private static func same(_ a: String, _ b: String) -> Bool {
    a.utf8.count == b.utf8.count && a.utf8.elementsEqual(b.utf8)
  }

  nonisolated static func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  nonisolated private static func write(
    _ data: Data,
    to url: URL,
    expected: String?,
    permissions fallback: Int?
  ) throws -> (sha256: String, permissions: Int?) {
    let manager = FileManager.default
    let exists = manager.fileExists(atPath: url.path)
    let folder = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
    defer {
      try? manager.removeItem(at: folder)
    }
    let temp = folder.appending(path: url.lastPathComponent)
    try data.write(to: temp)
    let current = (try? manager.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber
    let permissions = current?.intValue ?? fallback
    if let permissions {
      try manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: temp.path)
    }
    if let expected {
      guard exists else { throw EditSaveError.deleted }
      guard let current = try? Data(contentsOf: url) else { throw EditSaveError.unreadable }
      guard sha256(current) == expected else { throw EditSaveError.changedOnDisk }
    }
    if exists {
      _ = try manager.replaceItemAt(url, withItemAt: temp)
    } else {
      try manager.moveItem(at: temp, to: url)
    }
    return (sha256(data), permissions)
  }
}

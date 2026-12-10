import Foundation

enum EOL: Equatable {
  case lf
  case crlf

  var bytes: [UInt8] {
    switch self {
    case .lf: [0x0A]
    case .crlf: [0x0D, 0x0A]
    }
  }
}

enum EditFormatError: Error, Equatable {
  case notUTF8
  case unusualLineBreaks
}

struct EditFormat: Equatable {
  var lines: [String]
  var eols: [EOL]
  var bom: Bool

  private static let bomBytes: [UInt8] = [0xEF, 0xBB, 0xBF]

  var trailingNewline: Bool {
    eols.count == lines.count
  }

  var dominantEOL: EOL {
    let crlf = eols.filter { $0 == .crlf }.count
    return crlf > eols.count - crlf ? .crlf : .lf
  }

  static func parse(_ data: Data) -> Result<EditFormat, EditFormatError> {
    var bytes = [UInt8](data)
    let bom = bytes.starts(with: bomBytes)
    if bom {
      bytes.removeFirst(bomBytes.count)
    }
    return parseValidated(bytes, bom: bom)
  }

  private static func parseValidated(_ bytes: [UInt8], bom: Bool) -> Result<EditFormat, EditFormatError> {
    guard String(data: Data(bytes), encoding: .utf8) != nil else { return .failure(.notUTF8) }
    var lines: [String] = []
    var eols: [EOL] = []
    var start = 0
    for index in bytes.indices where bytes[index] == 0x0A {
      var end = index
      var eol = EOL.lf
      if end > start, bytes[end - 1] == 0x0D {
        end -= 1
        eol = .crlf
      }
      guard let line = decode(bytes[start..<end]) else { return .failure(.unusualLineBreaks) }
      lines.append(line)
      eols.append(eol)
      start = index + 1
    }
    if start < bytes.count {
      guard let line = decode(bytes[start...]) else { return .failure(.unusualLineBreaks) }
      lines.append(line)
    }
    return .success(EditFormat(lines: lines, eols: eols, bom: bom))
  }

  private static func decode(_ slice: ArraySlice<UInt8>) -> String? {
    let line = String(decoding: slice, as: UTF8.self)
    let unusual = line.unicodeScalars.contains {
      $0 == "\r" || $0 == "\u{85}" || $0 == "\u{2028}" || $0 == "\u{2029}"
    }
    return unusual ? nil : line
  }

  func bytes() -> Data {
    var result: [UInt8] = bom ? Self.bomBytes : []
    for (index, line) in lines.enumerated() {
      result.append(contentsOf: Array(line.utf8))
      if index < eols.count {
        result.append(contentsOf: eols[index].bytes)
      }
    }
    return Data(result)
  }

  mutating func insert(_ line: String, at index: Int, eol given: EOL? = nil) {
    let eol = given ?? dominantEOL
    let hadTrailing = trailingNewline
    lines.insert(line, at: index)
    if hadTrailing {
      eols.insert(eol, at: index)
    } else if index == lines.count - 1 {
      eols.append(eol)
    } else {
      eols.insert(eol, at: index)
    }
  }

  mutating func remove(at index: Int) {
    lines.remove(at: index)
    if index < eols.count {
      eols.remove(at: index)
    } else if !eols.isEmpty {
      eols.removeLast()
    }
  }

  static func normalizedBreaks(_ text: String) -> String {
    guard text.unicodeScalars.contains(where: { $0 == "\r" || $0 == "\u{85}" || $0 == "\u{2028}" || $0 == "\u{2029}" }) else { return text }
    return text
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .replacingOccurrences(of: "\u{85}", with: "\n")
      .replacingOccurrences(of: "\u{2028}", with: "\n")
      .replacingOccurrences(of: "\u{2029}", with: "\n")
  }

  static func matches(coreLine: String, line: String, first: Bool) -> Bool {
    var core = Array(coreLine.utf8)
    if core.last == 0x0D {
      core.removeLast()
    }
    if first, core.starts(with: bomBytes) {
      core.removeFirst(bomBytes.count)
    }
    return core == Array(line.utf8)
  }
}

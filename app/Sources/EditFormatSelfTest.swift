import Foundation

enum EditFormatSelfTest {
  static func run() -> Int32 {
    for (name, check) in cases where !check() {
      print("format-self-test=fail \(name)")
      return 1
    }
    print("format-self-test=ok")
    return 0
  }

  private static func bytes(_ values: [UInt8]) -> Data {
    Data(values)
  }

  private static func text(_ value: String) -> Data {
    Data(value.utf8)
  }

  private static func roundTrips(_ data: Data, lines: [String], eols: [EOL], bom: Bool) -> Bool {
    guard case .success(let format) = EditFormat.parse(data) else { return false }
    return format.lines == lines && format.eols == eols && format.bom == bom && format.bytes() == data
  }

  private static func rejects(_ data: Data, _ error: EditFormatError) -> Bool {
    guard case .failure(let found) = EditFormat.parse(data) else { return false }
    return found == error
  }

  private static func edited(_ data: Data, _ change: (inout EditFormat) -> Void) -> Data? {
    guard case .success(var format) = EditFormat.parse(data) else { return nil }
    change(&format)
    return format.bytes()
  }

  private static var cases: [(String, () -> Bool)] {
    [
      ("lf", { roundTrips(text("a\nb\n"), lines: ["a", "b"], eols: [.lf, .lf], bom: false) }),
      ("crlf", { roundTrips(text("a\r\nb\r\n"), lines: ["a", "b"], eols: [.crlf, .crlf], bom: false) }),
      ("mixed", { roundTrips(text("a\r\nb\nc\r\n"), lines: ["a", "b", "c"], eols: [.crlf, .lf, .crlf], bom: false) }),
      ("bom", { roundTrips(bytes([0xEF, 0xBB, 0xBF]) + text("a\r\nb\n"), lines: ["a", "b"], eols: [.crlf, .lf], bom: true) }),
      ("no-final-newline", { roundTrips(text("a\nb"), lines: ["a", "b"], eols: [.lf], bom: false) }),
      ("blank-lines", { roundTrips(text("\n\r\n\n"), lines: ["", "", ""], eols: [.lf, .crlf, .lf], bom: false) }),
      ("bom-inside-line", {
        roundTrips(text("a\n") + bytes([0xEF, 0xBB, 0xBF]) + text("b\n"), lines: ["a", "\u{FEFF}b"], eols: [.lf, .lf], bom: false)
      }),
      ("double-bom", {
        roundTrips(bytes([0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF]) + text("a\n"), lines: ["\u{FEFF}a"], eols: [.lf], bom: true)
      }),
      ("edit-keeps-bom-line", {
        edited(text("a\n") + bytes([0xEF, 0xBB, 0xBF]) + text("b\n")) { $0.lines[0] = "x" } == text("x\n") + bytes([0xEF, 0xBB, 0xBF]) + text("b\n")
      }),
      ("empty", { roundTrips(Data(), lines: [], eols: [], bom: false) }),
      ("bom-only", { roundTrips(bytes([0xEF, 0xBB, 0xBF]), lines: [], eols: [], bom: true) }),
      ("insert-after-last-without-newline", {
        edited(text("a\r\nb")) { $0.insert("c", at: 2) } == text("a\r\nb\r\nc")
      }),
      ("insert-after-last-with-newline", {
        edited(text("a\nb\n")) { $0.insert("c", at: 2) } == text("a\nb\nc\n")
      }),
      ("insert-in-middle-crlf", {
        edited(text("a\r\nb\r\n")) { $0.insert("x", at: 1) } == text("a\r\nx\r\nb\r\n")
      }),
      ("insert-in-empty", {
        edited(Data()) { $0.insert("a", at: 0) } == text("a\n")
      }),
      ("remove-last-without-newline", {
        edited(text("a\nb")) { $0.remove(at: 1) } == text("a")
      }),
      ("remove-last-with-newline", {
        edited(text("a\nb\n")) { $0.remove(at: 1) } == text("a\n")
      }),
      ("remove-only-line", {
        edited(text("a")) { $0.remove(at: 0) } == Data()
      }),
      ("lone-cr", { rejects(text("a\rb\n"), .unusualLineBreaks) }),
      ("trailing-cr", { rejects(text("a\n\r"), .unusualLineBreaks) }),
      ("line-separator", { rejects(text("a\u{2028}b\n"), .unusualLineBreaks) }),
      ("paragraph-separator", { rejects(text("a\u{2029}b\n"), .unusualLineBreaks) }),
      ("next-line", { rejects(text("a\u{85}b\n"), .unusualLineBreaks) }),
      ("not-utf8", { rejects(bytes([0x61, 0xFF, 0x0A]), .notUTF8) }),
      ("utf16", { rejects(bytes([0xFF, 0xFE, 0x61, 0x00]), .notUTF8) }),
      ("match-trailing-cr", { EditFormat.matches(coreLine: "a\r", line: "a", first: false) }),
      ("match-bom-first", { EditFormat.matches(coreLine: "\u{FEFF}a", line: "a", first: true) }),
      ("match-bom-inside", { EditFormat.matches(coreLine: "\u{FEFF}b", line: "\u{FEFF}b", first: false) }),
      ("match-bom-not-first", { !EditFormat.matches(coreLine: "\u{FEFF}a", line: "a", first: false) }),
      ("match-bytes-not-normalized", { !EditFormat.matches(coreLine: "e\u{301}", line: "\u{E9}", first: false) }),
    ]
  }
}

import Foundation

enum ReviewLanguageGuess {
  static func code(in texts: [String]) -> String? {
    var latin = 0
    var cyrillic = 0
    var han = 0
    var kana = 0
    var hangul = 0
    var ukrainian = 0
    var russian = 0
    for text in texts {
      for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
        switch scalar.value {
        case 0x0041...0x024F: latin += 1
        case 0x0400...0x04FF:
          cyrillic += 1
          if [0x0456, 0x0457, 0x0454, 0x0491, 0x0406, 0x0407, 0x0404, 0x0490].contains(scalar.value) { ukrainian += 1 }
          if [0x044B, 0x044D, 0x044A, 0x042B, 0x042D, 0x042A].contains(scalar.value) { russian += 1 }
        case 0x3040...0x30FF: kana += 1
        case 0x4E00...0x9FFF, 0x3400...0x4DBF: han += 1
        case 0xAC00...0xD7AF, 0x1100...0x11FF: hangul += 1
        default: break
        }
      }
    }
    let other = cyrillic + han + kana + hangul
    let total = other + latin
    guard total > 0 else { return nil }
    guard other * 10 >= total * 3 else { return "en" }
    if kana > 0 { return "ja" }
    let top = max(cyrillic, han, hangul)
    if top == hangul { return "ko" }
    if top == han { return "zh" }
    return ukrainian > 0 && russian == 0 ? "uk" : "ru"
  }

  static func name(_ code: String) -> String {
    ReviewLanguage.all.first { $0.code == code }?.title
      ?? Locale(identifier: "en").localizedString(forLanguageCode: code)
      ?? code
  }

  static func system() -> String {
    Locale.preferredLanguages.first
      .flatMap { Locale(identifier: $0).language.languageCode?.identifier } ?? "en"
  }
}

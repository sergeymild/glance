import Foundation

struct ReviewLanguage: Sendable, Hashable {
  let code: String
  let title: String

  static let auto = ReviewLanguage(code: "auto", title: "Auto")

  static let all = [
    auto,
    ReviewLanguage(code: "en", title: "English"),
    ReviewLanguage(code: "ru", title: "Russian"),
    ReviewLanguage(code: "uk", title: "Ukrainian"),
    ReviewLanguage(code: "es", title: "Spanish"),
    ReviewLanguage(code: "pt", title: "Portuguese"),
    ReviewLanguage(code: "fr", title: "French"),
    ReviewLanguage(code: "de", title: "German"),
    ReviewLanguage(code: "it", title: "Italian"),
    ReviewLanguage(code: "pl", title: "Polish"),
    ReviewLanguage(code: "tr", title: "Turkish"),
    ReviewLanguage(code: "zh", title: "Chinese"),
    ReviewLanguage(code: "ja", title: "Japanese"),
    ReviewLanguage(code: "ko", title: "Korean")
  ]
}

struct ReviewSettings: Equatable {
  static let styleLimit = 2000
  static let agents = ["claude", "codex", "none"]

  var agent = "claude"
  var model: String?
  var level = ReviewLevel.medium
  var commentStyle = ""
  var language = ReviewLanguage.auto.code

  private enum Key {
    static let agent = "review.agent"
    static let model = "review.model"
    static let level = "review.level"
    static let style = "review.commentStyle"
    static let language = "review.language"
  }

  @MainActor
  static func load() -> ReviewSettings {
    var result = ReviewSettings()
    if let agent = defaults.string(forKey: Key.agent), agents.contains(agent) {
      result.agent = agent
    }
    result.model = defaults.string(forKey: Key.model).flatMap { $0.isEmpty ? nil : $0 }
    result.level = defaults.string(forKey: Key.level).flatMap(ReviewLevel.init(rawValue:)) ?? .medium
    result.commentStyle = String((defaults.string(forKey: Key.style) ?? "").prefix(styleLimit))
    if let language = defaults.string(forKey: Key.language), !language.isEmpty {
      result.language = language
    }
    return result
  }

  @MainActor
  func save() {
    defaults.set(agent, forKey: Key.agent)
    defaults.set(model ?? "", forKey: Key.model)
    defaults.set(level.rawValue, forKey: Key.level)
    defaults.set(commentStyle, forKey: Key.style)
    defaults.set(language, forKey: Key.language)
  }

  var instructions: String? {
    instructions(language: language == ReviewLanguage.auto.code ? nil : language)
  }

  func instructions(language code: String?) -> String? {
    let style = commentStyle.trimmingCharacters(in: .whitespacesAndNewlines)
    var lines: [String] = []
    if !style.isEmpty {
      lines.append(style)
    }
    if let code {
      lines.append("Write all comment text in \(ReviewLanguageGuess.name(code)).")
    }
    return lines.isEmpty ? nil : lines.joined(separator: "\n\n")
  }
}

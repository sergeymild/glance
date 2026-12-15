import Foundation

enum ReviewSide: String, Codable, Sendable {
  case old
  case new
}

enum ReviewSource: String, Codable, Sendable {
  case user
  case agent
}

struct ReviewDraft: Codable, Identifiable, Equatable, Sendable {
  let id: UUID
  var path: String
  var oldPath: String?
  var side: ReviewSide
  var start: Int
  var end: Int
  var startOld: Int?
  var startNew: Int?
  var endOld: Int?
  var endNew: Int?
  var startCodeOld: Int?
  var startCodeNew: Int?
  var endCodeOld: Int?
  var endCodeNew: Int?
  var text: String
  var source: ReviewSource
  let created: Date
  var context: [String]
  var before: [String]?
  var after: [String]?
  var head: String?
  var outdated: Bool?

  var isOutdated: Bool {
    outdated == true
  }

  var lines: String {
    start == end ? "\(start)" : "\(start)-\(end)"
  }

  var title: String {
    start == end ? "Line \(start)" : "Lines \(start)\u{2013}\(end)"
  }
}

struct ReviewTarget: Equatable, Sendable {
  let path: String
  let oldPath: String?
  let side: ReviewSide
  let start: Int
  let end: Int
  let startOld: Int?
  let startNew: Int?
  let endOld: Int?
  let endNew: Int?
  let startCodeOld: Int?
  let startCodeNew: Int?
  let endCodeOld: Int?
  let endCodeNew: Int?
  let context: [String]
  var before: [String] = []
  var after: [String] = []

  var title: String {
    start == end ? "Comment on line \(start)" : "Comment on lines \(start)\u{2013}\(end)"
  }
}

struct ReviewComposer: Equatable, Sendable {
  var target: ReviewTarget
  var editing: UUID?
  var text: String

  static func == (lhs: ReviewComposer, rhs: ReviewComposer) -> Bool {
    lhs.target == rhs.target && lhs.editing == rhs.editing
  }
}

struct DiffAnnotations: Equatable, Sendable {
  var drafts: [ReviewDraft] = []
  var composer: ReviewComposer?
  var remote: [RemoteThreadItem] = []
  var replies: [String: ReplyItem] = [:]
  var findings: [FindingItem] = []

  static let empty = DiffAnnotations()

  var isEmpty: Bool {
    drafts.isEmpty && composer == nil && remote.isEmpty && findings.isEmpty
  }
}

@MainActor
struct ReviewActions {
  var compose: (ReviewTarget) -> Void
  var refuse: (String, ReviewSide, Int, Int) -> Void
  var save: (String) -> Void
  var cancel: () -> Void
  var edit: (UUID) -> Void
  var delete: (UUID) -> Void
  var toggle: (String) -> Void
  var more: (String) -> Void
  var replyOpen: (String) -> Void
  var replySend: (String, String) -> Void
  var replyCancel: (String) -> Void
  var replyType: (String, String) -> Void
  var composeType: (String) -> Void
  var composeText: () -> String?
  var findingToggle: (String) -> Void
  var findingDismiss: (String) -> Void
  var findingToComment: (String) -> Void
  var findingSelect: (String) -> Void
  var findingFix: (String) -> Void
  var resolve: (String, Bool) -> Void
  var writable: () -> Bool
}

struct ReviewDraftStore {
  private let url: URL

  init() {
    let base = LaunchArgs.current.supportDir.map { URL(fileURLWithPath: $0) }
      ?? URL.applicationSupportDirectory.appending(path: "Glance")
    url = base.appending(path: "ReviewDrafts.json")
  }

  func load(repo: String, branch: String) -> [ReviewDraft] {
    read()[Self.key(repo, branch)] ?? []
  }

  func save(_ drafts: [ReviewDraft], repo: String, branch: String) {
    var all = read()
    all[Self.key(repo, branch)] = drafts.isEmpty ? nil : drafts
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? encoder.encode(all).write(to: url, options: .atomic)
  }

  private func read() -> [String: [ReviewDraft]] {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let data = try? Data(contentsOf: url) else { return [:] }
    return (try? decoder.decode([String: [ReviewDraft]].self, from: data)) ?? [:]
  }

  private static func key(_ repo: String, _ branch: String) -> String {
    "\(repo)\n\(branch)"
  }
}

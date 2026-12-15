import Foundation

struct ReviewMarkStore {
  private let url: URL

  init() {
    let base = LaunchArgs.current.supportDir.map { URL(fileURLWithPath: $0) }
      ?? URL.applicationSupportDirectory.appending(path: "Glance")
    url = base.appending(path: "ReviewMarks.json")
  }

  func load(repo: String) -> Set<String> {
    Set(read()[repo] ?? [])
  }

  func save(_ marks: Set<String>, repo: String) {
    var all = read()
    all[repo] = marks.isEmpty ? nil : marks.sorted()
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    try? encoder.encode(all).write(to: url, options: .atomic)
  }

  private func read() -> [String: [String]] {
    guard let data = try? Data(contentsOf: url) else { return [:] }
    return (try? JSONDecoder().decode([String: [String]].self, from: data)) ?? [:]
  }
}

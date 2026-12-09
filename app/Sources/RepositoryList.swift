import Foundation

struct RepositoryEntry: Codable, Sendable {
  var path: String
  var addedAt: Date
}

struct RepositoryItem: Identifiable, Equatable {
  let path: String
  let name: String
  let shortPath: String
  let missing: Bool

  var id: String {
    path
  }

  func matches(_ query: String) -> Bool {
    query.isEmpty || name.localizedCaseInsensitiveContains(query) || shortPath.localizedCaseInsensitiveContains(query)
  }
}

@MainActor
@Observable
final class RepositoryList {
  private(set) var items: [RepositoryItem] = []
  private(set) var loaded = false

  @ObservationIgnored private var entries: [RepositoryEntry] = []
  @ObservationIgnored private var missing: Set<String> = []
  @ObservationIgnored private var worktreeParents: [String: String] = [:]
  @ObservationIgnored private var saveTask: Task<Void, Never>?
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private let file: URL

  init() {
    let dir = LaunchArgs.current.supportDir.map { URL(fileURLWithPath: $0) }
      ?? URL.applicationSupportDirectory.appending(path: "Glance")
    file = dir.appending(path: "repositories.json")
  }

  nonisolated static func normalize(_ path: String) -> String {
    URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.path
  }

  nonisolated static func shorten(_ path: String) -> String {
    let home = NSHomeDirectory()
    guard path == home || path.hasPrefix(home + "/") else { return path }
    return "~" + path.dropFirst(home.count)
  }

  func load() async {
    let file = file
    let stored = await Task.detached { Self.read(file) }.value
    let pending = entries
    entries = stored ?? []
    for entry in pending where !contains(entry.path) {
      entries.append(entry)
    }
    if stored == nil {
      let paths = await Self.importDesktop()
      for path in paths where !contains(path) {
        entries.append(RepositoryEntry(path: path, addedAt: .now))
      }
      save()
    } else if !pending.isEmpty {
      save()
    }
    loaded = true
    await refresh()
  }

  func refresh() async {
    generation += 1
    let token = generation
    let paths = entries.map(\.path)
    let (gone, parents) = await Task.detached {
      let gone = Set(paths.filter { !FileManager.default.fileExists(atPath: $0) })
      let parents = paths.reduce(into: [String: String]()) { result, path in
        result[path] = Self.worktreeParent(of: path)
      }
      return (gone, parents)
    }.value
    guard token == generation else { return }
    let next = gone.intersection(entries.map(\.path))
    let orphans = Set(parents.values).filter { !contains($0) }
    for parent in orphans.sorted() {
      entries.append(RepositoryEntry(path: parent, addedAt: .now))
    }
    if !orphans.isEmpty {
      save()
    }
    guard next != missing || parents != worktreeParents || !orphans.isEmpty || !itemsCurrent else { return }
    missing = next
    worktreeParents = parents
    rebuild()
  }

  func add(_ path: String) {
    let path = Self.normalize(path)
    missing.remove(path)
    guard !contains(path) else {
      rebuild()
      return
    }
    entries.append(RepositoryEntry(path: path, addedAt: .now))
    rebuild()
    if loaded {
      save()
    }
  }

  func remove(_ path: String) {
    entries.removeAll { $0.path == path }
    rebuild()
    save()
  }

  func importFromDesktop() async -> Int {
    let paths = await Self.importDesktop()
    let new = paths.filter { !contains($0) }
    guard !new.isEmpty else { return 0 }
    entries.append(contentsOf: new.map { RepositoryEntry(path: $0, addedAt: .now) })
    save()
    await refresh()
    rebuild()
    return new.count
  }

  private func contains(_ path: String) -> Bool {
    entries.contains { $0.path == path }
  }

  private var itemsCurrent: Bool {
    items.count == entries.count - worktreeParents.count
  }

  nonisolated static func worktreeParent(of path: String) -> String? {
    let dotGit = URL(fileURLWithPath: path).appending(path: ".git")
    guard let text = try? String(contentsOf: dotGit, encoding: .utf8),
          let line = text.split(whereSeparator: \.isNewline).first,
          line.hasPrefix("gitdir:")
    else { return nil }
    let gitdir = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
    let resolved = URL(fileURLWithPath: gitdir, relativeTo: URL(fileURLWithPath: path, isDirectory: true)).standardizedFileURL
    let worktrees = resolved.deletingLastPathComponent()
    guard worktrees.lastPathComponent == "worktrees" else { return nil }
    let common = worktrees.deletingLastPathComponent()
    guard common.lastPathComponent == ".git" else { return nil }
    return normalize(common.deletingLastPathComponent().path)
  }

  private func rebuild() {
    let next = entries
      .filter { worktreeParents[$0.path] == nil }
      .map { entry in
        RepositoryItem(
          path: entry.path,
          name: (entry.path as NSString).lastPathComponent,
          shortPath: Self.shorten(entry.path),
          missing: missing.contains(entry.path)
        )
      }
      .sorted { a, b in
        let order = a.name.localizedStandardCompare(b.name)
        return order == .orderedSame ? a.path < b.path : order == .orderedAscending
      }
    if next != items {
      items = next
    }
  }

  private func save() {
    let file = file
    let entries = entries
    let previous = saveTask
    saveTask = Task {
      await previous?.value
      await Task.detached { Self.write(entries, to: file) }.value
    }
  }

  private nonisolated static func importDesktop() async -> [String] {
    let args = LaunchArgs.current
    let dir = args.desktopSupportDir
      ?? (args.supportDir == nil ? URL.applicationSupportDirectory.path : nil)
    guard let dir else { return [] }
    return await Task.detached {
      var seen = Set<String>()
      return importDesktopRepositories(appSupportDir: dir)
        .map(normalize)
        .filter { seen.insert($0).inserted }
    }.value
  }

  private nonisolated static func read(_ file: URL) -> [RepositoryEntry]? {
    guard let data = try? Data(contentsOf: file) else { return nil }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    if let entries = try? decoder.decode([RepositoryEntry].self, from: data) {
      return entries
    }
    let stamp = Int(Date().timeIntervalSince1970)
    let aside = file.deletingLastPathComponent().appending(path: "\(file.lastPathComponent).corrupt-\(stamp)")
    try? FileManager.default.moveItem(at: file, to: aside)
    return nil
  }

  private nonisolated static func write(_ entries: [RepositoryEntry], to file: URL) {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
    guard let data = try? encoder.encode(entries) else { return }
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: file, options: .atomic)
  }
}

import Foundation

struct RepositoryEntry: Codable, Sendable {
  var path: String
  var addedAt: Date
  var parent: String?
}

struct RepositoryItem: Identifiable, Equatable {
  let path: String
  let name: String
  let shortPath: String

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
  private(set) var dirty: Set<String> = []

  @ObservationIgnored private var dirtyTask: Task<Void, Never>?
  @ObservationIgnored private var entries: [RepositoryEntry] = []
  @ObservationIgnored private var saveTask: Task<Void, Never>?
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private let file: URL

  init() {
    let dir = LaunchArgs.current.supportDir.map { URL(fileURLWithPath: $0) }
      ?? URL.applicationSupportDirectory.appending(path: "Glance")
    file = dir.appending(path: "repositories.json")
  }

  private static let dirtyLimit = 4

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
    let known = entries.map(\.path)
    let (gone, parents) = await Task.detached {
      let gone = Set(known.filter(Self.isGone))
      let parents = known.reduce(into: [String: String]()) { result, path in
        guard !gone.contains(path), let parent = Self.worktreeParent(of: path), !Self.isGone(parent) else { return }
        result[path] = parent
      }
      return (gone, parents)
    }.value
    guard token == generation else { return }
    let checked = Set(known)
    var updated = false
    if !gone.isEmpty {
      report("repositories: removed missing \(gone.sorted().joined(separator: ", "))")
      entries.removeAll { gone.contains($0.path) }
      updated = true
    }
    for index in entries.indices where checked.contains(entries[index].path) {
      let parent = parents[entries[index].path]
      if entries[index].parent != parent {
        entries[index].parent = parent
        updated = true
      }
    }
    let orphans = Set(parents.values).filter { !contains($0) }
    for parent in orphans.sorted() {
      entries.append(RepositoryEntry(path: parent, addedAt: .now))
    }
    if updated || !orphans.isEmpty {
      save()
    }
    guard updated || !orphans.isEmpty || !itemsCurrent else { return }
    rebuild()
  }

  func loadDirty(skipping current: String?) {
    let paths = items.map(\.path).filter { $0 != current }
    dirtyTask?.cancel()
    dirtyTask = Task {
      await withTaskGroup(of: (String, Bool).self) { group in
        var next = 0
        func enqueue() {
          guard next < paths.count else { return }
          let path = paths[next]
          next += 1
          group.addTask {
            (path, await Self.changed(path))
          }
        }
        for _ in 0..<Self.dirtyLimit {
          enqueue()
        }
        for await (path, changed) in group {
          guard !Task.isCancelled else { return }
          enqueue()
          if changed {
            dirty.insert(path)
          } else {
            dirty.remove(path)
          }
        }
      }
    }
  }

  @concurrent
  private nonisolated static func changed(_ path: String) async -> Bool {
    (try? hasChanges(path: path)) ?? false
  }

  func add(_ path: String) {
    let path = Self.normalize(path)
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

  func cancelDirty() {
    dirtyTask?.cancel()
    dirtyTask = nil
  }

  func remove(_ path: String) {
    generation += 1
    dirty.remove(path)
    entries.removeAll { $0.path == path || $0.parent == path }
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

  func parent(of path: String) -> String? {
    entries.first { $0.path == path }?.parent
  }

  private var itemsCurrent: Bool {
    items.count == entries.filter { $0.parent == nil }.count
  }

  nonisolated static func isGone(_ path: String) -> Bool {
    var info = stat()
    return lstat(path, &info) != 0 && errno == ENOENT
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
      .filter { $0.parent == nil }
      .map { entry in
        RepositoryItem(
          path: entry.path,
          name: (entry.path as NSString).lastPathComponent,
          shortPath: Self.shorten(entry.path)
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

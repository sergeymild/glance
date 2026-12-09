import Foundation
import Observation

struct ModuleItem: Identifiable, Equatable {
  let path: String
  let name: String
  let isRoot: Bool

  var id: String {
    path
  }
}

@MainActor
@Observable
final class ModuleModel {
  private(set) var root: String?
  private(set) var items: [ModuleItem] = []
  private(set) var current: String?
  private(set) var dirty: Set<String> = []
  var shown = false

  @ObservationIgnored var onOpen: (@MainActor (String) -> Void)?
  @ObservationIgnored private var cache: [String: [NestedRepo]] = [:]
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var dirtyTask: Task<Void, Never>?
  @ObservationIgnored private var launchDone = false

  private static let dirtyLimit = 4

  var visible: Bool {
    items.count > 1
  }

  var title: String {
    items.first { $0.path == current }?.name ?? "Main"
  }

  var rootName: String? {
    guard visible, let root, root != current else { return nil }
    return (root as NSString).lastPathComponent
  }

  func attach(_ path: String?) {
    generation += 1
    let generation = generation
    shown = false
    current = path
    guard let path else {
      root = nil
      items = []
      dirty = []
      dirtyTask?.cancel()
      return
    }
    if let root, items.contains(where: { $0.path == path }) {
      apply(root: root, nested: cache[root] ?? [], path: path)
      return
    }
    dirtyTask?.cancel()
    root = nil
    items = []
    dirty = []
    Task {
      let start = ContinuousClock.now
      let root = await Task.detached {
        Self.linkedWorktree(path) ? path : RepositoryList.normalize(familyRoot(path: path))
      }.value
      guard generation == self.generation else { return }
      let nested: [NestedRepo]
      if let cached = cache[root] {
        nested = cached
      } else {
        nested = await Self.discover(root)
        cache[root] = nested
        report("modules-discovery-ms=\(Timing.ms(since: start)) root=\(root) count=\(nested.count)")
      }
      guard generation == self.generation else { return }
      apply(root: root, nested: nested, path: path)
    }
  }

  func toggle() {
    guard visible || shown else { return }
    shown.toggle()
    if shown {
      loadDirty()
      rediscover()
    }
  }

  private func rediscover() {
    guard let root, let path = current else { return }
    let generation = generation
    Task {
      let nested = await Self.discover(root)
      guard generation == self.generation, nested != cache[root] else { return }
      cache[root] = nested
      apply(root: root, nested: nested, path: path)
    }
  }

  private nonisolated static func discover(_ root: String) async -> [NestedRepo] {
    await Task.detached {
      ((try? nestedRepositories(root: root)) ?? []).map { repo in
        var repo = repo
        repo.path = RepositoryList.normalize(repo.path)
        return repo
      }
    }.value
  }

  func open(_ item: ModuleItem) {
    shown = false
    guard item.path != current else { return }
    onOpen?(item.path)
  }

  private func apply(root: String, nested: [NestedRepo], path: String) {
    var list = [ModuleItem(path: root, name: "Main", isRoot: true)]
    list += nested.map { ModuleItem(path: $0.path, name: $0.name, isRoot: false) }
    if !list.contains(where: { $0.path == path }) {
      let name = path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : (path as NSString).lastPathComponent
      list.append(ModuleItem(path: path, name: name, isRoot: false))
    }
    self.root = root
    if list != items {
      items = list
    }
    guard visible else { return }
    loadDirty()
    guard !launchDone else { return }
    launchDone = true
    if LaunchArgs.current.showModules {
      shown = true
    }
  }

  private func loadDirty() {
    let paths = items.map(\.path)
    let root = root
    dirtyTask?.cancel()
    dirtyTask = Task {
      let start = ContinuousClock.now
      var found: Set<String> = []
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
          guard !Task.isCancelled, root == self.root else { return }
          enqueue()
          if changed {
            found.insert(path)
            dirty.insert(path)
          } else {
            dirty.remove(path)
          }
        }
      }
      guard !Task.isCancelled else { return }
      report("modules-dirty-ms=\(Timing.ms(since: start)) repos=\(paths.count) dirty=\(found.count)")
    }
  }

  private nonisolated static func linkedWorktree(_ path: String) -> Bool {
    guard let text = try? String(contentsOfFile: path + "/.git", encoding: .utf8) else { return false }
    return text.hasPrefix("gitdir:") && text.contains("/worktrees/")
  }

  @concurrent
  private nonisolated static func changed(_ path: String) async -> Bool {
    (try? hasChanges(path: path)) ?? false
  }
}

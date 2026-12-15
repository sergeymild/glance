import Foundation

struct GitDirSnapshot: Equatable {
  enum Entry: Equatable {
    case file(Data, Int)
    case link(String)
    case dir
  }

  let workdir: String
  let root: String
  let gitDir: String
  let entries: [String: Entry]
  let values: [String: String]

  private static let watched = ["config", "hooks", "info"]
  private static let pointers = ["gitdir", "commondir"]
  private static let keys = ["core.fsmonitor", "core.hooksPath"]

  static func take(_ dir: String) async throws -> GitDirSnapshot {
    func git(_ args: [String]) async throws -> String? {
      let result = try await ToolRunner.run("git", args, cwd: dir, timeout: 30, quiet: true)
      return result.ok ? result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }
    guard
      let common = try await git(["rev-parse", "--path-format=absolute", "--git-common-dir"]),
      let own = try await git(["rev-parse", "--path-format=absolute", "--git-dir"])
    else { throw AgentError.failed("cannot find the git directory of \(dir)") }
    let entries = gather(workdir: dir, root: common, gitDir: own)
    var values: [String: String] = [:]
    for key in keys {
      values[key] = try await git(["config", "--get", key]) ?? ""
    }
    return GitDirSnapshot(workdir: dir, root: common, gitDir: own, entries: entries, values: values)
  }

  private static func gather(workdir: String, root: String, gitDir: String) -> [String: Entry] {
    var entries: [String: Entry] = [:]
    for name in watched {
      collect(root + "/" + name, as: "common/" + name, into: &entries)
    }
    collect(gitDir + "/config.worktree", as: "own/config.worktree", into: &entries)
    if gitDir != root {
      for name in pointers {
        collect(gitDir + "/" + name, as: "own/" + name, into: &entries)
      }
    }
    var isDirectory: ObjCBool = false
    let link = workdir + "/.git"
    if FileManager.default.fileExists(atPath: link, isDirectory: &isDirectory), !isDirectory.boolValue {
      collect(link, as: "work/.git", into: &entries)
    } else if (try? FileManager.default.destinationOfSymbolicLink(atPath: link)) != nil {
      collect(link, as: "work/.git", into: &entries)
    }
    return entries
  }

  private static func collect(_ path: String, as key: String, into entries: inout [String: Entry]) {
    let manager = FileManager.default
    guard let attributes = try? manager.attributesOfItem(atPath: path) else { return }
    switch attributes[.type] as? FileAttributeType {
    case .typeSymbolicLink:
      entries[key] = .link((try? manager.destinationOfSymbolicLink(atPath: path)) ?? "")
    case .typeDirectory:
      entries[key] = .dir
      for child in ((try? manager.contentsOfDirectory(atPath: path)) ?? []).sorted() {
        collect(path + "/" + child, as: key + "/" + child, into: &entries)
      }
    default:
      let mode = (attributes[.posixPermissions] as? Int) ?? 0o644
      entries[key] = .file((try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data(), mode)
    }
  }

  func path(_ key: String) -> String {
    if key.hasPrefix("common/") { return root + "/" + key.dropFirst("common/".count) }
    if key.hasPrefix("work/") { return workdir + "/" + key.dropFirst("work/".count) }
    return gitDir + "/" + key.dropFirst("own/".count)
  }

  func changed(_ dir: String) async throws -> Bool {
    let now = try await Self.take(dir)
    return now.entries != entries || now.values != values
  }

  @discardableResult
  func restore() -> Bool {
    let manager = FileManager.default
    let current = Self.gather(workdir: workdir, root: root, gitDir: gitDir)
    var restored = false
    for key in current.keys.sorted(by: { $0.count > $1.count }) where entries[key] == nil {
      restored = true
      try? manager.removeItem(atPath: path(key))
    }
    for key in entries.keys.sorted(by: { $0.count < $1.count }) where current[key] != entries[key] {
      restored = true
      let target = path(key)
      switch entries[key] {
      case .dir:
        try? manager.removeItem(atPath: target)
        try? manager.createDirectory(atPath: target, withIntermediateDirectories: true)
      case .link(let destination):
        try? manager.removeItem(atPath: target)
        try? manager.createSymbolicLink(atPath: target, withDestinationPath: destination)
      case .file(let data, let mode):
        try? manager.removeItem(atPath: target)
        try? data.write(to: URL(fileURLWithPath: target))
        try? manager.setAttributes([.posixPermissions: mode], ofItemAtPath: target)
      case nil:
        break
      }
    }
    return restored
  }
}

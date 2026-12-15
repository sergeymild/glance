import Foundation

enum ReviewWorktree {
  static var supportDir: String {
    LaunchArgs.current.supportDir
      ?? URL.applicationSupportDirectory.appending(path: "Glance").path
  }

  static var root: String {
    supportDir + "/review-worktrees"
  }

  static var scratchRoot: String {
    supportDir + "/review-agent"
  }

  static func add(repo: String, rev: String) throws -> String {
    try reviewWorktreeAdd(repoPath: repo, root: root, rev: rev)
  }

  static func remove(repo: String, path: String) throws {
    try reviewWorktreeRemove(repoPath: repo, root: root, path: path)
  }

  static func cleanLeftovers() -> Int {
    Int(reviewWorktreesClean(root: root))
  }
}

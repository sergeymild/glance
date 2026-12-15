import AppKit
import CryptoKit

enum ReviewFix {
  static func paths(_ finding: Finding) -> [String] {
    [finding.path]
  }

  static func dirty(_ paths: [String], in dir: String) async throws -> [String] {
    let result = try await ToolRunner.run(
      "git",
      ["status", "--porcelain=v1", "-z", "--no-renames", "--"] + paths,
      cwd: dir,
      timeout: 30
    )
    guard result.ok else { throw AgentError.failed("git status failed: \(AgentKit.tail(result.stderr))") }
    let entries = result.stdout.split(separator: "\0").map { String($0.dropFirst(3)) }
    return Array(Set(entries)).sorted()
  }

  enum PatchOutcome: Equatable {
    case applied
    case rejected(String)
    case failed
    case unchanged
  }

  private static func digest(_ url: URL) -> String? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  static func apply(_ patch: String, for finding: Finding, in dir: String) async -> PatchOutcome {
    if let reason = ReviewPatch.check(patch, allowed: [finding.path]) {
      return .rejected(reason)
    }
    let data = Data((patch.hasSuffix("\n") ? patch : patch + "\n").utf8)
    let target = URL(fileURLWithPath: dir).appending(path: finding.path)
    let before = Self.digest(target)
    for args in [["apply", "--check", "-"], ["apply", "-"]] {
      guard let result = try? await ToolRunner.run("git", args, stdin: data, cwd: dir, timeout: 30), result.ok else {
        return .failed
      }
    }
    return Self.digest(target) == before ? .unchanged : .applied
  }

  static func blocker(path: String, branch: String, head: String) async -> String? {
    func git(_ args: [String]) async -> ToolResult? {
      try? await ToolRunner.run("git", args, cwd: path, timeout: 30, quiet: true)
    }
    if await git(["show-ref", "--verify", "--quiet", "refs/heads/\(branch)"])?.ok != true {
      if await git(["show-ref", "--verify", "--quiet", "refs/remotes/\(branch)"])?.ok == true {
        return "Create a local branch to apply fixes"
      }
      return "Branch \(branch) not found"
    }
    let current = await git(["symbolic-ref", "-q", "--short", "HEAD"])?.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    guard current == branch else { return "Check out \(branch) to apply fixes" }
    let tip = await git(["rev-parse", "HEAD"])?.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    guard tip == head else { return "The branch moved past the reviewed commit: run the review again" }
    return nil
  }
}

@MainActor
enum ReviewFixSheet {
  static func confirm(_ files: [String]) async -> Bool {
    let alert = NSAlert()
    alert.messageText = "Apply over your uncommitted changes?"
    alert.informativeText = "These files already have uncommitted changes. The fixes are written into them without a commit."
    let shown = files.prefix(12)
    var lines = shown.map { $0 }
    if files.count > shown.count {
      lines.append("\u{2026} and \(files.count - shown.count) more")
    }
    let list = NSTextField(wrappingLabelWithString: lines.joined(separator: "\n"))
    list.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
    list.isSelectable = true
    list.frame = NSRect(x: 0, y: 0, width: 320, height: CGFloat(lines.count) * 16 + 4)
    list.setAccessibilityIdentifier("review.fixConfirm")
    list.cell?.setAccessibilityIdentifier("review.fixConfirm")
    alert.accessoryView = list
    for (title, id) in [("Apply", "review.fixConfirm.apply"), ("Cancel", "review.fixConfirm.cancel")] {
      let button = alert.addButton(withTitle: title)
      button.setAccessibilityIdentifier(id)
      button.cell?.setAccessibilityIdentifier(id)
    }
    if let window = NSApp.mainWindow ?? NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible) {
      return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }
    return alert.runModal() == .alertFirstButtonReturn
  }
}

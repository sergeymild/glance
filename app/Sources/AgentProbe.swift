import Foundation

enum AgentProbe {
  static func startIfRequested() {
    let args = CommandLine.arguments
    let tool = value(after: "--agent-probe", in: args)
    let launch = LaunchArgs.current
    guard let tool else { return }
    Task.detached {
      guard let repo = launch.repo else {
        report("agent=unavailable reason=no repository")
        return
      }
      let level = value(after: "--agent-level", in: args).flatMap(ReviewLevel.init(rawValue:)) ?? .medium
      let cancelAfter = value(after: "--agent-cancel-after-ms", in: args).flatMap { Int($0) }
      let fix = args.contains("--agent-fix")
      await run(tool: tool, repo: repo, branch: launch.reviewBranch, base: launch.reviewBase, level: level, cancelAfter: cancelAfter, fix: fix)
    }
  }

  private static func value(after flag: String, in args: [String]) -> String? {
    guard let at = args.firstIndex(of: flag), at + 1 < args.count, !args[at + 1].hasPrefix("--") else { return nil }
    return args[at + 1]
  }

  private static func run(
    tool: String,
    repo path: String,
    branch: String?,
    base: String?,
    level: ReviewLevel,
    cancelAfter: Int?,
    fix: Bool
  ) async {
    let agent: any ReviewAgent
    switch tool {
    case "claude": agent = ClaudeAgent()
    case "codex": agent = CodexAgent()
    default:
      report("agent=unavailable tool=\(tool) reason=unknown agent")
      return
    }
    if case .unavailable(let reason) = await agent.availability() {
      report("agent=unavailable tool=\(tool) reason=\(reason)")
      return
    }
    let revs: (base: String, head: String)
    do {
      let repo = try Repo.open(path: path)
      guard let branch,
        let baseName = base ?? repo.defaultBase() else {
        report("agent=failed reason=no branch or base")
        return
      }
      revs = (try repo.mergeBase(base: baseName, head: branch), try repo.resolveRef(name: branch))
    } catch {
      report("agent=failed reason=\(error)")
      return
    }
    let worktree: String
    do {
      worktree = try ReviewWorktree.add(repo: path, rev: revs.head)
    } catch {
      report("agent=failed reason=\(error)")
      return
    }
    report("agent-run tool=\(tool) level=\(level.rawValue) cwd=\(worktree)")
    let job = Task {
      try await agent.review(
        worktree: worktree,
        base: revs.base,
        head: revs.head,
        level: level,
        model: nil,
        instructions: nil
      )
    }
    if let cancelAfter {
      Task {
        try? await Task.sleep(for: .milliseconds(cancelAfter))
        job.cancel()
      }
    }
    do {
      let findings = try await job.value
      report("agent-findings count=\(findings.count)")
      for finding in findings {
        report("agent-finding path=\(finding.path) lines=\(finding.startLine)-\(finding.endLine) severity=\(finding.severity.rawValue) id=\(finding.id)")
      }
      if fix {
        try await agent.fix(workdir: path, findings: findings, level: level, model: nil)
        report("agent-fix done")
      }
    } catch is CancellationError {
      report("agent-cancelled")
    } catch {
      report("agent=failed reason=\(error)")
    }
    do {
      try ReviewWorktree.remove(repo: path, path: worktree)
      report("agent-worktree removed")
    } catch {
      report("agent-worktree failed reason=\(error)")
    }
  }
}

import Foundation

enum ForgeProbe {
  private static func value(after flag: String) -> String? {
    let args = CommandLine.arguments
    guard let at = args.firstIndex(of: flag), at + 1 < args.count else { return nil }
    return args[at + 1]
  }

  static func startIfRequested() {
    let args = CommandLine.arguments
    if let tool = value(after: "--tool-probe") {
      Task.detached {
        await runTool(tool)
      }
      return
    }
    guard args.contains("--forge-probe") else { return }
    let submit = args.contains("--forge-probe-submit") ? "line" : value(after: "--forge-probe-case")
    let launch = LaunchArgs.current
    guard let repo = launch.repo else {
      report("forge=unavailable reason=no repository")
      return
    }
    let branch = launch.reviewBranch
    Task.detached {
      await run(repo: repo, branch: branch, action: submit)
    }
  }

  private static func run(repo: String, branch: String?, action: String?) async {
    let remote: BranchRemote?
    do {
      remote = try branchRemote(repoPath: repo, branch: branch)
    } catch {
      report("forge=unavailable reason=\(error)")
      return
    }
    guard let remote else {
      report("forge=unavailable reason=no remote for the branch")
      return
    }
    let folders = await ForgeAccountStore.folders
    let preferred = await ForgeAccountStore.remembered(repo: repo)
    let token = await ForgeAccountStore.sshOptIn(repo: repo)
    switch await ForgeFactory.detect(remote.info, folders: folders, preferred: preferred, sshToken: token) {
    case .unavailable(let reason):
      report("forge=unavailable reason=\(reason)")
    case .offerToken(let reason):
      report("forge=unavailable reason=\(reason)")
    case .noAccess(let missing):
      report("forge=unavailable reason=\(missing.message)")
    case .signIn(let name):
      report("forge=unavailable reason=\(name) is behind Cloudflare Access")
    case .forge(let forge, let candidates):
      if candidates.count > 1 || forge.repo.account.host != nil {
        await ForgeAccountStore.remember(forge.repo.account, repo: repo)
      }
      await probe(forge, branch: remote.branch, action: action)
    }
  }

  private static func probe(_ forge: any Forge, branch: String, action: String?) async {
    let repo = forge.repo
    do {
      guard let review = try await forge.findReview(branch: branch) else {
        report("forge kind=\(repo.kind.rawValue) host=\(repo.host) review=none")
        return
      }
      let threads = try await forge.discussions(review)
      let mark = repo.kind == .github ? "#" : "!"
      report("forge kind=\(repo.kind.rawValue) host=\(repo.host) review=\(mark)\(review.number) target=\(review.target) threads=\(threads.count)")
      let resolved = threads.filter(\.resolved).count
      let outdated = threads.filter { $0.position?.outdated == true }.count
      report("forge-threads total=\(threads.count) resolved=\(resolved) outdated=\(outdated) notes=\(threads.map { $0.notes.count })")
      guard let action else { return }
      try await act(action, forge: forge, review: review, threads: threads)
    } catch {
      report("forge=failed reason=\(error)")
    }
  }

  private static func draft(_ id: String, start: LineEnd?, end: LineEnd) -> DraftComment {
    DraftComment(id: id, path: "a.txt", oldPath: nil, start: start, end: end, body: "probe comment")
  }

  private static func act(_ action: String, forge: any Forge, review: Review, threads: [ReviewThread]) async throws {
    let parts = action.split(separator: ":").map(String.init)
    let index = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
    do {
      switch parts[0] {
      case "line":
        let result = try await forge.submitReview(review, comments: [draft("d1", start: nil, end: LineEnd(oldLine: nil, newLine: 3))], verdict: .approve, body: "probe summary", skipping: [])
        report("forge-submit ok verdict=approve comments=\(result.posted.count)")
      case "context":
        let result = try await forge.submitReview(review, comments: [draft("d1", start: nil, end: LineEnd(oldLine: 3, newLine: 3))], verdict: .comment, body: "", skipping: [])
        report("forge-submit ok verdict=comment posted=\(result.posted)")
      case "removed":
        let result = try await forge.submitReview(review, comments: [draft("d1", start: nil, end: LineEnd(oldLine: 4, newLine: nil))], verdict: .comment, body: "", skipping: [])
        report("forge-submit ok verdict=comment posted=\(result.posted)")
      case "range":
        let start = LineEnd(oldLine: 3, newLine: 3)
        let end = LineEnd(oldLine: nil, newLine: 6)
        let result = try await forge.submitReview(review, comments: [draft("d1", start: start, end: end)], verdict: .comment, body: "", skipping: [])
        report("forge-submit ok verdict=comment posted=\(result.posted)")
      case "many":
        let comments = (1...3).map { draft("d" + String($0), start: nil, end: LineEnd(oldLine: nil, newLine: $0)) }
        let result = try await forge.submitReview(review, comments: comments, verdict: .approve, body: "", skipping: [])
        report("forge-submit ok posted=\(result.posted)")
      case "empty":
        let result = try await forge.submitReview(review, comments: [], verdict: .comment, body: "", skipping: [])
        report("forge-submit ok posted=\(result.posted)")
      case "request":
        let result = try await forge.submitReview(review, comments: [], verdict: .requestChanges, body: "please fix", skipping: [])
        report("forge-submit ok posted=\(result.posted)")
      case "revoke":
        let result = try await forge.submitReview(review, comments: [], verdict: .revoke, body: "", skipping: [])
        report("forge-submit ok verdict=revoke posted=\(result.posted)")
      case "reply":
        _ = try await forge.reply(review, thread: threads[index], body: "probe reply")
        report("forge-action ok reply=\(threads[index].id)")
      case "resolve", "unresolve":
        try await forge.setResolved(review, thread: threads[index], resolved: parts[0] == "resolve")
        report("forge-action ok \(parts[0])=\(threads[index].id)")
      default:
        report("forge-action unknown=\(action)")
      }
    } catch let error as ForgeError {
      report("forge-action failed posted=\(error.postedIds) reason=\(error)")
    }
  }

  private static func runTool(_ tool: String) async {
    let started = Date()
    do {
      let result = try await ToolRunner.run(tool, ["hang"], timeout: 1)
      report("tool-probe finished status=\(result.status)")
    } catch {
      report("tool-probe error=\(error) elapsed=\(Int(Date().timeIntervalSince(started)))")
    }
  }
}

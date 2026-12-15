import Foundation

struct ClaudeAgent: ReviewAgent {
  let name = "claude"

  let models = [
    AgentModel.cliDefault,
    AgentModel(id: "opus", title: "Opus"),
    AgentModel(id: "sonnet", title: "Sonnet"),
    AgentModel(id: "haiku", title: "Haiku")
  ]

  func availability() async -> AgentAvailability {
    await AgentKit.cache.value("claude") {
      guard ToolPath.find("claude") != nil else { return .unavailable("claude is not installed") }
      if let flag = await AgentKit.missing("claude", helpArgs: ["--help"], flags: ["--json-schema", "--restricted"]) {
        return .unavailable("claude has no \(flag): update the CLI")
      }
      return .available(version: await AgentKit.version("claude"))
    }
  }

  private static let closed = ["--restricted", "--strict-mcp-config"]

  static func reviewArgs(level: ReviewLevel, model: String?) -> [String] {
    var args = [
      "-p",
      "--output-format", "json",
      "--json-schema", AgentKit.schema,
      "--effort", level.rawValue
    ] + closed + [
      "--tools", AgentKit.reviewTools,
      "--no-session-persistence"
    ]
    if let model { args += ["--model", model] }
    return args
  }

  static func fixArgs(level: ReviewLevel, model: String?) -> [String] {
    var args = [
      "-p",
      "--output-format", "json",
      "--effort", level.rawValue,
      "--permission-mode", "acceptEdits"
    ] + closed + [
      "--tools", AgentKit.fixTools,
      "--disallowedTools", AgentKit.fixDenied,
      "--no-session-persistence"
    ]
    if let model { args += ["--model", model] }
    return args
  }

  func review(
    worktree: String,
    base: String,
    head: String,
    level: ReviewLevel,
    model: String?,
    instructions: String?
  ) async throws -> [Finding] {
    if case .unavailable(let reason) = await availability() { throw AgentError.unavailable(reason) }
    let snapshot = try AgentKit.snapshot(repo: worktree, base: base, head: head)
    let prompt = AgentKit.reviewPrompt(base: base, head: head, snapshot: snapshot, instructions: instructions)
    let result = try await ToolRunner.run(
      "claude",
      Self.reviewArgs(level: level, model: model),
      stdin: Data(prompt.utf8),
      cwd: worktree,
      timeout: AgentKit.timeout
    )
    let payload: Any
    do {
      payload = try AgentKit.payload(fromEnvelope: result.stdout)
    } catch {
      if !result.ok { throw AgentKit.failure("claude", result) }
      throw error
    }
    return try AgentKit.findings(from: payload, snapshot: snapshot, root: worktree)
  }

  func edit(workdir: String, findings: [Finding], level: ReviewLevel, model: String?) async throws {
    if case .unavailable(let reason) = await availability() { throw AgentError.unavailable(reason) }
    let result = try await ToolRunner.run(
      "claude",
      Self.fixArgs(level: level, model: model),
      stdin: Data(AgentKit.fixPrompt(findings).utf8),
      cwd: workdir,
      timeout: AgentKit.timeout
    )
    guard result.ok else { throw AgentKit.failure("claude", result) }
    if let envelope = AgentKit.json(from: result.stdout) as? [String: Any], envelope["is_error"] as? Bool == true {
      throw AgentError.failed(AgentKit.tail(envelope["result"] as? String ?? "the agent reported an error"))
    }
  }
}

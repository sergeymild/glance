import Foundation

struct CodexAgent: ReviewAgent {
  let name = "codex"
  static let strongest = AgentModel(id: "gpt-5-codex", title: "GPT-5 Codex")
  static let catalog = [
    AgentModel.cliDefault,
    strongest,
    AgentModel(id: "gpt-5", title: "GPT-5")
  ]

  let models = catalog

  func availability() async -> AgentAvailability {
    await AgentKit.cache.value("codex") {
      guard ToolPath.find("codex") != nil else { return .unavailable("codex is not installed") }
      guard await AgentKit.missing("codex", helpArgs: ["exec", "--help"], flags: ["--output-schema"]) == nil else {
        return .unavailable("codex has no structured output (--output-schema): update the CLI")
      }
      return .available(version: await AgentKit.version("codex"))
    }
  }

  static func effort(_ level: ReviewLevel) -> String {
    level == .max ? "high" : level.rawValue
  }

  static func model(_ level: ReviewLevel, _ model: String?) -> String? {
    model ?? (level == .max ? strongest.id : nil)
  }

  static func reviewArgs(
    workdir: String,
    schema: String,
    output: String,
    level: ReviewLevel,
    model: String?
  ) -> [String] {
    var args = [
      "exec",
      "--sandbox", "read-only",
      "--output-schema", schema,
      "--output-last-message", output,
      "-C", workdir,
      "-c", "model_reasoning_effort=\(effort(level))"
    ]
    if let model = Self.model(level, model) { args += ["-m", model] }
    return args + ["-"]
  }

  static func fixArgs(workdir: String, level: ReviewLevel, model: String?) -> [String] {
    var args = [
      "exec",
      "--sandbox", "workspace-write",
      "-c", "sandbox_workspace_write.network_access=false",
      "-C", workdir,
      "-c", "model_reasoning_effort=\(effort(level))"
    ]
    if let model = Self.model(level, model) { args += ["-m", model] }
    return args + ["-"]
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
    let scratch = URL(fileURLWithPath: ReviewWorktree.scratchRoot).appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let schema = scratch.appending(path: "schema.json")
    let output = scratch.appending(path: "last-message.txt")
    try Data(AgentKit.schema.utf8).write(to: schema)
    let prompt = AgentKit.reviewPrompt(base: base, head: head, snapshot: snapshot, instructions: instructions)
    let result = try await ToolRunner.run(
      "codex",
      Self.reviewArgs(workdir: worktree, schema: schema.path, output: output.path, level: level, model: model),
      stdin: Data(prompt.utf8),
      cwd: worktree,
      timeout: AgentKit.timeout
    )
    guard result.ok else { throw AgentKit.failure("codex", result) }
    let text = (try? String(contentsOf: output, encoding: .utf8)) ?? result.stdout
    guard let payload = AgentKit.json(from: text) else { throw AgentError.badOutput(AgentKit.tail(text, limit: 200)) }
    return try AgentKit.findings(from: payload, snapshot: snapshot, root: worktree)
  }

  func edit(workdir: String, findings: [Finding], level: ReviewLevel, model: String?) async throws {
    if case .unavailable(let reason) = await availability() { throw AgentError.unavailable(reason) }
    let result = try await ToolRunner.run(
      "codex",
      Self.fixArgs(workdir: workdir, level: level, model: model),
      stdin: Data(AgentKit.fixPrompt(findings).utf8),
      cwd: workdir,
      timeout: AgentKit.timeout
    )
    guard result.ok else { throw AgentKit.failure("codex", result) }
  }
}

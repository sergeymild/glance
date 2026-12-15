import Foundation

struct ToolResult: Sendable {
  let stdout: String
  let stderr: String
  let status: Int32

  var ok: Bool {
    status == 0
  }
}

enum ToolError: Error, Sendable, CustomStringConvertible {
  case notFound(String)
  case timedOut(String)
  case launch(String)

  var description: String {
    switch self {
    case .notFound(let tool): "\(tool) is not installed"
    case .timedOut(let tool): "\(tool) timed out"
    case .launch(let message): message
    }
  }
}

enum ToolPath {
  private static let flagDir = value(after: "--tools-path")
  private static let only = CommandLine.arguments.contains("--tools-only")

  private static func value(after flag: String) -> String? {
    let args = CommandLine.arguments
    guard let at = args.firstIndex(of: flag), at + 1 < args.count else { return nil }
    return (args[at + 1] as NSString).expandingTildeInPath
  }

  private static var override: String? {
    flagDir ?? ProcessInfo.processInfo.environment["GLANCE_TOOLS_PATH"].flatMap { $0.isEmpty ? nil : $0 }
  }

  static var remintWindow: TimeInterval? {
    value(after: "--remint-window-ms").flatMap { Double($0) }.map { $0 / 1000 }
  }

  static var isolated: Bool {
    override != nil && only
  }

  static var dirs: [String] {
    var result: [String] = []
    if let override {
      result += override.split(separator: ":").map(String.init)
      if only { return result }
    }
    result += gitToolsPath().split(separator: ":").map(String.init)
    let home = NSHomeDirectory()
    result += [home + "/.local/bin", home + "/.claude/local", "/opt/homebrew/bin", "/usr/local/bin"]
    var seen: Set<String> = []
    return result.filter { seen.insert($0).inserted }
  }

  static func candidates(_ tool: String) -> [String] {
    var result: [String] = []
    for dir in dirs {
      let path = dir + "/" + tool
      var isDir: ObjCBool = false
      if FileManager.default.fileExists(atPath: path, isDirectory: &isDir),
        !isDir.boolValue,
        FileManager.default.isExecutableFile(atPath: path) {
        result.append(path)
      }
    }
    return result
  }

  static var environmentPath: String {
    guard override != nil, only else { return dirs.joined(separator: ":") }
    return dirs.joined(separator: ":") + ":/usr/bin:/bin"
  }

  static func find(_ tool: String) -> String? {
    if tool.contains("/") {
      return FileManager.default.isExecutableFile(atPath: tool) ? tool : nil
    }
    for dir in dirs {
      let path = dir + "/" + tool
      var isDir: ObjCBool = false
      if FileManager.default.fileExists(atPath: path, isDirectory: &isDir),
        !isDir.boolValue,
        FileManager.default.isExecutableFile(atPath: path) {
        return path
      }
    }
    return nil
  }
}

private final class RunBox: @unchecked Sendable {
  private let lock = NSLock()
  private var pid: pid_t = 0
  private var stopping = false
  private var finished = false
  private var out = Data()
  private var err = Data()
  private(set) var timedOut = false
  private(set) var cancelled = false
  var forceResume: (@Sendable () -> Void)?

  var isFinished: Bool {
    lock.lock()
    defer { lock.unlock() }
    return finished
  }

  var output: (Data, Data) {
    lock.lock()
    defer { lock.unlock() }
    return (out, err)
  }

  func setOut(_ data: Data) {
    lock.lock()
    out = data
    lock.unlock()
  }

  func setErr(_ data: Data) {
    lock.lock()
    err = data
    lock.unlock()
  }

  func claim() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if finished { return false }
    finished = true
    return true
  }

  func attach(_ pid: pid_t) {
    lock.lock()
    self.pid = pid
    let stop = stopping
    lock.unlock()
    if stop { terminate(pid) }
  }

  func stop(timedOut: Bool) {
    lock.lock()
    if finished || stopping {
      lock.unlock()
      return
    }
    stopping = true
    if timedOut { self.timedOut = true } else { cancelled = true }
    let pid = self.pid
    lock.unlock()
    if pid > 0 { terminate(pid) }
  }

  private func terminate(_ pid: pid_t) {
    killpg(pid, SIGTERM)
    DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self] in
      if !isFinished { killpg(pid, SIGKILL) }
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 3.5) { [self] in
      if !isFinished { forceResume?() }
    }
  }
}

private let spawnLock = NSLock()
private let ignoreSigpipe: Void = {
  signal(SIGPIPE, SIG_IGN)
}()

private struct Pipes {
  var stdin: (read: Int32, write: Int32) = (-1, -1)
  var stdout: (read: Int32, write: Int32) = (-1, -1)
  var stderr: (read: Int32, write: Int32) = (-1, -1)
}

private func makePipe() -> (read: Int32, write: Int32)? {
  var fds: [Int32] = [-1, -1]
  guard pipe(&fds) == 0 else { return nil }
  for fd in fds {
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
  }
  return (fds[0], fds[1])
}

private func spawnGroup(path: String, args: [String], env: [String: String], cwd: String?, pipes: Pipes) -> (pid: pid_t, error: Int32) {
  var actions: posix_spawn_file_actions_t?
  posix_spawn_file_actions_init(&actions)
  defer { posix_spawn_file_actions_destroy(&actions) }
  posix_spawn_file_actions_adddup2(&actions, pipes.stdin.read, 0)
  posix_spawn_file_actions_adddup2(&actions, pipes.stdout.write, 1)
  posix_spawn_file_actions_adddup2(&actions, pipes.stderr.write, 2)
  if let cwd { posix_spawn_file_actions_addchdir(&actions, cwd) }
  var attr: posix_spawnattr_t?
  posix_spawnattr_init(&attr)
  defer { posix_spawnattr_destroy(&attr) }
  var defaults = sigset_t()
  sigemptyset(&defaults)
  sigaddset(&defaults, SIGPIPE)
  posix_spawnattr_setsigdefault(&attr, &defaults)
  posix_spawnattr_setpgroup(&attr, 0)
  posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF))
  let argv: [UnsafeMutablePointer<CChar>?] = ([path] + args).map { strdup($0) } + [nil]
  let envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
  defer {
    argv.forEach { free($0) }
    envp.forEach { free($0) }
  }
  var pid: pid_t = 0
  let code = posix_spawn(&pid, path, &actions, &attr, argv, envp)
  return (pid, code)
}

private func waitStatus(_ pid: pid_t) -> Int32 {
  var status: Int32 = 0
  while waitpid(pid, &status, 0) < 0 {
    if errno != EINTR { return -1 }
  }
  return status & 0x7f == 0 ? (status >> 8) & 0xff : status & 0x7f
}

enum ToolRunner {
  static func run(
    _ tool: String,
    _ args: [String],
    stdin: Data? = nil,
    cwd: String? = nil,
    environment: [String: String] = [:],
    timeout: TimeInterval = 30,
    quiet: Bool = false
  ) async throws -> ToolResult {
    guard let path = await ToolResolver.path(tool) else { throw ToolError.notFound(tool) }
    if !quiet {
      report("tool-run path=\(path) args=\(args.prefix(3).joined(separator: " "))")
    }
    _ = ignoreSigpipe
    let box = RunBox()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ToolResult, Error>) in
        let finish: @Sendable (Result<ToolResult, Error>) -> Void = { result in
          if box.claim() { continuation.resume(with: result) }
        }
        let env = ProcessInfo.processInfo.environment.merging([
          "PATH": ToolPath.environmentPath,
          "NO_COLOR": "1",
          "GH_PROMPT_DISABLED": "1",
          "GLAB_NO_PROMPT": "1",
        ]) { $1 }.merging(environment) { $1 }.filter { environment[$0.key] != "" }
        spawnLock.lock()
        guard let input = makePipe(), let output = makePipe(), let error = makePipe() else {
          spawnLock.unlock()
          finish(.failure(ToolError.launch("\(tool): cannot create pipes")))
          return
        }
        var pipes = Pipes()
        pipes.stdin = input
        pipes.stdout = output
        pipes.stderr = error
        let spawned = spawnGroup(path: path, args: args, env: env, cwd: cwd, pipes: pipes)
        spawnLock.unlock()
        close(input.read)
        close(output.write)
        close(error.write)
        guard spawned.error == 0 else {
          close(input.write)
          close(output.read)
          close(error.read)
          finish(.failure(ToolError.launch("\(tool): \(String(cString: strerror(spawned.error)))")))
          return
        }
        let pid = spawned.pid
        box.forceResume = {
          finish(.failure(box.timedOut ? ToolError.timedOut(tool) : CancellationError()))
        }
        box.attach(pid)
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) {
          let handle = FileHandle(fileDescriptor: output.read, closeOnDealloc: true)
          box.setOut((try? handle.readToEnd()) ?? Data())
        }
        DispatchQueue.global().async(group: group) {
          let handle = FileHandle(fileDescriptor: error.read, closeOnDealloc: true)
          box.setErr((try? handle.readToEnd()) ?? Data())
        }
        DispatchQueue.global().async(group: group) {
          let handle = FileHandle(fileDescriptor: input.write, closeOnDealloc: true)
          if let stdin { try? handle.write(contentsOf: stdin) }
          try? handle.close()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { box.stop(timedOut: true) }
        DispatchQueue.global().async {
          let status = waitStatus(pid)
          group.wait()
          if box.timedOut {
            finish(.failure(ToolError.timedOut(tool)))
          } else if box.cancelled {
            finish(.failure(CancellationError()))
          } else {
            let (out, err) = box.output
            finish(.success(ToolResult(
              stdout: String(decoding: out, as: UTF8.self),
              stderr: String(decoding: err, as: UTF8.self),
              status: status
            )))
          }
        }
      }
    } onCancel: {
      box.stop(timedOut: false)
    }
  }
}

enum ToolResolver {
  private actor Cache {
    var paths: [String: String] = [:]

    func get(_ tool: String) -> String? {
      paths[tool]
    }

    func set(_ tool: String, _ path: String) {
      paths[tool] = path
    }
  }

  private static let cache = Cache()

  private static let rules: [String: (args: [String], flags: [String])] = [
    "claude": (["--help"], ["--json-schema", "--restricted"]),
    "codex": (["--help"], []),
    "gh": (["--help"], []),
    "glab": (["--help"], []),
    "cloudflared": (["--help"], []),
    "ssh": (["-V"], [])
  ]

  static func path(_ tool: String) async -> String? {
    guard let rule = rules[tool] else { return ToolPath.find(tool) }
    let candidates = ToolPath.candidates(tool)
    guard candidates.count > 1 else { return candidates.first }
    if let cached = await cache.get(tool) { return cached }
    for candidate in candidates {
      guard let result = try? await ToolRunner.run(candidate, rule.args, timeout: 10, quiet: true), result.ok else { continue }
      let text = result.stdout + result.stderr
      guard rule.flags.allSatisfy({ text.contains($0) }) else { continue }
      report("tool-resolve tool=\(tool) path=\(candidate) candidates=\(candidates.count)")
      await cache.set(tool, candidate)
      return candidate
    }
    report("tool-resolve tool=\(tool) path=none-ok candidates=\(candidates.count)")
    await cache.set(tool, candidates[0])
    return candidates[0]
  }
}

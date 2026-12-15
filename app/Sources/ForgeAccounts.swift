import Foundation

struct ForgeAccount: Sendable, Hashable {
  let tool: String
  let configDir: String?
  let login: String?
  let scoped: Bool
  var host: String?
  var cloudflare = false
  var sshHost: String?
  var loginHost: String?

  var title: String {
    if let login { return "\(login) (\(tool))" }
    guard let host else { return "default (\(tool))" }
    let place = configDir.map { ($0 as NSString).lastPathComponent } ?? "default"
    return "\(host) \u{00B7} \(place) (\(tool))"
  }

  func matches(_ other: ForgeAccount) -> Bool {
    tool == other.tool && configDir == other.configDir && login == other.login && host == other.host
  }
}

struct ForgeProfile: Sendable, Hashable {
  let tool: String
  let dir: String
}

struct ForgeProfileEntry: Sendable, Equatable {
  let host: String
  let login: String?
}

extension ForgeError {
  var denied: Bool {
    let text = description.lowercased()
    return ["401", "403", "404", "not found", "unauthorized", "forbidden", "bad credentials", "could not resolve to a repository"]
      .contains { text.contains($0) }
  }
}

extension ForgeError {
  static func unauthorized(_ error: ForgeError) -> Bool {
    guard case .api(let message) = error else { return false }
    return message.lowercased().contains(/http 401|\b401 unauthorized/)
  }
}

struct NoAccess: Sendable, Equatable {
  let tool: String
  let path: String
  let host: String
  var cloudflare = false

  var message: String {
    var text = "No \(tool) account with access to \(path) on \(host). Add the folder with your gh or glab configs in Settings \u{2192} Accounts."
    if cloudflare {
      text += " The SSH host is behind Cloudflare Access and its web host may differ: sign in to the web host in a browser, then run glab auth login --hostname \(host)."
    }
    return text
  }
}

enum ForgeHostName {
  static func valid(_ name: String, port: Bool = false) -> Bool {
    if port { return name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*(:[0-9]{1,5})?/) != nil }
    return name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*/) != nil
  }
}

@MainActor
enum ForgeAccountStore {
  private static let foldersKey = "review.accountFolders"
  private static let choicesKey = "review.accountChoices"
  private static let sshKey = "review.sshTokenRepos"
  static let foldersChanged = Notification.Name("glance.accountFoldersChanged")

  static var folders: [String] {
    defaults.stringArray(forKey: foldersKey) ?? []
  }

  @discardableResult
  static func add(_ path: String) -> Bool {
    let clean = ((path as NSString).expandingTildeInPath as NSString).standardizingPath
    var list = folders
    guard !clean.isEmpty, !list.contains(clean) else { return false }
    list.append(clean)
    defaults.set(list, forKey: foldersKey)
    NotificationCenter.default.post(name: foldersChanged, object: nil)
    return true
  }

  @discardableResult
  static func remove(_ path: String) -> Bool {
    let clean = ((path as NSString).expandingTildeInPath as NSString).standardizingPath
    var list = folders
    guard let index = list.firstIndex(of: clean) else { return false }
    list.remove(at: index)
    defaults.set(list, forKey: foldersKey)
    NotificationCenter.default.post(name: foldersChanged, object: nil)
    return true
  }

  static func remembered(repo: String) -> ForgeAccount? {
    let all = defaults.dictionary(forKey: choicesKey) as? [String: [String]] ?? [:]
    guard let item = all[repo], item.count == 4, !item[0].isEmpty else { return nil }
    return ForgeAccount(
      tool: item[0],
      configDir: item[1].isEmpty ? nil : item[1],
      login: item[2].isEmpty ? nil : item[2],
      scoped: false,
      host: item[3].isEmpty ? nil : item[3]
    )
  }

  static func sshOptIn(repo: String) -> Bool {
    (defaults.stringArray(forKey: sshKey) ?? []).contains(repo)
  }

  static func optInSSH(repo: String) {
    var list = defaults.stringArray(forKey: sshKey) ?? []
    guard !list.contains(repo) else { return }
    list.append(repo)
    defaults.set(list, forKey: sshKey)
  }

  static func remember(_ account: ForgeAccount, repo: String) {
    var all = defaults.dictionary(forKey: choicesKey) as? [String: [String]] ?? [:]
    let item = [account.tool, account.configDir ?? "", account.login ?? "", account.host ?? ""]
    guard all[repo] != item else { return }
    all[repo] = item
    defaults.set(all, forKey: choicesKey)
  }
}

struct ForgeHostInfo: Sendable {
  let host: String
  let cloudflare: Bool
}

private actor HostCache {
  private var hosts: [String: ForgeHostInfo] = [:]

  func get(_ alias: String) -> ForgeHostInfo? {
    hosts[alias]
  }

  func set(_ alias: String, _ info: ForgeHostInfo) {
    hosts[alias] = info
  }
}

enum ForgeHost {
  private static let cache = HostCache()

  static func resolve(_ remote: RemoteInfo) async -> ForgeHostInfo {
    let plain = ForgeHostInfo(host: remote.host, cloudflare: false)
    guard remote.ssh, ForgeHostName.valid(remote.host) else { return plain }
    if let cached = await cache.get(remote.host) { return cached }
    let info = await lookup(remote.host)
    await cache.set(remote.host, info)
    return info
  }

  static func web(_ host: String) -> String? {
    for prefix in ["ssh-", "ssh."] where host.hasPrefix(prefix) && host.count > prefix.count + 3 {
      return String(host.dropFirst(prefix.count))
    }
    return nil
  }

  private static func lookup(_ alias: String) async -> ForgeHostInfo {
    let plain = ForgeHostInfo(host: alias, cloudflare: false)
    guard let result = try? await ToolRunner.run("ssh", ["-G", alias], timeout: 2, quiet: true), result.ok else { return plain }
    var host: String?
    var cloudflare = false
    for line in result.stdout.split(whereSeparator: \.isNewline) {
      let parts = line.split(separator: " ", maxSplits: 1)
      guard parts.count == 2 else { continue }
      switch parts[0].lowercased() {
      case "hostname":
        let value = parts[1].trimmingCharacters(in: .whitespaces).lowercased()
        if !value.isEmpty, host == nil { host = value }
      case "proxycommand":
        if parts[1].lowercased().contains("cloudflared access") { cloudflare = true }
      default:
        break
      }
    }
    guard let host else { return plain }
    report("forge-host resolved=\(host) changed=\(host != alias) cloudflare=\(cloudflare)")
    return ForgeHostInfo(host: host, cloudflare: cloudflare)
  }
}

enum ForgeGitLab {
  private actor Store {
    var confirmed: Set<String> = []

    func has(_ host: String) -> Bool {
      confirmed.contains(host)
    }

    func add(_ host: String) {
      confirmed.insert(host)
    }
  }

  private static let store = Store()

  static func looksLikeGitLab(status: Int, body: String) -> Bool {
    guard let object = ForgeJSON.parse(Data(body.utf8)) as? [String: Any] else { return false }
    if status == 401 { return ForgeJSON.string(object["message"]).contains("401") }
    return status == 200 && object["version"] != nil && object["revision"] != nil
  }

  static func behindAccess(status: Int, redirect: String, body: String) -> Bool {
    if let host = URL(string: redirect)?.host?.lowercased(), host.hasSuffix(".cloudflareaccess.com") { return true }
    guard [302, 403].contains(status) else { return false }
    let text = body.lowercased()
    return text.contains("cloudflareaccess.com") || text.contains("cf-access")
  }

  static func confirm(_ host: String, cloudflare: Bool) async throws -> Bool {
    let key = host.lowercased()
    guard ForgeHostName.valid(host, port: true) else { return false }
    if await store.has(key) { return true }
    var config = "url = \"https://\(host)/api/v4/version\"\n"
    if cloudflare {
      config += "header = \"cf-access-token: \(try await ForgeCloudflare.token(host: host))\"\n"
    }
    guard let result = try? await ToolRunner.run(
      "curl",
      ["-q", "-sS", "-m", "8", "-K", "-", "-w", "\n%{http_code}\n%{redirect_url}"],
      stdin: Data(config.utf8),
      timeout: 12,
      quiet: true
    ), result.ok else { throw ForgeError.api("\(host) did not answer") }
    let lines = result.stdout.split(separator: "\n", omittingEmptySubsequences: false)
    guard lines.count >= 3, let code = Int(lines[lines.count - 2]) else { return false }
    let redirect = String(lines[lines.count - 1])
    let body = lines.dropLast(2).joined(separator: "\n")
    if behindAccess(status: code, redirect: redirect, body: body) {
      await ForgeCloudflare.mark(host)
      throw ForgeError.cloudflare(host)
    }
    guard looksLikeGitLab(status: code, body: body) else {
      report("forge-gitlab host=\(host) answer=not-gitlab status=\(code)")
      return false
    }
    await store.add(key)
    return true
  }
}

enum ForgeGHToken {
  private actor Store {
    var tokens: [String: String] = [:]

    func get(_ key: String) -> String? {
      tokens[key]
    }

    func set(_ key: String, _ token: String) {
      tokens[key] = token
    }

    func forget(_ key: String) {
      tokens[key] = nil
    }
  }

  private static let store = Store()

  private static func key(_ configDir: String?, _ host: String, _ login: String) -> String {
    [configDir ?? "", host.lowercased(), login].joined(separator: "\n")
  }

  static func forget(configDir: String?, host: String, login: String) async {
    await store.forget(key(configDir, host, login))
  }

  static func token(configDir: String?, host: String, login: String, environment: [String: String]) async throws -> String {
    let id = key(configDir, host, login)
    if let cached = await store.get(id) { return cached }
    let result = try? await ToolRunner.run(
      "gh",
      ["auth", "token", "--hostname", host, "--user", login],
      environment: environment,
      timeout: 15,
      quiet: true
    )
    let token = result.flatMap { $0.ok ? $0.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil } ?? ""
    guard !token.isEmpty else { throw ForgeError.api("gh could not give a token for the chosen account") }
    await store.set(id, token)
    return token
  }
}

enum ForgeCloudflare {
  private actor Store {
    var tokens: [String: (token: String, at: Date)] = [:]
    var known: Set<String> = []

    func token(_ host: String) -> String? {
      guard let item = tokens[host], Date().timeIntervalSince(item.at) < 120 else { return nil }
      return item.token
    }

    func set(_ host: String, _ token: String) {
      tokens[host] = (token, Date())
    }

    func forget(_ host: String) {
      tokens[host] = nil
    }

    func mark(_ host: String) {
      known.insert(host)
    }

    func isKnown(_ host: String) -> Bool {
      known.contains(host)
    }
  }

  private static let store = Store()

  static func isKnown(_ host: String) async -> Bool {
    await store.isKnown(host)
  }

  static func mark(_ host: String) async {
    await store.mark(host)
  }

  static func text(_ error: Error) -> Bool {
    let text = "\(error)".lowercased()
    return text.contains("cloudflareaccess.com") || text.contains("cf-access")
  }

  static func token(host: String) async throws -> String {
    if let cached = await store.token(host) { return cached }
    let result: ToolResult
    do {
      result = try await ToolRunner.run("cloudflared", ["access", "token", "-app=https://\(host)"], timeout: 15, quiet: true)
    } catch ToolError.notFound {
      throw ForgeError.api("cloudflared is not installed")
    } catch {
      throw ForgeError.cloudflare(host)
    }
    let token = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    guard result.ok, token.split(separator: ".").count == 3, !token.contains(" ") else { throw ForgeError.cloudflare(host) }
    await store.set(host, token)
    return token
  }

  static func login(host: String) async {
    await store.forget(host)
    _ = try? await ToolRunner.run("cloudflared", ["access", "login", "https://\(host)"], timeout: 300, quiet: true)
  }
}

enum ForgeSSHToken {
  private actor Store {
    static let window: TimeInterval = ToolPath.isolated ? ToolPath.remintWindow ?? 600 : 600

    var items: [String: (token: String, expires: Date)] = [:]
    var minted: [String: Date] = [:]

    func get(_ host: String) -> String? {
      guard let item = items[host], item.expires.timeIntervalSinceNow > 60 else { return nil }
      return item.token
    }

    func set(_ host: String, _ token: String, _ expires: Date) {
      items[host] = (token, expires)
      minted[host] = Date()
    }

    func renew(_ host: String) -> Bool {
      if let last = minted[host], Date().timeIntervalSince(last) < Self.window { return false }
      items[host] = nil
      return true
    }
  }

  private static let store = Store()

  static func renew(_ host: String) async -> Bool {
    await store.renew(host)
  }

  static func parse(_ output: String) -> (token: String, expires: Date)? {
    guard let token = output.firstMatch(of: /Token:\s*(\S+)/)?.output.1 else { return nil }
    var expires = Date().addingTimeInterval(1800)
    if let day = output.firstMatch(of: /Expires:\s*(\d{4}-\d{2}-\d{2})/)?.output.1 {
      let format = DateFormatter()
      format.dateFormat = "yyyy-MM-dd"
      format.timeZone = TimeZone(identifier: "UTC")
      if let date = format.date(from: String(day)) { expires = date }
    }
    return (String(token), expires)
  }

  static func token(for account: ForgeAccount) async throws -> String {
    guard let alias = account.sshHost else { throw ForgeError.api("no SSH host for the token") }
    if let cached = await store.get(alias) { return cached }
    let loginHost = account.loginHost ?? alias
    let result: ToolResult
    do {
      result = try await ToolRunner.run(
        "ssh",
        ["-T", "-o", "BatchMode=yes", "git@\(alias)", "personal_access_token", "glance-review", "api", "1"],
        timeout: 20,
        quiet: true
      )
    } catch ToolError.notFound {
      throw ForgeError.api("ssh is not installed")
    } catch ToolError.timedOut {
      throw account.cloudflare ? ForgeError.cloudflare(loginHost) : ForgeError.api("\(loginHost) did not answer")
    }
    let output = result.stdout + "\n" + result.stderr
    if ForgeCloudflare.text(ForgeError.api(output)) { throw ForgeError.cloudflare(loginHost) }
    guard result.ok, let found = parse(output) else {
      let why = ForgeAccounts.brief(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
      throw ForgeError.api("could not get a temporary token over SSH from \(loginHost)" + (why.isEmpty ? " (ssh exit \(result.status))" : ": \(why)"))
    }
    await store.set(alias, found.token, found.expires)
    let day = ISO8601DateFormatter().string(from: found.expires).prefix(10)
    report("ssh-token minted host=\(account.host ?? loginHost) expires=\(day)")
    return found.token
  }
}

enum ForgeProfiles {
  static let depth = 2

  static func scan(_ folders: [String]) -> [ForgeProfile] {
    var found: [ForgeProfile] = []
    for folder in folders {
      visit(folder, level: 0, into: &found)
    }
    var seen: Set<ForgeProfile> = []
    return found.filter { seen.insert($0).inserted }
  }

  private static func visit(_ dir: String, level: Int, into found: inout [ForgeProfile]) {
    let manager = FileManager.default
    if manager.fileExists(atPath: dir + "/hosts.yml") {
      found.append(ForgeProfile(tool: "gh", dir: dir))
      return
    }
    if manager.fileExists(atPath: dir + "/config.yml") {
      found.append(ForgeProfile(tool: "glab", dir: dir))
      return
    }
    guard level < depth, let names = try? manager.contentsOfDirectory(atPath: dir) else { return }
    for name in names.sorted() {
      var isDir: ObjCBool = false
      let child = dir + "/" + name
      guard manager.fileExists(atPath: child, isDirectory: &isDir), isDir.boolValue else { continue }
      visit(child, level: level + 1, into: &found)
    }
  }

  static func hosts(_ profile: ForgeProfile) -> [String] {
    let name = profile.tool == "gh" ? "hosts.yml" : "config.yml"
    guard let text = try? String(contentsOfFile: profile.dir + "/" + name, encoding: .utf8) else { return [] }
    var result: [String] = []
    var inHosts = profile.tool == "gh"
    var indent: Int?
    for raw in text.split(whereSeparator: \.isNewline) {
      let line = String(raw)
      let lead = line.prefix { $0 == " " }.count
      let body = line.dropFirst(lead).trimmingCharacters(in: .whitespaces)
      guard !body.isEmpty, !body.hasPrefix("#") else { continue }
      if profile.tool == "gh" {
        if lead == 0, body.hasSuffix(":") { result.append(String(body.dropLast())) }
        continue
      }
      if lead == 0 {
        inHosts = body == "hosts:"
        indent = nil
        continue
      }
      guard inHosts else { continue }
      if indent == nil { indent = lead }
      if lead == indent, body.hasSuffix(":") { result.append(String(body.dropLast())) }
      if lead != indent, body.hasPrefix("api_host:") {
        let value = body.dropFirst("api_host:".count).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        if !value.isEmpty { result.append(value) }
      }
    }
    var seen: Set<String> = []
    return result.filter { ForgeHostName.valid($0, port: true) && seen.insert($0).inserted }
  }

  static func defaultDirs(_ tool: String) -> [String] {
    let name = tool == "gh" ? "GH_CONFIG_DIR" : "GLAB_CONFIG_DIR"
    guard !ToolPath.isolated else { return [] }
    var dirs: [String] = []
    if let env = ProcessInfo.processInfo.environment[name], !env.isEmpty { dirs.append(env) }
    let home = NSHomeDirectory()
    dirs += tool == "gh"
      ? [home + "/.config/gh"]
      : [home + "/Library/Application Support/glab-cli", home + "/.config/glab-cli"]
    return dirs.filter { FileManager.default.fileExists(atPath: $0) }
  }

  static func entries(_ profile: ForgeProfile) async -> [ForgeProfileEntry] {
    var result: [ForgeProfileEntry] = []
    for host in hosts(profile) {
      let logins = await ForgeAccounts.status(tool: profile.tool, host: host, configDir: profile.dir)?.logins ?? []
      if logins.isEmpty {
        result.append(ForgeProfileEntry(host: host, login: nil))
      } else {
        result += logins.map { ForgeProfileEntry(host: host, login: $0) }
      }
    }
    return result
  }
}

enum ForgeAccounts {
  static let probeTimeout: TimeInterval = 10
  static let probeBudget: TimeInterval = 30

  struct Candidates: Sendable {
    var accounts: [ForgeAccount] = []
    var missing: [String] = []
  }

  enum Probe: Sendable {
    case ok
    case denied
    case signIn(String)
    case unreachable
    case failed
  }

  static func unreachable(_ error: Error) -> Bool {
    if case ToolError.timedOut = error { return true }
    let text = "\(error)".lowercased()
    return ["timed out", "timeout", "no such host", "connection refused", "network is unreachable", "could not resolve host"]
      .contains { text.contains($0) }
  }

  static func logins(in output: String, host: String) -> [String] {
    var result: [String] = []
    for match in output.matches(of: /Logged in to (\S+) (?:account|as) (\S+)/) {
      guard match.output.1.lowercased() == host.lowercased() else { continue }
      let login = String(match.output.2)
      if !result.contains(login) { result.append(login) }
    }
    return result
  }

  static func status(tool: String, host: String, configDir: String?) async -> (ok: Bool, logins: [String])? {
    let env = ForgeCLI.environment(tool: tool, configDir: configDir)
    do {
      let result = try await ToolRunner.run(tool, ["auth", "status", "--hostname", host], environment: env, timeout: 10)
      return (result.ok, logins(in: result.stdout + "\n" + result.stderr, host: host))
    } catch ToolError.notFound {
      return nil
    } catch {
      return (false, [])
    }
  }

  private static func accounts(tool: String, host: String, configDir: String?) async -> [ForgeAccount]? {
    guard let state = await status(tool: tool, host: host, configDir: configDir) else { return nil }
    if state.logins.isEmpty {
      return state.ok ? [ForgeAccount(tool: tool, configDir: configDir, login: nil, scoped: false)] : []
    }
    let scoped = tool == "gh" && state.logins.count > 1
    return state.logins.map { ForgeAccount(tool: tool, configDir: configDir, login: $0, scoped: scoped) }
  }

  static func candidates(host: String, tools: [String], folders: [String]) async -> Candidates {
    let profiles = await Task.detached { ForgeProfiles.scan(folders) }.value
    var result = Candidates()
    for tool in tools {
      let dirs: [String?] = [nil] + profiles.filter { $0.tool == tool }.map(\.dir)
      let found = await withTaskGroup(of: (Int, [ForgeAccount]?).self) { group in
        for (index, dir) in dirs.enumerated() {
          group.addTask { (index, await accounts(tool: tool, host: host, configDir: dir)) }
        }
        var list: [(Int, [ForgeAccount]?)] = []
        for await item in group { list.append(item) }
        return list.sorted { $0.0 < $1.0 }
      }
      if found.contains(where: { $0.1 == nil }) {
        result.missing.append(tool)
      } else {
        result.accounts += found.flatMap { $0.1 ?? [] }
      }
    }
    return result
  }

  static func domain(_ host: String) -> String {
    let labels = host.lowercased().split(separator: ".")
    let compound = labels.count >= 3
      && labels[labels.count - 1].count == 2
      && ["co", "com", "org", "net", "ac", "gov", "edu"].contains(String(labels[labels.count - 2]))
    return labels.suffix(compound ? 3 : 2).joined(separator: ".")
  }

  static func fallback(tools: [String], folders: [String], excluding host: String, related: [String]) async -> [ForgeAccount] {
    let domains = Set(related.map(domain))
    let profiles = await Task.detached { ForgeProfiles.scan(folders) }.value
    var result: [ForgeAccount] = []
    for tool in tools {
      let dirs = profiles.filter { $0.tool == tool }.map(\.dir) + ForgeProfiles.defaultDirs(tool)
      for dir in dirs {
        for name in ForgeProfiles.hosts(ForgeProfile(tool: tool, dir: dir)) where name.lowercased() != host && domains.contains(domain(name)) {
          let account = ForgeAccount(tool: tool, configDir: dir, login: nil, scoped: false, host: name.lowercased())
          if !result.contains(account) { result.append(account) }
        }
      }
    }
    return result
  }

  static func probe(_ account: ForgeAccount, host: String, path: String) async -> Probe {
    let request: String
    do {
      if account.tool == "gh" {
        let parts = try ForgeCLI.segments(path, exactly: 2)
        request = "repos/\(parts[0])/\(parts[1])"
      } else {
        request = "projects/\(ForgeCLI.fullyEncoded(try ForgeCLI.segments(path).joined(separator: "/")))"
      }
    } catch {
      return .denied
    }
    let cli = ForgeCLI(tool: account.tool, host: account.host ?? host, timeout: probeTimeout, account: account)
    do {
      _ = try await cli.api(request)
      return .ok
    } catch {
      let state: Probe
      if case ForgeError.cloudflare(let name) = error {
        state = .signIn(name)
      } else if unreachable(error) {
        state = .unreachable
      } else {
        state = (error as? ForgeError)?.denied == true ? .denied : .failed
      }
      report("forge-probe tool=\(account.tool) host=\(account.host ?? host) result=\(state) error=\(brief(error))")
      return state
    }
  }

  static func brief(_ error: Error) -> String {
    brief("\(error)")
  }

  static func brief(_ text: String) -> String {
    let text = text.replacingOccurrences(of: "\n", with: " ")
    let clean = text.replacing(/(glpat|gho|ghp|github_pat)[-_]\S+/, with: "token")
    return String(clean.prefix(160))
  }

  static func firstWithAccess(_ accounts: [ForgeAccount], host: String, path: String) async -> (account: ForgeAccount?, unreachable: [String], signIn: String?) {
    let deadline = Date().addingTimeInterval(probeBudget)
    var silent: [String] = []
    var sign: String?
    for account in accounts {
      guard Date() < deadline, !Task.isCancelled else { break }
      switch await probe(account, host: host, path: path) {
      case .ok: return (account, silent, nil)
      case .signIn(let name):
        sign = sign ?? name
      case .unreachable:
        let name = account.host ?? host
        if !silent.contains(name) { silent.append(name) }
      default: break
      }
    }
    return (nil, silent, sign)
  }
}

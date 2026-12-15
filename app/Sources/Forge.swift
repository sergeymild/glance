import Foundation

protocol Forge: Sendable {
  var repo: ForgeRepo { get }
  func findReview(branch: String) async throws -> Review?
  func viewer(_ review: Review) async -> Viewer?
  func discussions(_ review: Review) async throws -> [ReviewThread]
  func submitReview(_ review: Review, comments: [DraftComment], verdict: Verdict, body: String, skipping: Set<String>) async throws -> SubmitResult
  func reply(_ review: Review, thread: ReviewThread, body: String) async throws -> ReviewNote
  func setResolved(_ review: Review, thread: ReviewThread, resolved: Bool) async throws
  func render(_ threads: [ReviewThread]) async -> [ReviewThread]
}

extension Forge {
  func render(_ threads: [ReviewThread]) async -> [ReviewThread] {
    threads
  }
}

enum ForgeDetection: Sendable {
  case forge(any Forge, [ForgeAccount])
  case unavailable(String)
  case signIn(String)
  case offerToken(String)
  case noAccess(NoAccess)
}

enum ForgeJSON {
  static func parse(_ data: Data) -> Any? {
    try? JSONSerialization.jsonObject(with: data)
  }

  static func data(_ value: Any) -> Data {
    (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data()
  }

  static func object(_ value: Any?) -> [String: Any] {
    value as? [String: Any] ?? [:]
  }

  static func array(_ value: Any?) -> [[String: Any]] {
    value as? [[String: Any]] ?? []
  }

  static func string(_ value: Any?) -> String {
    switch value {
    case let text as String: text
    case let number as NSNumber: number.stringValue
    default: ""
    }
  }

  static func int(_ value: Any?) -> Int? {
    (value as? NSNumber)?.intValue
  }
}

struct ForgeCLI: Sendable {
  static let pageSize = 100
  static let pageLimit = 50
  static let listBudget: TimeInterval = 90

  let tool: String
  let host: String
  let timeout: TimeInterval
  let account: ForgeAccount?

  init(tool: String, host: String, timeout: TimeInterval = 30, account: ForgeAccount? = nil) {
    self.tool = tool
    self.host = host
    self.timeout = timeout
    self.account = account
  }

  static func environment(tool: String, configDir: String?) -> [String: String] {
    guard let configDir else { return [:] }
    var env = [tool == "gh" ? "GH_CONFIG_DIR" : "GLAB_CONFIG_DIR": configDir]
    let own = tool == "gh"
      ? ["GH_TOKEN", "GITHUB_TOKEN", "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN", "GH_HOST"]
      : ["GITLAB_TOKEN", "GITLAB_ACCESS_TOKEN", "OAUTH_TOKEN", "GITLAB_HOST", "GL_HOST", "GITLAB_URI", "GITLAB_URL", "GITLAB_API_HOST", "GITLAB_API_URL"]
    for name in own { env[name] = "" }
    return env
  }

  private func environment(cloudflare: Bool) async throws -> [String: String] {
    guard let account else { return [:] }
    var env = Self.environment(tool: tool, configDir: account.configDir)
    if account.sshHost != nil {
      if let origin = account.loginHost, origin.lowercased() != host.lowercased() {
        guard try await ForgeGitLab.confirm(host, cloudflare: cloudflare) else {
          throw ForgeError.api("\(host) does not answer like GitLab, so no token was sent to it")
        }
      }
      env["GITLAB_TOKEN"] = try await ForgeSSHToken.token(for: account)
      env["GITLAB_HOST"] = host
      return env
    }
    guard tool == "gh", account.scoped, let login = account.login else { return env }
    let token = try await ForgeGHToken.token(configDir: account.configDir, host: host, login: login, environment: env)
    env["GH_TOKEN"] = token
    env["GH_ENTERPRISE_TOKEN"] = token
    return env
  }

  func api(_ path: String, method: String? = nil, body: Any? = nil, fields: [String] = [], headers: [String] = []) async throws -> Data {
    var guarded = account?.cloudflare == true
    if !guarded { guarded = await ForgeCloudflare.isKnown(host) }
    do {
      return try await run(path, method: method, body: body, fields: fields, headers: headers, cloudflare: guarded)
    } catch let error as ForgeError {
      if ForgeError.unauthorized(error) {
        if let account, account.scoped, let login = account.login {
          await ForgeGHToken.forget(configDir: account.configDir, host: host, login: login)
        }
        if let alias = account?.sshHost, await ForgeSSHToken.renew(alias) {
          return try await run(path, method: method, body: body, fields: fields, headers: headers, cloudflare: guarded)
        }
      }
      guard !guarded, ForgeCloudflare.text(error) else { throw error }
      await ForgeCloudflare.mark(host)
      return try await run(path, method: method, body: body, fields: fields, headers: headers, cloudflare: true)
    }
  }

  private func run(_ path: String, method: String?, body: Any?, fields: [String], headers: [String], cloudflare: Bool) async throws -> Data {
    var args = ["api", "--hostname", host]
    if cloudflare {
      args += ["-H", "cf-access-token: \(try await ForgeCloudflare.token(host: host))"]
    }
    for header in headers { args += ["-H", header] }
    if let method { args += ["--method", method] }
    var input: Data?
    if let body {
      args += ["--input", "-", "-H", "Content-Type: application/json"]
      input = ForgeJSON.data(body)
    }
    args += fields
    args.append(path)
    let result = try await ToolRunner.run(tool, args, stdin: input, environment: try await environment(cloudflare: cloudflare), timeout: timeout)
    guard result.ok else {
      let text = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
      let fallback = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
      throw ForgeError.api(text.isEmpty ? (fallback.isEmpty ? "\(tool) exited with \(result.status)" : fallback) : text)
    }
    return Data(result.stdout.utf8)
  }

  func list(_ path: String, headers: [String] = []) async throws -> [[String: Any]] {
    var all: [[String: Any]] = []
    let joiner = path.contains("?") ? "&" : "?"
    let deadline = Date().addingTimeInterval(Self.listBudget)
    for page in 1...Self.pageLimit {
      guard Date() < deadline else { throw ForgeError.api("\(tool) did not finish listing in time") }
      let data = try await api("\(path)\(joiner)per_page=\(Self.pageSize)&page=\(page)", headers: headers)
      let items = ForgeJSON.array(ForgeJSON.parse(data))
      all += items
      if items.count < Self.pageSize { break }
    }
    return all
  }

  static func queryEncoded(_ text: String) -> String {
    text.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~/:"))) ?? text
  }

  static func segments(_ path: String, exactly count: Int? = nil) throws -> [String] {
    let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
    let valid = parts.count >= 2
      && (count == nil || parts.count == count)
      && parts.allSatisfy { part in
        !part.isEmpty
          && part != "."
          && part != ".."
          && part.unicodeScalars.allSatisfy { allowed.contains($0) }
      }
    guard valid else { throw ForgeError.badResponse("unsupported repository path \(path)") }
    return parts
  }

  static func fullyEncoded(_ text: String) -> String {
    text.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? text
  }
}

enum ForgeFactory {
  static func detect(_ remote: RemoteInfo, folders: [String], preferred: ForgeAccount?, sshToken: Bool = false) async -> ForgeDetection {
    guard ForgeHostName.valid(remote.host, port: !remote.ssh) else {
      return .unavailable("the remote host name \"\(ForgeAccounts.brief(remote.host))\" is not a valid host name, so no tool was started")
    }
    let info = await ForgeHost.resolve(remote)
    let host = info.host
    guard ForgeHostName.valid(host, port: true) else {
      return .unavailable("ssh resolved \(remote.host) to \"\(ForgeAccounts.brief(host))\", which is not a valid host name")
    }
    let tools: [String]
    switch host {
    case "github.com": tools = ["gh"]
    case "gitlab.com": tools = ["glab"]
    default: tools = ["gh", "glab"]
    }
    let place = host == remote.host ? host : "\(host) (remote host alias \(remote.host))"
    let found = await ForgeAccounts.candidates(host: host, tools: tools, folders: folders)
    var accounts = found.accounts
    var verify = false
    let web = tools.count > 1 ? ForgeHost.web(host) : nil
    if accounts.isEmpty, let web {
      let derived = await ForgeAccounts.candidates(host: web, tools: tools, folders: folders)
      accounts = derived.accounts.map { account in
        var next = account
        next.host = web
        return next
      }
      verify = !accounts.isEmpty
    }
    if accounts.isEmpty, tools.count > 1 {
      accounts = await ForgeAccounts.fallback(tools: tools, folders: folders, excluding: host, related: [host, remote.host, web].compactMap { $0 })
      verify = !accounts.isEmpty
    }
    var offer: String?
    if accounts.isEmpty, tools.count > 1, remote.ssh, !found.missing.contains("glab") {
      let api = web ?? host
      if sshToken {
        accounts = [ForgeAccount(tool: "glab", configDir: nil, login: nil, scoped: false, host: api, sshHost: remote.host, loginHost: host)]
        verify = true
      } else {
        offer = noAccess(remote.path, place: place, host: api, cloudflare: info.cloudflare)
      }
    }
    let guarded: Set<String> = [host, web].compactMap { $0 }.reduce(into: []) { $0.insert($1.lowercased()) }
    if info.cloudflare {
      accounts = accounts.map { account in
        guard guarded.contains((account.host ?? host).lowercased()) else { return account }
        var next = account
        next.cloudflare = true
        return next
      }
    }
    if let offer { return .offerToken(offer) }
    guard !accounts.isEmpty else {
      if found.missing.count == tools.count {
        return .unavailable(tools.count == 1 ? "\(tools[0]) is not installed" : "gh and glab are not installed")
      }
      if tools.count == 1 {
        return .unavailable("not logged in to \(place) (run \(tools[0]) auth login)")
      }
      return .unavailable(noAccess(remote.path, place: place, host: web ?? host, cloudflare: info.cloudflare))
    }
    let chosen: ForgeAccount
    let how: String
    if let preferred, let match = accounts.first(where: { $0.matches(preferred) }) {
      chosen = match
      how = "remembered"
    } else if accounts.count == 1, !verify {
      chosen = accounts[0]
      how = "only"
    } else {
      var result = await ForgeAccounts.firstWithAccess(accounts, host: host, path: remote.path)
      let silent = result.signIn == nil && result.unreachable.isEmpty
      if result.account == nil, silent, tools.count > 1, remote.ssh, !found.missing.contains("glab") {
        let api = web ?? host
        guard sshToken else {
          return .offerToken(noAccess(remote.path, place: place, host: api, cloudflare: info.cloudflare))
        }
        accounts = [ForgeAccount(tool: "glab", configDir: nil, login: nil, scoped: false, host: api, cloudflare: info.cloudflare, sshHost: remote.host, loginHost: host)]
        result = await ForgeAccounts.firstWithAccess(accounts, host: host, path: remote.path)
      }
      guard let hit = result.account else {
        if let name = result.signIn {
          return .signIn(name)
        }
        if !result.unreachable.isEmpty {
          return .unavailable("\(result.unreachable.joined(separator: ", ")) did not answer")
        }
        return .noAccess(NoAccess(tool: tools.count == 1 ? tools[0] : "gh or glab", path: remote.path, host: web ?? host, cloudflare: info.cloudflare))
      }
      chosen = hit
      how = "probe"
    }
    let index = accounts.firstIndex(of: chosen) ?? 0
    report("forge-account tool=\(chosen.tool) profile=\(index) host=\(chosen.host ?? host) candidates=\(accounts.count) via=\(how)")
    let kind: ForgeKind = chosen.tool == "gh" ? .github : .gitlab
    let repo = ForgeRepo(kind: kind, host: chosen.host ?? host, path: remote.path, account: chosen)
    let forge: any Forge = kind == .github ? GitHubForge(repo: repo) : GitLabForge(repo: repo)
    return .forge(forge, accounts)
  }

  private static func noAccess(_ path: String, place: String, host: String, cloudflare: Bool) -> String {
    var text = "No gh or glab account with access to \(path) on \(place). Add a config folder in Settings \u{2192} Accounts, or run gh auth login --hostname \(host)."
    if cloudflare {
      text += " The SSH host is behind Cloudflare Access and its web host may differ: sign in to the web host in a browser, then run glab auth login --hostname \(host)."
    }
    return text
  }
}

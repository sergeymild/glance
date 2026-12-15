import Foundation

struct GitHubForge: Forge {
  let repo: ForgeRepo

  private var cli: ForgeCLI {
    ForgeCLI(tool: "gh", host: repo.host, account: repo.account)
  }

  private func parts() throws -> (owner: String, name: String) {
    let parts = try ForgeCLI.segments(repo.path, exactly: 2)
    return (parts[0], parts[1])
  }

  func findReview(branch: String) async throws -> Review? {
    let (owner, name) = try parts()
    let head = ForgeCLI.queryEncoded("\(owner):\(branch)")
    let data = try await cli.api("repos/\(owner)/\(name)/pulls?head=\(head)&state=all&sort=updated&direction=desc&per_page=10")
    let items = ForgeJSON.array(ForgeJSON.parse(data))
    let pick = items.first { ForgeJSON.string($0["state"]) == "open" } ?? items.first
    return pick.map(review)
  }

  func viewer(_ review: Review) async -> Viewer? {
    guard let data = try? await cli.api("user") else { return nil }
    let login = ForgeJSON.string(ForgeJSON.object(ForgeJSON.parse(data))["login"])
    return login.isEmpty ? nil : Viewer(login: login, approved: false)
  }

  private func review(_ item: [String: Any]) -> Review {
    let head = ForgeJSON.object(item["head"])
    let base = ForgeJSON.object(item["base"])
    var state = ForgeJSON.string(item["state"])
    if state == "closed", item["merged_at"] is String {
      state = "merged"
    }
    return Review(
      number: ForgeJSON.int(item["number"]) ?? 0,
      title: ForgeJSON.string(item["title"]),
      url: ForgeJSON.string(item["html_url"]),
      author: ForgeJSON.string(ForgeJSON.object(item["user"])["login"]),
      state: state,
      source: ForgeJSON.string(head["ref"]),
      target: ForgeJSON.string(base["ref"]),
      headSha: ForgeJSON.string(head["sha"]),
      baseSha: ForgeJSON.string(base["sha"]),
      diffRefs: nil
    )
  }

  private static let threadsQuery = """
    query($owner: String!, $name: String!, $number: Int!, $after: String) {
      repository(owner: $owner, name: $name) {
        pullRequest(number: $number) {
          reviewThreads(first: 100, after: $after) {
            pageInfo { hasNextPage endCursor }
            nodes {
              id
              isResolved
              isOutdated
              path
              line
              originalLine
              diffSide
              comments(first: 100) {
                pageInfo { hasNextPage endCursor }
                nodes { id body bodyHTML createdAt updatedAt author { login } }
              }
            }
          }
        }
      }
    }
    """

  private static let commentsQuery = """
    query($id: ID!, $after: String) {
      node(id: $id) {
        ... on PullRequestReviewThread {
          comments(first: 100, after: $after) {
            pageInfo { hasNextPage endCursor }
            nodes { id body bodyHTML createdAt updatedAt author { login } }
          }
        }
      }
    }
    """

  private static func cursor(_ connection: [String: Any]) -> String? {
    let info = ForgeJSON.object(connection["pageInfo"])
    guard (info["hasNextPage"] as? Bool) == true else { return nil }
    let end = ForgeJSON.string(info["endCursor"])
    return end.isEmpty ? nil : end
  }

  func discussions(_ review: Review) async throws -> [ReviewThread] {
    let (owner, name) = try parts()
    var nodes: [[String: Any]] = []
    var after: String?
    for _ in 0..<ForgeCLI.pageLimit {
      var fields = [
        "-f", "query=\(Self.threadsQuery)",
        "-f", "owner=\(owner)",
        "-f", "name=\(name)",
        "-F", "number=\(review.number)",
      ]
      if let after { fields += ["-f", "after=\(after)"] }
      let data = try await cli.api("graphql", fields: fields)
      let root = ForgeJSON.object(ForgeJSON.parse(data))
      let pull = ForgeJSON.object(ForgeJSON.object(ForgeJSON.object(root["data"])["repository"])["pullRequest"])
      let connection = ForgeJSON.object(pull["reviewThreads"])
      nodes += ForgeJSON.array(connection["nodes"])
      guard let next = Self.cursor(connection) else { break }
      after = next
    }
    var threads: [ReviewThread] = []
    for node in nodes {
      threads.append(try await thread(node))
    }
    let general = try await cli.list("repos/\(owner)/\(name)/issues/\(review.number)/comments", headers: ["Accept: application/vnd.github.full+json"])
    for item in general {
      let id = ForgeJSON.string(item["id"])
      threads.append(ReviewThread(
        id: "issue:\(id)",
        resolvable: false,
        resolved: false,
        notes: [note(item, createdKey: "created_at", updatedKey: "updated_at", htmlKey: "body_html", authorKey: "user", loginKey: "login")],
        position: nil
      ))
    }
    return threads
  }

  private func moreComments(_ id: String, after: String) async throws -> [[String: Any]] {
    var items: [[String: Any]] = []
    var cursor: String? = after
    for _ in 0..<ForgeCLI.pageLimit {
      guard let current = cursor else { break }
      let data = try await cli.api("graphql", fields: [
        "-f", "query=\(Self.commentsQuery)",
        "-f", "id=\(id)",
        "-f", "after=\(current)",
      ])
      let root = ForgeJSON.object(ForgeJSON.parse(data))
      let connection = ForgeJSON.object(ForgeJSON.object(ForgeJSON.object(root["data"])["node"])["comments"])
      items += ForgeJSON.array(connection["nodes"])
      cursor = Self.cursor(connection)
    }
    return items
  }

  private static func html(_ value: Any?) -> String? {
    let text = ForgeJSON.string(value)
    return text.isEmpty ? nil : text
  }

  private func note(_ item: [String: Any], createdKey: String, updatedKey: String = "updatedAt", htmlKey: String = "bodyHTML", authorKey: String, loginKey: String, fallback: String? = nil) -> ReviewNote {
    let body = ForgeJSON.string(item["body"])
    let created = ForgeJSON.string(item[createdKey])
    return ReviewNote(
      id: ForgeJSON.string(item["id"]),
      author: ForgeJSON.string(ForgeJSON.object(item[authorKey])[loginKey]),
      body: body.isEmpty ? fallback ?? "" : body,
      created: created.isEmpty && fallback != nil ? ISO8601DateFormatter().string(from: Date()) : created,
      updated: ForgeJSON.string(item[updatedKey]),
      html: Self.html(item[htmlKey])
    )
  }

  private func thread(_ node: [String: Any]) async throws -> ReviewThread {
    let side: DiffSide = ForgeJSON.string(node["diffSide"]) == "LEFT" ? .old : .new
    let line = ForgeJSON.int(node["line"]) ?? ForgeJSON.int(node["originalLine"])
    let id = ForgeJSON.string(node["id"])
    let connection = ForgeJSON.object(node["comments"])
    var items = ForgeJSON.array(connection["nodes"])
    if let next = Self.cursor(connection) {
      items += try await moreComments(id, after: next)
    }
    let notes = items.map {
      note($0, createdKey: "createdAt", authorKey: "author", loginKey: "login")
    }
    let position = ThreadPosition(
      path: ForgeJSON.string(node["path"]),
      oldLine: side == .old ? line : nil,
      newLine: side == .new ? line : nil,
      side: side,
      outdated: (node["isOutdated"] as? Bool) ?? false
    )
    return ReviewThread(
      id: id,
      resolvable: true,
      resolved: (node["isResolved"] as? Bool) ?? false,
      notes: notes,
      position: position
    )
  }

  func submitReview(_ review: Review, comments: [DraftComment], verdict: Verdict, body: String, skipping: Set<String>) async throws -> SubmitResult {
    let event: String
    switch verdict {
    case .approve: event = "APPROVE"
    case .requestChanges: event = "REQUEST_CHANGES"
    case .comment: event = "COMMENT"
    case .revoke: throw ForgeError.unsupported("GitHub has no way to revoke an approval")
    }
    if verdict != .approve && comments.isEmpty && body.isEmpty {
      throw ForgeError.unsupported("A review needs a comment or a summary")
    }
    let (owner, name) = try parts()
    var payload: [String: Any] = [
      "commit_id": review.headSha,
      "event": event,
      "comments": try comments.map(Self.comment),
    ]
    if !body.isEmpty { payload["body"] = body }
    _ = try await cli.api("repos/\(owner)/\(name)/pulls/\(review.number)/reviews", method: "POST", body: payload)
    return SubmitResult(posted: comments.map(\.id))
  }

  private static func side(_ end: LineEnd) -> String {
    end.side == .old ? "LEFT" : "RIGHT"
  }

  private static func comment(_ draft: DraftComment) throws -> [String: Any] {
    guard let line = draft.end.number else {
      throw ForgeError.badResponse("comment on \(draft.path) has no line")
    }
    var item: [String: Any] = [
      "path": draft.path,
      "line": line,
      "side": side(draft.end),
      "body": draft.body,
    ]
    if let start = draft.start, start != draft.end, let first = start.number {
      item["start_line"] = first
      item["start_side"] = side(start)
    }
    return item
  }

  func reply(_ review: Review, thread: ReviewThread, body: String) async throws -> ReviewNote {
    if thread.id.hasPrefix("issue:") {
      let (owner, name) = try parts()
      let data = try await cli.api("repos/\(owner)/\(name)/issues/\(review.number)/comments", method: "POST", body: ["body": body], headers: ["Accept: application/vnd.github.full+json"])
      let item = ForgeJSON.object(ForgeJSON.parse(data))
      return note(item, createdKey: "created_at", updatedKey: "updated_at", htmlKey: "body_html", authorKey: "user", loginKey: "login", fallback: body)
    }
    let mutation = """
      mutation($id: ID!, $body: String!) {
        addPullRequestReviewThreadReply(input: {pullRequestReviewThreadId: $id, body: $body}) {
          comment { id body bodyHTML createdAt updatedAt author { login } }
        }
      }
      """
    let data = try await cli.api("graphql", fields: ["-f", "query=\(mutation)", "-f", "id=\(thread.id)", "-f", "body=\(body)"])
    let root = ForgeJSON.object(ForgeJSON.parse(data))
    let payload = ForgeJSON.object(ForgeJSON.object(root["data"])["addPullRequestReviewThreadReply"])
    return note(ForgeJSON.object(payload["comment"]), createdKey: "createdAt", authorKey: "author", loginKey: "login", fallback: body)
  }

  func setResolved(_ review: Review, thread: ReviewThread, resolved: Bool) async throws {
    let field = resolved ? "resolveReviewThread" : "unresolveReviewThread"
    let mutation = """
      mutation($id: ID!) {
        \(field)(input: {threadId: $id}) {
          thread { id isResolved }
        }
      }
      """
    _ = try await cli.api("graphql", fields: ["-f", "query=\(mutation)", "-f", "id=\(thread.id)"])
  }
}

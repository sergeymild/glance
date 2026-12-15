import CryptoKit
import Foundation

struct GitLabForge: Forge {
  let repo: ForgeRepo

  private var cli: ForgeCLI {
    ForgeCLI(tool: "glab", host: repo.host, account: repo.account)
  }

  private func project() throws -> String {
    let parts = try ForgeCLI.segments(repo.path)
    return "projects/\(ForgeCLI.fullyEncoded(parts.joined(separator: "/")))"
  }

  func findReview(branch: String) async throws -> Review? {
    let project = try project()
    let source = ForgeCLI.fullyEncoded(branch)
    let data = try await cli.api("\(project)/merge_requests?source_branch=\(source)&state=all&order_by=updated_at&sort=desc&per_page=10")
    let items = ForgeJSON.array(ForgeJSON.parse(data))
    let pick = items.first { ForgeJSON.string($0["state"]) == "opened" } ?? items.first
    guard let pick, let iid = ForgeJSON.int(pick["iid"]) else { return nil }
    let full = try await cli.api("\(project)/merge_requests/\(iid)")
    return review(ForgeJSON.object(ForgeJSON.parse(full)))
  }

  func viewer(_ review: Review) async -> Viewer? {
    guard let data = try? await cli.api("user") else { return nil }
    let login = ForgeJSON.string(ForgeJSON.object(ForgeJSON.parse(data))["username"])
    guard !login.isEmpty, let project = try? project() else { return nil }
    let approvals = try? await cli.api("\(project)/merge_requests/\(review.number)/approvals")
    let by = ForgeJSON.array(ForgeJSON.object(approvals.flatMap(ForgeJSON.parse))["approved_by"])
    let approved = by.contains { ForgeJSON.string(ForgeJSON.object($0["user"])["username"]) == login }
    return Viewer(login: login, approved: approved)
  }

  private func review(_ item: [String: Any]) -> Review {
    let refs = ForgeJSON.object(item["diff_refs"])
    let diffRefs = refs.isEmpty ? nil : DiffRefs(
      base: ForgeJSON.string(refs["base_sha"]),
      start: ForgeJSON.string(refs["start_sha"]),
      head: ForgeJSON.string(refs["head_sha"])
    )
    return Review(
      number: ForgeJSON.int(item["iid"]) ?? 0,
      title: ForgeJSON.string(item["title"]),
      url: ForgeJSON.string(item["web_url"]),
      author: ForgeJSON.string(ForgeJSON.object(item["author"])["username"]),
      state: ForgeJSON.string(item["state"]),
      source: ForgeJSON.string(item["source_branch"]),
      target: ForgeJSON.string(item["target_branch"]),
      headSha: diffRefs?.head ?? ForgeJSON.string(item["sha"]),
      baseSha: diffRefs?.base ?? "",
      diffRefs: diffRefs
    )
  }

  func discussions(_ review: Review) async throws -> [ReviewThread] {
    let items = try await cli.list("\(try project())/merge_requests/\(review.number)/discussions")
    let threads = items.compactMap { thread($0, head: review.headSha) }
    let scope = "\(repo.host)|\(repo.path)|"
    var found: [String: String] = [:]
    for note in threads.flatMap(\.notes) where ReviewMarkup.needsRich(note.body) {
      if let html = await ReviewHTMLCache.shared.html(scope + note.id, note.updated) {
        found[note.id] = html
      }
    }
    return Self.attach(found, to: threads)
  }

  func render(_ threads: [ReviewThread]) async -> [ReviewThread] {
    let scope = "\(repo.host)|\(repo.path)|"
    let cache = ReviewHTMLCache.shared
    var missing: [ReviewNote] = []
    for note in threads.flatMap(\.notes) where note.html == nil && ReviewMarkup.needsRich(note.body) {
      if await !cache.holding(scope + note.id, note.updated) {
        missing.append(note)
      }
    }
    guard !missing.isEmpty else {
      await cache.save()
      return threads
    }
    var found: [String: String] = [:]
    var index = 0
    while index < missing.count {
      let batch = missing[index..<min(index + 4, missing.count)]
      index += 4
      await withTaskGroup(of: (String, String?).self) { group in
        for note in batch {
          group.addTask { (note.id, await render(note.body)) }
        }
        for await (id, html) in group {
          guard let note = batch.first(where: { $0.id == id }) else { continue }
          if let html {
            found[id] = html
            await cache.store(scope + id, note.updated, html)
          } else {
            await cache.failed(scope + id, note.updated)
          }
        }
      }
    }
    await cache.save()
    return Self.attach(found, to: threads)
  }

  private static func attach(_ html: [String: String], to threads: [ReviewThread]) -> [ReviewThread] {
    threads.map { thread in
      ReviewThread(
        id: thread.id,
        resolvable: thread.resolvable,
        resolved: thread.resolved,
        notes: thread.notes.map { note in
          var next = note
          next.html = html[note.id] ?? note.html
          return next
        },
        position: thread.position
      )
    }
  }

  private func render(_ text: String) async -> String? {
    guard
      let data = try? await cli.api("markdown", method: "POST", body: ["text": text, "gfm": true, "project": repo.path]),
      case let html = ForgeJSON.string(ForgeJSON.object(ForgeJSON.parse(data))["html"]),
      !html.isEmpty
    else { return nil }
    return html
      .replacingOccurrences(of: "href=\"/", with: "href=\"https://\(repo.host)/")
      .replacingOccurrences(of: "src=\"/", with: "src=\"https://\(repo.host)/")
  }

  private func thread(_ item: [String: Any], head: String) -> ReviewThread? {
    let raw = ForgeJSON.array(item["notes"]).filter { ($0["system"] as? Bool) != true }
    guard !raw.isEmpty else { return nil }
    let notes = raw.map {
      ReviewNote(
        id: ForgeJSON.string($0["id"]),
        author: ForgeJSON.string(ForgeJSON.object($0["author"])["username"]),
        body: ForgeJSON.string($0["body"]),
        created: ForgeJSON.string($0["created_at"]),
        updated: ForgeJSON.string($0["updated_at"])
      )
    }
    let resolvables = raw.filter { ($0["resolvable"] as? Bool) == true }
    let resolved = !resolvables.isEmpty && resolvables.allSatisfy { ($0["resolved"] as? Bool) == true }
    var position: ThreadPosition?
    if let raw = raw.first(where: { !ForgeJSON.object($0["position"]).isEmpty }) {
      let spot = ForgeJSON.object(raw["position"])
      let newLine = ForgeJSON.int(spot["new_line"])
      let oldLine = ForgeJSON.int(spot["old_line"])
      let at = ForgeJSON.string(spot["head_sha"])
      position = ThreadPosition(
        path: ForgeJSON.string(spot["new_path"]).isEmpty ? ForgeJSON.string(spot["old_path"]) : ForgeJSON.string(spot["new_path"]),
        oldLine: oldLine,
        newLine: newLine,
        side: newLine == nil ? .old : .new,
        outdated: !at.isEmpty && at != head
      )
    }
    return ReviewThread(
      id: ForgeJSON.string(item["id"]),
      resolvable: !resolvables.isEmpty,
      resolved: resolved,
      notes: notes,
      position: position
    )
  }

  func submitReview(_ review: Review, comments: [DraftComment], verdict: Verdict, body: String, skipping: Set<String>) async throws -> SubmitResult {
    if verdict == .requestChanges {
      throw ForgeError.unsupported("GitLab merge requests have no request-changes verdict here")
    }
    let base = "\(try project())/merge_requests/\(review.number)"
    var posted: [String] = []
    if !comments.isEmpty {
      guard let refs = review.diffRefs else {
        throw ForgeError.badResponse("merge request has no diff refs yet, reload it and try again")
      }
      let payloads = try comments.map { ["body": $0.body, "position": try Self.position($0, refs: refs)] as [String: Any] }
      for (draft, payload) in zip(comments, payloads) {
        do {
          _ = try await cli.api("\(base)/discussions", method: "POST", body: payload)
        } catch {
          throw ForgeError.partial(posted: posted, phases: [], message: "\(error)")
        }
        posted.append(draft.id)
      }
    }
    var phases: [String] = []
    do {
      switch verdict {
      case .approve:
        if !skipping.contains("approve") {
          _ = try await cli.api("\(base)/approve", method: "POST", body: ["sha": review.headSha])
        }
        phases.append("approve")
      case .revoke:
        if !skipping.contains("unapprove") {
          _ = try await cli.api("\(base)/unapprove", method: "POST", body: [String: Any]())
        }
        phases.append("unapprove")
      default:
        break
      }
      if !body.isEmpty {
        let phase = "summary:\(body)"
        if !skipping.contains(phase) {
          _ = try await cli.api("\(base)/notes", method: "POST", body: ["body": body])
        }
        phases.append(phase)
      }
    } catch {
      throw ForgeError.partial(posted: posted, phases: phases, message: "\(error)")
    }
    return SubmitResult(posted: posted, phases: phases)
  }

  private static func lineCode(_ path: String, _ end: LineEnd) -> String {
    let hash = Insecure.SHA1.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
    return "\(hash)_\(end.codeOld ?? end.oldLine ?? 0)_\(end.codeNew ?? end.newLine ?? 0)"
  }

  private static func lineFields(_ end: LineEnd) -> [String: Any] {
    var fields: [String: Any] = [:]
    if let line = end.oldLine { fields["old_line"] = line }
    if let line = end.newLine { fields["new_line"] = line }
    return fields
  }

  private static func rangeEnd(_ path: String, _ end: LineEnd) -> [String: Any] {
    var item = lineFields(end)
    item["line_code"] = lineCode(path, end)
    switch (end.oldLine, end.newLine) {
    case (nil, _): item["type"] = "new"
    case (_, nil): item["type"] = "old"
    default: item["type"] = NSNull()
    }
    return item
  }

  private static func position(_ draft: DraftComment, refs: DiffRefs) throws -> [String: Any] {
    guard draft.end.number != nil else {
      throw ForgeError.badResponse("comment on \(draft.path) has no line")
    }
    var position: [String: Any] = [
      "position_type": "text",
      "base_sha": refs.base,
      "start_sha": refs.start,
      "head_sha": refs.head,
      "old_path": draft.oldPath ?? draft.path,
      "new_path": draft.path,
    ].merging(lineFields(draft.end)) { $1 }
    if let start = draft.start, start != draft.end {
      guard start.number != nil else {
        throw ForgeError.badResponse("comment on \(draft.path) has no start line")
      }
      position["line_range"] = [
        "start": rangeEnd(draft.path, start),
        "end": rangeEnd(draft.path, draft.end),
      ]
    }
    return position
  }

  func reply(_ review: Review, thread: ReviewThread, body: String) async throws -> ReviewNote {
    let data = try await cli.api(
      "\(try project())/merge_requests/\(review.number)/discussions/\(thread.id)/notes",
      method: "POST",
      body: ["body": body]
    )
    let item = ForgeJSON.object(ForgeJSON.parse(data))
    let created = ForgeJSON.string(item["created_at"])
    return ReviewNote(
      id: ForgeJSON.string(item["id"]),
      author: ForgeJSON.string(ForgeJSON.object(item["author"])["username"]),
      body: ForgeJSON.string(item["body"]).isEmpty ? body : ForgeJSON.string(item["body"]),
      created: created.isEmpty ? ISO8601DateFormatter().string(from: Date()) : created
    )
  }

  func setResolved(_ review: Review, thread: ReviewThread, resolved: Bool) async throws {
    _ = try await cli.api(
      "\(try project())/merge_requests/\(review.number)/discussions/\(thread.id)",
      method: "PUT",
      body: ["resolved": resolved]
    )
  }
}

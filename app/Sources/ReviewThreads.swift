import Foundation

struct RemoteThreadItem: Equatable, Sendable {
  let thread: ReviewThread
  var outdated: Bool
  var expanded: Bool
  var more: Set<String> = []
  var busy: Bool
  var error: String?
  var readOnly = false

  var collapsed: Bool {
    thread.resolved && !expanded
  }
}

struct ReplyItem: Equatable, Sendable {
  let threadId: String
  var sending: Bool
  var error: String?
  var text = ""

  static func == (lhs: ReplyItem, rhs: ReplyItem) -> Bool {
    lhs.threadId == rhs.threadId && lhs.sending == rhs.sending && lhs.error == rhs.error
  }
}

@MainActor
@Observable
final class ReviewDiscussions {
  private(set) var threads: [ReviewThread] = []
  private(set) var loaded = false
  private(set) var failure: String?
  private(set) var expanded: Set<String> = []
  private(set) var more: Set<String> = []
  private(set) var replies: [String: ReplyItem] = [:]
  private(set) var busy: Set<String> = []
  private(set) var errors: [String: String] = [:]

  @ObservationIgnored private var loading = false
  @ObservationIgnored private var pending = false
  @ObservationIgnored private var rendering = false
  @ObservationIgnored private var epoch = 0
  @ObservationIgnored private var applied = 0
  @ObservationIgnored private var typed: [String: String] = [:]

  private static let renderTries = 250

  var settled: Bool {
    (loaded || failure != nil) && !loading && !rendering
  }

  var general: [ReviewThread] {
    threads.enumerated()
      .filter { $0.element.position == nil }
      .sorted { ($0.element.notes.first?.created ?? "", $0.offset) < ($1.element.notes.first?.created ?? "", $1.offset) }
      .map(\.element)
  }

  func outside(_ paths: Set<String>) -> [ReviewThread] {
    threads.filter { thread in
      guard let position = thread.position else { return false }
      return !paths.contains(position.path)
    }
  }

  func items(for path: String) -> [RemoteThreadItem] {
    threads.compactMap { thread in
      guard thread.position?.path == path else { return nil }
      return RemoteThreadItem(
        thread: thread,
        outdated: thread.position?.outdated == true,
        expanded: expanded.contains(thread.id),
        more: more.intersection(thread.notes.map(\.id)),
        busy: busy.contains(thread.id),
        error: errors[thread.id]
      )
    }
  }

  func replies(for path: String) -> [String: ReplyItem] {
    var result: [String: ReplyItem] = [:]
    for (id, item) in replies where threads.contains(where: { $0.id == id && $0.position?.path == path }) {
      var shown = item
      if let text = typed[id] {
        shown.text = text
      }
      result[id] = shown
    }
    return result
  }

  func reset(keepingState: Bool = false) {
    epoch += 1
    loading = false
    pending = false
    rendering = false
    threads = []
    loaded = false
    failure = nil
    busy = []
    errors = [:]
    guard !keepingState else { return }
    expanded = []
    more = []
    replies = [:]
    typed = [:]
  }

  func load(_ forge: any Forge, _ review: Review, wait: Bool) async -> Bool {
    if wait, rendering {
      let waiting = epoch
      var tries = 0
      while rendering, epoch == waiting, tries < Self.renderTries {
        try? await Task.sleep(for: .milliseconds(20))
        tries += 1
      }
      guard epoch == waiting else { return false }
    }
    if loading {
      guard wait else { return false }
      pending = true
      let start = epoch
      while loading, epoch == start {
        try? await Task.sleep(for: .milliseconds(20))
      }
      return failure == nil
    }
    loading = true
    let start = epoch
    var fresh: [ReviewThread]?
    repeat {
      pending = false
      var found: [ReviewThread]?
      var problem: String?
      do {
        found = try await forge.discussions(review)
      } catch {
        problem = "\(error)"
      }
      guard start == epoch else { return false }
      if let found {
        apply(found)
        fresh = found
      } else {
        failure = problem
        report("review-threads failed reason=\(problem ?? "")")
      }
    } while pending
    loading = false
    if let fresh, !rendering {
      rendering = true
      var current = fresh
      while true {
        let seen = applied
        let rendered = await forge.render(current)
        guard start == epoch else { return false }
        merge(rendered)
        guard applied != seen else { break }
        current = threads
      }
      rendering = false
    }
    return failure == nil
  }

  func toggle(_ id: String) {
    if expanded.contains(id) {
      expanded.remove(id)
    } else {
      expanded.insert(id)
    }
  }

  func toggleMore(_ id: String) {
    if more.contains(id) {
      more.remove(id)
    } else {
      more.insert(id)
    }
  }

  func openReply(_ id: String) {
    expanded.insert(id)
    typed[id] = nil
    replies[id] = ReplyItem(threadId: id, sending: false, error: nil)
  }

  func closeReply(_ id: String) {
    typed[id] = nil
    replies[id] = nil
  }

  func type(_ id: String, _ text: String) {
    guard replies[id] != nil else { return }
    typed[id] = text
  }

  func sending(_ id: String, _ text: String) {
    typed[id] = text
    replies[id]?.text = text
    replies[id]?.sending = true
    replies[id]?.error = nil
  }

  func failReply(_ id: String, _ message: String) {
    replies[id]?.sending = false
    replies[id]?.error = message
  }

  func append(_ note: ReviewNote, to id: String) {
    threads = threads.map { thread in
      guard thread.id == id else { return thread }
      return ReviewThread(
        id: thread.id,
        resolvable: thread.resolvable,
        resolved: thread.resolved,
        notes: thread.notes + [note],
        position: thread.position
      )
    }
  }

  func working(_ id: String) {
    busy.insert(id)
    errors[id] = nil
  }

  func finish(_ id: String, resolved: Bool?, error: String?) {
    busy.remove(id)
    errors[id] = error
    guard let resolved else { return }
    threads = threads.map { thread in
      guard thread.id == id else { return thread }
      return ReviewThread(
        id: thread.id,
        resolvable: thread.resolvable,
        resolved: resolved,
        notes: thread.notes,
        position: thread.position
      )
    }
    if resolved {
      expanded.remove(id)
    } else {
      expanded.insert(id)
    }
  }

  private func merge(_ rendered: [ReviewThread]) {
    var html: [String: (updated: String, html: String)] = [:]
    for note in rendered.flatMap(\.notes) {
      if let text = note.html {
        html[note.id] = (note.updated, text)
      }
    }
    guard !html.isEmpty else { return }
    let next = threads.map { thread in
      ReviewThread(
        id: thread.id,
        resolvable: thread.resolvable,
        resolved: thread.resolved,
        notes: thread.notes.map { note in
          var shown = note
          if shown.html == nil, let found = html[note.id], found.updated == note.updated {
            shown.html = found.html
          }
          return shown
        },
        position: thread.position
      )
    }
    if next != threads {
      threads = next
    }
  }

  private func apply(_ next: [ReviewThread]) {
    applied += 1
    threads = next
    loaded = true
    failure = nil
    let ids = Set(next.map(\.id))
    expanded = expanded.intersection(ids)
    more = more.intersection(next.flatMap { $0.notes.map(\.id) })
    replies = replies.filter { ids.contains($0.key) }
    typed = typed.filter { ids.contains($0.key) }
    busy = busy.intersection(ids)
    errors = errors.filter { ids.contains($0.key) }
    let inline = next.filter { $0.position != nil }.count
    let outdated = next.filter { $0.position?.outdated == true }.count
    report("review-threads count=\(next.count) inline=\(inline) general=\(next.count - inline) outdated=\(outdated)")
  }
}

struct ReviewDivergence: Equatable, Sendable {
  let ahead: Int
  let behind: Int
  let missing: Bool
}

struct SubmitPlan: Equatable, Sendable {
  var comments: [DraftComment] = []
  var unplaced: Set<UUID> = []
  var blocker: String?

  static let empty = SubmitPlan()
}

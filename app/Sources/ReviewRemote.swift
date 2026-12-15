import Foundation

enum ReviewLookup: Equatable {
  case idle
  case loading
  case none
  case unavailable(String)
  case signIn(String)
  case offerToken(String)
  case noAccess(NoAccess)
  case found(Review)
}

struct VerdictOption: Equatable {
  let verdict: Verdict
  let title: String
  let enabled: Bool
}

extension Verdict {
  static func named(_ name: String) -> Verdict? {
    switch name {
    case "approve": .approve
    case "request-changes", "requestChanges": .requestChanges
    case "comment": .comment
    case "revoke": .revoke
    default: nil
    }
  }
}

@MainActor
@Observable
final class ReviewRemote {
  private(set) var lookup = ReviewLookup.idle
  private(set) var viewer: Viewer?
  private(set) var signingIn = false
  private(set) var kind: ForgeKind?
  private(set) var accounts: [ForgeAccount] = []
  private(set) var account: ForgeAccount?
  private(set) var submitting = false
  var verdict = Verdict.comment
  var summary = ""
  var error: String?

  @ObservationIgnored private(set) var forge: (any Forge)?
  @ObservationIgnored private var remoteBranch = ""
  @ObservationIgnored private var phases: Set<String> = []
  @ObservationIgnored private var pinned: ForgeAccount?

  var review: Review? {
    if case .found(let review) = lookup { review } else { nil }
  }

  var own: Bool {
    guard let review, let viewer else { return false }
    return viewer.login == review.author
  }

  var options: [VerdictOption] {
    guard review != nil else { return [] }
    if kind == .gitlab {
      let approved = viewer?.approved == true
      var items = [
        VerdictOption(verdict: .approve, title: "Approve", enabled: !approved),
        VerdictOption(verdict: .comment, title: "Comment", enabled: true)
      ]
      if approved {
        items.append(VerdictOption(verdict: .revoke, title: "Revoke approval", enabled: true))
      }
      return items
    }
    return [
      VerdictOption(verdict: .approve, title: "Approve", enabled: !own),
      VerdictOption(verdict: .requestChanges, title: "Request changes", enabled: !own),
      VerdictOption(verdict: .comment, title: "Comment", enabled: true)
    ]
  }

  func reset() {
    lookup = .idle
    viewer = nil
    kind = nil
    accounts = []
    account = nil
    forge = nil
    remoteBranch = ""
    phases = []
    submitting = false
    signingIn = false
    verdict = .comment
    summary = ""
    error = nil
  }

  func find(path: String, branch: String) async {
    reset()
    lookup = .loading
    let name = branch.hasPrefix("origin/") ? String(branch.dropFirst(7)) : branch
    let remote = await Task.detached { try? branchRemote(repoPath: path, branch: name) }.value
    guard !Task.isCancelled else { return }
    guard let remote else {
      lookup = .none
      return
    }
    let folders = ForgeAccountStore.folders
    var preferred = pinned ?? ForgeAccountStore.remembered(repo: path)
    var retry = pinned == nil && preferred != nil
    pinned = nil
    while true {
      let detected = await ForgeFactory.detect(remote.info, folders: folders, preferred: preferred, sshToken: ForgeAccountStore.sshOptIn(repo: path))
      guard !Task.isCancelled else { return }
      switch detected {
      case .unavailable(let reason):
        lookup = .unavailable(reason)
        return
      case .signIn(let name):
        lookup = .signIn(name)
        return
      case .offerToken(let reason):
        lookup = .offerToken(reason)
        return
      case .noAccess(let missing):
        report("review-no-access tool=\(missing.tool) host=\(missing.host)")
        lookup = .noAccess(missing)
        return
      case .forge(let found, let candidates):
        let review: Review?
        remoteBranch = remote.branch
        do {
          review = try await found.findReview(branch: remote.branch)
        } catch {
          if retry, (error as? ForgeError)?.denied == true {
            preferred = nil
            retry = false
            continue
          }
          if case ForgeError.cloudflare(let name) = error {
            if !Task.isCancelled { lookup = .signIn(name) }
            return
          }
          if !Task.isCancelled, (error as? ForgeError)?.denied == true {
            let missing = NoAccess(tool: found.repo.account.tool, path: found.repo.path, host: found.repo.host)
            report("review-no-access tool=\(missing.tool) host=\(missing.host)")
            lookup = .noAccess(missing)
            return
          }
          if !Task.isCancelled {
            lookup = .unavailable(ForgeAccounts.unreachable(error) ? "\(found.repo.host) did not answer" : "\(error)")
          }
          return
        }
        guard !Task.isCancelled else { return }
        if candidates.count > 1 || found.repo.account.host != nil {
          ForgeAccountStore.remember(found.repo.account, repo: path)
        }
        accounts = candidates
        account = found.repo.account
        guard let review else {
          lookup = .none
          return
        }
        let who = await found.viewer(review)
        guard !Task.isCancelled else { return }
        forge = found
        kind = found.repo.kind
        viewer = who
        lookup = .found(review)
        report("review-found kind=\(found.repo.kind.rawValue) number=\(review.number) target=\(review.target) state=\(review.state)")
        return
      }
    }
  }

  func setSigningIn(_ value: Bool) {
    signingIn = value
  }

  func pin(_ next: ForgeAccount) {
    pinned = next
  }

  func refresh() async {
    guard let forge, let current = review, !remoteBranch.isEmpty else { return }
    guard let next = try? await forge.findReview(branch: remoteBranch), next.number == current.number else { return }
    guard !Task.isCancelled, self.review?.number == current.number else { return }
    if next != current {
      lookup = .found(next)
    }
  }

  func choose(_ next: Verdict) {
    guard options.contains(where: { $0.verdict == next && $0.enabled }) else { return }
    if next != verdict {
      phases = []
    }
    verdict = next
  }

  func clearPhases() {
    phases = []
  }

  func prepare() {
    if !options.contains(where: { $0.verdict == verdict && $0.enabled }) {
      verdict = .comment
    }
    let names = options.filter(\.enabled).map { $0.verdict.rawValue }
    report("review-verdicts available=\(names.joined(separator: ","))")
  }

  func canSend(comments: Int) -> Bool {
    guard !submitting else { return false }
    switch verdict {
    case .approve, .revoke: return true
    default: return comments > 0 || !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  func submit(_ comments: [DraftComment]) async -> [String] {
    guard let forge, let review else { return [] }
    submitting = true
    error = nil
    let sent = verdict
    var posted: [String] = []
    do {
      posted = try await forge.submitReview(
        review,
        comments: comments,
        verdict: sent,
        body: summary.trimmingCharacters(in: .whitespacesAndNewlines),
        skipping: phases
      ).posted
      phases = []
      summary = ""
      if let viewer, sent == .approve || sent == .revoke {
        self.viewer = Viewer(login: viewer.login, approved: sent == .approve)
      }
    } catch let failure as ForgeError {
      posted = failure.postedIds
      phases.formUnion(failure.donePhases)
      error = failure.description
    } catch {
      self.error = "\(error)"
    }
    submitting = false
    report("review-submit verdict=\(sent.rawValue) comments=\(comments.count) posted=\(posted.count)")
    return posted
  }
}

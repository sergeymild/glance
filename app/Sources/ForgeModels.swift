import Foundation

enum ForgeKind: String, Sendable {
  case github
  case gitlab
}

struct ForgeRepo: Sendable, Equatable {
  let kind: ForgeKind
  let host: String
  let path: String
  let account: ForgeAccount
}

struct DiffRefs: Sendable, Equatable {
  let base: String
  let start: String
  let head: String
}

struct Review: Sendable, Equatable {
  let number: Int
  let title: String
  let url: String
  let author: String
  let state: String
  let source: String
  let target: String
  let headSha: String
  let baseSha: String
  let diffRefs: DiffRefs?
}

enum DiffSide: String, Sendable {
  case old
  case new
}

struct ThreadPosition: Sendable, Equatable {
  let path: String
  let oldLine: Int?
  let newLine: Int?
  let side: DiffSide
  let outdated: Bool
}

struct ReviewNote: Sendable, Equatable {
  let id: String
  let author: String
  let body: String
  let created: String
  var updated = ""
  var html: String?
}

struct ReviewThread: Sendable, Equatable {
  let id: String
  let resolvable: Bool
  let resolved: Bool
  let notes: [ReviewNote]
  let position: ThreadPosition?
}

struct LineEnd: Sendable, Equatable {
  let oldLine: Int?
  let newLine: Int?
  var codeOld: Int?
  var codeNew: Int?

  var number: Int? {
    newLine ?? oldLine
  }

  var side: DiffSide {
    newLine == nil ? .old : .new
  }
}

struct DraftComment: Sendable, Equatable {
  let id: String
  let path: String
  let oldPath: String?
  let start: LineEnd?
  let end: LineEnd
  let body: String
}

struct SubmitResult: Sendable, Equatable {
  let posted: [String]
  var phases: [String] = []
}

enum Verdict: String, Sendable {
  case approve
  case requestChanges
  case comment
  case revoke
}

struct Viewer: Sendable, Equatable {
  let login: String
  let approved: Bool
}

enum ForgeError: Error, Sendable, CustomStringConvertible {
  case api(String)
  case unsupported(String)
  case badResponse(String)
  case partial(posted: [String], phases: [String], message: String)
  case cloudflare(String)

  var postedIds: [String] {
    if case .partial(let posted, _, _) = self { return posted }
    return []
  }

  var donePhases: [String] {
    if case .partial(_, let phases, _) = self { return phases }
    return []
  }

  var description: String {
    switch self {
    case .api(let message), .unsupported(let message), .badResponse(let message), .partial(_, _, let message): message
    case .cloudflare(let host): "\(host) is behind Cloudflare Access"
    }
  }
}

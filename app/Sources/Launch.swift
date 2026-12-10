import Foundation

enum EditStep: Equatable {
  case editLine(Int)
  case doubleClickLine(Int)
  case toggleEdit
  case find(String)
  case findNext
  case findPrevious
  case checkHighlight
  case checkGutter
  case select(String)
  case selectLines(String)
  case toggleComment
  case findKey
  case type(String)
  case escape
  case undo
  case redo
  case save
  case switchFile(String)
  case quitAfter
  case closeWindow
  case pull
  case fetch
  case checkout(String)
  case switchTab(String)
  case setFilter(String)
  case answer(String)
  case waitMs(Int)
  case externalWrite(String)
  case externalDelete(String)
  case capture
  case toggleFullFile
  case openInEditor
  case openRepo(String)

  var name: String {
    switch self {
    case .editLine: "edit-line"
    case .doubleClickLine: "double-click-line"
    case .toggleEdit: "toggle-edit"
    case .find: "find"
    case .findNext: "find-next"
    case .findPrevious: "find-previous"
    case .checkHighlight: "check-highlight"
    case .checkGutter: "check-gutter"
    case .select: "select"
    case .selectLines: "select-lines"
    case .toggleComment: "toggle-comment"
    case .findKey: "find-key"
    case .type: "type"
    case .escape: "escape"
    case .undo: "undo"
    case .redo: "redo"
    case .save: "save"
    case .switchFile: "switch-file"
    case .quitAfter: "quit-after"
    case .closeWindow: "close-window"
    case .pull: "pull"
    case .fetch: "fetch"
    case .checkout: "checkout"
    case .switchTab: "switch-tab"
    case .setFilter: "set-filter"
    case .answer: "answer"
    case .waitMs: "wait-ms"
    case .externalWrite: "external-write"
    case .externalDelete: "external-delete"
    case .capture: "capture"
    case .toggleFullFile: "toggle-full-file"
    case .openInEditor: "open-in-editor"
    case .openRepo: "open-repo"
    }
  }

  var detail: String {
    switch self {
    case .editLine(let line), .doubleClickLine(let line), .waitMs(let line): "\(line)"
    case .type(let text): text
    case .switchFile(let value), .find(let value), .select(let value), .selectLines(let value), .openRepo(let value), .checkout(let value), .switchTab(let value), .setFilter(let value), .answer(let value), .externalWrite(let value), .externalDelete(let value): value
    default: ""
    }
  }
}

struct LaunchArgs {
  var repo: String?
  var commit: String?
  var file: String?
  var appearance: String?
  var supportDir: String?
  var desktopSupportDir: String?
  var repoSearch: String?
  var switchRepo: String?
  var showRepoPicker = false
  var showBranches = false
  var showWorktrees = false
  var showModules = false
  var showFilter = false
  var filter: StatusFilter = []
  var allowFetch = false
  var dumpMenu = false
  var snapshot: String?
  var dumpAx: String?
  var checkout: String?
  var syncOp: SyncOp?
  var theme: String?
  var themeSwitch: String?
  var tab: RepoTab?
  var expand = 0
  var collapse: String?
  var fullFile = false
  var steps: [EditStep] = []
  var typeGapMs = 0
  var parseError: String?

  static let current = parse(CommandLine.arguments)

  var quiet: Bool {
    supportDir != nil
  }

  var fetchAllowed: Bool {
    supportDir == nil || allowFetch
  }

  static func parse(_ args: [String]) -> LaunchArgs {
    var result = LaunchArgs()
    var checkoutAt: Int?
    var i = 1
    while i < args.count {
      let next = i + 1 < args.count ? args[i + 1] : nil
      let value = next.flatMap { $0.hasPrefix("--") ? nil : $0 }
      switch args[i] {
      case "--repo":
        result.repo = value.map { ($0 as NSString).expandingTildeInPath }
      case "--commit":
        result.commit = value
      case "--file":
        result.file = value
      case "--appearance":
        result.appearance = value
      case "--support-dir":
        result.supportDir = value.map { ($0 as NSString).expandingTildeInPath }
      case "--desktop-support-dir":
        result.desktopSupportDir = value.map { ($0 as NSString).expandingTildeInPath }
      case "--switch-repo":
        result.switchRepo = value.map { ($0 as NSString).expandingTildeInPath }
      case "--tab":
        result.tab = value.flatMap(RepoTab.init(rawValue:))
      case "--collapse":
        result.collapse = value
      case "--snapshot":
        result.snapshot = value.map { ($0 as NSString).expandingTildeInPath }
      case "--dump-ax":
        result.dumpAx = value.map { ($0 as NSString).expandingTildeInPath }
      case "--repo-search":
        result.repoSearch = value
      case "--theme":
        result.theme = value
      case "--theme-switch":
        result.themeSwitch = value
      case "--checkout":
        result.checkout = value
        checkoutAt = result.steps.count
      case "--filter":
        result.filter = Set((value ?? "").split(separator: ",").compactMap { StatusKind.named(String($0)) })
      case "--sync-op":
        result.syncOp = value.flatMap(SyncOp.init(rawValue:))
      case "--expand":
        result.expand = value.flatMap { Int($0) } ?? 0
      case "--edit-line", "--double-click-line":
        guard let line = value.flatMap({ Int($0) }), line > 0 else {
          result.parseError = "\(args[i]) needs a positive line number"
          return result
        }
        result.steps.append(args[i] == "--edit-line" ? .editLine(line) : .doubleClickLine(line))
      case "--type-gap-ms":
        guard let ms = value.flatMap({ Int($0) }), ms >= 0 else {
          result.parseError = "--type-gap-ms needs a number"
          return result
        }
        result.typeGapMs = ms
      case "--type":
        guard let value else {
          result.parseError = "--type needs a text that does not start with --"
          return result
        }
        result.steps.append(.type(value))
      case "--switch-file", "--open-repo":
        guard let value else {
          result.parseError = "\(args[i]) needs a path"
          return result
        }
        result.steps.append(args[i] == "--switch-file" ? .switchFile(value) : .openRepo(value))
      case "--wait-ms":
        guard let ms = value.flatMap({ Int($0) }), ms >= 0 else {
          result.parseError = "--wait-ms needs a number"
          return result
        }
        result.steps.append(.waitMs(ms))
      case "--external-write", "--external-delete":
        guard let value else {
          result.parseError = "\(args[i]) needs a path"
          return result
        }
        result.steps.append(args[i] == "--external-write" ? .externalWrite(value) : .externalDelete(value))
      case "--capture":
        result.steps.append(.capture)
        i += 1
        continue
      case "--switch-tab", "--set-filter", "--answer", "--find", "--select", "--select-lines":
        guard let value else {
          result.parseError = "\(args[i]) needs a value"
          return result
        }
        switch args[i] {
        case "--switch-tab": result.steps.append(.switchTab(value))
        case "--set-filter": result.steps.append(.setFilter(value))
        case "--find": result.steps.append(.find(value))
        case "--select": result.steps.append(.select(value))
        case "--select-lines": result.steps.append(.selectLines(value))
        default: result.steps.append(.answer(value))
        }
      case "--escape":
        result.steps.append(.escape)
        i += 1
        continue
      case "--toggle-edit", "--find-next", "--find-previous", "--check-highlight", "--check-gutter", "--toggle-comment", "--find-key":
        let steps: [String: EditStep] = [
          "--toggle-edit": .toggleEdit,
          "--find-next": .findNext,
          "--find-previous": .findPrevious,
          "--check-highlight": .checkHighlight,
          "--check-gutter": .checkGutter,
          "--toggle-comment": .toggleComment,
          "--find-key": .findKey
        ]
        if let step = steps[args[i]] {
          result.steps.append(step)
        }
        i += 1
        continue
      case "--undo", "--redo":
        result.steps.append(args[i] == "--undo" ? .undo : .redo)
        i += 1
        continue
      case "--save":
        result.steps.append(.save)
        i += 1
        continue
      case "--toggle-full-file":
        result.steps.append(.toggleFullFile)
        i += 1
        continue
      case "--open-in-editor":
        result.steps.append(.openInEditor)
        i += 1
        continue
      case "--quit-after":
        result.steps.append(.quitAfter)
        i += 1
        continue
      case "--close-window":
        result.steps.append(.closeWindow)
        i += 1
        continue
      case "--pull", "--fetch":
        result.steps.append(args[i] == "--pull" ? .pull : .fetch)
        i += 1
        continue
      case "--show-repo-picker":
        result.showRepoPicker = true
        i += 1
        continue
      case "--show-branches":
        result.showBranches = true
        i += 1
        continue
      case "--show-worktrees":
        result.showWorktrees = true
        i += 1
        continue
      case "--show-modules":
        result.showModules = true
        i += 1
        continue
      case "--show-filter":
        result.showFilter = true
        i += 1
        continue
      case "--allow-fetch":
        result.allowFetch = true
        i += 1
        continue
      case "--full-file":
        result.fullFile = true
        i += 1
        continue
      case "--dump-menu":
        result.dumpMenu = true
        i += 1
        continue
      default:
        i += 1
        continue
      }
      i += value == nil ? 1 : 2
    }
    if let checkoutAt, !result.steps.isEmpty {
      guard let name = result.checkout else {
        result.parseError = "--checkout needs a branch"
        return result
      }
      result.steps.insert(.checkout(name), at: checkoutAt)
      result.checkout = nil
    }
    return result
  }
}

enum Timing {
  static let processStart: Date = {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return Date() }
    let tv = info.kp_proc.p_un.__p_starttime
    return Date(timeIntervalSince1970: Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000)
  }()

  static func msSinceStart() -> Int {
    Int(Date().timeIntervalSince(processStart) * 1000)
  }

  static func preciseMs(since start: ContinuousClock.Instant) -> String {
    let d = ContinuousClock.now - start
    let ms = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    return String(format: "%.3f", ms)
  }

  static func ms(since start: ContinuousClock.Instant) -> Int {
    let d = ContinuousClock.now - start
    return Int(d.components.seconds * 1000) + Int(d.components.attoseconds / 1_000_000_000_000_000)
  }
}

private let logFile: FileHandle? = {
  let dir = LaunchArgs.current.supportDir.map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Glance")
  try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  let url = dir.appending(path: "glance.log")
  if !FileManager.default.fileExists(atPath: url.path) {
    FileManager.default.createFile(atPath: url.path, contents: nil)
  }
  let handle = try? FileHandle(forWritingTo: url)
  _ = try? handle?.seekToEnd()
  return handle
}()

func report(_ line: String) {
  print("glance: \(line)")
  fflush(stdout)
  let stamped = "\(Date().ISO8601Format()) glance: \(line)\n"
  logFile?.write(Data(stamped.utf8))
}

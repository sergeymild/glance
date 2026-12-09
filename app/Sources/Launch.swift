import Foundation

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

  static let current = parse(CommandLine.arguments)

  var fetchAllowed: Bool {
    supportDir == nil || allowFetch
  }

  static func parse(_ args: [String]) -> LaunchArgs {
    var result = LaunchArgs()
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
      case "--filter":
        result.filter = Set((value ?? "").split(separator: ",").compactMap { StatusKind.named(String($0)) })
      case "--sync-op":
        result.syncOp = value.flatMap(SyncOp.init(rawValue:))
      case "--expand":
        result.expand = value.flatMap { Int($0) } ?? 0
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

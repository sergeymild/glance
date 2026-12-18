import Foundation

enum EditStep: Equatable {
  case editLine(Int)
  case doubleClickLine(Int)
  case selectText(String)
  case selectCommit(String)
  case doubleClickText(String)
  case tripleClickText(String)
  case copySelection
  case toggleEdit
  case find(String)
  case findNext
  case findPrevious
  case checkHighlight
  case checkGutter
  case select(String)
  case selectLines(String)
  case toggleComment
  case toggleMarkdown
  case checkMenu
  case findKey
  case type(String)
  case escape
  case undo
  case redo
  case save
  case saveTwice(String)
  case dumpText(String)
  case dumpStyle(String)
  case dumpTable(String)
  case clickCell(String)
  case findType(String)
  case caretLine(Int)
  case burst(String)
  case switchFile(String)
  case quitAfter
  case closeWindow
  case closeAll
  case saveBg
  case target(String)
  case pull
  case fetch
  case checkout(String)
  case switchTab(String)
  case setFilter(String)
  case pressFilter(String)
  case answer(String)
  case waitMs(Int)
  case waitFile(String)
  case externalWrite(String)
  case externalDelete(String)
  case capture
  case captureTo(String)
  case activate
  case toggleFullFile
  case toggleCleanFile
  case nextChange
  case prevChange
  case pressNextChange
  case pressPrevChange
  case checkNav
  case checkView
  case focusDiff
  case scrollDiff(Int)
  case openInEditor
  case openRepo(String)
  case reviewSelect(String)
  case reviewComment(String, String)
  case reviewDeleteComment(Int)
  case reviewSetText(Int, String)
  case reviewGutter(String)
  case reviewEditComment(Int)
  case reviewType(String)
  case reviewPress(String)
  case reviewBranch(String)
  case reviewAccount(String)
  case reviewSubmit(String)
  case reviewSummary(String)
  case reviewMark
  case reviewReply(Int, String)
  case reviewResolve(Int)
  case reviewUnresolve(Int)
  case reviewReload
  case reviewScrollPanel
  case reviewAddAccountFolder(String)
  case reviewRemoveAccountFolder(String)
  case reviewFetched
  case reviewRunAgent(String, Bool)
  case reviewCancelAgent
  case reviewDismissFinding(Int)
  case reviewFindingToComment(Int)
  case reviewFix(Int)
  case reviewSelectFinding(Int)
  case reviewApplyFixes
  case resizeWindow(Int)
  case reviewReturn
  case reviewWaitFound
  case reviewWaitReadOnly
  case reviewSubmitSend
  case reviewWaitFilter
  case reviewWaitThreads
  case reportMemory
  case clickTask(Int)
  case clickLink(Int)
  case editor(String)

  var name: String {
    switch self {
    case .editLine: "edit-line"
    case .doubleClickLine: "double-click-line"
    case .selectText: "select-text"
    case .selectCommit: "select-commit"
    case .doubleClickText: "double-click-text"
    case .tripleClickText: "triple-click-text"
    case .copySelection: "copy-selection"
    case .toggleEdit: "toggle-edit"
    case .find: "find"
    case .findNext: "find-next"
    case .findPrevious: "find-previous"
    case .checkHighlight: "check-highlight"
    case .checkGutter: "check-gutter"
    case .select: "select"
    case .selectLines: "select-lines"
    case .toggleComment: "toggle-comment"
    case .toggleMarkdown: "toggle-markdown"
    case .checkMenu: "check-menu"
    case .findKey: "find-key"
    case .type: "type"
    case .escape: "escape"
    case .undo: "undo"
    case .redo: "redo"
    case .save: "save"
    case .saveTwice: "save-twice"
    case .dumpText: "dump-text"
    case .dumpStyle: "dump-style"
    case .dumpTable: "dump-table"
    case .clickCell: "click-cell"
    case .findType: "find-type"
    case .caretLine: "caret-line"
    case .burst: "burst"
    case .switchFile: "switch-file"
    case .quitAfter: "quit-after"
    case .closeWindow: "close-window"
    case .closeAll: "close-all"
    case .saveBg: "save-bg"
    case .target: "target"
    case .pull: "pull"
    case .fetch: "fetch"
    case .checkout: "checkout"
    case .switchTab: "switch-tab"
    case .setFilter: "set-filter"
    case .pressFilter: "press-filter"
    case .answer: "answer"
    case .waitMs: "wait-ms"
    case .waitFile: "wait-file"
    case .externalWrite: "external-write"
    case .externalDelete: "external-delete"
    case .capture: "capture"
    case .captureTo: "capture-to"
    case .activate: "activate"
    case .toggleFullFile: "toggle-full-file"
    case .toggleCleanFile: "toggle-clean-file"
    case .nextChange: "next-change"
    case .prevChange: "prev-change"
    case .pressNextChange: "press-next-change"
    case .pressPrevChange: "press-prev-change"
    case .checkNav: "check-nav"
    case .checkView: "check-view"
    case .focusDiff: "focus-diff"
    case .scrollDiff: "scroll-diff"
    case .openInEditor: "open-in-editor"
    case .editor: "editor"
    case .openRepo: "open-repo"
    case .reviewSelect: "review-select"
    case .reviewComment: "review-comment"
    case .reviewDeleteComment: "review-delete-comment"
    case .reviewSetText: "review-set-text"
    case .reviewGutter: "review-gutter"
    case .reviewEditComment: "review-edit-comment"
    case .reviewType: "review-type"
    case .reviewPress: "review-press"
    case .reviewBranch: "review-set-branch"
    case .reviewAccount: "review-account"
    case .reviewSubmit: "review-submit"
    case .reviewSummary: "review-summary"
    case .reviewMark: "review-mark"
    case .reviewReply: "review-reply"
    case .reviewResolve: "review-resolve"
    case .reviewUnresolve: "review-unresolve"
    case .reviewReload: "review-reload"
    case .reviewScrollPanel: "review-scroll-panel-bottom"
    case .reviewAddAccountFolder: "review-add-account-folder"
    case .reviewRemoveAccountFolder: "review-remove-account-folder"
    case .reviewFetched: "review-fetched"
    case .reviewRunAgent: "review-run-agent"
    case .reviewCancelAgent: "review-cancel-agent"
    case .reviewDismissFinding: "review-dismiss-finding"
    case .reviewFindingToComment: "review-finding-to-comment"
    case .reviewFix: "review-fix"
    case .reviewSelectFinding: "review-select-finding"
    case .reviewApplyFixes: "review-apply-fixes"
    case .resizeWindow: "resize-window"
    case .reviewReturn: "review-return"
    case .reviewWaitFound: "review-wait-found"
    case .reviewWaitReadOnly: "review-wait-read-only"
    case .reviewSubmitSend: "review-submit-send"
    case .reviewWaitFilter: "review-wait-filter"
    case .reviewWaitThreads: "review-wait-threads"
    case .reportMemory: "report-memory"
    case .clickTask: "click-task"
    case .clickLink: "click-link"
    }
  }

  var detail: String {
    switch self {
    case .editLine(let line), .caretLine(let line), .doubleClickLine(let line), .waitMs(let line), .clickTask(let line), .clickLink(let line), .reviewDeleteComment(let line), .reviewEditComment(let line), .reviewResolve(let line), .reviewUnresolve(let line), .reviewDismissFinding(let line), .reviewFindingToComment(let line), .reviewFix(let line), .reviewSelectFinding(let line), .resizeWindow(let line), .scrollDiff(let line): "\(line)"
    case .reviewReply(let index, let text), .reviewSetText(let index, let text): "\(index) \(text)"
    case .reviewComment(let spec, let text): "\(spec) \(text)"
    case .type(let text): text
    case .switchFile(let value), .selectText(let value), .selectCommit(let value), .doubleClickText(let value), .tripleClickText(let value), .find(let value), .select(let value), .selectLines(let value), .openRepo(let value), .reviewSelect(let value), .reviewRunAgent(let value, _), .reviewGutter(let value), .reviewType(let value), .reviewPress(let value), .reviewBranch(let value), .reviewAccount(let value), .reviewAddAccountFolder(let value), .reviewRemoveAccountFolder(let value), .reviewSubmit(let value), .waitFile(let value), .reviewSummary(let value), .checkout(let value), .switchTab(let value), .setFilter(let value), .pressFilter(let value), .captureTo(let value), .answer(let value), .externalWrite(let value), .externalDelete(let value), .saveTwice(let value), .dumpText(let value), .dumpStyle(let value), .dumpTable(let value), .clickCell(let value), .findType(let value), .burst(let value), .target(let value), .editor(let value): value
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
  var reviewBranch: String?
  var reviewBase: String?
  var reviewAgentLevel: ReviewLevel?
  var reviewAgentMode: ReviewAgentMode?
  var reviewThreadsIntervalMs = 180_000
  var reviewAgentNoWait = false
  var expand = 0
  var collapse: String?
  var fullFile = false
  var cleanFile = false
  var failCleanFill = false
  var edits: [String] = []
  var markdownPlain = false
  var editAnySize = false
  var steps: [EditStep] = []
  var typeGapMs = 0
  var logOpenExternal = false
  var fakeEditors: Set<String>?
  var fakeEditorsDir: String?
  var editorScanDelayMs = 0
  var fakeRunningEditors: Set<String>?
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
      case "--review-branch":
        result.reviewBranch = value
      case "--review-base":
        result.reviewBase = value
      case "--review-agent-level":
        guard let level = value.flatMap(ReviewLevel.init(rawValue:)) else {
          result.parseError = "--review-agent-level needs low, medium, high or max"
          return result
        }
        result.reviewAgentLevel = level
      case "--review-agent-mode":
        guard let mode = value.flatMap(ReviewAgentMode.init(rawValue:)) else {
          result.parseError = "--review-agent-mode needs fix or comments"
          return result
        }
        result.reviewAgentMode = mode
      case "--review-run-agent":
        guard let value else {
          result.parseError = "--review-run-agent needs claude or codex"
          return result
        }
        result.steps.append(.reviewRunAgent(value, !args.contains("--review-cancel-agent") && !args.contains("--review-agent-nowait")))
        i += 2
        continue
      case "--review-agent-nowait":
        result.reviewAgentNoWait = true
        i += 1
        continue
      case "--review-cancel-agent":
        result.steps.append(.reviewCancelAgent)
        i += 1
        continue
      case "--review-dismiss-finding", "--review-finding-to-comment", "--review-fix", "--review-select-finding":
        guard let index = value.flatMap({ Int($0) }), index >= 0 else {
          result.parseError = "\(args[i]) needs an index"
          return result
        }
        switch args[i] {
        case "--review-dismiss-finding": result.steps.append(.reviewDismissFinding(index))
        case "--review-fix": result.steps.append(.reviewFix(index))
        case "--review-select-finding": result.steps.append(.reviewSelectFinding(index))
        default: result.steps.append(.reviewFindingToComment(index))
        }
        i += 2
        continue
      case "--review-apply-fixes":
        result.steps.append(.reviewApplyFixes)
        i += 1
        continue
      case "--review-threads-interval-ms":
        guard let ms = value.flatMap({ Int($0) }), ms > 0 else {
          result.parseError = "--review-threads-interval-ms needs a positive number"
          return result
        }
        result.reviewThreadsIntervalMs = ms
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
      case "--edit":
        guard let value else {
          result.parseError = "--edit needs a path"
          return result
        }
        result.edits.append(value)
      case "--select-text", "--double-click-text", "--triple-click-text":
        guard let value else {
          result.parseError = "\(args[i]) needs <line>:<col>[-<line>:<col>]"
          return result
        }
        switch args[i] {
        case "--select-text": result.steps.append(.selectText(value))
        case "--double-click-text": result.steps.append(.doubleClickText(value))
        default: result.steps.append(.tripleClickText(value))
        }
        i += 2
        continue
      case "--select-commit":
        guard let value else {
          result.parseError = "--select-commit needs a commit id"
          return result
        }
        result.steps.append(.selectCommit(value))
        i += 2
        continue
      case "--copy-selection":
        result.steps.append(.copySelection)
        i += 1
        continue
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
      case "--wait-file":
        guard let value else {
          result.parseError = "--wait-file needs a path"
          return result
        }
        result.steps.append(.waitFile(value))
      case "--wait-ms":
        guard let ms = value.flatMap({ Int($0) }), ms >= 0 else {
          result.parseError = "--wait-ms needs a number"
          return result
        }
        result.steps.append(.waitMs(ms))
      case "--review-return":
        result.steps.append(.reviewReturn)
        i += 1
        continue
      case "--review-wait-found":
        result.steps.append(.reviewWaitFound)
        i += 1
        continue
      case "--review-wait-read-only":
        result.steps.append(.reviewWaitReadOnly)
        i += 1
        continue
      case "--review-submit-send":
        result.steps.append(.reviewSubmitSend)
        i += 1
        continue
      case "--review-wait-filter":
        result.steps.append(.reviewWaitFilter)
        i += 1
        continue
      case "--review-wait-threads":
        result.steps.append(.reviewWaitThreads)
        i += 1
        continue
      case "--resize-window":
        guard let delta = value.flatMap({ Int($0) }) else {
          result.parseError = "--resize-window needs a width change in points"
          return result
        }
        result.steps.append(.resizeWindow(delta))
      case "--external-write", "--external-delete":
        guard let value else {
          result.parseError = "\(args[i]) needs a path"
          return result
        }
        result.steps.append(args[i] == "--external-write" ? .externalWrite(value) : .externalDelete(value))
      case "--review-comment":
        guard let value, i + 2 < args.count else {
          result.parseError = "--review-comment needs <path>:<line>[-<line>][:old] and a text"
          return result
        }
        result.steps.append(.reviewComment(value, args[i + 2]))
        i += 3
        continue
      case "--review-delete-comment", "--review-edit-comment":
        guard let index = value.flatMap({ Int($0) }), index >= 0 else {
          result.parseError = "\(args[i]) needs an index"
          return result
        }
        result.steps.append(args[i] == "--review-edit-comment" ? .reviewEditComment(index) : .reviewDeleteComment(index))
        i += 2
        continue
      case "--review-gutter", "--review-type", "--review-press", "--review-set-branch", "--review-account", "--review-submit", "--review-summary", "--review-add-account-folder", "--review-remove-account-folder":
        guard let value else {
          result.parseError = "\(args[i]) needs a value"
          return result
        }
        switch args[i] {
        case "--review-gutter": result.steps.append(.reviewGutter(value))
        case "--review-type": result.steps.append(.reviewType(value))
        case "--review-submit": result.steps.append(.reviewSubmit(value))
        case "--review-summary": result.steps.append(.reviewSummary(value))
        case "--review-account": result.steps.append(.reviewAccount(value))
        case "--review-add-account-folder": result.steps.append(.reviewAddAccountFolder(value))
        case "--review-remove-account-folder": result.steps.append(.reviewRemoveAccountFolder(value))
        case "--review-set-branch": result.steps.append(.reviewBranch(value))
        default: result.steps.append(.reviewPress(value))
        }
        i += 2
        continue
      case "--review-scroll-panel-bottom":
        result.steps.append(.reviewScrollPanel)
        i += 1
        continue
      case "--review-mark":
        result.steps.append(.reviewMark)
        i += 1
        continue
      case "--review-reload", "--review-fetched":
        result.steps.append(args[i] == "--review-reload" ? .reviewReload : .reviewFetched)
        i += 1
        continue
      case "--review-set-text":
        guard let index = value.flatMap({ Int($0) }), index >= 0, i + 2 < args.count else {
          result.parseError = "--review-set-text needs a draft index and a text"
          return result
        }
        result.steps.append(.reviewSetText(index, args[i + 2]))
        i += 3
        continue
      case "--review-reply":
        guard let index = value.flatMap({ Int($0) }), index >= 0, i + 2 < args.count else {
          result.parseError = "--review-reply needs a thread index and a text"
          return result
        }
        result.steps.append(.reviewReply(index, args[i + 2]))
        i += 3
        continue
      case "--review-resolve", "--review-unresolve":
        guard let index = value.flatMap({ Int($0) }), index >= 0 else {
          result.parseError = "\(args[i]) needs a thread index"
          return result
        }
        result.steps.append(args[i] == "--review-resolve" ? .reviewResolve(index) : .reviewUnresolve(index))
        i += 2
        continue
      case "--capture":
        result.steps.append(.capture)
        i += 1
        continue
      case "--target":
        guard let value else {
          result.parseError = "--target needs a file name"
          return result
        }
        result.steps.append(.target(value))
      case "--switch-tab", "--set-filter", "--press-filter", "--capture-to", "--answer", "--find", "--select", "--select-lines", "--review-select":
        guard let value else {
          result.parseError = "\(args[i]) needs a value"
          return result
        }
        switch args[i] {
        case "--switch-tab": result.steps.append(.switchTab(value))
        case "--set-filter": result.steps.append(.setFilter(value))
        case "--press-filter": result.steps.append(.pressFilter(value))
        case "--capture-to": result.steps.append(.captureTo(value))
        case "--find": result.steps.append(.find(value))
        case "--select": result.steps.append(.select(value))
        case "--select-lines": result.steps.append(.selectLines(value))
        case "--review-select": result.steps.append(.reviewSelect(value))
        default: result.steps.append(.answer(value))
        }
      case "--editor":
        guard let value else {
          result.parseError = "--editor needs menu, menu-now, click, click-now, pick:<key> or other:<path>"
          return result
        }
        result.steps.append(.editor(value))
      case "--escape":
        result.steps.append(.escape)
        i += 1
        continue
      case "--toggle-edit", "--find-next", "--find-previous", "--check-highlight", "--check-gutter", "--toggle-comment", "--toggle-markdown", "--check-menu", "--find-key":
        let steps: [String: EditStep] = [
          "--toggle-edit": .toggleEdit,
          "--find-next": .findNext,
          "--find-previous": .findPrevious,
          "--check-highlight": .checkHighlight,
          "--check-gutter": .checkGutter,
          "--toggle-comment": .toggleComment,
          "--toggle-markdown": .toggleMarkdown,
          "--check-menu": .checkMenu,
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
      case "--caret-line":
        guard let line = value.flatMap({ Int($0) }), line > 0 else {
          result.parseError = "--caret-line needs a positive line number"
          return result
        }
        result.steps.append(.caretLine(line))
      case "--save-twice", "--dump-text", "--dump-style", "--dump-table", "--click-cell", "--find-type", "--burst":
        guard let value else {
          result.parseError = "\(args[i]) needs a value"
          return result
        }
        switch args[i] {
        case "--save-twice": result.steps.append(.saveTwice(value))
        case "--dump-style": result.steps.append(.dumpStyle(value))
        case "--dump-table": result.steps.append(.dumpTable(value))
        case "--click-cell": result.steps.append(.clickCell(value))
        case "--find-type": result.steps.append(.findType(value))
        case "--burst": result.steps.append(.burst(value))
        default: result.steps.append(.dumpText(value))
        }
      case "--save":
        result.steps.append(.save)
        i += 1
        continue
      case "--activate":
        result.steps.append(.activate)
        i += 1
        continue
      case "--toggle-full-file":
        result.steps.append(.toggleFullFile)
        i += 1
        continue
      case "--toggle-clean-file":
        result.steps.append(.toggleCleanFile)
        i += 1
        continue
      case "--next-change", "--prev-change", "--press-next-change", "--press-prev-change", "--check-nav", "--check-view", "--focus-diff":
        let steps: [String: EditStep] = [
          "--next-change": .nextChange,
          "--prev-change": .prevChange,
          "--press-next-change": .pressNextChange,
          "--press-prev-change": .pressPrevChange,
          "--check-nav": .checkNav,
          "--check-view": .checkView,
          "--focus-diff": .focusDiff
        ]
        if let step = steps[args[i]] {
          result.steps.append(step)
        }
        i += 1
        continue
      case "--scroll-diff":
        guard let points = value.flatMap({ Int($0) }) else {
          result.parseError = "--scroll-diff needs a number of points"
          return result
        }
        result.steps.append(.scrollDiff(points))
      case "--open-in-editor":
        result.steps.append(.openInEditor)
        i += 1
        continue
      case "--quit-after":
        result.steps.append(.quitAfter)
        i += 1
        continue
      case "--close-all":
        result.steps.append(.closeAll)
        i += 1
        continue
      case "--save-bg":
        result.steps.append(.saveBg)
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
      case "--edit-any-size":
        result.editAnySize = true
        i += 1
        continue
      case "--markdown-plain":
        result.markdownPlain = true
        i += 1
        continue
      case "--report-memory":
        result.steps.append(.reportMemory)
        i += 1
        continue
      case "--click-task", "--click-link":
        guard let line = value.flatMap({ Int($0) }), line > 0 else {
          result.parseError = "\(args[i]) needs a line number"
          return result
        }
        result.steps.append(args[i] == "--click-task" ? .clickTask(line) : .clickLink(line))
      case "--full-file":
        result.fullFile = true
        i += 1
        continue
      case "--clean-file":
        result.cleanFile = true
        i += 1
        continue
      case "--fail-clean-fill":
        result.failCleanFill = true
        i += 1
        continue
      case "--dump-menu":
        result.dumpMenu = true
        i += 1
        continue
      case "--log-open-external":
        result.logOpenExternal = true
        i += 1
        continue
      case "--fake-editors":
        result.fakeEditors = value.map { Set($0.split(separator: ",").map(String.init)) }
      case "--fake-editors-dir":
        result.fakeEditorsDir = value
      case "--fake-running-editors":
        result.fakeRunningEditors = value.map { Set($0.split(separator: ",").map(String.init)) }
      case "--editor-scan-delay-ms":
        result.editorScanDelayMs = value.flatMap { Int($0) } ?? 0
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

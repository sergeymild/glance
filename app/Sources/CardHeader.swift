import AppKit

struct PillState: Equatable {
  var icon = ""
  var title = ""
  var detail = ""
  var secondary = false
  var spinning = false
  var chevron = true
  var open = false
  var enabled = true
  var tooltip = ""
  var label = ""
  var value: String?
}

@MainActor
final class PillButton: NSButton {
  enum Style {
    case choice
    case action
  }

  private let style: Style
  private let iconView = NSImageView()
  private let titleField = NSTextField(labelWithString: "")
  private let detailField = NSTextField(labelWithString: "")
  private let chevronView = NSImageView()
  private let spinner = NSProgressIndicator()
  private let stack = NSStackView()
  private let hoverLayer = CALayer()
  private var area: NSTrackingArea?
  private var hovering = false
  private var shown = PillState()

  init(id: String, style: Style) {
    self.style = style
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    title = ""
    isBordered = false
    bezelStyle = .regularSquare
    wantsLayer = true
    layer?.cornerRadius = Metrics.pillRadius
    layer?.addSublayer(hoverLayer)
    hoverLayer.cornerRadius = Metrics.pillRadius
    setAccessibilityIdentifier(id)
    cell?.setAccessibilityIdentifier(id)
    iconView.contentTintColor = style == .action ? Theme.text : Theme.muted
    iconView.setAccessibilityElement(false)
    chevronView.contentTintColor = Theme.muted
    chevronView.setAccessibilityElement(false)
    chevronView.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
    titleField.font = .systemFont(ofSize: 13, weight: .medium)
    titleField.lineBreakMode = .byTruncatingMiddle
    titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    titleField.setAccessibilityElement(false)
    detailField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    detailField.textColor = Theme.muted
    detailField.setAccessibilityElement(false)
    spinner.style = .spinning
    spinner.controlSize = .small
    spinner.isIndeterminate = true
    spinner.isDisplayedWhenStopped = false
    spinner.setAccessibilityElement(false)
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = 7
    stack.translatesAutoresizingMaskIntoConstraints = false
    for view in [iconView, spinner, titleField, detailField, chevronView] {
      stack.addArrangedSubview(view)
    }
    stack.setCustomSpacing(4, after: titleField)
    addSubview(stack)
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: Metrics.pillHeight),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.pillPadding),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.pillPadding),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      iconView.widthAnchor.constraint(equalToConstant: 16),
      spinner.widthAnchor.constraint(equalToConstant: 16),
      spinner.heightAnchor.constraint(equalToConstant: 16),
      titleField.widthAnchor.constraint(lessThanOrEqualToConstant: Metrics.pillTitleMax),
      chevronView.widthAnchor.constraint(equalToConstant: 12)
    ])
    setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    apply(PillState(icon: "circle", title: " "), force: true)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var intrinsicContentSize: NSSize {
    NSSize(width: stack.fittingSize.width + 2 * Metrics.pillPadding, height: Metrics.pillHeight)
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    !isHidden && frame.contains(point) ? self : nil
  }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    hoverLayer.frame = bounds
    CATransaction.commit()
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let area {
      removeTrackingArea(area)
    }
    let next = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
      owner: self
    )
    addTrackingArea(next)
    area = next
  }

  override func mouseEntered(with event: NSEvent) {
    guard shown.enabled else { return }
    hovering = true
    paint()
  }

  override func mouseExited(with event: NSEvent) {
    hovering = false
    paint()
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    paint()
  }

  func apply(_ next: PillState, force: Bool = false) {
    guard force || next != shown else { return }
    let wasSpinning = shown.spinning
    shown = next
    if next.icon == "git-branch" {
      iconView.image = OcticonRenderer.image(.gitBranch, size: 14)
    } else if !next.icon.isEmpty {
      iconView.image = NSImage(systemSymbolName: next.icon, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
    }
    iconView.isHidden = next.spinning || next.icon.isEmpty
    spinner.isHidden = !next.spinning
    if next.spinning, !wasSpinning {
      spinner.startAnimation(nil)
    } else if !next.spinning {
      spinner.stopAnimation(nil)
    }
    titleField.stringValue = next.title
    titleField.textColor = next.secondary ? Theme.muted : Theme.text
    titleField.font = .systemFont(ofSize: 13, weight: next.secondary ? .regular : .medium)
    detailField.stringValue = next.detail
    detailField.isHidden = next.detail.isEmpty
    chevronView.isHidden = !next.chevron
    isEnabled = next.enabled
    alphaValue = next.enabled ? 1 : 0.5
    toolTip = next.tooltip
    setAccessibilityLabel(next.label)
    setAccessibilityValue(next.value)
    cell?.setAccessibilityLabel(next.label)
    cell?.setAccessibilityValue(next.value)
    if !next.enabled {
      hovering = false
    }
    paint()
    invalidateIntrinsicContentSize()
  }

  private func paint() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      let open = shown.open
      switch style {
      case .choice:
        layer?.backgroundColor = open ? Theme.rowSelected.cgColor : NSColor.clear.cgColor
        layer?.borderWidth = open ? Metrics.cardBorder : 0
        layer?.borderColor = Theme.rowSelectedBorder.cgColor
      case .action:
        layer?.backgroundColor = Theme.field.cgColor
        layer?.borderWidth = 0
      }
      hoverLayer.backgroundColor = hovering && !open ? Theme.rowHover.cgColor : NSColor.clear.cgColor
      CATransaction.commit()
    }
  }
}

@MainActor
private final class PopoverSlot: NSObject, NSPopoverDelegate {
  private let popover = NSPopover()
  private let make: () -> NSViewController
  private let onClose: () -> Void

  init(make: @escaping () -> NSViewController, onClose: @escaping () -> Void) {
    self.make = make
    self.onClose = onClose
    super.init()
    popover.behavior = .transient
    popover.delegate = self
  }

  func sync(shown: Bool, anchor: NSView) {
    if shown, !popover.isShown {
      guard anchor.window != nil, !anchor.isHidden else {
        report("popover-show-skipped anchor=\(anchor.accessibilityIdentifier())")
        onClose()
        return
      }
      popover.contentViewController = make()
      popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
      if LaunchArgs.current.quiet {
        popover.contentViewController?.view.window?.level = MainWindowController.quietLevel
      }
      report("popover-show anchor=\(anchor.accessibilityIdentifier()) shown=\(popover.isShown)")
    } else if !shown, popover.isShown {
      popover.performClose(nil)
    }
  }

  func popoverDidClose(_ notification: Notification) {
    guard !popover.isShown else { return }
    onClose()
  }
}

struct SyncLook {
  var title: String
  var value: String
  var description: String
  var icon = "arrow.triangle.2.circlepath"
  var spinning = false
  var disabled = false
  var counts = false

  @MainActor
  init(git: GitModel, sync: SyncState, remote: String, now: Date) {
    let fetched = Self.lastFetched(sync, now: now)
    let busy = git.operation != nil
    if case .sync(let op) = git.operation {
      let title = switch op {
      case .fetch: "Fetching \(remote)…"
      case .pull: "Pulling \(remote)…"
      case .push: "Pushing to \(remote)…"
      }
      self.init(title: title, description: "Hang on…", spinning: true, disabled: true)
    } else if sync.unborn {
      self.init(title: "Fetch", value: "Fetch \(remote)", description: fetched, disabled: busy)
    } else if sync.detached {
      self.init(title: "Publish branch", description: "Cannot publish detached HEAD", icon: "square.and.arrow.up", disabled: true)
    } else if sync.upstream == nil {
      self.init(title: "Publish branch", description: "Publish this branch to the remote", icon: "square.and.arrow.up", disabled: busy)
    } else if sync.ahead == 0, sync.behind == 0 {
      self.init(title: "Fetch", value: "Fetch \(remote)", description: fetched, disabled: busy)
    } else if sync.behind > 0 {
      self.init(title: "Pull", value: "Pull \(remote)", description: fetched, icon: "arrow.down", disabled: busy, counts: true)
    } else {
      self.init(title: "Push", value: "Push \(remote)", description: fetched, icon: "arrow.up", disabled: busy, counts: true)
    }
  }

  private init(
    title: String,
    value: String? = nil,
    description: String,
    icon: String = "arrow.triangle.2.circlepath",
    spinning: Bool = false,
    disabled: Bool = false,
    counts: Bool = false
  ) {
    self.title = title
    self.value = value ?? title
    self.description = description
    self.icon = icon
    self.spinning = spinning
    self.disabled = disabled
    self.counts = counts
  }

  static func lastFetched(_ sync: SyncState, now: Date) -> String {
    guard let unix = sync.lastFetchUnix else { return "Never fetched" }
    let date = Date(timeIntervalSince1970: TimeInterval(unix))
    if now.timeIntervalSince(date) < 60 {
      return "Last fetched just now"
    }
    return "Last fetched \(RelativeTime.ago(unix, now: now))"
  }

  static func fetchedShort(_ sync: SyncState, now: Date) -> String {
    guard let unix = sync.lastFetchUnix else { return "Never fetched" }
    let date = Date(timeIntervalSince1970: TimeInterval(unix))
    if now.timeIntervalSince(date) < 60 {
      return "Fetched just now"
    }
    return "Fetched \(RelativeTime.ago(unix, now: now))"
  }
}

@MainActor
final class CardHeader: NSView {
  private let model: RepoModel
  private let repoPill = PillButton(id: "repos.button", style: .choice)
  private let modulePill = PillButton(id: "modules.button", style: .choice)
  private let worktreePill = PillButton(id: "worktrees.button", style: .choice)
  private let branchPill = PillButton(id: "branches.button", style: .choice)
  private let syncPill = PillButton(id: "sync.button", style: .action)
  private let fetchedField = NSTextField(labelWithString: "")
  private let openButton = IconButton(symbol: "folder", label: "Open Repository", id: "header.open", size: 12)
  private let moreButton = IconButton(symbol: "ellipsis", label: "More", id: "header.more", size: 12)
  private let editorButton: EditorButton
  private var repoSlot: PopoverSlot?
  private var moduleSlot: PopoverSlot?
  private var worktreeSlot: PopoverSlot?
  private var branchSlot: PopoverSlot?
  private var ticker: Task<Void, Never>?

  init(model: RepoModel) {
    self.model = model
    editorButton = EditorButton(model: model.editors)
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    let left = NSStackView(views: [repoPill, modulePill, worktreePill, branchPill])
    left.orientation = .horizontal
    left.alignment = .centerY
    left.spacing = 6
    left.translatesAutoresizingMaskIntoConstraints = false
    let right = NSStackView(views: [fetchedField, syncPill, openButton, editorButton, moreButton])
    right.orientation = .horizontal
    right.alignment = .centerY
    right.spacing = 6
    right.setCustomSpacing(10, after: fetchedField)
    right.translatesAutoresizingMaskIntoConstraints = false
    right.setContentCompressionResistancePriority(.required, for: .horizontal)
    fetchedField.font = .systemFont(ofSize: 13)
    fetchedField.textColor = Theme.muted
    fetchedField.setAccessibilityIdentifier("header.fetched")
    for button in [openButton, moreButton] {
      button.translatesAutoresizingMaskIntoConstraints = false
      button.widthAnchor.constraint(equalToConstant: Metrics.toggleWidth).isActive = true
      button.heightAnchor.constraint(equalToConstant: Metrics.toggleHeight).isActive = true
    }
    openButton.target = self
    openButton.action = #selector(openRepository)
    moreButton.target = self
    moreButton.action = #selector(showMenu)
    repoPill.target = self
    repoPill.action = #selector(toggleRepo)
    modulePill.target = self
    modulePill.action = #selector(toggleModule)
    worktreePill.target = self
    worktreePill.action = #selector(toggleWorktree)
    branchPill.target = self
    branchPill.action = #selector(toggleBranch)
    syncPill.target = self
    syncPill.action = #selector(runSync)
    addSubview(left)
    addSubview(right)
    NSLayoutConstraint.activate([
      left.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.headerPadding),
      left.centerYAnchor.constraint(equalTo: centerYAnchor),
      right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.headerPadding),
      right.centerYAnchor.constraint(equalTo: centerYAnchor),
      left.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -12)
    ])
    repoSlot = PopoverSlot(
      make: { [model] in RepoPickerController(model: model) },
      onClose: { [model] in model.pickerShown = false }
    )
    moduleSlot = PopoverSlot(
      make: { [model] in ModuleListController(modules: model.modules) },
      onClose: { [model] in model.modules.shown = false }
    )
    worktreeSlot = PopoverSlot(
      make: { [model] in WorktreeListController(git: model.git) },
      onClose: { [model] in model.git.worktreesShown = false }
    )
    branchSlot = PopoverSlot(
      make: { [model] in BranchViewController(git: model.git) },
      onClose: { [model] in model.git.branchesShown = false }
    )
    observe { [weak self] in
      self?.update()
    }
    ticker = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(30))
        guard let self else { return }
        update()
      }
    }
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil {
      DispatchQueue.main.async { [weak self] in
        self?.update()
      }
    }
  }

  private func update() {
    let git = model.git
    let modules = model.modules
    let hasRepo = model.repo != nil
    let now = Date()
    let repoTitle = modules.rootName ?? (model.name.isEmpty ? "No Repository" : model.name)
    repoPill.apply(
      PillState(
        icon: "book.closed",
        title: repoTitle,
        open: model.pickerShown,
        tooltip: "Switch Repository",
        label: "Current Repository, \(repoTitle)"
      )
    )
    modulePill.isHidden = !modules.visible
    modulePill.apply(
      PillState(
        icon: "shippingbox",
        title: modules.title,
        open: modules.shown,
        tooltip: "Current module is \(modules.title)",
        label: "Current Module, \(modules.title)"
      )
    )
    let showsWorktree = hasRepo && git.showsWorktrees
    worktreePill.isHidden = !showsWorktree
    let worktreeTitle = git.currentWorktree.map { ($0.path as NSString).lastPathComponent } ?? "—"
    worktreePill.apply(
      PillState(
        icon: "folder.badge.gearshape",
        title: worktreeTitle,
        secondary: true,
        open: git.worktreesShown,
        tooltip: "Current worktree is \(worktreeTitle)",
        label: "Current Worktree, \(worktreeTitle)"
      )
    )
    branchPill.isHidden = !hasRepo
    branchPill.apply(branchState(git))
    editorButton.apply(model.editors.primary, visible: hasRepo)
    let remote = git.sync?.remote
    let sync = git.sync
    let showsSync = hasRepo && remote != nil
    fetchedField.isHidden = !showsSync
    syncPill.isHidden = !showsSync
    if let sync, let remote, showsSync {
      let look = SyncLook(git: git, sync: sync, remote: remote, now: now)
      fetchedField.stringValue = SyncLook.fetchedShort(sync, now: now)
      syncPill.apply(
        PillState(
          icon: look.icon,
          title: look.title,
          detail: look.counts ? Self.syncCounts(sync) : "",
          spinning: look.spinning,
          chevron: false,
          enabled: !look.disabled,
          tooltip: look.description,
          label: look.description,
          value: look.value
        )
      )
    }
    repoSlot?.sync(shown: model.pickerShown, anchor: repoPill)
    moduleSlot?.sync(shown: modules.shown, anchor: modulePill)
    worktreeSlot?.sync(shown: git.worktreesShown, anchor: worktreePill)
    branchSlot?.sync(shown: git.branchesShown, anchor: branchPill)
  }

  private func branchState(_ git: GitModel) -> PillState {
    var switching: String?
    if case .checkout(let name) = git.operation {
      switching = name
    }
    var value = model.branch ?? "—"
    if let switching {
      value = switching
    } else if let sync = git.sync {
      if sync.detached {
        value = model.branch ?? "Detached HEAD"
      } else if let branch = sync.branch {
        value = branch
      }
    }
    var detail = ""
    if let sync = git.sync, switching == nil {
      detail = Self.counts(sync.ahead, sync.behind, capped: sync.countsCapped)
    }
    return PillState(
      icon: "git-branch",
      title: value,
      detail: detail,
      spinning: switching != nil,
      open: git.branchesShown,
      enabled: git.operation == nil,
      tooltip: switching.map { "Switching to \($0)" } ?? "Current branch is \(value)",
      label: "\(switching == nil ? "Current Branch" : "Switching to Branch"), \(value)"
    )
  }

  private static func syncCounts(_ sync: SyncState) -> String {
    if sync.ahead > 0, sync.behind > 0 {
      return counts(sync.ahead, sync.behind, capped: sync.countsCapped)
    }
    return count(max(sync.ahead, sync.behind), capped: sync.countsCapped)
  }

  private static func counts(_ ahead: UInt32, _ behind: UInt32, capped: Bool) -> String {
    var parts: [String] = []
    if ahead > 0 {
      parts.append("↑ \(count(ahead, capped: capped))")
    }
    if behind > 0 {
      parts.append("↓ \(count(behind, capped: capped))")
    }
    return parts.joined(separator: " ")
  }

  private static func count(_ value: UInt32, capped: Bool) -> String {
    capped && value >= 10000 ? "10000+" : Int(value).formatted(.number.notation(.compactName))
  }

  @objc private func toggleRepo() {
    report("repo-pill-press shown=\(model.pickerShown)")
    model.togglePicker()
  }

  @objc private func toggleModule() {
    model.modules.toggle()
  }

  @objc private func toggleWorktree() {
    model.git.toggleWorktrees()
  }

  @objc private func toggleBranch() {
    model.git.toggleBranches()
  }

  @objc private func runSync() {
    model.git.runAction()
  }

  @objc private func openRepository() {
    model.showOpenPanel()
  }

  @objc private func showMenu() {
    guard let target = NSApp.delegate as? AppDelegate else { return }
    let menu = NSMenu()
    menu.autoenablesItems = true
    for (title, action, key, mask) in Self.commands {
      if action == nil {
        menu.addItem(.separator())
        continue
      }
      let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
      item.keyEquivalentModifierMask = mask
      item.target = target
      menu.addItem(item)
    }
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: moreButton.bounds.height + 4), in: moreButton)
  }

  private static let commands: [(String, Selector?, String, NSEvent.ModifierFlags)] = [
    ("Push", #selector(AppDelegate.push), "p", .command),
    ("Pull", #selector(AppDelegate.pull), "p", [.command, .shift]),
    ("Fetch", #selector(AppDelegate.fetch), "t", [.command, .shift]),
    ("Refresh", #selector(AppDelegate.refresh), "r", .command),
    ("", nil, "", []),
    ("Open in Terminal", #selector(AppDelegate.openTerminal), "`", .control),
    ("Show in Finder", #selector(AppDelegate.showFinder), "f", [.command, .shift]),
    ("Copy Path", #selector(AppDelegate.copyPath), "", .command)
  ]
}

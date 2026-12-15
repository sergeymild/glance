import AppKit

@MainActor
final class SettingsWindow: NSWindow {
  override var canBecomeMain: Bool {
    false
  }
}

@MainActor
private final class FieldBox: NSView {
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.cornerRadius = Metrics.iconRadius
    layer?.borderWidth = 1
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var wantsUpdateLayer: Bool {
    true
  }

  override func updateLayer() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = Theme.field.cgColor
      layer?.borderColor = Theme.cardBorder.cgColor
    }
  }
}

@MainActor
final class SettingsController: NSObject, NSTextViewDelegate {
  static let shared = SettingsController()

  private enum Op {
    case set(String, String)
    case dump
  }

  private var window: SettingsWindow?
  private var loading: Task<Void, Never>?
  private var settings = ReviewSettings()
  private var availability: [String: AgentAvailability] = [:]
  private let agent = NSPopUpButton(frame: .zero, pullsDown: false)
  private let model = NSPopUpButton(frame: .zero, pullsDown: false)
  private let level = NSPopUpButton(frame: .zero, pullsDown: false)
  private let language = NSPopUpButton(frame: .zero, pullsDown: false)
  private let styleScroll = NSTextView.scrollableTextView()
  private let placeholder = NSTextField(labelWithString: "")
  private let accountsList = NSStackView()
  private var folders: [String] = []
  private var scanned: [(profile: ForgeProfile, entries: [ForgeProfileEntry])] = []
  private var accountsTask: Task<Void, Never>?
  private var accountsRun = 0

  private var styleView: NSTextView {
    styleScroll.documentView as! NSTextView
  }

  static func show() {
    shared.open()
  }

  static func startIfRequested() {
    let args = CommandLine.arguments
    var ops: [Op] = []
    var wanted = false
    var axPath: String?
    var shotPath: String?
    var i = 1
    while i < args.count {
      let next = i + 1 < args.count ? args[i + 1] : nil
      switch args[i] {
      case "--open-settings":
        wanted = true
      case "--settings-set":
        if let next, let eq = next.firstIndex(of: "=") {
          ops.append(.set(String(next[..<eq]), String(next[next.index(after: eq)...])))
        }
        wanted = true
        i += 1
      case "--settings-dump":
        ops.append(.dump)
      case "--settings-ax":
        axPath = next.map { ($0 as NSString).expandingTildeInPath }
        i += 1
      case "--settings-snapshot":
        shotPath = next.map { ($0 as NSString).expandingTildeInPath }
        i += 1
      default:
        break
      }
      i += 1
    }
    guard wanted else {
      if ops.contains(where: { if case .dump = $0 { true } else { false } }) {
        shared.dump()
      }
      return
    }
    Task {
      let controller = shared
      controller.open()
      await controller.loading?.value
      for op in ops {
        switch op {
        case .set(let key, let value): controller.apply(key, value)
        case .dump:
          await controller.accountsTask?.value
          controller.dump()
        }
      }
      await controller.accountsTask?.value
      try? await Task.sleep(for: .milliseconds(300))
      if let axPath { controller.writeTree(to: axPath) }
      if let shotPath { controller.snapshot(to: shotPath) }
    }
  }

  private func open() {
    if window == nil {
      build()
    }
    guard let window else { return }
    settings = ReviewSettings.load()
    folders = ForgeAccountStore.folders
    fillAgents()
    fillAll()
    refreshAccounts()
    if LaunchArgs.current.quiet {
      window.orderBack(nil)
    } else {
      window.makeKeyAndOrderFront(nil)
    }
    loading = Task {
      let claude = await ClaudeAgent().availability()
      let codex = await CodexAgent().availability()
      availability = ["claude": claude, "codex": codex]
      fillAgents()
      report("settings-ready")
    }
  }

  private func build() {
    let window = SettingsWindow(
      contentRect: NSRect(x: 0, y: 0, width: 560, height: 660),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    window.title = "Settings"
    window.isReleasedWhenClosed = false
    window.backgroundColor = Theme.window
    window.setAccessibilityIdentifier("settings.window")
    if LaunchArgs.current.quiet {
      window.isRestorable = false
      window.level = MainWindowController.quietLevel
      window.collectionBehavior = [.stationary, .ignoresCycle, .canJoinAllSpaces]
      window.center()
    } else {
      window.center()
      window.setFrameAutosaveName("settings")
    }

    let heading = NSTextField(labelWithString: "Review")
    heading.font = .systemFont(ofSize: 15, weight: .semibold)
    heading.textColor = Theme.text
    heading.setAccessibilityIdentifier("settings.review.heading")

    configure(agent, id: "settings.review.agent", label: "Agent", action: #selector(agentPicked))
    configure(model, id: "settings.review.model", label: "Model", action: #selector(modelPicked))
    configure(level, id: "settings.review.level", label: "Level", action: #selector(levelPicked))
    configure(language, id: "settings.review.language", label: "Language", action: #selector(languagePicked))
    for item in ReviewLevel.allCases {
      level.addItem(withTitle: item.rawValue.capitalized)
      level.lastItem?.representedObject = item.rawValue
    }
    for item in ReviewLanguage.all {
      language.addItem(withTitle: item.title)
      language.lastItem?.representedObject = item.code
    }

    let grid = NSGridView(views: [
      [caption("Agent"), agent],
      [caption("Model"), model],
      [caption("Level"), level],
      [caption("Language"), language]
    ])
    grid.columnSpacing = 12
    grid.rowSpacing = 10
    grid.column(at: 0).xPlacement = .trailing
    grid.column(at: 1).xPlacement = .leading
    for row in 0..<grid.numberOfRows {
      grid.row(at: row).yPlacement = .center
    }

    let styleTitle = caption("How to write review comments")
    styleTitle.setAccessibilityIdentifier("settings.review.commentStyle.title")

    let styleView = styleView
    styleView.isRichText = false
    styleView.allowsUndo = true
    styleView.font = .systemFont(ofSize: 13)
    styleView.textColor = Theme.text
    styleView.insertionPointColor = Theme.accent
    styleView.drawsBackground = false
    styleView.isAutomaticQuoteSubstitutionEnabled = false
    styleView.isAutomaticDashSubstitutionEnabled = false
    styleView.isAutomaticSpellingCorrectionEnabled = false
    styleView.textContainerInset = NSSize(width: 6, height: 8)
    styleView.delegate = self
    styleView.setAccessibilityIdentifier("settings.review.commentStyle")
    styleView.setAccessibilityLabel("How to write review comments")
    styleScroll.drawsBackground = false
    styleScroll.hasVerticalScroller = true
    styleScroll.autohidesScrollers = true
    styleScroll.translatesAutoresizingMaskIntoConstraints = false

    placeholder.stringValue = "For example: short and direct, one idea per comment, say what breaks and when."
    placeholder.font = .systemFont(ofSize: 13)
    placeholder.textColor = Theme.faint
    placeholder.lineBreakMode = .byWordWrapping
    placeholder.maximumNumberOfLines = 2
    placeholder.translatesAutoresizingMaskIntoConstraints = false
    placeholder.setAccessibilityIdentifier("settings.review.commentStyle.placeholder")

    let box = FieldBox()
    box.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(styleScroll)
    box.addSubview(placeholder)
    NSLayoutConstraint.activate([
      styleScroll.leadingAnchor.constraint(equalTo: box.leadingAnchor),
      styleScroll.trailingAnchor.constraint(equalTo: box.trailingAnchor),
      styleScroll.topAnchor.constraint(equalTo: box.topAnchor),
      styleScroll.bottomAnchor.constraint(equalTo: box.bottomAnchor),
      placeholder.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 11),
      placeholder.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -11),
      placeholder.topAnchor.constraint(equalTo: box.topAnchor, constant: 8)
    ])

    let hint = NSTextField(labelWithString: "Added to every review prompt. Up to \(ReviewSettings.styleLimit) characters.")
    hint.font = .systemFont(ofSize: 11)
    hint.textColor = Theme.muted

    let accountsHeading = NSTextField(labelWithString: "Accounts")
    accountsHeading.font = .systemFont(ofSize: 15, weight: .semibold)
    accountsHeading.textColor = Theme.text
    accountsHeading.setAccessibilityIdentifier("settings.accounts.heading")

    let accountsHint = NSTextField(wrappingLabelWithString: "Folders with gh or glab configs, one per project. Glance looks two levels deep and uses the account that can open the repository.")
    accountsHint.font = .systemFont(ofSize: 11)
    accountsHint.textColor = Theme.muted
    accountsHint.setAccessibilityIdentifier("settings.accounts.hint")

    accountsList.orientation = .vertical
    accountsList.alignment = .leading
    accountsList.spacing = 4
    accountsList.setAccessibilityIdentifier("settings.accounts")

    let add = NSButton(title: "Add Folder\u{2026}", target: self, action: #selector(addFolderPressed))
    add.bezelStyle = .rounded
    add.setAccessibilityIdentifier("settings.accounts.add")
    add.cell?.setAccessibilityIdentifier("settings.accounts.add")

    let stack = NSStackView(views: [heading, grid, styleTitle, box, hint, accountsHeading, accountsHint, accountsList, add])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    stack.setCustomSpacing(18, after: heading)
    stack.setCustomSpacing(20, after: grid)
    stack.setCustomSpacing(6, after: styleTitle)
    stack.setCustomSpacing(26, after: hint)
    stack.setCustomSpacing(6, after: accountsHeading)
    stack.translatesAutoresizingMaskIntoConstraints = false

    let content = NSView()
    content.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),
      stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
      stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20),
      box.widthAnchor.constraint(equalTo: stack.widthAnchor),
      box.heightAnchor.constraint(equalToConstant: 140),
      accountsHint.widthAnchor.constraint(equalTo: stack.widthAnchor),
      accountsList.widthAnchor.constraint(equalTo: stack.widthAnchor)
    ])
    window.contentView = content
    window.setContentSize(NSSize(width: 560, height: 660))
    self.window = window
  }

  private func caption(_ text: String) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = .systemFont(ofSize: 13)
    field.textColor = Theme.text
    return field
  }

  private func configure(_ popup: NSPopUpButton, id: String, label: String, action: Selector) {
    popup.menu?.autoenablesItems = false
    popup.target = self
    popup.action = action
    popup.font = .systemFont(ofSize: 13)
    popup.setAccessibilityIdentifier(id)
    popup.cell?.setAccessibilityIdentifier(id)
    popup.setAccessibilityLabel(label)
    popup.widthAnchor.constraint(equalToConstant: 260).isActive = true
  }

  private func fillAll() {
    fillModels()
    select(level, settings.level.rawValue)
    select(language, settings.language)
    styleView.string = settings.commentStyle
    placeholder.isHidden = !settings.commentStyle.isEmpty
  }

  private func fillAgents() {
    agent.removeAllItems()
    let titles = ["claude": "Claude", "codex": "Codex", "none": "None"]
    for id in ReviewSettings.agents {
      var title = titles[id] ?? id
      var enabled = true
      if case .unavailable(let reason) = availability[id] {
        title += " — \(reason)"
        enabled = false
      }
      agent.addItem(withTitle: title)
      agent.lastItem?.representedObject = id
      agent.lastItem?.isEnabled = enabled
    }
    select(agent, settings.agent)
  }

  private func models(for agent: String) -> [AgentModel] {
    switch agent {
    case "claude": ClaudeAgent().models
    case "codex": CodexAgent().models
    default: [.cliDefault]
    }
  }

  private func fillModels() {
    model.removeAllItems()
    let list = models(for: settings.agent)
    for item in list {
      model.addItem(withTitle: item.title)
      model.lastItem?.representedObject = item.id ?? ""
    }
    if let current = settings.model, !list.contains(where: { $0.id == current }) {
      model.addItem(withTitle: current)
      model.lastItem?.representedObject = current
    }
    select(model, settings.model ?? "")
    model.isEnabled = settings.agent != "none"
    level.isEnabled = settings.agent != "none"
  }

  @discardableResult
  private func select(_ popup: NSPopUpButton, _ id: String) -> Bool {
    guard let index = popup.menu?.items.firstIndex(where: { $0.representedObject as? String == id }) else { return false }
    popup.selectItem(at: index)
    return true
  }

  private func chosen(_ popup: NSPopUpButton) -> String {
    popup.selectedItem?.representedObject as? String ?? ""
  }

  @objc private func agentPicked() {
    settings.agent = chosen(agent)
    if let current = settings.model, !models(for: settings.agent).contains(where: { $0.id == current }) {
      settings.model = nil
    }
    settings.save()
    fillModels()
  }

  @objc private func modelPicked() {
    let id = chosen(model)
    settings.model = id.isEmpty ? nil : id
    settings.save()
  }

  @objc private func levelPicked() {
    settings.level = ReviewLevel(rawValue: chosen(level)) ?? .medium
    settings.save()
  }

  @objc private func languagePicked() {
    settings.language = chosen(language)
    settings.save()
  }

  func textDidChange(_ notification: Notification) {
    styleChanged()
  }

  private func styleChanged() {
    var text = styleView.string
    if text.count > ReviewSettings.styleLimit {
      text = String(text.prefix(ReviewSettings.styleLimit))
      styleView.string = text
    }
    placeholder.isHidden = !text.isEmpty
    settings.commentStyle = text
    settings.save()
  }

  @objc private func addFolderPressed() {
    guard let window else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = true
    panel.prompt = "Add"
    panel.beginSheetModal(for: window) { [weak self] response in
      guard response == .OK else { return }
      let paths = panel.urls.map(\.path)
      Task { @MainActor in
        for path in paths { self?.addFolder(path) }
      }
    }
  }

  @objc private func removePressed(_ sender: NSButton) {
    guard folders.indices.contains(sender.tag) else { return }
    removeFolder(folders[sender.tag])
  }

  @discardableResult
  private func addFolder(_ path: String) -> Bool {
    let added = ForgeAccountStore.add(path)
    folders = ForgeAccountStore.folders
    refreshAccounts()
    return added
  }

  @discardableResult
  private func removeFolder(_ path: String) -> Bool {
    let removed = ForgeAccountStore.remove(path)
    folders = ForgeAccountStore.folders
    refreshAccounts()
    return removed
  }

  private func refreshAccounts() {
    accountsRun += 1
    let run = accountsRun
    let list = folders
    accountsTask?.cancel()
    accountsTask = Task {
      let profiles = await Task.detached { ForgeProfiles.scan(list) }.value
      var result: [(profile: ForgeProfile, entries: [ForgeProfileEntry])] = []
      for profile in profiles {
        result.append((profile, await ForgeProfiles.entries(profile)))
      }
      guard !Task.isCancelled, run == accountsRun else { return }
      scanned = result
      rebuildAccounts()
      report("settings-accounts folders=\(list.count) profiles=\(result.count) entries=\(result.reduce(0) { $0 + $1.entries.count })")
    }
    rebuildAccounts()
  }

  private func rebuildAccounts() {
    for row in accountsList.arrangedSubviews {
      accountsList.removeArrangedSubview(row)
      row.removeFromSuperview()
    }
    for (index, folder) in folders.enumerated() {
      let title = NSTextField(labelWithString: (folder as NSString).abbreviatingWithTildeInPath)
      title.font = .systemFont(ofSize: 13)
      title.textColor = Theme.text
      title.lineBreakMode = .byTruncatingMiddle
      title.setAccessibilityIdentifier("settings.accounts.folder")
      title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      let remove = NSButton(title: "Remove", target: self, action: #selector(removePressed(_:)))
      remove.bezelStyle = .inline
      remove.tag = index
      remove.setAccessibilityIdentifier("settings.accounts.remove")
      remove.cell?.setAccessibilityIdentifier("settings.accounts.remove")
      let row = NSStackView(views: [title, remove])
      row.orientation = .horizontal
      row.spacing = 8
      accountsList.addArrangedSubview(row)
      let inside = scanned.filter { $0.profile.dir == folder || $0.profile.dir.hasPrefix(folder + "/") }
      if inside.isEmpty {
        accountsList.addArrangedSubview(accountLine("No gh or glab config found", id: "settings.accounts.empty"))
      }
      for item in inside {
        let place = (item.profile.dir as NSString).lastPathComponent
        let rows = item.entries.isEmpty ? [ForgeProfileEntry(host: "-", login: nil)] : item.entries
        for entry in rows {
          let text = "\(item.profile.tool) \u{00B7} \(entry.host) \u{00B7} \(entry.login.map { $0 + " \u{00B7} " } ?? "")\(place)"
          accountsList.addArrangedSubview(accountLine(text, id: "settings.accounts.profile"))
        }
      }
    }
  }

  private func accountLine(_ text: String, id: String) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = .systemFont(ofSize: 11)
    field.textColor = Theme.muted
    field.lineBreakMode = .byTruncatingTail
    field.setAccessibilityIdentifier(id)
    return field
  }

  private func apply(_ key: String, _ value: String) {
    var found = true
    switch key {
    case "agent":
      found = select(agent, value)
      if found { agentPicked() }
    case "model":
      found = select(model, value == "default" ? "" : value)
      if found { modelPicked() }
    case "level":
      found = select(level, value)
      if found { levelPicked() }
    case "language":
      found = select(language, value)
      if found { languagePicked() }
    case "style", "commentStyle":
      styleView.string = value.replacingOccurrences(of: "\\n", with: "\n")
      styleChanged()
    case "accounts":
      found = addFolder(value)
    case "accounts-remove":
      found = removeFolder(value)
    default:
      found = false
    }
    report("settings-set key=\(key) \(found ? "ok" : "unknown")")
  }

  private func dump() {
    let saved = ReviewSettings.load()
    report(
      "settings agent=\(saved.agent) model=\(saved.model ?? "default") level=\(saved.level.rawValue) "
        + "language=\(saved.language) style-bytes=\(saved.commentStyle.utf8.count)"
    )
    report("settings-accounts folders=\(ForgeAccountStore.folders.count) profiles=\(scanned.count) entries=\(scanned.reduce(0) { $0 + $1.entries.count })")
  }

  private func writeTree(to path: String) {
    guard let root = window?.contentView else { return }
    var lines: [String] = []
    tree(root, depth: 0, into: &lines)
    try? lines.joined(separator: "\n").appending("\n").write(toFile: path, atomically: true, encoding: .utf8)
    report("settings-ax=\(path)")
  }

  private func tree(_ view: NSView, depth: Int, into lines: inout [String]) {
    let id = view.accessibilityIdentifier()
    var line = String(repeating: "  ", count: depth) + "\(type(of: view)) id=\(id)"
    if let popup = view as? NSPopUpButton {
      let items = (popup.menu?.items ?? []).map { "\($0.title):\($0.isEnabled ? 1 : 0)" }.joined(separator: "|")
      line += " value=\(popup.titleOfSelectedItem ?? "") enabled=\(popup.isEnabled) items=\(items)"
    } else if let text = view as? NSTextView {
      line += " value=\(text.string.replacingOccurrences(of: "\n", with: "\\n"))"
    } else if let label = view as? NSTextField {
      line += " value=\(label.stringValue) hidden=\(label.isHidden)"
    }
    lines.append(line)
    for child in view.subviews {
      tree(child, depth: depth + 1, into: &lines)
    }
  }

  private func snapshot(to path: String) {
    guard
      let view = window?.contentView?.superview ?? window?.contentView,
      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
    else { return }
    view.cacheDisplay(in: view.bounds, to: rep)
    guard let data = rep.representation(using: .png, properties: [:]) else { return }
    try? data.write(to: URL(fileURLWithPath: path))
    report("settings-snapshot=\(path)")
  }
}

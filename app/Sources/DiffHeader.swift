import AppKit

@MainActor
final class DiffHeader: NSView {
  static let height: CGFloat = 40
  static let minPath: CGFloat = 96

  let toggle = IconButton(symbol: "sidebar.left", label: "Hide Commit Files", id: "commit.filesToggle", size: 13)
  let fullFile = IconButton(
    symbol: "arrow.up.and.down.text.horizontal",
    label: "Show Full File",
    id: "diff.fullFileToggle",
    size: 13
  )
  let cleanFile = IconButton(
    symbol: "doc.plaintext",
    label: "Show Clean File",
    id: "diff.cleanFileToggle",
    size: 13
  )
  let prevChange = IconButton(symbol: "chevron.up", label: "Previous Change", id: "diff.prevChange", size: 12)
  let nextChange = IconButton(symbol: "chevron.down", label: "Next Change", id: "diff.nextChange", size: 12)
  let save = IconButton(symbol: "square.and.arrow.down", label: "Save", id: "diff.save", size: 13)
  let edit = IconButton(symbol: "pencil", label: "Edit File", id: "diff.edit", size: 13)
  let openInEditor = IconButton(
    symbol: "arrow.up.forward.app",
    label: "Open in Default App",
    id: "diff.openInEditor",
    size: 13
  )
  var onToggle: (() -> Void)?
  var onSave: (() -> Void)?
  var onEdit: (() -> Void)?
  var onPrevChange: (() -> Void)?
  var onNextChange: (() -> Void)?
  var hasToggle = false {
    didSet {
      toggle.isHidden = !hasToggle
      leading.constant = hasToggle ? 8 : 16
    }
  }
  var hasFileOptions = false {
    didSet {
      syncFileOptions()
    }
  }
  var allowsClean = true {
    didSet {
      syncFileOptions()
    }
  }
  var cleanState = DiffTableView.CleanState.off {
    didSet {
      syncFileMode()
    }
  }
  var inChanges = false {
    didSet {
      openInEditor.isHidden = !inChanges || !opensExternally
    }
  }

  private let badge = StatusBadgeView()
  private let path = label()
  private let stats = label()
  private let note = label()
  private let counter = label()
  private var flashing = 0
  private let dot = DirtyDotView(id: "diff.dirty", label: "Unsaved changes")
  private let spinner = NSProgressIndicator()
  private var leading: NSLayoutConstraint!
  private var counted: (UUID, Int, Int)?
  private var tooLarge = false
  private var canClean = false
  private var opensExternally = false
  private let spacer = NSView()
  private var statsWanted = false
  private var navWanted = false
  private var squeeze = 0

  init() {
    super.init(frame: .zero)
    toggle.isHidden = true
    toggle.target = self
    toggle.action = #selector(onTogglePress)
    save.isHidden = true
    save.isEnabled = false
    save.target = self
    save.action = #selector(onSavePress)
    edit.isHidden = true
    edit.target = self
    edit.action = #selector(onEditPress)
    dot.isHidden = true
    spinner.style = .spinning
    spinner.controlSize = .mini
    spinner.isDisplayedWhenStopped = false
    spinner.isHidden = true
    spinner.setAccessibilityIdentifier("diff.saving")
    spinner.setAccessibilityLabel("Saving")
    openInEditor.isHidden = true
    openInEditor.action = #selector(AppDelegate.openInEditor)
    fullFile.isHidden = true
    fullFile.target = self
    fullFile.action = #selector(onFileModePress)
    cleanFile.isHidden = true
    cleanFile.target = self
    cleanFile.action = #selector(onFileModePress)
    for button in [prevChange, nextChange] {
      button.isHidden = true
      button.target = self
    }
    prevChange.action = #selector(onPrevChangePress)
    nextChange.action = #selector(onNextChangePress)
    counter.isHidden = true
    counter.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
    counter.textColor = Theme.muted
    counter.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    counter.setAccessibilityIdentifier("diff.changeCounter")
    counter.cell?.setAccessibilityIdentifier("diff.changeCounter")
    NotificationCenter.default.addObserver(self, selector: #selector(syncFileMode), name: DiffOptions.changed, object: nil)
    syncFileMode()
    note.isHidden = true
    note.font = .systemFont(ofSize: 11.5)
    note.textColor = Theme.muted
    note.lineBreakMode = .byTruncatingTail
    note.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
    note.setAccessibilityIdentifier("diff.readOnlyNote")
    note.cell?.setAccessibilityIdentifier("diff.readOnlyNote")
    path.setAccessibilityIdentifier("diff.path")
    path.cell?.setAccessibilityIdentifier("diff.path")
    path.lineBreakMode = .byTruncatingHead
    path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    stats.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
    spacer.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
    let row = NSStackView(views: [toggle, badge, path, dot, spinner, stats, note, spacer, edit, save, openInEditor, counter, prevChange, nextChange, cleanFile, fullFile])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 8
    row.setCustomSpacing(10, after: path)
    row.setCustomSpacing(2, after: counter)
    row.setCustomSpacing(0, after: prevChange)
    row.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    leading = row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16)
    let pathFloor = path.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.minPath)
    pathFloor.priority = NSLayoutConstraint.Priority(490)
    pathFloor.isActive = true
    NSLayoutConstraint.activate([
      leading,
      row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      row.centerYAnchor.constraint(equalTo: centerYAnchor),
      toggle.widthAnchor.constraint(equalToConstant: 28),
      toggle.heightAnchor.constraint(equalToConstant: 26),
      edit.widthAnchor.constraint(equalToConstant: 28),
      edit.heightAnchor.constraint(equalToConstant: 26),
      save.widthAnchor.constraint(equalToConstant: 28),
      save.heightAnchor.constraint(equalToConstant: 26),
      dot.widthAnchor.constraint(equalToConstant: DirtyDotView.size),
      dot.heightAnchor.constraint(equalToConstant: DirtyDotView.size),
      spinner.widthAnchor.constraint(equalToConstant: 12),
      spinner.heightAnchor.constraint(equalToConstant: 12),
      openInEditor.widthAnchor.constraint(equalToConstant: 28),
      openInEditor.heightAnchor.constraint(equalToConstant: 26),
      prevChange.widthAnchor.constraint(equalToConstant: 22),
      prevChange.heightAnchor.constraint(equalToConstant: 26),
      nextChange.widthAnchor.constraint(equalToConstant: 22),
      nextChange.heightAnchor.constraint(equalToConstant: 26),
      cleanFile.widthAnchor.constraint(equalToConstant: 28),
      cleanFile.heightAnchor.constraint(equalToConstant: 26),
      fullFile.widthAnchor.constraint(equalToConstant: 28),
      fullFile.heightAnchor.constraint(equalToConstant: 26),
      badge.widthAnchor.constraint(equalToConstant: 18),
      badge.heightAnchor.constraint(equalToConstant: 18)
    ])
  }

  required init?(coder: NSCoder) {
    nil
  }

  @objc private func onTogglePress() {
    onToggle?()
  }

  @objc private func onSavePress() {
    onSave?()
  }

  @objc private func onEditPress() {
    onEdit?()
  }

  @objc private func onPrevChangePress() {
    onPrevChange?()
  }

  @objc private func onNextChangePress() {
    onNextChange?()
  }

  @objc private func onFileModePress(_ sender: NSButton) {
    if sender === cleanFile {
      DiffOptions.cleanFile.toggle()
    } else {
      DiffOptions.fullFile.toggle()
    }
  }

  private func syncFileOptions() {
    cleanFile.isHidden = !hasFileOptions || !allowsClean || !(canClean || tooLarge)
    cleanFile.isEnabled = !tooLarge && cleanState != .failed
    cleanFile.alphaValue = cleanFile.isEnabled ? 1 : 0.4
    fullFile.isHidden = !hasFileOptions || cleanActive
  }

  private var cleanActive: Bool {
    cleanState == .loading || cleanState == .on
  }

  private func style(_ button: IconButton, symbol: String, label: String, on: Bool, note: String? = nil) {
    let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
    button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(config)
    button.toolTip = tooLarge ? "File is too large for full view" : note ?? label
    button.setAccessibilityLabel(label)
    button.restTint = on ? Theme.accent : Theme.muted
  }

  @objc private func syncFileMode() {
    let full = DiffOptions.fullFile
    style(
      fullFile,
      symbol: full ? "text.line.first.and.arrowtriangle.forward" : "arrow.up.and.down.text.horizontal",
      label: full ? "Show Changes Only" : "Show Full File",
      on: full
    )
    style(
      cleanFile,
      symbol: "doc.plaintext",
      label: cleanActive ? "Show Diff" : "Show Clean File",
      on: cleanActive && !tooLarge,
      note: cleanState == .failed ? "The clean file could not be loaded" : nil
    )
    syncFileOptions()
  }

  func show(
    file: (any FileItem)?,
    path value: String?,
    diff: DiffDocument?,
    dirty: Bool = false,
    saving: Bool = false,
    editing: Bool = false
  ) {
    needsLayout = true
    save.isHidden = diff?.editable != true
    edit.isHidden = !inChanges || value == nil || diff == nil
    edit.isEnabled = editing || diff?.editable == true
    edit.alphaValue = edit.isEnabled ? 1 : 0.4
    edit.restTint = editing ? Theme.accent : Theme.muted
    let editLabel = editing ? "Back to Diff" : "Edit File"
    edit.toolTip = diff?.readOnlyNote ?? editLabel
    edit.setAccessibilityLabel(editLabel)
    edit.cell?.setAccessibilityLabel(editLabel)
    edit.image?.accessibilityDescription = editLabel
    opensExternally = value != nil && file?.kind != .deleted
    openInEditor.isHidden = !inChanges || !opensExternally
    save.isEnabled = dirty && !saving
    save.alphaValue = save.isEnabled ? 1 : 0.4
    dot.isHidden = !dirty
    note.stringValue = diff?.readOnlyNote ?? ""
    note.setAccessibilityLabel(diff?.readOnlyNote)
    note.isHidden = value == nil || diff?.readOnlyNote == nil
    spinner.isHidden = !saving
    if saving {
      spinner.startAnimation(nil)
    } else {
      spinner.stopAnimation(nil)
    }
    guard let value else {
      badge.isHidden = true
      path.isHidden = true
      showStats(false)
      return
    }
    tooLarge = diff?.fullFileTooLarge ?? false
    canClean = diff?.canClean ?? false
    syncFileMode()
    path.isHidden = false
    badge.isHidden = file == nil
    badge.item = file
    path.attributedStringValue = Self.title(value, old: file?.oldPath)
    showStats(false)
    guard let diff else { return }
    if counted?.0 != diff.id {
      var added = 0
      var removed = 0
      for hunk in diff.hunks {
        for line in hunk.lines {
          switch line.kind {
          case .added: added += 1
          case .removed: removed += 1
          case .context: break
          }
        }
      }
      counted = (diff.id, added, removed)
    }
    guard let (_, added, removed) = counted, added + removed > 0 else { return }
    let font = NSFont.systemFont(ofSize: 11.5)
    let text = NSMutableAttributedString(
      string: "+\(added)",
      attributes: [.font: font, .foregroundColor: Theme.statusAdded]
    )
    text.append(NSAttributedString(
      string: " \u{2212}\(removed)",
      attributes: [.font: font, .foregroundColor: Theme.statusDeleted]
    ))
    stats.attributedStringValue = text
    showStats(true)
  }

  private func showStats(_ wanted: Bool) {
    statsWanted = wanted
    applySqueeze()
  }

  private func applySqueeze() {
    counter.isHidden = !navWanted || squeeze >= 1
    stats.isHidden = !statsWanted || squeeze >= 2
  }

  override func layout() {
    super.layout()
    let slack = path.frame.width + spacer.frame.width - Self.minPath
    if slack < 0, squeeze < 2 {
      squeeze += 1
    } else if squeeze > 0 {
      let back = squeeze == 2 ? stats : counter
      guard slack >= back.fittingSize.width + 12 else { return }
      squeeze -= 1
    } else {
      return
    }
    applySqueeze()
    DispatchQueue.main.async { [weak self] in
      self?.needsLayout = true
    }
  }

  var navText: String {
    counter.stringValue
  }

  func showNav(_ state: DiffChangeState?) {
    needsLayout = true
    let shown = (state?.count ?? 0) > 0
    navWanted = shown
    applySqueeze()
    prevChange.isHidden = !shown
    nextChange.isHidden = !shown
    guard let state, shown else { return }
    counter.stringValue = "\(state.current) / \(state.count)"
    counter.setAccessibilityLabel("Change \(state.current) of \(state.count)")
    prevChange.isEnabled = state.canPrev
    prevChange.alphaValue = state.canPrev ? 1 : 0.4
    nextChange.isEnabled = state.canNext
    nextChange.alphaValue = state.canNext ? 1 : 0.4
  }

  func flashReadOnlyNote() {
    guard !note.isHidden else { return }
    report("readonly-note-flash")
    flashing += 1
    let current = flashing
    note.textColor = Theme.statusModified
    Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(600))
      guard let self, flashing == current else { return }
      note.textColor = Theme.muted
    }
  }

  private static func label() -> NSTextField {
    let field = NSTextField(labelWithString: "")
    field.isSelectable = false
    field.maximumNumberOfLines = 1
    return field
  }

  private static func title(_ path: String, old: String?) -> NSAttributedString {
    let result = NSMutableAttributedString()
    if let old, old != path {
      result.append(part(old))
      result.append(NSAttributedString(
        string: " \u{2192} ",
        attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Theme.muted]
      ))
    }
    result.append(part(path))
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingHead
    result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: result.length))
    return result
  }

  private static func part(_ path: String) -> NSAttributedString {
    let folder = (path as NSString).deletingLastPathComponent
    let name = (path as NSString).lastPathComponent
    let result = NSMutableAttributedString()
    if !folder.isEmpty {
      result.append(NSAttributedString(
        string: folder + "/",
        attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Theme.muted]
      ))
    }
    result.append(NSAttributedString(
      string: name,
      attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: Theme.text]
    ))
    return result
  }
}

@MainActor
final class DirtyDotView: NSView {
  static let size: CGFloat = 7

  init(id: String, label: String) {
    super.init(frame: .zero)
    wantsLayer = true
    setAccessibilityElement(true)
    setAccessibilityRole(.image)
    setAccessibilityIdentifier(id)
    setAccessibilityLabel(label)
    toolTip = label
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var wantsUpdateLayer: Bool {
    true
  }

  override func updateLayer() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = Theme.statusModified.cgColor
    }
    layer?.cornerRadius = Self.size / 2
  }
}

@MainActor
private final class StatusBadgeView: NSView {
  var item: (any FileItem)? {
    didSet {
      setAccessibilityLabel(item?.badge.name)
      toolTip = item?.badge.name
      needsDisplay = true
    }
  }

  init() {
    super.init(frame: .zero)
    setAccessibilityElement(true)
    setAccessibilityRole(.image)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func draw(_ dirtyRect: NSRect) {
    item?.badge.draw(in: bounds)
  }
}

@MainActor
final class DiffMessageView: NSView {
  private let icon = NSImageView()
  private let title = NSTextField(wrappingLabelWithString: "")
  private let detail = NSTextField(wrappingLabelWithString: "")

  init() {
    super.init(frame: .zero)
    icon.contentTintColor = Theme.muted
    icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 24, weight: .regular)
    for field in [title, detail] {
      field.alignment = .center
      field.isSelectable = true
    }
    title.font = .systemFont(ofSize: 13, weight: .semibold)
    title.textColor = Theme.text
    detail.font = .systemFont(ofSize: 12)
    detail.textColor = Theme.muted
    let stack = NSStackView(views: [icon, title, detail])
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 6
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20)
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    setAccessibilityIdentifier("diff.message")
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var wantsUpdateLayer: Bool {
    true
  }

  override func updateLayer() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = Theme.card.cgColor
    }
  }

  func show(_ text: String, failed: Bool) {
    wantsLayer = true
    let symbol = failed ? "exclamationmark.triangle" : "doc.text"
    icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    title.stringValue = failed ? "Can't Read Diff" : text
    detail.stringValue = failed ? text : ""
    detail.isHidden = !failed
    setAccessibilityLabel(text)
    needsDisplay = true
  }
}

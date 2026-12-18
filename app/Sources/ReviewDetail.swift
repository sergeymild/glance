import AppKit

@MainActor
private final class ReviewRoot: NSView {
  static let headerHeight: CGFloat = 44

  let header = NSView()
  let hair = HairView()
  let split = HistorySplitView()

  init() {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    for view in [header, hair, split] {
      addSubview(view)
    }
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var isFlipped: Bool {
    true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    Palette.background.setFill()
    bounds.fill()
  }

  override func layout() {
    super.layout()
    let width = bounds.width
    header.frame = NSRect(x: 0, y: 0, width: width, height: Self.headerHeight)
    hair.frame = NSRect(x: 0, y: Self.headerHeight, width: width, height: Metrics.cardBorder)
    let y = Self.headerHeight + Metrics.cardBorder
    split.frame = NSRect(x: 0, y: y, width: width, height: max(0, bounds.height - y))
  }
}

@MainActor
private final class ReviewFilesColumn: NSView {
  static let headerHeight: CGFloat = 32

  let count = NSTextField(labelWithString: "")
  let filter = FilterToggle()
  let list = FileListCoordinator()
  private let scroll: NSScrollView
  private let empty = EmptyState(filled: false)

  init() {
    scroll = list.makeScroll(tableId: "review.fileList")
    super.init(frame: .zero)
    for view in [count, filter, scroll, empty] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    count.font = .systemFont(ofSize: 12)
    count.textColor = Theme.muted
    count.lineBreakMode = .byTruncatingTail
    count.setAccessibilityIdentifier("review.fileCount")
    count.cell?.setAccessibilityIdentifier("review.fileCount")
    filter.setAccessibilityIdentifier("review.filter")
    filter.cell?.setAccessibilityIdentifier("review.filter")
    empty.show(title: "No files match the filter", id: "review.noMatches")
    empty.isHidden = true
    NSLayoutConstraint.activate([
      count.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
      count.trailingAnchor.constraint(lessThanOrEqualTo: filter.leadingAnchor, constant: -8),
      count.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight / 2),
      filter.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
      filter.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight / 2),
      filter.widthAnchor.constraint(equalToConstant: Metrics.toggleWidth),
      filter.heightAnchor.constraint(equalToConstant: Metrics.toggleHeight),
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
      scroll.topAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight),
      scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
      empty.leadingAnchor.constraint(equalTo: leadingAnchor),
      empty.trailingAnchor.constraint(equalTo: trailingAnchor),
      empty.topAnchor.constraint(equalTo: scroll.topAnchor),
      empty.bottomAnchor.constraint(equalTo: bottomAnchor)
    ])
  }

  required init?(coder: NSCoder) {
    nil
  }

  func show(total: Int, visible: Int, filtered: Bool, loaded: Bool) {
    let noun = total == 1 ? "file" : "files"
    count.stringValue = loaded ? (filtered ? "\(visible) of \(total) \(noun)" : "\(total) \(noun)") : ""
    let none = visible == 0 && total > 0
    scroll.isHidden = none
    empty.isHidden = !none
  }
}

@MainActor
final class ReviewDetail: NSViewController, NSSplitViewDelegate, NSPopoverDelegate {
  private static let defaultWidth: CGFloat = 290
  private static let minFiles: CGFloat = 200
  private static let minDiff: CGFloat = 320

  private let model: RepoModel
  private let root = ReviewRoot()
  private let files = ReviewFilesColumn()
  private let diffPane = DiffPaneController()
  private let empty = EmptyState()
  private let branchPicker = NSPopUpButton(frame: .zero, pullsDown: false)
  private let basePicker = NSPopUpButton(frame: .zero, pullsDown: false)
  private let versus = NSTextField(labelWithString: "against")
  private var positioned = false
  private var sheet: NSWindow?
  private var popover: NSPopover?
  private var filterController: FilterPopoverController?

  private var review: ReviewModel {
    model.review
  }

  init(model: RepoModel) {
    self.model = model
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func loadView() {
    addChild(diffPane)
    let split = root.split
    split.isVertical = true
    split.dividerStyle = .thin
    split.delegate = self
    split.addSubview(files)
    split.addSubview(diffPane.view)
    diffPane.header.hasToggle = false
    diffPane.header.allowsClean = false
    EditSteps.reviewPane = diffPane
    diffPane.table.review = ReviewActions(
      compose: { [weak self] in self?.review.compose($0) },
      refuse: { [weak self] in self?.review.refuse($0, $1, $2, $3) },
      save: { [weak self] in self?.review.saveComposer($0) },
      cancel: { [weak self] in self?.review.cancelCompose() },
      edit: { [weak self] in self?.review.edit($0) },
      delete: { [weak self] in self?.review.delete($0) },
      toggle: { [weak self] in self?.review.toggleThread($0) },
      more: { [weak self] in self?.review.toggleMore($0) },
      replyOpen: { [weak self] in self?.review.openReply($0) },
      replySend: { [weak self] id, text in
        Task { await self?.review.sendReply(id, text) }
      },
      replyCancel: { [weak self] in self?.review.cancelReply($0) },
      replyType: { [weak self] in self?.review.typeReply($0, $1) },
      composeType: { [weak self] in self?.review.typeComposer($0) },
      composeText: { [weak self] in self?.review.composerText },
      findingToggle: { [weak self] in self?.review.agent.toggle($0) },
      findingDismiss: { [weak self] in self?.review.agent.dismiss($0) },
      findingToComment: { [weak self] id in
        Task { await self?.review.agent.toComment(id) }
      },
      findingSelect: { [weak self] in self?.review.agent.select($0) },
      findingFix: { [weak self] in self?.review.agent.fix($0) },
      resolve: { [weak self] id, resolved in
        Task { await self?.review.setResolved(id, resolved) }
      },
      writable: { [weak self] in self?.review.readOnly == false }
    )
    files.filter.target = self
    files.filter.action = #selector(toggleFilter)
    configure(branchPicker, id: "review.branchPicker", label: "Branch")
    configure(basePicker, id: "review.basePicker", label: "Base branch")
    branchPicker.target = self
    branchPicker.action = #selector(branchPicked)
    basePicker.target = self
    basePicker.action = #selector(basePicked)
    versus.font = .systemFont(ofSize: 12)
    versus.textColor = Theme.muted
    let row = NSStackView(views: [branchPicker, versus, basePicker])
    row.orientation = .horizontal
    row.spacing = 8
    row.alignment = .centerY
    row.translatesAutoresizingMaskIntoConstraints = false
    root.header.addSubview(row)
    empty.translatesAutoresizingMaskIntoConstraints = false
    empty.isHidden = true
    root.addSubview(empty)
    NSLayoutConstraint.activate([
      row.leadingAnchor.constraint(equalTo: root.header.leadingAnchor, constant: 14),
      row.trailingAnchor.constraint(lessThanOrEqualTo: root.header.trailingAnchor, constant: -14),
      row.centerYAnchor.constraint(equalTo: root.header.centerYAnchor),
      branchPicker.widthAnchor.constraint(lessThanOrEqualToConstant: 260),
      basePicker.widthAnchor.constraint(lessThanOrEqualToConstant: 260),
      empty.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      empty.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      empty.topAnchor.constraint(equalTo: root.topAnchor, constant: ReviewRoot.headerHeight + Metrics.cardBorder),
      empty.bottomAnchor.constraint(equalTo: root.bottomAnchor)
    ])
    view = root
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    observe { [weak self] in self?.syncPickers() }
    observe { [weak self] in self?.syncList() }
    observe { [weak self] in self?.syncFilter() }
    observe { [weak self] in self?.syncFilterContent() }
    observe { [weak self] in self?.syncDiff() }
    observe { [weak self] in self?.syncMessage() }
    observe { [weak self] in self?.syncSheet() }
    observe { [weak self] in self?.syncShown() }
    review.isActive = { [weak self] in
      guard let self, let window = view.window else { return false }
      return model.tab == .review && window.isVisible && !window.isMiniaturized && !NSApp.isHidden
    }
  }

  private func syncShown() {
    review.setShown(model.tab == .review && model.repo != nil)
  }

  private func syncSheet() {
    let shown = review.submitShown
    guard let window = view.window else {
      if shown {
        review.hideSubmit()
      }
      return
    }
    if shown, sheet == nil {
      let panel = NSWindow(contentViewController: ReviewSubmitSheet(review: review))
      sheet = panel
      window.beginSheet(panel)
    } else if !shown, let panel = sheet {
      sheet = nil
      window.endSheet(panel)
    }
  }

  override func viewDidLayout() {
    super.viewDidLayout()
    guard !positioned, root.split.bounds.width > 0 else { return }
    positioned = true
    root.split.setPosition(savedWidth, ofDividerAt: 0)
  }

  func splitView(
    _ splitView: NSSplitView,
    constrainMinCoordinate proposedMinimumPosition: CGFloat,
    ofSubviewAt dividerIndex: Int
  ) -> CGFloat {
    max(proposedMinimumPosition, Self.minFiles)
  }

  func splitView(
    _ splitView: NSSplitView,
    constrainMaxCoordinate proposedMaximumPosition: CGFloat,
    ofSubviewAt dividerIndex: Int
  ) -> CGFloat {
    min(proposedMaximumPosition, splitView.bounds.width - Self.minDiff - splitView.dividerThickness)
  }

  func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool {
    view !== files
  }

  func splitView(
    _ splitView: NSSplitView,
    effectiveRect proposedEffectiveRect: NSRect,
    forDrawnRect drawnRect: NSRect,
    ofDividerAt dividerIndex: Int
  ) -> NSRect {
    drawnRect.insetBy(dx: -4, dy: 0)
  }

  private var savedWidth: CGFloat {
    let saved = defaults.double(forKey: HistoryDetail.widthKey)
    let width = saved > 0 ? saved : Self.defaultWidth
    let limit = root.split.bounds.width - Self.minDiff - root.split.dividerThickness
    return max(Self.minFiles, min(width, limit))
  }

  private func configure(_ picker: NSPopUpButton, id: String, label: String) {
    picker.controlSize = .regular
    picker.font = .systemFont(ofSize: 13)
    picker.setAccessibilityIdentifier(id)
    picker.cell?.setAccessibilityIdentifier(id)
    picker.setAccessibilityLabel(label)
    picker.translatesAutoresizingMaskIntoConstraints = false
    picker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
  }

  @objc private func branchPicked(_ sender: NSPopUpButton) {
    guard let name = sender.titleOfSelectedItem else { return }
    review.setBranch(name)
  }

  @objc private func basePicked(_ sender: NSPopUpButton) {
    guard let name = sender.titleOfSelectedItem else { return }
    review.setBase(name)
  }

  private func fill(_ picker: NSPopUpButton, selected: String?, names: [String]) {
    var titles = names
    if let selected, !titles.contains(selected) {
      titles.insert(selected, at: 0)
    }
    picker.removeAllItems()
    picker.addItems(withTitles: titles)
    if let selected {
      picker.selectItem(withTitle: selected)
    }
    picker.isEnabled = !titles.isEmpty
  }

  private func syncPickers() {
    fill(branchPicker, selected: review.branch, names: review.branches)
    fill(basePicker, selected: review.base, names: review.branches)
  }

  private func syncList() {
    review.keepSelection()
    let all = review.files
    let filter = review.filter
    let visible = review.visibleFiles
    files.show(total: all.count, visible: visible.count, filtered: !filter.isEmpty, loaded: review.loaded)
    files.filter.applied = filter.count
    var hasher = Hasher()
    hasher.combine(filter.mask)
    for file in visible {
      hasher.combine(file.path)
    }
    files.list.update(
      listId: review.revision,
      revision: hasher.finalize(),
      files: visible,
      selectedPath: review.selectedPath,
      onSelect: { [review] in review.select($0) },
      onShown: { [review] in review.filesShown() }
    )
  }

  @objc private func toggleFilter(_ sender: Any?) {
    review.filterShown.toggle()
  }

  func popoverDidClose(_ notification: Notification) {
    guard popover != nil else { return }
    popover = nil
    filterController = nil
    review.filterShown = false
  }

  private func syncFilter() {
    let shown = review.filterShown && model.tab == .review
    guard shown, review.loaded else {
      if let current = popover {
        popover = nil
        filterController = nil
        current.close()
      }
      return
    }
    guard popover == nil, files.filter.window != nil else { return }
    let next = NSPopover()
    next.behavior = .transient
    next.delegate = self
    let controller = FilterPopoverController(
      kinds: StatusKind.committed,
      counts: StatusFilter.counts(review.files),
      filter: review.filter.status,
      flags: review.availableFlags,
      flagCounts: review.flagCounts,
      flagFilter: review.filter.flags,
      onChange: { [review] in
        var filter = review.filter
        filter.status = $0
        review.setFilter(filter)
      },
      onFlagChange: { [review] in
        var filter = review.filter
        filter.flags = $0
        review.setFilter(filter)
      },
      onClose: { [review] in review.filterShown = false }
    )
    filterController = controller
    next.contentViewController = controller
    popover = next
    next.show(relativeTo: files.filter.bounds, of: files.filter, preferredEdge: .maxY)
  }

  private func syncFilterContent() {
    let counts = StatusFilter.counts(review.files)
    let filter = review.filter
    let flagCounts = review.flagCounts
    filterController?.update(counts: counts, filter: filter.status, flagCounts: flagCounts, flagFilter: filter.flags)
  }

  private func syncDiff() {
    let path = review.selectedPath
    let diff = review.diff.flatMap { $0.path == path ? $0 : nil }
    diffPane.show(
      file: review.selectedFile,
      path: path,
      diff: diff,
      error: review.diffError,
      annotations: review.annotations(for: path),
      onShown: {}
    )
    if let request = review.agent.revealRequest, request.path == path, diff != nil {
      diffPane.table.reveal(line: request.line)
      DispatchQueue.main.async { [review] in
        review.agent.consumeReveal()
      }
    }
  }

  private func syncMessage() {
    var message: (symbol: String, title: String, detail: String, id: String)?
    if let error = review.error {
      message = ("exclamationmark.triangle", "Can't Compare Branches", error, "review.error")
    } else if review.loaded, review.branch == nil {
      message = ("arrow.triangle.branch", "No branch to review", "This repository has no branches yet.", "review.empty")
    } else if review.loaded, review.files.isEmpty, let branch = review.branch, let base = review.base {
      message = ("checkmark.circle", "No changes", "\(branch) has no changes against \(base).", "review.empty")
    }
    root.split.isHidden = message != nil
    empty.isHidden = message == nil
    if let message {
      empty.show(symbol: message.symbol, title: message.title, detail: message.detail, id: message.id)
    }
  }
}

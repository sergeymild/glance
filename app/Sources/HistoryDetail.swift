import AppKit

@MainActor
final class HistorySplitView: NSSplitView {
  override var dividerThickness: CGFloat {
    1
  }

  override func drawDivider(in rect: NSRect) {
    Theme.cardBorder.setFill()
    NSBezierPath(rect: NSRect(x: rect.minX, y: rect.minY, width: Metrics.cardBorder, height: rect.height)).fill()
  }

  override func accessibilityChildren() -> [Any]? {
    let children = super.accessibilityChildren()
    tagSplitters(children, id: "commit.splitDivider")
    return children
  }
}

@MainActor
private final class HistoryRoot: NSView {
  let summary = CommitSummaryView()
  let hair = HairView()
  let split = HistorySplitView()
  var summaryHeight: (CGFloat) -> CGFloat = { _ in 44 }
  var heightOverride: CGFloat?

  init() {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    summary.clipsToBounds = true
    for view in [summary, hair, split] {
      addSubview(view)
    }
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var isFlipped: Bool {
    true
  }

  override func layout() {
    super.layout()
    let width = bounds.width
    let top = heightOverride ?? summaryHeight(width)
    summary.frame = NSRect(x: 0, y: 0, width: width, height: top)
    hair.frame = NSRect(x: 0, y: top, width: width, height: Metrics.cardBorder)
    let y = top + Metrics.cardBorder
    split.frame = NSRect(x: 0, y: y, width: width, height: max(0, bounds.height - y))
  }
}

@MainActor
private final class FilesColumn: NSView {
  static let headerHeight: CGFloat = 32

  let count = NSTextField(labelWithString: "")
  let filter = FilterToggle()
  let list = FileListCoordinator()
  private let scroll: NSScrollView
  private let empty = EmptyState(filled: false)

  init() {
    scroll = list.makeScroll(tableId: "commit.fileList")
    super.init(frame: .zero)
    for view in [count, filter, scroll, empty] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    count.font = .systemFont(ofSize: 12)
    count.textColor = Theme.muted
    count.lineBreakMode = .byTruncatingTail
    count.setAccessibilityIdentifier("commit.fileCount")
    count.cell?.setAccessibilityIdentifier("commit.fileCount")
    empty.show(title: "No files match the filter", id: "commit.noMatches")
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

  func show(total: Int, visible: Int, filtered: Bool) {
    let noun = total == 1 ? "file" : "files"
    count.stringValue = filtered ? "\(visible) of \(total) \(noun)" : "\(total) \(noun)"
    let none = visible == 0 && total > 0
    scroll.isHidden = none
    empty.isHidden = !none
  }
}

@MainActor
final class HistoryDetail: NSViewController, NSSplitViewDelegate, NSPopoverDelegate {
  static let collapsedKey = "commitFilesCollapsed"
  static let widthKey = "fileListWidth"
  static let summaryKey = "summaryExpanded"
  private static let defaultWidth: CGFloat = 290
  private static let minFiles: CGFloat = 200
  private static let minDiff: CGFloat = 320

  static var initialCollapsed: Bool {
    defaults.bool(forKey: collapsedKey) || LaunchArgs.current.collapse == "files"
  }

  private let model: RepoModel
  private let root = HistoryRoot()
  private let files = FilesColumn()
  private let diffPane = DiffPaneController()
  private var expanded = defaults.bool(forKey: summaryKey)
  private var positioned = false
  private var animatingFiles = false
  private var filesTween: Tween?
  private var summaryTween: Tween?
  private var popover: NSPopover?
  private var filterController: FilterPopoverController?
  private(set) var collapsed = initialCollapsed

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
    files.isHidden = collapsed
    files.filter.target = self
    files.filter.action = #selector(toggleFilter)
    diffPane.header.hasToggle = true
    diffPane.header.onToggle = { [weak self] in self?.toggleFiles() }
    root.summary.onToggle = { [weak self] in self?.toggleSummary() }
    root.summaryHeight = { [weak self] width in
      guard let detail = self?.model.detail, let expanded = self?.expanded else { return 44 }
      return CommitSummaryView.height(detail: detail, expanded: expanded, width: width)
    }
    view = root
    syncToggle()
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    observe { [weak self] in self?.syncSummary() }
    observe { [weak self] in self?.syncList() }
    observe { [weak self] in self?.syncDiff() }
    observe { [weak self] in self?.syncFilter() }
    observe { [weak self] in self?.syncFilterContent() }
  }

  override func viewDidLayout() {
    super.viewDidLayout()
    guard !positioned, root.split.bounds.width > 0 else { return }
    positioned = true
    if !collapsed {
      root.split.setPosition(savedWidth, ofDividerAt: 0)
    }
  }

  func toggleFiles() {
    collapsed.toggle()
    defaults.set(collapsed, forKey: Self.collapsedKey)
    syncToggle()
    filesTween?.cancel()
    let split = root.split
    guard positioned, !Motion.reduced, split.window != nil, split.bounds.width > 0 else {
      animatingFiles = false
      files.isHidden = collapsed
      split.adjustSubviews()
      if !collapsed {
        split.setPosition(savedWidth, ofDividerAt: 0)
      }
      return
    }
    let from = files.isHidden ? 0 : files.frame.width
    let to = collapsed ? 0 : savedWidth
    animatingFiles = true
    if files.isHidden {
      files.isHidden = false
      split.setPosition(0, ofDividerAt: 0)
    }
    filesTween = Tween(
      view: root,
      frame: { split.setPosition(from + (to - from) * $0, ofDividerAt: 0) },
      done: { [weak self] in
        guard let self else { return }
        animatingFiles = false
        if collapsed {
          files.isHidden = true
          split.adjustSubviews()
        }
      }
    )
  }

  func splitView(
    _ splitView: NSSplitView,
    constrainMinCoordinate proposedMinimumPosition: CGFloat,
    ofSubviewAt dividerIndex: Int
  ) -> CGFloat {
    animatingFiles ? proposedMinimumPosition : max(proposedMinimumPosition, Self.minFiles)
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

  func splitViewDidResizeSubviews(_ notification: Notification) {
    guard positioned, !collapsed, !animatingFiles else { return }
    let width = files.frame.width
    if width >= Self.minFiles {
      defaults.set(Double(width), forKey: Self.widthKey)
    }
  }

  func popoverDidClose(_ notification: Notification) {
    guard popover != nil else { return }
    popover = nil
    filterController = nil
    model.filterShown = false
  }

  private var savedWidth: CGFloat {
    let saved = defaults.double(forKey: Self.widthKey)
    let width = saved > 0 ? saved : Self.defaultWidth
    let limit = root.split.bounds.width - Self.minDiff - root.split.dividerThickness
    return max(Self.minFiles, min(width, limit))
  }

  private func syncToggle() {
    let label = collapsed ? "Show Commit Files" : "Hide Commit Files"
    diffPane.header.toggle.toolTip = label
    diffPane.header.toggle.setAccessibilityLabel(label)
  }

  @objc private func toggleFilter(_ sender: Any?) {
    model.filterShown.toggle()
  }

  private func toggleSummary() {
    expanded.toggle()
    defaults.set(expanded, forKey: Self.summaryKey)
    summaryTween?.cancel()
    guard !Motion.reduced, root.window != nil, root.bounds.width > 0, let detail = model.detail else {
      root.heightOverride = nil
      syncSummary()
      return
    }
    let width = root.bounds.width
    let from = root.summary.frame.height
    let to = CommitSummaryView.height(detail: detail, expanded: expanded, width: width)
    root.heightOverride = from
    if expanded {
      syncSummary()
    }
    summaryTween = Tween(
      view: root,
      frame: { [root] in
        root.heightOverride = from + (to - from) * $0
        root.needsLayout = true
      },
      done: { [weak self] in
        self?.root.heightOverride = nil
        self?.syncSummary()
      }
    )
  }

  private func syncSummary() {
    guard let detail = model.detail else { return }
    root.summary.configure(detail: detail, stats: model.stats, expanded: expanded)
    root.needsLayout = true
  }

  private func syncList() {
    guard let detail = model.detail else { return }
    let filter = model.historyFilter
    let visible = filter.apply(detail.files)
    files.show(total: detail.files.count, visible: visible.count, filtered: !filter.isEmpty)
    files.filter.applied = filter.count
    files.list.update(
      listId: detail.id,
      revision: filter.mask,
      files: visible,
      selectedPath: model.selectedPath,
      onSelect: { [model] in model.selectFile($0) },
      onShown: { [model] in model.fileListShown() }
    )
  }

  private func syncDiff() {
    guard let detail = model.detail else { return }
    let path = model.selectedPath
    let diff = model.diff.flatMap { $0.path == path && $0.commitId == detail.id ? $0 : nil }
    diffPane.show(file: model.selectedFile, path: path, diff: diff, error: model.diffError, onShown: {})
  }

  private func syncFilter() {
    let shown = model.filterShown && model.tab == .history
    guard shown, let detail = model.detail else {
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
      counts: StatusFilter.counts(detail.files),
      filter: model.historyFilter,
      onChange: { [model] in model.setHistoryFilter($0) },
      onClose: { [model] in model.filterShown = false }
    )
    filterController = controller
    next.contentViewController = controller
    popover = next
    next.show(relativeTo: files.filter.bounds, of: files.filter, preferredEdge: .maxY)
  }

  private func syncFilterContent() {
    guard let detail = model.detail else { return }
    let counts = StatusFilter.counts(detail.files)
    let filter = model.historyFilter
    filterController?.update(counts: counts, filter: filter)
  }
}

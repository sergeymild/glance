import AppKit

@MainActor
final class SidebarController: NSViewController, NSPopoverDelegate {
  private let model: RepoModel
  private let tabs = TabSwitch()
  private let changesPane = NSView()
  private let historyPane = NSView()
  private var reviewPane: ReviewPanel?
  private let countLabel = NSTextField(labelWithString: "")
  private let filterToggle = FilterToggle()
  private let list = FileListCoordinator(sidebar: true)
  private var noMatches: EmptyState?
  private let commitList = CommitListCoordinator()
  private var popover: NSPopover?
  private var filterController: FilterPopoverController?

  init(model: RepoModel) {
    self.model = model
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func loadView() {
    let effect = Backdrop()
    for pane in [changesPane, historyPane] {
      pane.translatesAutoresizingMaskIntoConstraints = false
    }
    let header = NSView()
    header.translatesAutoresizingMaskIntoConstraints = false
    countLabel.translatesAutoresizingMaskIntoConstraints = false
    countLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
    countLabel.textColor = Theme.muted
    countLabel.lineBreakMode = .byTruncatingTail
    countLabel.setAccessibilityIdentifier("changes.fileCount")
    countLabel.cell?.setAccessibilityIdentifier("changes.fileCount")
    filterToggle.translatesAutoresizingMaskIntoConstraints = false
    filterToggle.target = self
    filterToggle.action = #selector(toggleFilter)
    header.addSubview(countLabel)
    header.addSubview(filterToggle)
    let scroll = list.makeScroll(tableId: "changes.fileList")
    scroll.translatesAutoresizingMaskIntoConstraints = false
    changesPane.addSubview(header)
    changesPane.addSubview(scroll)
    let historyScroll = commitList.makeScroll()
    historyScroll.translatesAutoresizingMaskIntoConstraints = false
    historyPane.addSubview(historyScroll)
    tabs.onSelect = { [model] in model.selectTab($0) }
    effect.addSubview(tabs)
    effect.addSubview(changesPane)
    effect.addSubview(historyPane)
    let side: CGFloat = 10
    var constraints = [
      tabs.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: side),
      tabs.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: Metrics.cardInset - side),
      tabs.topAnchor.constraint(equalTo: effect.topAnchor, constant: Metrics.titlebarHeight),
      tabs.heightAnchor.constraint(equalToConstant: 30),
      header.leadingAnchor.constraint(equalTo: changesPane.leadingAnchor),
      header.trailingAnchor.constraint(equalTo: changesPane.trailingAnchor),
      header.topAnchor.constraint(equalTo: changesPane.topAnchor),
      header.heightAnchor.constraint(equalToConstant: 32),
      countLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 12),
      countLabel.trailingAnchor.constraint(lessThanOrEqualTo: filterToggle.leadingAnchor, constant: -8),
      countLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
      filterToggle.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -side),
      filterToggle.centerYAnchor.constraint(equalTo: header.centerYAnchor),
      filterToggle.widthAnchor.constraint(equalToConstant: Metrics.toggleWidth),
      filterToggle.heightAnchor.constraint(equalToConstant: Metrics.toggleHeight),
      scroll.leadingAnchor.constraint(equalTo: changesPane.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: changesPane.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
      scroll.bottomAnchor.constraint(equalTo: changesPane.bottomAnchor),
      historyScroll.leadingAnchor.constraint(equalTo: historyPane.leadingAnchor),
      historyScroll.trailingAnchor.constraint(equalTo: historyPane.trailingAnchor),
      historyScroll.topAnchor.constraint(equalTo: historyPane.topAnchor),
      historyScroll.bottomAnchor.constraint(equalTo: historyPane.bottomAnchor)
    ]
    for pane in [changesPane, historyPane] {
      constraints += [
        pane.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
        pane.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: Metrics.cardInset),
        pane.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 6),
        pane.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
      ]
    }
    NSLayoutConstraint.activate(constraints)
    view = effect
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    observe { [weak self] in self?.syncTabs() }
    observe { [weak self] in self?.syncHeader() }
    observe { [weak self] in self?.syncList() }
    observe { [weak self] in self?.syncHistory() }
    observe { [weak self] in self?.syncFilter() }
    observe { [weak self] in self?.syncFilterContent() }
  }

  func popoverDidClose(_ notification: Notification) {
    guard popover != nil else { return }
    popover = nil
    filterController = nil
    model.filterShown = false
  }

  @objc private func toggleFilter(_ sender: Any?) {
    model.filterShown.toggle()
  }

  private func syncTabs() {
    let tab = model.tab
    tabs.update(selected: tab, count: model.changes.changes.count)
    changesPane.isHidden = tab != .changes
    historyPane.isHidden = tab != .history
    if tab == .review {
      installReview()
    }
    reviewPane?.isHidden = tab != .review
  }

  private func installReview() {
    guard reviewPane == nil, isViewLoaded else { return }
    let pane = ReviewPanel(model: model)
    view.addSubview(pane)
    NSLayoutConstraint.activate([
      pane.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      pane.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: Metrics.cardInset),
      pane.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 6),
      pane.bottomAnchor.constraint(equalTo: view.bottomAnchor)
    ])
    reviewPane = pane
  }

  private func syncHeader() {
    let changes = model.changes
    countLabel.stringValue = changedFilesTitle(
      total: changes.changes.count,
      visible: changes.visible.count,
      filter: changes.filter,
      loaded: changes.loaded
    )
    filterToggle.applied = changes.filter.count
  }

  private func syncList() {
    let changes = model.changes
    let visible = changes.visible
    _ = changes.leaveCancels
    showNoMatches(visible.isEmpty && !changes.changes.isEmpty)
    list.update(
      listId: String(changes.listId),
      revision: changes.revision << 6 | changes.filter.mask,
      files: visible,
      selectedPath: changes.selectedPath,
      dirtyPath: changes.dirtyPath,
      onSelect: { changes.select($0) },
      onShown: { [model] in model.changesShown() }
    )
  }

  private func showNoMatches(_ shown: Bool) {
    if shown, noMatches == nil {
      let host = EmptyState(filled: false)
      host.show(title: "No files match the filter", id: "changes.noMatches")
      changesPane.addSubview(host)
      NSLayoutConstraint.activate([
        host.leadingAnchor.constraint(equalTo: changesPane.leadingAnchor),
        host.trailingAnchor.constraint(equalTo: changesPane.trailingAnchor),
        host.topAnchor.constraint(equalTo: changesPane.topAnchor, constant: 32),
        host.bottomAnchor.constraint(equalTo: changesPane.bottomAnchor)
      ])
      noMatches = host
    }
    noMatches?.isHidden = !shown
  }

  private func syncHistory() {
    guard model.tab == .history else { return }
    commitList.update(
      commits: model.commits,
      authors: model.authors,
      reviewed: model.review.reviewed,
      selectedId: model.selectedCommitId,
      pageFailed: model.pageFailed,
      onSelect: { [model] in model.selectCommit($0) },
      onNearEnd: { [model] in model.loadMore() },
      onRetry: { [model] in model.retryLoadMore() },
      onShown: { [model] in model.commitsShown() }
    )
  }

  private func syncFilter() {
    let shown = model.filterShown && model.tab == .changes
    if shown {
      guard popover == nil, filterToggle.window != nil else { return }
      let next = NSPopover()
      next.behavior = .transient
      next.delegate = self
      let controller = FilterPopoverController(
        kinds: StatusKind.allCases,
        counts: StatusFilter.counts(model.changes.changes),
        filter: model.changes.filter,
        onChange: { [model] in model.setChangesFilter($0) },
        onClose: { [model] in model.filterShown = false }
      )
      filterController = controller
      next.contentViewController = controller
      popover = next
      next.show(relativeTo: filterToggle.bounds, of: filterToggle, preferredEdge: .maxY)
    } else if let current = popover {
      popover = nil
      filterController = nil
      current.close()
    }
  }

  private func syncFilterContent() {
    let counts = StatusFilter.counts(model.changes.changes)
    let filter = model.changes.filter
    filterController?.update(counts: counts, filter: filter)
  }
}

@MainActor
final class TabSwitch: NSView {
  private let changes = TabSegment(title: "Changes", id: "tabs.changes")
  private let history = TabSegment(title: "History", id: "tabs.history")
  private let review = TabSegment(title: "Review", id: "tabs.review")
  var onSelect: @MainActor (RepoTab) -> Void = { _ in }

  init() {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    addSubview(changes)
    addSubview(history)
    addSubview(review)
    changes.onPress = { [weak self] in self?.onSelect(.changes) }
    history.onPress = { [weak self] in self?.onSelect(.history) }
    review.onPress = { [weak self] in self?.onSelect(.review) }
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var isFlipped: Bool {
    true
  }

  func update(selected: RepoTab, count: Int) {
    changes.update(active: selected == .changes, count: count)
    history.update(active: selected == .history, count: 0)
    review.update(active: selected == .review, count: 0)
  }

  override func layout() {
    super.layout()
    let inner = bounds.insetBy(dx: 2, dy: 2)
    let width = (inner.width / 3).rounded(.down)
    changes.frame = NSRect(x: inner.minX, y: inner.minY, width: width, height: inner.height)
    history.frame = NSRect(x: inner.minX + width, y: inner.minY, width: width, height: inner.height)
    review.frame = NSRect(x: inner.minX + width * 2, y: inner.minY, width: inner.width - width * 2, height: inner.height)
  }

  override func draw(_ dirtyRect: NSRect) {
    Theme.field.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
  }
}

@MainActor
final class TabSegment: NSView {
  var onPress: @MainActor () -> Void = {}
  private let title: String
  private var active = false
  private var count = 0

  private static let shadow = Theme.color(light: (0x000000, 0.07), dark: (0x000000, 0.35))
  private static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)

  init(title: String, id: String) {
    self.title = title
    super.init(frame: .zero)
    setAccessibilityElement(true)
    setAccessibilityRole(.radioButton)
    setAccessibilityIdentifier(id)
    setAccessibilityLabel(title)
    setAccessibilityEnabled(true)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var isFlipped: Bool {
    true
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  func update(active: Bool, count: Int) {
    guard self.active != active || self.count != count else { return }
    self.active = active
    self.count = count
    setAccessibilityLabel(count > 0 ? "\(title), \(count)" : title)
    setAccessibilitySelected(active)
    needsDisplay = true
  }

  override func mouseDown(with event: NSEvent) {
    onPress()
  }

  override func accessibilityPerformPress() -> Bool {
    onPress()
    return true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    if active {
      drawPill()
    }
    let titleAttributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 13, weight: .medium),
      .foregroundColor: active ? Theme.text : Theme.muted
    ]
    let titleSize = (title as NSString).size(withAttributes: titleAttributes)
    let countText = count > 0 ? count.formatted(.number.notation(.compactName)) : ""
    let countAttributes: [NSAttributedString.Key: Any] = [
      .font: Self.countFont,
      .foregroundColor: Theme.muted
    ]
    let countSize = (countText as NSString).size(withAttributes: countAttributes)
    let badgeWidth = count > 0 ? max(16, ceil(countSize.width) + 10) : 0
    let gap: CGFloat = count > 0 ? 6 : 0
    var x = ((bounds.width - titleSize.width - gap - badgeWidth) / 2).rounded()
    (title as NSString).draw(
      at: NSPoint(x: x, y: ((bounds.height - titleSize.height) / 2).rounded()),
      withAttributes: titleAttributes
    )
    guard count > 0 else { return }
    x += titleSize.width + gap
    let badge = NSRect(x: x, y: ((bounds.height - 16) / 2).rounded(), width: badgeWidth, height: 16)
    Theme.badge.setFill()
    NSBezierPath(roundedRect: badge, xRadius: 6, yRadius: 6).fill()
    (countText as NSString).draw(
      at: NSPoint(x: badge.midX - countSize.width / 2, y: badge.midY - countSize.height / 2),
      withAttributes: countAttributes
    )
  }

  private func drawPill() {
    let rect = bounds
    let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = Self.shadow
    shadow.shadowOffset = NSSize(width: 0, height: -1)
    shadow.shadowBlurRadius = 2
    shadow.set()
    Theme.segmentActive.setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
    let line = NSBezierPath(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), xRadius: 6.75, yRadius: 6.75)
    line.lineWidth = 0.5
    Theme.rowSelectedBorder.setStroke()
    line.stroke()
  }
}

@MainActor
final class FilterToggle: NSButton {
  var applied = 0 {
    didSet {
      guard applied != oldValue else { return }
      refresh()
    }
  }

  private var hovered = false
  private var area: NSTrackingArea?

  init() {
    super.init(frame: .zero)
    let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
    image = NSImage(
      systemSymbolName: "line.3.horizontal.decrease",
      accessibilityDescription: "Filter Options"
    )?.withSymbolConfiguration(config)
    imagePosition = .imageOnly
    isBordered = false
    bezelStyle = .regularSquare
    wantsLayer = true
    layer?.cornerRadius = Metrics.iconRadius
    setAccessibilityIdentifier("filter.button")
    cell?.setAccessibilityIdentifier("filter.button")
    refresh()
  }

  required init?(coder: NSCoder) {
    nil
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
    hovered = true
    refresh()
  }

  override func mouseExited(with event: NSEvent) {
    hovered = false
    refresh()
  }

  private func refresh() {
    let label = applied > 0 ? "Filter Options (\(applied) applied)" : "Filter Options"
    setAccessibilityLabel(label)
    toolTip = label
    contentTintColor = hovered ? Theme.text : applied > 0 ? Theme.accent : Theme.muted
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = (hovered ? Theme.rowHover : .clear).cgColor
    }
  }
}

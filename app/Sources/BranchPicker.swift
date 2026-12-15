import AppKit

@MainActor
final class BranchViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
  private enum Item {
    case header(String)
    case branch(BranchInfo)
  }

  private static let width: CGFloat = 360
  private static let rowHeight: CGFloat = 30
  private static let headerHeight: CGFloat = 28
  private static let maxListHeight: CGFloat = 480
  private static let listBottom: CGFloat = 6
  private static let placeholderHeight: CGFloat = 60

  private let git: GitModel
  private let field = NSTextField()
  private let table = NSTableView()
  private let scroll = NSScrollView()
  private let placeholder = NSTextField(labelWithString: "")
  private var bodyHeight: NSLayoutConstraint?
  private var items: [Item] = []
  private var rows: [BranchInfo] = []
  private var query = ""
  private var highlighted: String?
  private var active: String?

  init(git: GitModel) {
    self.git = git
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError()
  }

  override func loadView() {
    let root = PopoverView()
    root.translatesAutoresizingMaskIntoConstraints = false

    let search = SearchBox(field: field)
    field.delegate = self
    search.translatesAutoresizingMaskIntoConstraints = false

    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("branch"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.headerView = nil
    table.style = .plain
    table.intercellSpacing = .zero
    table.backgroundColor = .clear
    table.selectionHighlightStyle = .none
    table.allowsColumnReordering = false
    table.refusesFirstResponder = true
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.dataSource = self
    table.delegate = self
    table.setAccessibilityIdentifier("branches.list")

    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.scrollerStyle = .overlay
    scroll.automaticallyAdjustsContentInsets = false
    scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: Self.listBottom, right: 0)
    scroll.translatesAutoresizingMaskIntoConstraints = false

    placeholder.font = .systemFont(ofSize: 13)
    placeholder.textColor = Theme.muted
    placeholder.alignment = .center
    placeholder.translatesAutoresizingMaskIntoConstraints = false
    placeholder.setAccessibilityIdentifier("branches.list")

    let body = NSView()
    body.translatesAutoresizingMaskIntoConstraints = false
    body.addSubview(scroll)
    body.addSubview(placeholder)
    root.addSubview(search)
    root.addSubview(body)

    let height = body.heightAnchor.constraint(equalToConstant: Self.placeholderHeight)
    bodyHeight = height
    NSLayoutConstraint.activate([
      root.widthAnchor.constraint(equalToConstant: Self.width),
      search.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
      search.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
      search.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
      search.heightAnchor.constraint(equalToConstant: 30),
      body.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 6),
      body.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      body.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      body.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      height,
      scroll.topAnchor.constraint(equalTo: body.topAnchor),
      scroll.bottomAnchor.constraint(equalTo: body.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: body.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: body.trailingAnchor),
      placeholder.centerXAnchor.constraint(equalTo: body.centerXAnchor),
      placeholder.centerYAnchor.constraint(equalTo: body.centerYAnchor),
    ])
    view = root
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    observe { [weak self] in
      self?.refresh(scrollToActive: true)
    }
  }

  override func viewDidAppear() {
    super.viewDidAppear()
    view.window?.makeFirstResponder(field)
    DispatchQueue.main.async { [field] in
      (field.currentEditor() as? NSTextView)?.setAccessibilityIdentifier("branches.search")
    }
  }

  func controlTextDidBeginEditing(_ notification: Notification) {
    (notification.userInfo?["NSFieldEditor"] as? NSTextView)?.setAccessibilityIdentifier("branches.search")
  }

  func controlTextDidChange(_ notification: Notification) {
    query = field.stringValue
    highlighted = nil
    refresh(scrollToActive: true)
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.moveUp(_:)):
      move(-1)
    case #selector(NSResponder.moveDown(_:)):
      move(1)
    case #selector(NSResponder.insertNewline(_:)):
      if let branch = rows.first(where: { $0.fullName == active }) {
        git.checkout(branch)
      }
    case #selector(NSResponder.cancelOperation(_:)):
      git.branchesShown = false
    default:
      return false
    }
    return true
  }

  func numberOfRows(in tableView: NSTableView) -> Int {
    items.count
  }

  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
    if case .header = items[row] {
      return Self.headerHeight
    }
    return Self.rowHeight
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    switch items[row] {
    case .header(let title):
      return BranchHeaderCell(title: title)
    case .branch(let branch):
      let cell = BranchRowCell(branch: branch, highlighted: branch.fullName == active)
      cell.onHover = { [weak self] in
        self?.setHighlighted(branch.fullName)
      }
      cell.onClick = { [weak self] in
        self?.git.checkout(branch)
      }
      return cell
    }
  }

  private func refresh(scrollToActive: Bool) {
    let local = git.branches.filter { !$0.isRemote }
    let tracked = Set(local.compactMap(\.upstream))
    let remote = git.branches.filter { branch in
      branch.isRemote && !tracked.contains(branch.name) && !tracked.contains(branch.fullName)
    }
    let matches = { [query] (branch: BranchInfo) in
      query.isEmpty || branch.name.localizedCaseInsensitiveContains(query)
    }
    var items: [Item] = []
    var rows: [BranchInfo] = []
    for (title, list) in [("Local", local.filter(matches)), ("Remote", remote.filter(matches))] where !list.isEmpty {
      items.append(.header(title))
      items.append(contentsOf: list.map(Item.branch))
      rows.append(contentsOf: list)
    }
    self.items = items
    self.rows = rows
    active = activeName()
    table.reloadData()

    if rows.isEmpty {
      placeholder.stringValue = !git.branchesLoaded ? "Loading…" : (query.isEmpty ? "No Branches" : "No Matches")
    }
    placeholder.isHidden = !rows.isEmpty
    scroll.isHidden = rows.isEmpty
    let content = items.reduce(CGFloat(0)) { total, item in
      if case .header = item {
        return total + Self.headerHeight
      }
      return total + Self.rowHeight
    }
    bodyHeight?.constant = rows.isEmpty ? Self.placeholderHeight : min(content + Self.listBottom, Self.maxListHeight)
    view.layoutSubtreeIfNeeded()
    preferredContentSize = view.fittingSize
    if scrollToActive {
      scrollToActiveRow()
    }
  }

  private func activeName() -> String? {
    let current = query.isEmpty ? rows.first(where: \.isCurrent)?.fullName : nil
    for name in [highlighted, current] {
      if let name, rows.contains(where: { $0.fullName == name }) {
        return name
      }
    }
    return rows.first?.fullName
  }

  private func scrollToActiveRow() {
    guard let active, let index = items.firstIndex(where: {
      if case .branch(let branch) = $0 {
        return branch.fullName == active
      }
      return false
    }) else { return }
    table.scrollRowToVisible(index)
  }

  private func setHighlighted(_ name: String) {
    guard highlighted != name || active != name else { return }
    highlighted = name
    active = activeName()
    applyHighlight()
  }

  private func applyHighlight() {
    table.enumerateAvailableRowViews { rowView, row in
      guard let cell = rowView.view(atColumn: 0) as? BranchRowCell, case .branch(let branch) = items[row] else { return }
      cell.highlighted = branch.fullName == active
    }
  }

  private func move(_ step: Int) {
    guard !rows.isEmpty else { return }
    let index = rows.firstIndex { $0.fullName == active }
    let next = index.map { min(max($0 + step, 0), rows.count - 1) } ?? (step > 0 ? 0 : rows.count - 1)
    highlighted = rows[next].fullName
    active = activeName()
    applyHighlight()
    scrollToActiveRow()
  }
}

@MainActor
private final class SearchBox: NSView {
  init(field: NSTextField) {
    super.init(frame: .zero)
    let icon = NSImageView()
    icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
    icon.contentTintColor = Theme.muted
    icon.translatesAutoresizingMaskIntoConstraints = false
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = .systemFont(ofSize: 15)
    field.textColor = Theme.text
    field.placeholderAttributedString = NSAttributedString(
      string: "Filter branches",
      attributes: [.foregroundColor: Theme.muted, .font: NSFont.systemFont(ofSize: 15)]
    )
    field.cell?.sendsActionOnEndEditing = false
    field.translatesAutoresizingMaskIntoConstraints = false
    field.setAccessibilityIdentifier("branches.search")
    field.cell?.setAccessibilityIdentifier("branches.search")
    addSubview(icon)
    addSubview(field)
    NSLayoutConstraint.activate([
      icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      icon.centerYAnchor.constraint(equalTo: centerYAnchor),
      icon.widthAnchor.constraint(equalToConstant: 16),
      field.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
      field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
      field.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  required init?(coder: NSCoder) {
    fatalError()
  }

  override func draw(_ dirtyRect: NSRect) {
    Theme.field.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
  }
}

@MainActor
private final class BranchHeaderCell: NSView {
  init(title: String) {
    super.init(frame: .zero)
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: 11.5, weight: .medium)
    label.textColor = Theme.muted
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
    ])
  }

  required init?(coder: NSCoder) {
    fatalError()
  }
}

@MainActor
private final class BranchRowCell: NSView {
  var onHover: (() -> Void)?
  var onClick: (() -> Void)?
  var highlighted: Bool {
    didSet {
      if highlighted != oldValue {
        needsDisplay = true
      }
    }
  }

  init(branch: BranchInfo, highlighted: Bool) {
    self.highlighted = highlighted
    super.init(frame: .zero)

    let check = NSImageView()
    check.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
    check.contentTintColor = Theme.accent
    check.isHidden = !branch.isCurrent
    check.translatesAutoresizingMaskIntoConstraints = false

    let icon = NSImageView()
    icon.image = OcticonRenderer.image(.gitBranch, size: 13)
    icon.contentTintColor = Theme.muted
    icon.translatesAutoresizingMaskIntoConstraints = false

    let name = NSTextField(labelWithString: branch.name)
    name.font = .systemFont(ofSize: 13, weight: branch.isCurrent ? .semibold : .regular)
    name.textColor = Theme.text
    name.lineBreakMode = .byTruncatingMiddle
    name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    name.translatesAutoresizingMaskIntoConstraints = false

    let tree = NSImageView()
    tree.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 11, weight: .regular))
    tree.contentTintColor = Theme.muted
    tree.isHidden = branch.worktree == nil
    tree.setContentCompressionResistancePriority(.required, for: .horizontal)
    tree.translatesAutoresizingMaskIntoConstraints = false

    let counts = NSTextField(labelWithString: Self.counts(branch))
    counts.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
    counts.textColor = Theme.muted
    counts.lineBreakMode = .byTruncatingTail
    counts.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    counts.translatesAutoresizingMaskIntoConstraints = false

    let age = NSTextField(labelWithString: Self.age(branch))
    age.font = .systemFont(ofSize: 12)
    age.textColor = Theme.muted
    age.alignment = .right
    age.translatesAutoresizingMaskIntoConstraints = false

    for subview in [check, icon, name, tree, counts, age] {
      addSubview(subview)
    }
    NSLayoutConstraint.activate([
      check.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      check.widthAnchor.constraint(equalToConstant: 16),
      check.centerYAnchor.constraint(equalTo: centerYAnchor),
      icon.leadingAnchor.constraint(equalTo: check.trailingAnchor, constant: 4),
      icon.widthAnchor.constraint(equalToConstant: 16),
      icon.centerYAnchor.constraint(equalTo: centerYAnchor),
      name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
      name.centerYAnchor.constraint(equalTo: centerYAnchor),
      tree.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 8),
      tree.trailingAnchor.constraint(equalTo: counts.leadingAnchor, constant: branch.worktree == nil ? 0 : -4),
      tree.widthAnchor.constraint(equalToConstant: branch.worktree == nil ? 0 : 13),
      tree.centerYAnchor.constraint(equalTo: centerYAnchor),
      counts.widthAnchor.constraint(lessThanOrEqualToConstant: 150),
      counts.centerYAnchor.constraint(equalTo: centerYAnchor),
      counts.trailingAnchor.constraint(equalTo: age.leadingAnchor, constant: -14),
      age.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      age.widthAnchor.constraint(equalToConstant: 58),
      age.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])

    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(branch.name)
    setAccessibilityValue(branch.worktree ?? "")
    toolTip = branch.worktree.map { "Checked out in \(RepositoryList.shorten($0))" }
    setAccessibilityIdentifier("branches.row")
    setAccessibilitySelected(branch.isCurrent)
  }

  required init?(coder: NSCoder) {
    fatalError()
  }

  override func draw(_ dirtyRect: NSRect) {
    guard highlighted else { return }
    Theme.rowHover.setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 0), xRadius: 9, yRadius: 9).fill()
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas {
      removeTrackingArea(area)
    }
    addTrackingArea(NSTrackingArea(
      rect: .zero,
      options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
      owner: self
    ))
  }

  override func mouseEntered(with event: NSEvent) {
    onHover?()
  }

  override func mouseMoved(with event: NSEvent) {
    onHover?()
  }

  override func mouseDown(with event: NSEvent) {
    onClick?()
  }

  override func accessibilityPerformPress() -> Bool {
    onClick?()
    return true
  }

  private static func counts(_ branch: BranchInfo) -> String {
    var parts: [String] = []
    if branch.upstream != nil, branch.ahead > 0 {
      parts.append("↑ \(format(branch.ahead, capped: branch.countsCapped))")
    }
    if branch.upstream != nil, branch.behind > 0 {
      parts.append("↓ \(format(branch.behind, capped: branch.countsCapped))")
    }
    if let worktree = branch.worktree {
      parts.append((worktree as NSString).lastPathComponent)
    }
    return parts.joined(separator: " ")
  }

  private static func format(_ value: UInt32, capped: Bool) -> String {
    capped && value >= 10000 ? "10000+" : Int(value).formatted(.number.notation(.compactName))
  }

  private static func age(_ branch: BranchInfo) -> String {
    guard branch.tipTimeUnix > 0 else { return "" }
    return RelativeTime.string(branch.tipTimeUnix)
  }
}

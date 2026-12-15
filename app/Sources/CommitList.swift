import AppKit

@MainActor
final class CommitListCoordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
  private weak var table: NSTableView?
  private var commits: [CommitSummary] = []
  private var authors: [String: [Person]] = [:]
  private var pageFailed = false
  private var reviewed: Set<String> = []
  private var onSelect: @MainActor (String) -> Void = { _ in }
  private var onNearEnd: @MainActor () -> Void = {}
  private var onRetry: @MainActor () -> Void = {}
  private var onShown: @MainActor () -> Void = {}
  private var syncing = false

  func makeScroll() -> NSScrollView {
    let table = FocusTable()
    table.headerView = nil
    table.style = .plain
    table.rowHeight = 50
    table.intercellSpacing = .zero
    table.usesAutomaticRowHeights = false
    table.allowsEmptySelection = true
    table.backgroundColor = .clear
    table.focusRingType = .none
    table.gridStyleMask = []
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("commit"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.dataSource = self
    table.delegate = self
    table.setAccessibilityIdentifier("history.commitList")
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    self.table = table
    return scroll
  }

  func update(
    commits: [CommitSummary],
    authors: [String: [Person]],
    reviewed: Set<String>,
    selectedId: String?,
    pageFailed: Bool,
    onSelect: @escaping @MainActor (String) -> Void,
    onNearEnd: @escaping @MainActor () -> Void,
    onRetry: @escaping @MainActor () -> Void,
    onShown: @escaping @MainActor () -> Void
  ) {
    self.onSelect = onSelect
    self.onNearEnd = onNearEnd
    self.onRetry = onRetry
    self.onShown = onShown
    if let table {
      let old = self.commits
      let failedChanged = self.pageFailed != pageFailed
      if old.count != commits.count || old.first?.id != commits.first?.id {
        let hadFooter = self.pageFailed
        self.commits = commits
        self.pageFailed = pageFailed
        if !old.isEmpty, commits.count > old.count, old.first?.id == commits.first?.id, !hadFooter, !pageFailed {
          table.insertRows(at: IndexSet(old.count..<commits.count), withAnimation: [])
        } else {
          table.reloadData()
        }
      } else if failedChanged {
        self.pageFailed = pageFailed
        if pageFailed {
          table.insertRows(at: IndexSet(integer: commits.count), withAnimation: [])
        } else {
          table.removeRows(at: IndexSet(integer: commits.count), withAnimation: [])
        }
      }
      if self.reviewed != reviewed {
        self.reviewed = reviewed
        let visible = table.rows(in: table.visibleRect)
        if visible.length > 0 {
          table.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<NSMaxRange(visible)), columnIndexes: [0])
        }
      }
      if self.authors != authors {
        self.authors = authors
        let visible = table.rows(in: table.visibleRect)
        if visible.length > 0 {
          table.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<NSMaxRange(visible)), columnIndexes: [0])
        }
      }
    }
    select(selectedId)
  }

  private func select(_ id: String?) {
    guard let table else { return }
    let row = id.flatMap { id in commits.firstIndex { $0.id == id } } ?? -1
    guard row != table.selectedRow else { return }
    syncing = true
    if row >= 0 {
      table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
      table.scrollRowToVisible(row)
    } else if id == nil || commits.isEmpty {
      table.deselectAll(nil)
    }
    syncing = false
  }

  func numberOfRows(in tableView: NSTableView) -> Int {
    commits.count + (pageFailed ? 1 : 0)
  }

  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
    row < commits.count
  }

  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
    guard row < commits.count else { return NSTableRowView() }
    let id = NSUserInterfaceItemIdentifier("commitRowView")
    return tableView.makeView(withIdentifier: id, owner: nil) as? ListRowView ?? ListRowView(id, style: .commit)
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard row < commits.count else {
      let id = NSUserInterfaceItemIdentifier("commitRetryRow")
      let cell = tableView.makeView(withIdentifier: id, owner: nil) as? RetryCell ?? RetryCell(id)
      cell.onRetry = { [weak self] in self?.onRetry() }
      return cell
    }
    onShown()
    if row >= commits.count - 40 {
      onNearEnd()
    }
    let id = NSUserInterfaceItemIdentifier("commitRow")
    let cell = tableView.makeView(withIdentifier: id, owner: nil) as? CommitCell ?? CommitCell(id)
    let commit = commits[row]
    cell.configure(
      commit,
      people: authors[commit.id] ?? [Person(name: commit.authorName, email: commit.authorEmail)],
      reviewed: reviewed.contains(commit.id)
    )
    return cell
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    guard !syncing, let table, table.selectedRow >= 0, table.selectedRow < commits.count else { return }
    onSelect(commits[table.selectedRow].id)
  }
}

private final class RetryCell: NSView {
  var onRetry: @MainActor () -> Void = {}

  init(_ id: NSUserInterfaceItemIdentifier) {
    super.init(frame: .zero)
    identifier = id
    let label = NSTextField(labelWithString: "Couldn't load more commits")
    label.font = .systemFont(ofSize: 12)
    label.textColor = Theme.muted
    let button = NSButton(title: "Retry", target: self, action: #selector(retry))
    button.bezelStyle = .rounded
    button.controlSize = .small
    button.setAccessibilityIdentifier("history.retryLoadMore")
    let stack = NSStackView(views: [label, button])
    stack.orientation = .horizontal
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  required init?(coder: NSCoder) {
    fatalError()
  }

  @objc private func retry() {
    onRetry()
  }
}

private final class ReviewedBadge: NSView {
  static let size = NSSize(width: 62, height: 16)

  override init(frame: NSRect) {
    super.init(frame: frame)
    isHidden = true
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    setAccessibilityIdentifier("history.reviewedBadge")
    setAccessibilityLabel("Reviewed")
  }

  required init?(coder: NSCoder) {
    fatalError()
  }

  override var isFlipped: Bool {
    true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    Theme.statusAdded.withAlphaComponent(0.16).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
    let text = NSAttributedString(
      string: "Reviewed",
      attributes: [.font: NSFont.systemFont(ofSize: 10.5, weight: .medium), .foregroundColor: Theme.statusAdded]
    )
    let size = text.size()
    text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
  }
}

private final class CommitCell: NSView {
  private let avatar = NSImageView()
  private let badge = ReviewedBadge()
  private var commitId = ""
  private var subject = ""
  private var byline = ""
  private var loads: [String: Task<Void, Never>] = [:]

  private static let subjectFont = NSFont.systemFont(ofSize: 13)
  private static let bylineFont = NSFont.systemFont(ofSize: 12)
  private static let paragraph: NSParagraphStyle = {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    return style
  }()

  init(_ id: NSUserInterfaceItemIdentifier) {
    super.init(frame: .zero)
    identifier = id
    setAccessibilityElement(true)
    setAccessibilityRole(.cell)
    setAccessibilityIdentifier("history.commitRow")
    avatar.imageScaling = .scaleAxesIndependently
    avatar.wantsLayer = true
    avatar.layer?.cornerRadius = 12
    avatar.layer?.masksToBounds = true
    avatar.setAccessibilityElement(false)
    addSubview(avatar)
    addSubview(badge)
  }

  required init?(coder: NSCoder) {
    fatalError()
  }

  override var isFlipped: Bool {
    true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil {
      cancelLoads()
    }
  }

  override func layout() {
    super.layout()
    let inset = (superview as? ListRowView)?.inset ?? 10
    avatar.frame = NSRect(x: inset + 10, y: (bounds.height - 24) / 2, width: 24, height: 24)
    badge.frame = NSRect(
      x: bounds.width - inset - 10 - ReviewedBadge.size.width,
      y: 10.5,
      width: ReviewedBadge.size.width,
      height: ReviewedBadge.size.height
    )
    needsDisplay = true
  }

  private func cancelLoads() {
    for task in loads.values {
      task.cancel()
    }
    loads.removeAll()
  }

  func configure(_ commit: CommitSummary, people: [Person], reviewed: Bool) {
    cancelLoads()
    badge.isHidden = !reviewed
    needsLayout = true
    commitId = commit.id
    let names = switch people.count {
    case 1: people[0].name
    case 2: "\(people[0].name), \(people[1].name)"
    default: "\(people.count) people"
    }
    subject = commit.summary
    byline = "\(names) · \(RelativeTime.string(commit.timeUnix))"
    setAccessibilityLabel("\(subject), \(byline)" + (reviewed ? ", reviewed" : ""))
    let person = people[0]
    avatar.image = AvatarStore.shared.cached(person.email) ?? AvatarStore.shared.placeholder(person)
    requestImage(person, for: commit.id)
    needsDisplay = true
  }

  private func requestImage(_ person: Person, for id: String) {
    let email = person.email
    guard loads[email] == nil, AvatarStore.shared.canLoad(email) else { return }
    loads[email] = Task { [weak self] in
      let image = await AvatarStore.shared.load(email)
      guard let self, !Task.isCancelled else { return }
      loads[email] = nil
      if let image, commitId == id {
        avatar.image = image
      }
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    let inset = (superview as? ListRowView)?.inset ?? 10
    let x = inset + 10 + 24 + 8
    let width = max(0, bounds.width - x - inset - 10)
    let subjectWidth = badge.isHidden ? width : max(0, width - ReviewedBadge.size.width - 6)
    Self.draw(subject, Self.subjectFont, Theme.text, NSRect(x: x, y: 10, width: subjectWidth, height: 17))
    Self.draw(byline, Self.bylineFont, Theme.muted, NSRect(x: x, y: 27, width: width, height: 15))
  }

  private static func draw(_ text: String, _ font: NSFont, _ color: NSColor, _ rect: NSRect) {
    let glyphH = ceil(font.ascender - font.descender)
    let y = rect.minY + floor((rect.height - glyphH) / 2)
    NSAttributedString(
      string: text,
      attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    ).draw(
      with: NSRect(x: rect.minX, y: y, width: rect.width, height: glyphH),
      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
    )
  }
}

enum RelativeTime {
  static func string(_ unix: Int64, now: Date = Date()) -> String {
    let sec = max(0, Int(now.timeIntervalSince1970) - Int(unix))
    let min = sec / 60
    let hr = min / 60
    let day = hr / 24
    switch true {
    case sec < 60: return "now"
    case min < 60: return "\(min) min"
    case hr < 24: return "\(hr) h"
    case day < 2: return "Yesterday"
    case day < 7: return "\(day) days"
    case day < 14: return "1 week"
    case day < 30: return "\(day / 7) weeks"
    case day < 365: return "\(max(1, day / 30)) mo"
    default: return "\(day / 365) y"
    }
  }

  static func ago(_ unix: Int64, now: Date = Date()) -> String {
    let text = string(unix, now: now)
    switch text {
    case "now": return "just now"
    case "Yesterday": return "yesterday"
    default: return "\(text) ago"
    }
  }
}

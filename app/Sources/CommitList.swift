import AppKit
import SwiftUI

struct CommitListView: NSViewRepresentable {
  let commits: [CommitSummary]
  let authors: [String: [Person]]
  let selectedId: String?
  let pageFailed: Bool
  let onSelect: @MainActor (String) -> Void
  let onNearEnd: @MainActor () -> Void
  let onRetry: @MainActor () -> Void
  let onShown: @MainActor () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeNSView(context: Context) -> NSScrollView {
    let table = FocusTable()
    table.headerView = nil
    table.style = .plain
    table.rowHeight = 50
    table.intercellSpacing = .zero
    table.usesAutomaticRowHeights = false
    table.allowsEmptySelection = true
    table.backgroundColor = .clear
    table.gridStyleMask = []
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("commit"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.dataSource = context.coordinator
    table.delegate = context.coordinator
    table.setAccessibilityIdentifier("history.commitList")
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    context.coordinator.table = table
    return scroll
  }

  func updateNSView(_ nsView: NSScrollView, context: Context) {
    let c = context.coordinator
    c.onSelect = onSelect
    c.onNearEnd = onNearEnd
    c.onRetry = onRetry
    c.onShown = onShown
    if let table = c.table {
      let old = c.commits
      let failedChanged = c.pageFailed != pageFailed
      if old.count != commits.count || old.first?.id != commits.first?.id {
        let hadFooter = c.pageFailed
        c.commits = commits
        c.pageFailed = pageFailed
        if !old.isEmpty, commits.count > old.count, old.first?.id == commits.first?.id, !hadFooter, !pageFailed {
          table.insertRows(at: IndexSet(old.count..<commits.count), withAnimation: [])
        } else {
          table.reloadData()
        }
      } else if failedChanged {
        c.pageFailed = pageFailed
        if pageFailed {
          table.insertRows(at: IndexSet(integer: commits.count), withAnimation: [])
        } else {
          table.removeRows(at: IndexSet(integer: commits.count), withAnimation: [])
        }
      }
      if c.authors != authors {
        c.authors = authors
        let visible = table.rows(in: table.visibleRect)
        if visible.length > 0 {
          table.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<NSMaxRange(visible)), columnIndexes: [0])
        }
      }
    }
    c.select(selectedId)
  }

  @MainActor
  final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    weak var table: NSTableView?
    var commits: [CommitSummary] = []
    var authors: [String: [Person]] = [:]
    var onSelect: @MainActor (String) -> Void = { _ in }
    var onNearEnd: @MainActor () -> Void = {}
    var onRetry: @MainActor () -> Void = {}
    var pageFailed = false
    var onShown: @MainActor () -> Void = {}
    private var syncing = false

    func select(_ id: String?) {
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
      cell.configure(commit, people: authors[commit.id] ?? [Person(name: commit.authorName, email: commit.authorEmail)])
      return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
      guard !syncing, let table, table.selectedRow >= 0, table.selectedRow < commits.count else { return }
      onSelect(commits[table.selectedRow].id)
    }
  }
}

private final class RetryCell: NSView {
  var onRetry: @MainActor () -> Void = {}

  init(_ id: NSUserInterfaceItemIdentifier) {
    super.init(frame: .zero)
    identifier = id
    let label = NSTextField(labelWithString: "Couldn't load more commits")
    label.font = .systemFont(ofSize: 12)
    label.textColor = .secondaryLabelColor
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

private final class CommitCell: NSView {
  private var commitId = ""
  private var title = NSAttributedString()
  private var people: [Person] = []
  private var attribution = ""
  private var loads: [String: Task<Void, Never>] = [:]

  private static let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
  private static let bylineFont = NSFont.systemFont(ofSize: 11)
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
  }

  required init?(coder: NSCoder) {
    fatalError()
  }

  override var isFlipped: Bool {
    true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    configureTitle()
    needsDisplay = true
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil {
      cancelLoads()
    }
  }

  private func cancelLoads() {
    for task in loads.values {
      task.cancel()
    }
    loads.removeAll()
  }

  private func requestImage(_ person: Person) {
    let email = person.email
    guard loads[email] == nil, AvatarStore.shared.canLoad(email) else { return }
    loads[email] = Task { [weak self] in
      let image = await AvatarStore.shared.load(email)
      guard let self, !Task.isCancelled else { return }
      loads[email] = nil
      if image != nil {
        needsDisplay = true
      }
    }
  }

  func configure(_ commit: CommitSummary, people: [Person]) {
    cancelLoads()
    commitId = commit.id
    self.people = people
    let names = switch people.count {
    case 1: people[0].name
    case 2: "\(people[0].name), \(people[1].name)"
    default: "\(people.count) people"
    }
    attribution = "\(names) • \(RelativeTime.string(commit.timeUnix))"
    title = NSAttributedString(string: commit.summary)
    configureTitle()
    setAccessibilityLabel("\(commit.summary), \(attribution)")
    needsDisplay = true
  }

  private func configureTitle() {
    title = NSAttributedString(
      string: title.string,
      attributes: [.font: Self.titleFont, .foregroundColor: Palette.text, .paragraphStyle: Self.paragraph]
    )
  }

  override func draw(_ dirtyRect: NSRect) {
    let selected = (superview as? ListRowView)?.isSelected ?? false
    let width = bounds.width - 10 - 15
    drawLine(title, font: Self.titleFont, top: 3.25, lineHeight: 18, x: 10, width: width)

    let shown = people.count > 4 ? Array(people.prefix(3)) : people
    let stackWidth: CGFloat = switch people.count {
    case 1: 20
    case 2: 25
    case 3: 30
    default: 40
    }
    for (i, person) in shown.enumerated().reversed() {
      let rect = NSRect(x: 10 + CGFloat(i) * 5, y: 25, width: 16, height: 16)
      let image = AvatarStore.shared.cached(person.email) ?? AvatarStore.shared.placeholder(person)
      requestImage(person)
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(ovalIn: rect).addClip()
      image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
      NSGraphicsContext.restoreGraphicsState()
    }

    let byline = NSAttributedString(
      string: attribution,
      attributes: [
        .font: Self.bylineFont,
        .foregroundColor: selected ? Palette.text : Palette.secondaryText,
        .paragraphStyle: Self.paragraph,
      ]
    )
    let x = 10 + stackWidth
    drawLine(byline, font: Self.bylineFont, top: 23.75, lineHeight: 16.5, x: x, width: bounds.width - x - 15)
  }

  private func drawLine(_ s: NSAttributedString, font: NSFont, top: CGFloat, lineHeight: CGFloat, x: CGFloat, width: CGFloat) {
    let glyphH = font.ascender - font.descender
    let y = top + (lineHeight - glyphH) / 2
    s.draw(with: NSRect(x: x, y: y, width: max(0, width), height: ceil(glyphH)), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
  }
}

@MainActor
enum RelativeTime {
  private static let formatter: RelativeDateTimeFormatter = {
    let f = RelativeDateTimeFormatter()
    f.locale = Locale(identifier: "en_US")
    f.dateTimeStyle = .named
    f.unitsStyle = .full
    return f
  }()

  static func string(_ unix: Int64, now: Date = Date()) -> String {
    let delta = TimeInterval(unix) - now.timeIntervalSince1970
    let sign = delta < 0 ? -1 : 1
    let sec = Int((abs(delta)).rounded())
    let min = Int((Double(sec) / 60).rounded())
    let hr = Int((Double(min) / 60).rounded())
    let day = Int((Double(hr) / 24).rounded())
    let month = Int((Double(day) / 30).rounded())
    let year = Int((Double(month) / 12).rounded())
    var c = DateComponents()
    if sec < 45 {
      c.second = sec * sign
    } else if min < 45 {
      c.minute = min * sign
    } else if hr < 24 {
      c.hour = hr * sign
    } else if day < 30 {
      c.day = day * sign
    } else if month < 18 {
      c.month = month * sign
    } else {
      c.year = year * sign
    }
    return formatter.localizedString(from: c)
  }
}

import AppKit

private enum RepoMetrics {
  static let width: CGFloat = 380
  static let rowHeight: CGFloat = 30
  static let rowRadius: CGFloat = 9
  static let inset: CGFloat = 6
  static let maxListHeight: CGFloat = 440
  static let searchTop: CGFloat = 10
  static let searchHeight: CGFloat = 30
  static let searchBottom: CGFloat = 6
  static let footerHeight: CGFloat = 43
  static let emptyHeight: CGFloat = 60
  static let dot: CGFloat = 7
}

private final class RepoDot: NSView {
  override var intrinsicContentSize: NSSize {
    NSSize(width: RepoMetrics.dot, height: RepoMetrics.dot)
  }

  override func draw(_ dirtyRect: NSRect) {
    Theme.repoDirty.setFill()
    NSBezierPath(ovalIn: bounds).fill()
  }
}

private final class FlippedView: NSView {
  override var isFlipped: Bool {
    true
  }
}

private final class FieldBox: NSView {
  override func draw(_ dirtyRect: NSRect) {
    Theme.field.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: RepoMetrics.rowRadius, yRadius: RepoMetrics.rowRadius).fill()
  }
}

private final class Hairline: NSView {
  override func draw(_ dirtyRect: NSRect) {
    Theme.cardBorder.setFill()
    bounds.fill()
  }
}

@MainActor
private class HoverRow: NSView {
  var highlighted = false {
    didSet {
      if highlighted != oldValue {
        needsDisplay = true
      }
    }
  }
  var onHover: (() -> Void)?
  var onClick: (() -> Void)?
  private var area: NSTrackingArea?

  override func draw(_ dirtyRect: NSRect) {
    guard highlighted else { return }
    Theme.rowHover.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: RepoMetrics.rowRadius, yRadius: RepoMetrics.rowRadius).fill()
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let area {
      removeTrackingArea(area)
    }
    let next = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways], owner: self)
    addTrackingArea(next)
    area = next
  }

  override func mouseEntered(with event: NSEvent) {
    onHover?()
  }

  override func mouseMoved(with event: NSEvent) {
    if !highlighted {
      onHover?()
    }
  }

  override func mouseDown(with event: NSEvent) {}

  override func mouseUp(with event: NSEvent) {
    if bounds.contains(convert(event.locationInWindow, from: nil)) {
      onClick?()
    }
  }

  override func accessibilityPerformPress() -> Bool {
    onClick?()
    return true
  }
}

@MainActor
private final class RepoRowView: HoverRow {
  let item: RepositoryItem
  private let onShow: () -> Void
  private let onRemove: () -> Void

  init(item: RepositoryItem, current: Bool, dirty: Bool, onShow: @escaping () -> Void, onRemove: @escaping () -> Void) {
    self.item = item
    self.onShow = onShow
    self.onRemove = onRemove
    super.init(frame: .zero)
    let check = NSImageView()
    check.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
    check.contentTintColor = Theme.accent
    check.isHidden = !current
    check.setAccessibilityElement(false)
    let name = NSTextField(labelWithString: item.name)
    name.font = .systemFont(ofSize: 13, weight: current ? .semibold : .regular)
    name.textColor = Theme.text
    name.lineBreakMode = .byTruncatingTail
    name.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    name.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    name.setAccessibilityElement(false)
    let path = NSTextField(labelWithString: item.shortPath)
    path.font = .systemFont(ofSize: 12)
    path.textColor = Theme.muted
    path.lineBreakMode = .byTruncatingMiddle
    path.alignment = .right
    path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    path.setAccessibilityElement(false)
    let dot = RepoDot()
    dot.isHidden = !dirty
    dot.setAccessibilityElement(dirty)
    dot.setAccessibilityLabel("Uncommitted changes")
    dot.setAccessibilityIdentifier("repos.dirty")
    for view in [check, name, dot, path] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      check.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      check.centerYAnchor.constraint(equalTo: centerYAnchor),
      check.widthAnchor.constraint(equalToConstant: 14),
      name.leadingAnchor.constraint(equalTo: check.trailingAnchor, constant: 8),
      name.centerYAnchor.constraint(equalTo: centerYAnchor),
      dot.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 6),
      dot.centerYAnchor.constraint(equalTo: centerYAnchor),
      path.leadingAnchor.constraint(greaterThanOrEqualTo: dot.trailingAnchor, constant: 12),
      path.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
      path.centerYAnchor.constraint(equalTo: centerYAnchor)
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityIdentifier("repos.row")
    setAccessibilityLabel("\(item.name), \(item.shortPath)")
    setAccessibilitySelected(current)
    let menu = NSMenu()
    let show = NSMenuItem(title: "Show in Finder", action: #selector(showInFinder), keyEquivalent: "")
    show.target = self
    let remove = NSMenuItem(title: "Remove from List", action: #selector(removeFromList), keyEquivalent: "")
    remove.target = self
    menu.items = [show, remove]
    self.menu = menu
  }

  required init?(coder: NSCoder) {
    fatalError()
  }

  @objc private func showInFinder() {
    onShow()
  }

  @objc private func removeFromList() {
    onRemove()
  }
}

@MainActor
private final class AddRow: HoverRow {
  init() {
    super.init(frame: .zero)
    let icon = NSImageView()
    icon.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
    icon.contentTintColor = Theme.muted
    icon.setAccessibilityElement(false)
    let title = NSTextField(labelWithString: "Add…")
    title.font = .systemFont(ofSize: 13)
    title.textColor = Theme.text
    title.setAccessibilityElement(false)
    for view in [icon, title] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      icon.centerYAnchor.constraint(equalTo: centerYAnchor),
      icon.widthAnchor.constraint(equalToConstant: 14),
      title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
      title.centerYAnchor.constraint(equalTo: centerYAnchor)
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityIdentifier("repos.add")
    setAccessibilityLabel("Add…")
  }

  required init?(coder: NSCoder) {
    fatalError()
  }
}

@MainActor
final class RepoPickerController: NSViewController, NSTextFieldDelegate {
  private let model: RepoModel
  private let field = NSTextField()
  private let scroll = NSScrollView()
  private let document = FlippedView()
  private let empty = NSTextField(labelWithString: "")
  private let addRow = AddRow()
  private var rows: [RepoRowView] = []
  private var items: [RepositoryItem] = []
  private var query = LaunchArgs.current.repoSearch ?? ""
  private var highlighted: String?
  private var listHeight: NSLayoutConstraint?

  init(model: RepoModel) {
    self.model = model
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError()
  }

  override func loadView() {
    let root = PopoverView()
    let box = FieldBox()
    let glass = NSImageView()
    glass.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
    glass.contentTintColor = Theme.muted
    glass.setAccessibilityElement(false)
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = .systemFont(ofSize: 13)
    field.textColor = Theme.text
    field.placeholderString = "Search"
    field.cell?.sendsActionOnEndEditing = false
    field.stringValue = query
    field.delegate = self
    field.setAccessibilityIdentifier("repos.search")
    let divider = Hairline()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay
    scroll.documentView = document
    scroll.setAccessibilityIdentifier("repos.list")
    empty.font = .systemFont(ofSize: 13)
    empty.textColor = Theme.muted
    empty.alignment = .center
    empty.setAccessibilityIdentifier("repos.list")
    addRow.onClick = { [model] in model.addFromPicker() }
    addRow.onHover = { [weak self] in self?.setHighlight(nil) }
    let views: [NSView] = [box, glass, field, scroll, empty, divider, addRow]
    for view in views {
      view.translatesAutoresizingMaskIntoConstraints = false
    }
    root.addSubview(box)
    box.addSubview(glass)
    box.addSubview(field)
    root.addSubview(scroll)
    root.addSubview(empty)
    root.addSubview(divider)
    root.addSubview(addRow)
    let height = scroll.heightAnchor.constraint(equalToConstant: 0)
    listHeight = height
    NSLayoutConstraint.activate([
      root.widthAnchor.constraint(equalToConstant: RepoMetrics.width),
      box.topAnchor.constraint(equalTo: root.topAnchor, constant: RepoMetrics.searchTop),
      box.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
      box.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
      box.heightAnchor.constraint(equalToConstant: RepoMetrics.searchHeight),
      glass.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10),
      glass.centerYAnchor.constraint(equalTo: box.centerYAnchor),
      field.leadingAnchor.constraint(equalTo: glass.trailingAnchor, constant: 6),
      field.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
      field.centerYAnchor.constraint(equalTo: box.centerYAnchor),
      scroll.topAnchor.constraint(equalTo: box.bottomAnchor, constant: RepoMetrics.searchBottom),
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      height,
      empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
      empty.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      empty.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      divider.topAnchor.constraint(equalTo: scroll.bottomAnchor),
      divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      divider.heightAnchor.constraint(equalToConstant: 0.5),
      addRow.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 6),
      addRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: RepoMetrics.inset),
      addRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -RepoMetrics.inset),
      addRow.heightAnchor.constraint(equalToConstant: RepoMetrics.rowHeight),
      addRow.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -6)
    ])
    view = root
    observe { [weak self] in
      self?.reload()
    }
  }

  override func viewDidAppear() {
    super.viewDidAppear()
    view.window?.makeFirstResponder(field)
    DispatchQueue.main.async { [model] in
      model.pickerAppeared()
    }
  }

  private var currentPath: String? {
    model.path.map { model.repositories.parent(of: $0) ?? $0 }
  }

  private var placeholder: String {
    if !model.repositories.loaded {
      return "Loading…"
    }
    return query.isEmpty ? "No Repositories" : "No Matches"
  }

  private var active: String? {
    for path in [highlighted, query.isEmpty ? currentPath : nil] {
      if let path, items.contains(where: { $0.path == path }) {
        return path
      }
    }
    return items.first?.path
  }

  private func reload() {
    let all = model.repositories.items
    let current = currentPath
    _ = model.repositories.loaded
    items = all.filter { $0.matches(query) }
    var dirty = model.repositories.dirty
    if let current, model.changes.loaded {
      if model.changes.changes.isEmpty {
        dirty.remove(current)
      } else {
        dirty.insert(current)
      }
    }
    rebuild(current: current, dirty: dirty)
  }

  private func rebuild(current: String?, dirty: Set<String>) {
    for row in rows {
      row.removeFromSuperview()
    }
    rows = items.map { item in
      let row = RepoRowView(
        item: item,
        current: item.path == current,
        dirty: dirty.contains(item.path),
        onShow: { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) },
        onRemove: { [model] in model.repositories.remove(item.path) }
      )
      row.onHover = { [weak self] in self?.setHighlight(item.path) }
      row.onClick = { [model] in model.switchTo(item) }
      return row
    }
    let width = RepoMetrics.width - RepoMetrics.inset * 2
    for (index, row) in rows.enumerated() {
      row.frame = NSRect(
        x: RepoMetrics.inset,
        y: RepoMetrics.inset / 2 + CGFloat(index) * RepoMetrics.rowHeight,
        width: width,
        height: RepoMetrics.rowHeight
      )
      document.addSubview(row)
    }
    let content = CGFloat(rows.count) * RepoMetrics.rowHeight + RepoMetrics.inset
    document.frame = NSRect(x: 0, y: 0, width: RepoMetrics.width, height: content)
    let isEmpty = rows.isEmpty
    empty.isHidden = !isEmpty
    scroll.isHidden = isEmpty
    empty.stringValue = placeholder
    listHeight?.constant = isEmpty ? RepoMetrics.emptyHeight : min(content, RepoMetrics.maxListHeight)
    applyHighlight(scroll: true)
    preferredContentSize = NSSize(width: RepoMetrics.width, height: fittingHeight())
  }

  private func fittingHeight() -> CGFloat {
    let list = listHeight?.constant ?? 0
    return RepoMetrics.searchTop + RepoMetrics.searchHeight + RepoMetrics.searchBottom + list + 0.5 + 6 + RepoMetrics.rowHeight + 6
  }

  private func applyHighlight(scroll shouldScroll: Bool) {
    let path = active
    for row in rows {
      row.highlighted = row.item.path == path
      if shouldScroll, row.highlighted {
        document.scrollToVisible(row.frame)
      }
    }
  }

  private func setHighlight(_ path: String?) {
    highlighted = path
    for row in rows {
      row.highlighted = path.map { row.item.path == $0 } ?? false
    }
  }

  private func move(_ step: Int) {
    guard !items.isEmpty else { return }
    let index = items.firstIndex { $0.path == active }
    let next = index.map { min(max($0 + step, 0), items.count - 1) } ?? (step > 0 ? 0 : items.count - 1)
    highlighted = items[next].path
    applyHighlight(scroll: true)
  }

  func controlTextDidChange(_ notification: Notification) {
    query = field.stringValue
    highlighted = nil
    reload()
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.moveUp(_:)):
      move(-1)
    case #selector(NSResponder.moveDown(_:)):
      move(1)
    case #selector(NSResponder.insertNewline(_:)):
      if let item = items.first(where: { $0.path == active }) {
        model.switchTo(item)
      }
    case #selector(NSResponder.cancelOperation(_:)):
      model.pickerShown = false
    default:
      return false
    }
    return true
  }
}

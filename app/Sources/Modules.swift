import AppKit

@MainActor
final class ModuleListController: MarkListController {
  private let modules: ModuleModel

  init(modules: ModuleModel) {
    self.modules = modules
    super.init(width: 300, maxHeight: 480, listId: "modules.list")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError()
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    observe { [weak self] in
      self?.reload()
    }
  }

  private func reload() {
    let current = modules.current
    let dirty = modules.dirty
    show(modules.items.map { row($0, current: $0.path == current, changed: dirty.contains($0.path)) })
  }

  private func row(_ item: ModuleItem, current: Bool, changed: Bool) -> MarkRow {
    let title = MarkRow.label(item.name, weight: current ? .semibold : .regular)
    title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    title.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let dot = DirtyDot()
    dot.alphaValue = changed ? 1 : 0
    return MarkRow(
      id: "modules.row",
      label: item.name,
      value: changed ? "Has changes" : "",
      current: current,
      hoverable: true,
      tooltip: RepositoryList.shorten(item.path),
      views: [title, dot],
      onClick: { [modules] in modules.open(item) }
    )
  }
}

private final class DirtyDot: NSView {
  override var intrinsicContentSize: NSSize {
    NSSize(width: 6, height: 6)
  }

  override init(frame: NSRect) {
    super.init(frame: frame)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError()
  }

  override func draw(_ dirtyRect: NSRect) {
    Theme.accent.setFill()
    NSBezierPath(ovalIn: bounds).fill()
  }
}

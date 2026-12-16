import AppKit

struct DiffChangeState: Equatable {
  var count = 0
  var current = 0
  var canPrev = false
  var canNext = false
}

@MainActor
final class DiffChangeNav {
  enum Direction {
    case prev
    case next
  }

  static let fraction: CGFloat = 1.0 / 3
  static let flashSeconds = 0.9
  static let scrollSeconds = 0.3

  private unowned let view: DiffTableView
  private var runs: [Range<Int>]?
  private var pinned: (index: Int, y: CGFloat)?
  private var flight: (index: Int, y: CGFloat)?
  private var generation = 0
  private var pending = false
  private(set) var state = DiffChangeState()
  var onChange: (() -> Void)?

  init(_ view: DiffTableView) {
    self.view = view
  }

  func invalidate() {
    runs = nil
    pinned = nil
    flight = nil
    generation += 1
    guard !pending else { return }
    pending = true
    DispatchQueue.main.async { [weak self] in
      self?.refresh()
    }
  }

  func refresh() {
    pending = false
    let next = measure()
    guard next != state else { return }
    state = next
    onChange?()
  }

  func go(_ direction: Direction) -> Bool {
    refresh()
    guard let index = target(direction), let runs else { return false }
    let clip = view.contentView
    let wanted = top(index, runs) - (clip.bounds.height * Self.fraction).rounded()
    let proposed = NSRect(origin: NSPoint(x: clip.bounds.minX, y: wanted), size: clip.bounds.size)
    let origin = clip.constrainBoundsRect(proposed).origin
    guard !EditMetrics.enabled else {
      pinned = (index, origin.y)
      clip.scroll(to: origin)
      view.reflectScrolledClipView(clip)
      flash(runs[index])
      refresh()
      report("diff-nav-jump dir=\(direction == .next ? "next" : "prev") \(describe())")
      return true
    }
    let range = runs[index]
    let started = generation
    flight = (index, origin.y)
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Self.scrollSeconds
      context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      clip.animator().setBoundsOrigin(origin)
    } completionHandler: { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.generation == started, self.flight?.index == index else { return }
        self.flight = nil
        self.view.reflectScrolledClipView(clip)
        self.pinned = (index, origin.y)
        self.flash(range)
        self.refresh()
      }
    }
    return true
  }

  func describe() -> String {
    guard let runs, let rows = view.document?.rows else { return "count=0" }
    let clip = view.contentView.bounds
    let visible = view.table.rows(in: view.table.visibleRect)
    var parts = ["count=\(state.count)", "current=\(state.current)", "firstRow=\(visible.location)"]
    parts.append("prev=\(state.canPrev ? 1 : 0)")
    parts.append("next=\(state.canNext ? 1 : 0)")
    if state.current > 0 {
      let range = runs[state.current - 1]
      let offset = top(state.current - 1, runs) - clip.minY
      parts.append("topPct=\(Int((offset / clip.height * 100).rounded()))")
      if case .line(let line) = rows[range.lowerBound] {
        let number = line.newNo ?? line.oldNo ?? 0
        parts.append("line=\(line.kind == .removed ? "-" : "+")\(number)")
      }
    }
    return parts.joined(separator: " ")
  }

  private func target(_ direction: Direction) -> Int? {
    guard let runs else { return nil }
    var clip = view.contentView.bounds
    if let flight {
      clip.origin.y = flight.y
    }
    switch direction {
    case .next:
      let index = first(in: runs) { top($0, runs) >= clip.maxY }
      return index < runs.count ? index : nil
    case .prev:
      let index = first(in: runs) { bottom($0, runs) > clip.minY } - 1
      return index >= 0 ? index : nil
    }
  }

  private func measure() -> DiffChangeState {
    guard view.document != nil, !view.isHidden else { return DiffChangeState() }
    let list = runs ?? compute()
    runs = list
    guard !list.isEmpty else { return DiffChangeState() }
    let clip = view.contentView.bounds
    if let pinned, abs(pinned.y - clip.minY) > 0.5 {
      self.pinned = nil
    }
    let line = clip.minY + clip.height * Self.fraction + 1
    var current = first(in: list) { top($0, list) > line }
    if current == 0, top(0, list) < clip.maxY {
      current = 1
    }
    if let pinned {
      current = pinned.index + 1
    }
    return DiffChangeState(
      count: list.count,
      current: current,
      canPrev: first(in: list) { bottom($0, list) > clip.minY } > 0,
      canNext: first(in: list) { top($0, list) >= clip.maxY } < list.count
    )
  }

  private func compute() -> [Range<Int>] {
    guard let rows = view.document?.rows else { return [] }
    var result: [Range<Int>] = []
    var start: Int?
    var end = 0
    for (index, row) in rows.enumerated() {
      switch row {
      case .line(let line) where line.kind != .context:
        if start == nil {
          start = index
        }
        end = index + 1
      case .hunk, .line:
        if let from = start {
          result.append(from..<end)
          start = nil
        }
      default:
        break
      }
    }
    if let start {
      result.append(start..<end)
    }
    return result
  }

  private func top(_ index: Int, _ list: [Range<Int>]) -> CGFloat {
    view.table.rect(ofRow: list[index].lowerBound).minY
  }

  private func bottom(_ index: Int, _ list: [Range<Int>]) -> CGFloat {
    view.table.rect(ofRow: list[index].upperBound - 1).maxY
  }

  private func first(in list: [Range<Int>], where test: (Int) -> Bool) -> Int {
    var low = 0
    var high = list.count
    while low < high {
      let mid = (low + high) / 2
      if test(mid) {
        high = mid
      } else {
        low = mid + 1
      }
    }
    return low
  }

  private func flash(_ range: Range<Int>) {
    let table = view.table
    let rect = table.rect(ofRow: range.lowerBound).union(table.rect(ofRow: range.upperBound - 1))
    let overlay = DiffFlashView(frame: rect)
    table.addSubview(overlay, positioned: .above, relativeTo: nil)
    overlay.play(seconds: Self.flashSeconds)
  }
}

@MainActor
final class DiffFlashView: NSView {
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    setAccessibilityElement(false)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    nil
  }

  override func draw(_ dirtyRect: NSRect) {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      Theme.accent.withAlphaComponent(0.18).setFill()
      bounds.fill()
    }
  }

  func play(seconds: Double) {
    guard let layer else { return }
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 1
    fade.toValue = 0
    fade.duration = seconds
    fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    CATransaction.setCompletionBlock { [weak self] in
      self?.removeFromSuperview()
    }
    layer.opacity = 0
    layer.add(fade, forKey: "fade")
    CATransaction.commit()
  }
}

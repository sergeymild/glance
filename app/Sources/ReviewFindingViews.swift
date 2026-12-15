import AppKit

extension FindingSeverity {
  var title: String {
    switch self {
    case .critical: "Critical"
    case .major: "Major"
    case .minor: "Minor"
    case .nit: "Nit"
    }
  }

  @MainActor
  var color: NSColor {
    switch self {
    case .critical: Theme.statusDeleted
    case .major: Theme.statusConflicted
    case .minor: Theme.statusModified
    case .nit: Theme.muted
    }
  }

  var rank: Int {
    switch self {
    case .critical: 0
    case .major: 1
    case .minor: 2
    case .nit: 3
    }
  }
}

@MainActor
extension ReviewMetrics {
  static let patchFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
  static let patchLineHeight: CGFloat = 14
  static let patchLimit = 14
  static let findingFooter: CGFloat = 26

  static func detail(_ finding: Finding) -> String {
    var parts = [finding.body.trimmingCharacters(in: .whitespacesAndNewlines)]
    let scenario = finding.scenario.trimmingCharacters(in: .whitespacesAndNewlines)
    if !scenario.isEmpty {
      parts.append("Scenario: \(scenario)")
    }
    return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
  }

  static func patchLines(_ finding: Finding) -> [String] {
    guard let patch = finding.patch, !patch.isEmpty else { return [] }
    let lines = patch.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    return lines.last == "" ? Array(lines.dropLast()) : lines
  }

  static func patchHeight(_ finding: Finding) -> CGFloat {
    CGFloat(min(patchLines(finding).count, patchLimit)) * patchLineHeight + 4
  }

  static func findingHeight(_ item: FindingItem, width: CGFloat = cardWidth) -> CGFloat {
    var height = margin * 2 + pad * 2 + headerHeight + 4 + textHeight(detail(item.finding), width: width - 12) + 8 + findingFooter
    if item.expanded {
      height += patchHeight(item.finding) + 12
    }
    return height
  }
}

@MainActor
final class ReviewFindingView: ReviewCardView {
  private let item: FindingItem
  private let actions: ReviewActions
  private var title: NSTextField!
  private var text: NSTextField!
  private var patch: PatchScrollView?
  private var fix: NSButton?
  private var select: NSButton?
  private var applied: NSTextField?
  private var comment: NSButton!
  private var dismiss: NSButton!
  private var toggle: NSButton?
  private var badge = NSRect.zero

  init(item: FindingItem, inset: CGFloat, width: CGFloat, actions: ReviewActions) {
    self.item = item
    self.actions = actions
    super.init(inset: inset, width: width)
    let finding = item.finding
    title = label(finding.title, font: .systemFont(ofSize: 12, weight: .semibold), color: Theme.text)
    text = label(ReviewMetrics.detail(finding), font: ReviewMetrics.textFont, color: Theme.text)
    text.lineBreakMode = .byWordWrapping
    text.maximumNumberOfLines = 0
    text.cell?.wraps = true
    if item.expanded, !ReviewMetrics.patchLines(finding).isEmpty {
      let view = NSTextView()
      view.isEditable = false
      view.isSelectable = true
      view.drawsBackground = false
      view.font = ReviewMetrics.patchFont
      view.textColor = Theme.muted
      view.textContainerInset = NSSize(width: 0, height: 2)
      view.textContainer?.lineFragmentPadding = 0
      view.textContainer?.widthTracksTextView = false
      view.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
      view.isHorizontallyResizable = true
      view.isVerticallyResizable = true
      view.string = ReviewMetrics.patchLines(finding).joined(separator: "\n")
      view.sizeToFit()
      view.setAccessibilityIdentifier("review.finding.patch")
      let scroll = PatchScrollView()
      scroll.documentView = view
      scroll.hasVerticalScroller = true
      scroll.hasHorizontalScroller = true
      scroll.autohidesScrollers = true
      scroll.drawsBackground = false
      scroll.borderType = .noBorder
      addSubview(scroll)
      patch = scroll
    }
    if item.applied {
      let mark = label("Applied", font: .systemFont(ofSize: 12, weight: .semibold), color: Theme.statusAdded)
      mark.setAccessibilityIdentifier("review.finding.applied")
      mark.cell?.setAccessibilityIdentifier("review.finding.applied")
      applied = mark
    } else {
      let check = NSButton(checkboxWithTitle: "", target: self, action: #selector(selectPressed))
      check.controlSize = .small
      check.state = item.selected ? .on : .off
      check.setAccessibilityIdentifier("review.finding.select")
      check.cell?.setAccessibilityIdentifier("review.finding.select")
      check.setAccessibilityLabel("Select to apply the fix")
      addSubview(check)
      select = check
      let fix = button("Fix", id: "review.finding.fix", action: #selector(fixPressed))
      fix.isEnabled = item.fixReason == nil && !item.busy
      fix.toolTip = item.fixReason
      self.fix = fix
    }
    comment = button("To comment", id: "review.finding.toComment", action: #selector(commentPressed))
    dismiss = button("Dismiss", id: "review.finding.dismiss", action: #selector(dismissPressed))
    if !ReviewMetrics.patchLines(finding).isEmpty {
      toggle = button(item.expanded ? "Hide patch" : "Show patch", id: "review.finding.togglePatch", action: #selector(togglePressed))
    }
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("review.finding")
    setAccessibilityLabel("\(finding.severity.rawValue): \(finding.title)")
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: card.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8).addClip()
    let color = item.finding.severity.color
    color.setFill()
    NSRect(x: card.minX, y: card.minY, width: 3, height: card.height).fill()
    NSGraphicsContext.restoreGraphicsState()
    color.setFill()
    NSBezierPath(roundedRect: badge, xRadius: 4, yRadius: 4).fill()
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 10, weight: .bold),
      .foregroundColor: NSColor.white
    ]
    let string = NSAttributedString(string: item.finding.severity.title.uppercased(), attributes: attributes)
    let size = string.size()
    string.draw(at: NSPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2))
  }

  override func layout() {
    super.layout()
    let pad = ReviewMetrics.pad
    let x = inset + pad
    let contentWidth = width - pad * 2
    var y = ReviewMetrics.margin + pad
    let name = NSAttributedString(
      string: item.finding.severity.title.uppercased(),
      attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .bold)]
    )
    let badgeWidth = ceil(name.size().width) + 12
    badge = NSRect(x: x, y: y + 2, width: badgeWidth, height: ReviewMetrics.headerHeight - 4)
    title.frame = NSRect(x: x + badgeWidth + 8, y: y, width: max(0, contentWidth - badgeWidth - 8), height: ReviewMetrics.headerHeight)
    y += ReviewMetrics.headerHeight + 4
    let height = ReviewMetrics.textHeight(ReviewMetrics.detail(item.finding), width: width - 12)
    text.frame = NSRect(x: x, y: y, width: contentWidth, height: height)
    y += height + 8
    if let patch {
      let patchHeight = ReviewMetrics.patchHeight(item.finding)
      patch.frame = NSRect(x: x, y: y, width: contentWidth, height: patchHeight)
      y += patchHeight + 12
    }
    var cursor = x
    if let select {
      select.sizeToFit()
      select.frame = NSRect(x: cursor, y: y, width: select.frame.width, height: 22)
      cursor += select.frame.width + 2
    }
    if let applied {
      applied.sizeToFit()
      applied.frame = NSRect(x: cursor, y: y + 3, width: applied.frame.width, height: 16)
      cursor += applied.frame.width + 8
    }
    for view in [fix, comment, dismiss, toggle] {
      guard let view else { continue }
      view.sizeToFit()
      view.frame = NSRect(x: cursor, y: y, width: view.frame.width, height: 22)
      cursor += view.frame.width + 6
    }
    needsDisplay = true
  }

  @objc private func selectPressed() {
    actions.findingSelect(item.finding.id)
  }

  @objc private func fixPressed() {
    actions.findingFix(item.finding.id)
  }

  @objc private func commentPressed() {
    actions.findingToComment(item.finding.id)
  }

  @objc private func dismissPressed() {
    actions.findingDismiss(item.finding.id)
  }

  @objc private func togglePressed() {
    actions.findingToggle(item.finding.id)
  }
}

final class PatchScrollView: NSScrollView {
  override func scrollWheel(with event: NSEvent) {
    guard let document = documentView else {
      super.scrollWheel(with: event)
      return
    }
    let visible = contentView.bounds
    let size = document.frame.size
    let vertical = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
    let delta = vertical ? event.scrollingDeltaY : event.scrollingDeltaX
    let origin = vertical ? visible.minY : visible.minX
    let end = vertical ? visible.maxY : visible.maxX
    let total = vertical ? size.height : size.width
    let atStart = origin <= 0.5
    let atEnd = end >= total - 0.5
    let stuck = delta > 0 ? atStart : atEnd
    if delta != 0, stuck {
      nextResponder?.scrollWheel(with: event)
    } else {
      super.scrollWheel(with: event)
    }
  }
}

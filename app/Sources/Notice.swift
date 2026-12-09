import AppKit

@MainActor
private final class Pill: NSView {
  let label = NSTextField(labelWithString: "")

  init() {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    alphaValue = 0
    label.font = .systemFont(ofSize: 13)
    label.textColor = Theme.text
    label.lineBreakMode = .byTruncatingTail
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      label.topAnchor.constraint(equalTo: topAnchor, constant: 10),
      label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
    ])
    setAccessibilityRole(.staticText)
    setAccessibilityIdentifier("repos.notice")
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var wantsUpdateLayer: Bool {
    true
  }

  override func layout() {
    super.layout()
    layer?.cornerRadius = bounds.height / 2
  }

  override func updateLayer() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = Theme.popover.cgColor
      layer?.borderColor = Theme.popoverBorder.cgColor
      layer?.shadowColor = Theme.popoverShadow.cgColor
    }
    layer?.borderWidth = Metrics.cardBorder
    layer?.shadowOpacity = 1
    layer?.shadowRadius = 12
    layer?.shadowOffset = CGSize(width: 0, height: -4)
  }
}

@MainActor
final class NoticeView: NSView {
  private let model: RepoModel
  private let pill = Pill()

  init(model: RepoModel) {
    self.model = model
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    addSubview(pill)
    NSLayoutConstraint.activate([
      pill.centerXAnchor.constraint(equalTo: centerXAnchor),
      pill.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -24),
      pill.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
      pill.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24)
    ])
    pill.setAccessibilityElement(false)
    observe { [weak self] in self?.sync() }
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    nil
  }

  private func sync() {
    let text = model.notice
    if let text {
      pill.label.stringValue = text
      pill.setAccessibilityLabel(text)
    }
    pill.setAccessibilityElement(text != nil)
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.2
      pill.animator().alphaValue = text == nil ? 0 : 1
    }
  }
}

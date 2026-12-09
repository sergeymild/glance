import AppKit

@MainActor
final class EmptyState: NSView {
  private let icon = NSImageView()
  private let title = NSTextField(wrappingLabelWithString: "")
  private let detail = NSTextField(wrappingLabelWithString: "")
  private let button = NSButton(title: "", target: nil, action: nil)
  private let filled: Bool
  var onAction: () -> Void = {}

  init(filled: Bool = true) {
    self.filled = filled
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    icon.contentTintColor = Theme.muted
    icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 24, weight: .regular)
    for field in [title, detail] {
      field.alignment = .center
      field.isSelectable = true
    }
    detail.font = .systemFont(ofSize: 12)
    detail.textColor = Theme.muted
    button.bezelStyle = .rounded
    button.target = self
    button.action = #selector(press)
    let stack = NSStackView(views: [icon, title, detail, button])
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 6
    stack.setCustomSpacing(12, after: detail)
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20)
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var wantsUpdateLayer: Bool {
    true
  }

  override func updateLayer() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = filled ? Theme.card.cgColor : nil
    }
  }

  func show(symbol: String? = nil, title text: String, detail description: String? = nil, action: String? = nil, id: String) {
    icon.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    icon.isHidden = symbol == nil
    title.stringValue = text
    title.font = symbol == nil ? .systemFont(ofSize: 12) : .systemFont(ofSize: 13, weight: .semibold)
    title.textColor = symbol == nil ? Theme.muted : Theme.text
    detail.stringValue = description ?? ""
    detail.isHidden = description == nil
    button.title = action ?? ""
    button.isHidden = action == nil
    setAccessibilityIdentifier(id)
    setAccessibilityLabel(text)
  }

  @objc private func press(_ sender: Any?) {
    onAction()
  }
}

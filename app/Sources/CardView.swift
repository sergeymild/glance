import AppKit

@MainActor
private final class DropOutline: NSView {
  init() {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    isHidden = true
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var wantsUpdateLayer: Bool {
    true
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    nil
  }

  override func updateLayer() {
    layer?.cornerRadius = 12
    layer?.borderWidth = 3
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.borderColor = Theme.accent.cgColor
    }
  }
}

@MainActor
final class CardView: NSView {
  let content = NSView()
  var onDrop: ([URL]) -> Bool = { _ in false }
  private let outline = DropOutline()

  init() {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    content.translatesAutoresizingMaskIntoConstraints = false
    content.wantsLayer = true
    content.layer?.cornerRadius = Metrics.cardRadius
    content.layer?.masksToBounds = true
    content.layer?.borderWidth = Metrics.cardEdge
    addSubview(content)
    addSubview(outline)
    registerForDraggedTypes([.fileURL])
    NSLayoutConstraint.activate([
      outline.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
      outline.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
      outline.topAnchor.constraint(equalTo: topAnchor, constant: 4),
      outline.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
      content.leadingAnchor.constraint(equalTo: leadingAnchor),
      content.trailingAnchor.constraint(equalTo: trailingAnchor),
      content.topAnchor.constraint(equalTo: topAnchor),
      content.bottomAnchor.constraint(equalTo: bottomAnchor)
    ])
    setAccessibilityIdentifier("card")
    refresh()
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    refresh()
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: nil) else { return [] }
    outline.isHidden = false
    return .copy
  }

  override func draggingExited(_ sender: NSDraggingInfo?) {
    outline.isHidden = true
  }

  override func draggingEnded(_ sender: NSDraggingInfo) {
    outline.isHidden = true
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    outline.isHidden = true
    let urls = sender.draggingPasteboard.readObjects(
      forClasses: [NSURL.self],
      options: [.urlReadingFileURLsOnly: true]
    ) as? [URL]
    return onDrop(urls ?? [])
  }

  private func refresh() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      content.layer?.backgroundColor = Theme.card.cgColor
      content.layer?.borderColor = Theme.cardEdge.cgColor
      CATransaction.commit()
    }
  }
}

@MainActor
final class IconButton: NSButton {
  private var area: NSTrackingArea?
  var restTint = Theme.muted {
    didSet { contentTintColor = restTint }
  }

  init(symbol: String, label: String, id: String, size: CGFloat = 15) {
    super.init(frame: .zero)
    let config = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
    image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(config)
    imagePosition = .imageOnly
    isBordered = false
    bezelStyle = .regularSquare
    contentTintColor = Theme.muted
    wantsLayer = true
    layer?.cornerRadius = Metrics.iconRadius
    setAccessibilityIdentifier(id)
    cell?.setAccessibilityIdentifier(id)
    setAccessibilityLabel(label)
    toolTip = label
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
    paint(Theme.rowHover, tint: Theme.text)
  }

  override func mouseExited(with event: NSEvent) {
    paint(.clear, tint: restTint)
  }

  private func paint(_ fill: NSColor, tint: NSColor) {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = fill.cgColor
    }
    contentTintColor = tint
  }
}

@MainActor
final class HairView: NSView {
  init() {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var wantsUpdateLayer: Bool {
    true
  }

  override func updateLayer() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = Theme.cardBorder.cgColor
    }
  }
}

import AppKit

@MainActor
final class EditorButton: NSStackView {
  private let model: EditorModel
  private let main = IconButton(symbol: "curlybraces", label: "Open in Editor", id: "header.editor", size: 12)
  private let arrow = IconButton(symbol: "chevron.down", label: "Choose Editor", id: "header.editorMenu", size: 8)
  private var symbol: NSImage?

  init(model: EditorModel) {
    self.model = model
    super.init(frame: .zero)
    symbol = main.image
    orientation = .horizontal
    alignment = .centerY
    spacing = 0
    translatesAutoresizingMaskIntoConstraints = false
    for button in [main, arrow] {
      button.translatesAutoresizingMaskIntoConstraints = false
      button.heightAnchor.constraint(equalToConstant: Metrics.toggleHeight).isActive = true
      addArrangedSubview(button)
    }
    main.widthAnchor.constraint(equalToConstant: Metrics.toggleWidth).isActive = true
    arrow.widthAnchor.constraint(equalToConstant: 16).isActive = true
    main.target = self
    main.action = #selector(open)
    arrow.target = self
    arrow.action = #selector(showMenu)
  }

  required init?(coder: NSCoder) {
    nil
  }

  func apply(_ entry: EditorEntry?, visible: Bool) {
    isHidden = !visible
    let label = entry.map { "Open in \($0.app.name)" } ?? "Open in Editor"
    main.image = entry?.app.icon ?? symbol
    main.isEnabled = entry != nil
    main.alphaValue = entry == nil ? 0.5 : 1
    main.toolTip = label
    main.setAccessibilityLabel(label)
    main.cell?.setAccessibilityLabel(label)
    arrow.toolTip = "Choose Editor"
  }

  private var popupPoint: NSPoint {
    NSPoint(x: 0, y: main.bounds.height + 4)
  }

  func reportPopup() {
    let below = main.convert(popupPoint, to: nil).y < main.convert(main.bounds, to: nil).minY
    report("editor-popup below=\(below ? 1 : 0)")
  }

  @objc private func open() {
    model.openPrimary()
  }

  @objc private func showMenu() {
    reportPopup()
    model.menu().popUp(positioning: nil, at: popupPoint, in: main)
  }
}

import AppKit

@MainActor
final class Backdrop: NSView {
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var wantsUpdateLayer: Bool {
    true
  }

  override func updateLayer() {
    layer?.backgroundColor = Theme.window.cgColor
  }
}

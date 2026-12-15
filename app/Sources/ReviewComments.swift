import AppKit

@MainActor
enum ReviewMetrics {
  static let cardWidth: CGFloat = 560
  static let margin: CGFloat = 6
  static let pad: CGFloat = 12
  static let headerHeight: CGFloat = 20
  static let editorHeight: CGFloat = 176
  static let textFont = NSFont.systemFont(ofSize: 13)

  static func width(visible: CGFloat, inset: CGFloat) -> CGFloat {
    max(240, min(cardWidth, visible - inset - 16))
  }

  static func textHeight(_ text: String, width: CGFloat = cardWidth) -> CGFloat {
    let box = NSSize(width: width - pad * 2, height: .greatestFiniteMagnitude)
    let rect = (text as NSString).boundingRect(
      with: box,
      options: [.usesLineFragmentOrigin],
      attributes: [.font: textFont]
    )
    return ceil(max(rect.height, textFont.boundingRectForFont.height))
  }

  static func threadHeight(_ draft: ReviewDraft, width: CGFloat = cardWidth) -> CGFloat {
    margin * 2 + pad + headerHeight + 4 + textHeight(draft.text, width: width) + pad
  }
}

@MainActor
class ReviewCardView: NSView {
  let inset: CGFloat
  let width: CGFloat

  init(inset: CGFloat, width: CGFloat) {
    self.inset = inset
    self.width = width
    super.init(frame: .zero)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var isFlipped: Bool {
    true
  }

  override var isOpaque: Bool {
    true
  }

  var card: NSRect {
    NSRect(
      x: inset,
      y: ReviewMetrics.margin,
      width: width,
      height: max(0, bounds.height - ReviewMetrics.margin * 2)
    )
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    Theme.card.setFill()
    bounds.fill()
    let path = NSBezierPath(roundedRect: card.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
    Theme.hunkLine.setFill()
    path.fill()
    Palette.diffBorder.setStroke()
    path.lineWidth = 1
    path.stroke()
  }

  func label(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = font
    field.textColor = color
    field.lineBreakMode = .byTruncatingTail
    addSubview(field)
    return field
  }

  func button(_ title: String, id: String, action: Selector) -> NSButton {
    let button = NSButton(title: title, target: self, action: action)
    button.bezelStyle = .rounded
    button.controlSize = .small
    button.setAccessibilityIdentifier(id)
    button.cell?.setAccessibilityIdentifier(id)
    addSubview(button)
    return button
  }
}

@MainActor
final class ReviewThreadView: ReviewCardView {
  private let draft: ReviewDraft
  private let actions: ReviewActions
  private var title: NSTextField!
  private var text: NSTextField!
  private var edit: NSButton!
  private var remove: NSButton!

  init(draft: ReviewDraft, inset: CGFloat, width: CGFloat, actions: ReviewActions) {
    self.draft = draft
    self.actions = actions
    super.init(inset: inset, width: width)
    alphaValue = draft.isOutdated ? 0.6 : 1
    let who = draft.source == .agent ? "Agent" : "You"
    title = label("\(who)  \(draft.title)" + (draft.isOutdated ? "  Outdated" : ""), font: .systemFont(ofSize: 12, weight: .semibold), color: Theme.muted)
    text = label(draft.text, font: ReviewMetrics.textFont, color: draft.isOutdated ? Theme.faint : Theme.text)
    text.lineBreakMode = .byWordWrapping
    text.maximumNumberOfLines = 0
    text.cell?.wraps = true
    remove = button("Delete", id: "review.thread.delete", action: #selector(deletePressed))
    edit = button("Edit", id: "review.thread.edit", action: #selector(editPressed))
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("review.thread")
    setAccessibilityLabel("\(draft.title): \(draft.text)" + (draft.isOutdated ? " (outdated)" : ""))
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func layout() {
    super.layout()
    let pad = ReviewMetrics.pad
    let x = inset + pad
    let top = ReviewMetrics.margin + pad
    let right = inset + width - pad
    let buttonHeight: CGFloat = 20
    remove.sizeToFit()
    edit.sizeToFit()
    remove.frame = NSRect(
      x: right - remove.frame.width,
      y: top - 2,
      width: remove.frame.width,
      height: buttonHeight
    )
    edit.frame = NSRect(
      x: remove.frame.minX - 4 - edit.frame.width,
      y: top - 2,
      width: edit.frame.width,
      height: buttonHeight
    )
    title.frame = NSRect(x: x, y: top, width: max(0, edit.frame.minX - x - 8), height: ReviewMetrics.headerHeight)
    let height = ReviewMetrics.textHeight(draft.text, width: width)
    text.frame = NSRect(
      x: x,
      y: top + ReviewMetrics.headerHeight + 4,
      width: width - pad * 2,
      height: height
    )
  }

  @objc private func editPressed() {
    actions.edit(draft.id)
  }

  @objc private func deletePressed() {
    actions.delete(draft.id)
  }
}

@MainActor
final class ReviewTextView: NSTextView {
  var onSave: (() -> Void)?
  var onCancel: (() -> Void)?

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    if flags == .command, event.keyCode == 36 || event.keyCode == 76 {
      onSave?()
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  override func cancelOperation(_ sender: Any?) {
    onCancel?()
  }
}

@MainActor
final class ReviewEditorView: ReviewCardView, NSTextViewDelegate {
  private let composer: ReviewComposer
  private let actions: ReviewActions
  private let heading: NSTextField
  private let scroll = NSScrollView()
  private let input = ReviewTextView()
  private let hint: NSTextField
  private let save: NSButton
  private let cancel: NSButton

  init(composer: ReviewComposer, inset: CGFloat, width: CGFloat, actions: ReviewActions) {
    self.composer = composer
    self.actions = actions
    heading = NSTextField(labelWithString: composer.target.title)
    hint = NSTextField(labelWithString: "\u{2318}\u{21A9} to save, Esc to cancel")
    save = NSButton(title: "Save", target: nil, action: nil)
    cancel = NSButton(title: "Cancel", target: nil, action: nil)
    super.init(inset: inset, width: width)
    heading.font = .systemFont(ofSize: 12, weight: .semibold)
    heading.textColor = Theme.muted
    hint.font = .systemFont(ofSize: 11)
    hint.textColor = Theme.faint
    input.font = ReviewMetrics.textFont
    input.textColor = Theme.text
    input.drawsBackground = true
    input.backgroundColor = Theme.card
    input.insertionPointColor = Theme.text
    input.isRichText = false
    input.allowsUndo = true
    input.isVerticallyResizable = true
    input.isHorizontallyResizable = false
    input.autoresizingMask = .width
    input.textContainerInset = NSSize(width: 4, height: 4)
    input.textContainer?.widthTracksTextView = true
    input.string = actions.composeText() ?? composer.text
    input.setAccessibilityIdentifier("review.commentEditor.text")
    input.setAccessibilityLabel("Comment")
    input.onSave = { [weak self] in self?.savePressed() }
    input.onCancel = { [weak self] in self?.cancelPressed() }
    input.delegate = self
    scroll.documentView = input
    scroll.hasVerticalScroller = true
    scroll.borderType = .lineBorder
    scroll.drawsBackground = true
    scroll.backgroundColor = Theme.card
    save.target = self
    save.action = #selector(savePressed)
    save.bezelStyle = .rounded
    save.controlSize = .small
    save.keyEquivalent = "\r"
    save.keyEquivalentModifierMask = .command
    save.setAccessibilityIdentifier("review.commentEditor.save")
    save.cell?.setAccessibilityIdentifier("review.commentEditor.save")
    cancel.target = self
    cancel.action = #selector(cancelPressed)
    cancel.bezelStyle = .rounded
    cancel.controlSize = .small
    cancel.setAccessibilityIdentifier("review.commentEditor.cancel")
    cancel.cell?.setAccessibilityIdentifier("review.commentEditor.cancel")
    for view in [heading, scroll, hint, cancel, save] {
      addSubview(view)
    }
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("review.commentEditor")
    setAccessibilityLabel(composer.target.title)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window != nil else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, let window else { return }
      window.makeFirstResponder(input)
    }
  }

  override func layout() {
    super.layout()
    let pad = ReviewMetrics.pad
    let x = inset + pad
    let top = ReviewMetrics.margin + pad
    let width = self.width - pad * 2
    heading.frame = NSRect(x: x, y: top, width: width, height: ReviewMetrics.headerHeight)
    let buttonsY = card.maxY - pad - 22
    let fieldY = top + ReviewMetrics.headerHeight + 4
    scroll.frame = NSRect(x: x, y: fieldY, width: width, height: max(40, buttonsY - 8 - fieldY))
    save.sizeToFit()
    cancel.sizeToFit()
    save.frame = NSRect(x: x + width - save.frame.width, y: buttonsY, width: save.frame.width, height: 22)
    cancel.frame = NSRect(x: save.frame.minX - 6 - cancel.frame.width, y: buttonsY, width: cancel.frame.width, height: 22)
    hint.sizeToFit()
    hint.frame.origin = NSPoint(x: x, y: buttonsY + (22 - hint.frame.height) / 2)
  }

  func textDidChange(_ notification: Notification) {
    actions.composeType(input.string)
  }

  @objc private func savePressed() {
    actions.save(input.string)
  }

  @objc private func cancelPressed() {
    actions.cancel()
  }
}

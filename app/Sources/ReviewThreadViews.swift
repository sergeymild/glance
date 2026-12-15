import AppKit

enum ReviewTime {
  static func text(_ iso: String) -> String {
    let plain = ISO8601DateFormatter()
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    guard let date = plain.date(from: iso) ?? fractional.date(from: iso) else { return iso }
    return date.formatted(date: .abbreviated, time: .shortened)
  }
}

@MainActor
extension ReviewMetrics {
  static let footerHeight: CGFloat = 24
  static let noteGap: CGFloat = 8
  static let replyHeight: CGFloat = 150
  static let errorFont = NSFont.systemFont(ofSize: 12)
  static let moreHeight: CGFloat = 20

  static func noteHeight(_ note: ReviewNote, more: Set<String>, width: CGFloat) -> CGFloat {
    guard ReviewRender.rich(note) else { return textHeight(note.body, width: width) }
    let plan = ReviewRender.plan(note, width: width - pad * 2, size: textFont.pointSize, expanded: more.contains(note.id))
    return plan.height + (plan.long ? moreHeight : 0)
  }

  static func errorHeight(_ text: String, width: CGFloat) -> CGFloat {
    let box = NSSize(width: width - pad * 2, height: .greatestFiniteMagnitude)
    let rect = (text as NSString).boundingRect(
      with: box,
      options: [.usesLineFragmentOrigin],
      attributes: [.font: errorFont]
    )
    return ceil(rect.height) + 4
  }

  static func footer(_ item: RemoteThreadItem) -> CGFloat {
    item.readOnly && !item.thread.resolved ? 0 : footerHeight
  }

  static func remoteHeight(_ item: RemoteThreadItem, width: CGFloat = cardWidth) -> CGFloat {
    let frame = margin * 2 + pad * 2
    if item.collapsed {
      return frame + headerHeight
    }
    var height = frame
    for note in item.thread.notes {
      height += headerHeight + 2 + noteHeight(note, more: item.more, width: width) + noteGap
    }
    height += footer(item)
    if let error = item.error {
      height += errorHeight(error, width: width)
    }
    return height
  }
}

@MainActor
final class ReviewRemoteThreadView: ReviewCardView {
  private let item: RemoteThreadItem
  private let actions: ReviewActions
  private var headers: [NSTextField] = []
  private var bodies: [NSView] = []
  private var mores: [Int: NSButton] = [:]
  private var summary: NSTextField?
  private var outdatedTag: NSTextField?
  private var failure: NSTextField?
  private var reply: NSButton?
  private var resolve: NSButton?
  private var toggle: NSButton?

  init(item: RemoteThreadItem, inset: CGFloat, width: CGFloat, actions: ReviewActions) {
    self.item = item
    self.actions = actions
    super.init(inset: inset, width: width)
    alphaValue = item.outdated ? 0.8 : 1
    let thread = item.thread
    if item.collapsed {
      let count = thread.notes.count
      summary = label("Resolved \u{00B7} \(count) \(count == 1 ? "comment" : "comments")", font: .systemFont(ofSize: 12, weight: .medium), color: Theme.muted)
      summary?.setAccessibilityIdentifier("review.thread.summary")
      summary?.cell?.setAccessibilityIdentifier("review.thread.summary")
      toggle = button("Expand", id: "review.thread.expand", action: #selector(togglePressed))
    } else {
      for note in thread.notes {
        let header = label("", font: .systemFont(ofSize: 12, weight: .semibold), color: Theme.muted)
        let text = NSMutableAttributedString(
          string: note.author,
          attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: Theme.text]
        )
        text.append(NSAttributedString(
          string: "  " + ReviewTime.text(note.created),
          attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.muted]
        ))
        header.attributedStringValue = text
        headers.append(header)
        if ReviewRender.rich(note) {
          let plan = ReviewRender.plan(note, width: width - ReviewMetrics.pad * 2, size: ReviewMetrics.textFont.pointSize, expanded: item.more.contains(note.id))
          let rich = ReviewRichText(text: plan.text, width: width - ReviewMetrics.pad * 2, height: plan.height)
          addSubview(rich)
          bodies.append(rich)
          if plan.long {
            let more = button(item.more.contains(note.id) ? "Show less" : "Show more", id: "review.thread.more", action: #selector(morePressed(_:)))
            more.tag = bodies.count - 1
            mores[bodies.count - 1] = more
          }
        } else {
          let body = label(note.body, font: ReviewMetrics.textFont, color: Theme.text)
          body.lineBreakMode = .byWordWrapping
          body.maximumNumberOfLines = 0
          body.cell?.wraps = true
          bodies.append(body)
        }
      }
      if item.outdated {
        outdatedTag = label("Outdated", font: .systemFont(ofSize: 11, weight: .medium), color: Theme.statusModified)
        outdatedTag?.setAccessibilityIdentifier("review.thread.outdated")
        outdatedTag?.cell?.setAccessibilityIdentifier("review.thread.outdated")
      }
      if !item.readOnly {
        reply = button("Reply", id: "review.thread.reply", action: #selector(replyPressed))
      }
      if thread.resolvable, !item.readOnly {
        resolve = button(thread.resolved ? "Unresolve" : "Resolve", id: "review.thread.resolve", action: #selector(resolvePressed))
        resolve?.isEnabled = !item.busy
      }
      if thread.resolved {
        toggle = button("Collapse", id: "review.thread.expand", action: #selector(togglePressed))
      }
      if let error = item.error {
        failure = label(error, font: ReviewMetrics.errorFont, color: Theme.statusDeleted)
        failure?.lineBreakMode = .byWordWrapping
        failure?.maximumNumberOfLines = 0
        failure?.cell?.wraps = true
        failure?.setAccessibilityIdentifier("review.thread.error")
        failure?.cell?.setAccessibilityIdentifier("review.thread.error")
      }
    }
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("review.thread.remote")
    var description: String
    if item.collapsed {
      description = "Resolved thread, \(thread.notes.count) comments"
    } else {
      description = thread.notes.map { "\($0.author): \(ReviewRender.plain($0))" }.joined(separator: " / ")
      if thread.resolved {
        description += " (resolved)"
      }
    }
    if item.outdated {
      description += " (outdated)"
    }
    setAccessibilityLabel(description)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: card.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8).addClip()
    let color: NSColor = item.thread.resolved ? Theme.faint : item.outdated ? Theme.statusModified : Theme.accent
    color.setFill()
    NSRect(x: card.minX, y: card.minY, width: 3, height: card.height).fill()
    NSGraphicsContext.restoreGraphicsState()
  }

  override func layout() {
    super.layout()
    let pad = ReviewMetrics.pad
    let x = inset + pad
    let right = inset + width - pad
    let contentWidth = width - pad * 2
    var y = ReviewMetrics.margin + pad
    if item.collapsed {
      toggle?.sizeToFit()
      let buttonWidth = toggle?.frame.width ?? 0
      toggle?.frame = NSRect(x: right - buttonWidth, y: y - 2, width: buttonWidth, height: 20)
      summary?.frame = NSRect(x: x, y: y, width: max(0, right - buttonWidth - 8 - x), height: ReviewMetrics.headerHeight)
      return
    }
    for (index, header) in headers.enumerated() {
      header.frame = NSRect(x: x, y: y, width: contentWidth, height: ReviewMetrics.headerHeight)
      if index == 0, let outdatedTag {
        outdatedTag.sizeToFit()
        outdatedTag.frame = NSRect(x: right - outdatedTag.frame.width, y: y + 1, width: outdatedTag.frame.width, height: ReviewMetrics.headerHeight - 2)
        header.frame.size.width = max(0, outdatedTag.frame.minX - x - 8)
      }
      y += ReviewMetrics.headerHeight + 2
      let note = item.thread.notes[index]
      let height = ReviewMetrics.noteHeight(note, more: item.more, width: width)
      if let more = mores[index] {
        let text = height - ReviewMetrics.moreHeight
        bodies[index].frame = NSRect(x: x, y: y, width: contentWidth, height: text)
        more.sizeToFit()
        more.frame = NSRect(x: x, y: y + text, width: more.frame.width, height: ReviewMetrics.moreHeight)
      } else {
        bodies[index].frame = NSRect(x: x, y: y, width: contentWidth, height: height)
      }
      y += height + ReviewMetrics.noteGap
    }
    var cursor = x
    for view in [reply, resolve, toggle] {
      guard let view else { continue }
      view.sizeToFit()
      view.frame = NSRect(x: cursor, y: y, width: view.frame.width, height: 22)
      cursor += view.frame.width + 6
    }
    y += ReviewMetrics.footer(item)
    if let failure, let error = item.error {
      failure.frame = NSRect(x: x, y: y, width: contentWidth, height: ReviewMetrics.errorHeight(error, width: width) - 4)
    }
  }

  @objc private func replyPressed() {
    actions.replyOpen(item.thread.id)
  }

  @objc private func resolvePressed() {
    actions.resolve(item.thread.id, !item.thread.resolved)
  }

  @objc private func togglePressed() {
    actions.toggle(item.thread.id)
  }

  @objc private func morePressed(_ sender: NSButton) {
    actions.more(item.thread.notes[sender.tag].id)
  }
}

@MainActor
final class ReviewReplyView: ReviewCardView, NSTextViewDelegate {
  private let item: ReplyItem
  private let actions: ReviewActions
  private let heading = NSTextField(labelWithString: "Reply")
  private let scroll = NSScrollView()
  private let input = ReviewTextView()
  private let hint = NSTextField(labelWithString: "")
  private let send: NSButton
  private let cancel = NSButton(title: "Cancel", target: nil, action: nil)

  init(item: ReplyItem, inset: CGFloat, width: CGFloat, actions: ReviewActions) {
    self.item = item
    self.actions = actions
    send = NSButton(title: item.sending ? "Sending\u{2026}" : "Send", target: nil, action: nil)
    super.init(inset: inset, width: width)
    heading.font = .systemFont(ofSize: 12, weight: .semibold)
    heading.textColor = Theme.muted
    if let error = item.error {
      hint.stringValue = error
      hint.textColor = Theme.statusDeleted
      hint.setAccessibilityIdentifier("review.thread.replyEditor.error")
      hint.cell?.setAccessibilityIdentifier("review.thread.replyEditor.error")
    } else {
      hint.stringValue = "\u{2318}\u{21A9} to send, Esc to cancel"
      hint.textColor = Theme.faint
    }
    hint.font = .systemFont(ofSize: 11)
    hint.lineBreakMode = .byTruncatingTail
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
    input.string = item.text
    input.isEditable = !item.sending
    input.setAccessibilityIdentifier("review.thread.replyEditor.text")
    input.setAccessibilityLabel("Reply")
    input.delegate = self
    input.onSave = { [weak self] in self?.sendPressed() }
    input.onCancel = { [weak self] in self?.cancelPressed() }
    scroll.documentView = input
    scroll.hasVerticalScroller = true
    scroll.borderType = .lineBorder
    scroll.drawsBackground = true
    scroll.backgroundColor = Theme.card
    send.target = self
    send.action = #selector(sendPressed)
    send.bezelStyle = .rounded
    send.controlSize = .small
    send.isEnabled = !item.sending
    send.setAccessibilityIdentifier("review.thread.replyEditor.send")
    send.cell?.setAccessibilityIdentifier("review.thread.replyEditor.send")
    cancel.target = self
    cancel.action = #selector(cancelPressed)
    cancel.bezelStyle = .rounded
    cancel.controlSize = .small
    cancel.isEnabled = !item.sending
    cancel.setAccessibilityIdentifier("review.thread.replyEditor.cancel")
    cancel.cell?.setAccessibilityIdentifier("review.thread.replyEditor.cancel")
    for view in [heading, scroll, hint, cancel, send] {
      addSubview(view)
    }
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("review.thread.replyEditor")
    setAccessibilityLabel("Reply to thread")
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window != nil, !item.sending else { return }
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
    send.sizeToFit()
    cancel.sizeToFit()
    send.frame = NSRect(x: x + width - send.frame.width, y: buttonsY, width: send.frame.width, height: 22)
    cancel.frame = NSRect(x: send.frame.minX - 6 - cancel.frame.width, y: buttonsY, width: cancel.frame.width, height: 22)
    hint.frame = NSRect(x: x, y: buttonsY + 3, width: max(0, cancel.frame.minX - x - 8), height: 16)
  }

  func textDidChange(_ notification: Notification) {
    actions.replyType(item.threadId, input.string)
  }

  @objc private func sendPressed() {
    guard !item.sending else { return }
    actions.replySend(item.threadId, input.string)
  }

  @objc private func cancelPressed() {
    actions.replyCancel(item.threadId)
  }
}

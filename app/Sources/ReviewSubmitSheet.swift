import AppKit

@MainActor
private final class DraftRow: NSView, NSTextFieldDelegate {
  let id: UUID
  private let heading = NSTextField(labelWithString: "")
  private let stale = NSTextField(labelWithString: "Outdated")
  private let field = NSTextField(wrappingLabelWithString: "")
  private let remove = NSButton(title: "Remove", target: nil, action: nil)
  private let onText: (UUID, String) -> Void
  private let onRemove: (UUID) -> Void

  init(draft: ReviewDraft, onText: @escaping (UUID, String) -> Void, onRemove: @escaping (UUID) -> Void) {
    id = draft.id
    self.onText = onText
    self.onRemove = onRemove
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    heading.font = .systemFont(ofSize: 12, weight: .semibold)
    heading.textColor = Theme.muted
    heading.lineBreakMode = .byTruncatingMiddle
    heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    stale.font = .systemFont(ofSize: 11, weight: .medium)
    stale.textColor = Theme.statusModified
    stale.setAccessibilityIdentifier("review.submitPreview.outdated")
    stale.cell?.setAccessibilityIdentifier("review.submitPreview.outdated")
    field.font = ReviewMetrics.textFont
    field.textColor = Theme.text
    field.isEditable = true
    field.isSelectable = true
    field.isBezeled = true
    field.bezelStyle = .squareBezel
    field.drawsBackground = true
    field.backgroundColor = Theme.card
    field.stringValue = draft.text
    field.delegate = self
    field.translatesAutoresizingMaskIntoConstraints = false
    field.setAccessibilityIdentifier("review.submitPreview.text")
    field.cell?.setAccessibilityIdentifier("review.submitPreview.text")
    remove.bezelStyle = .rounded
    remove.controlSize = .small
    remove.target = self
    remove.action = #selector(removePressed)
    remove.setAccessibilityIdentifier("review.submitPreview.remove")
    remove.cell?.setAccessibilityIdentifier("review.submitPreview.remove")
    let top = NSStackView(views: [heading, stale, NSView(), remove])
    top.orientation = .horizontal
    top.spacing = 8
    top.alignment = .centerY
    top.translatesAutoresizingMaskIntoConstraints = false
    addSubview(top)
    addSubview(field)
    NSLayoutConstraint.activate([
      top.leadingAnchor.constraint(equalTo: leadingAnchor),
      top.trailingAnchor.constraint(equalTo: trailingAnchor),
      top.topAnchor.constraint(equalTo: topAnchor),
      field.leadingAnchor.constraint(equalTo: leadingAnchor),
      field.trailingAnchor.constraint(equalTo: trailingAnchor),
      field.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 4),
      field.bottomAnchor.constraint(equalTo: bottomAnchor)
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("review.submitPreview.draft")
    update(draft, unplaced: false)
  }

  required init?(coder: NSCoder) {
    nil
  }

  func update(_ draft: ReviewDraft, unplaced: Bool) {
    let off = draft.isOutdated || unplaced
    heading.stringValue = "\(draft.path):\(draft.lines)"
    stale.isHidden = !off
    alphaValue = off ? 0.6 : 1
    setAccessibilityLabel("\(draft.path):\(draft.lines)" + (off ? " outdated" : ""))
  }

  func controlTextDidChange(_ notification: Notification) {
    onText(id, field.stringValue)
  }

  @objc private func removePressed() {
    onRemove(id)
  }
}

@MainActor
final class ReviewSubmitSheet: NSViewController, NSTextViewDelegate {
  private let review: ReviewModel
  private let heading = NSTextField(labelWithString: "Submit review")
  private let subtitle = NSTextField(labelWithString: "")
  private let count = NSTextField(labelWithString: "")
  private let warning = NSTextField(wrappingLabelWithString: "")
  private let failure = NSTextField(wrappingLabelWithString: "")
  private let list = NSStackView()
  private let empty = NSTextField(labelWithString: "No inline comments")
  private let picker = NSPopUpButton(frame: .zero, pullsDown: false)
  private let summary = ReviewTextView()
  private let send = NSButton(title: "Send review", target: nil, action: nil)
  private let cancel = NSButton(title: "Cancel", target: nil, action: nil)
  private var rows: [DraftRow] = []

  init(review: ReviewModel) {
    self.review = review
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func loadView() {
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 560))
    root.setAccessibilityElement(true)
    root.setAccessibilityRole(.group)
    root.setAccessibilityIdentifier("review.submitPreview")
    root.setAccessibilityLabel("Submit review")
    heading.font = .systemFont(ofSize: 15, weight: .semibold)
    subtitle.font = .systemFont(ofSize: 12)
    subtitle.textColor = Theme.muted
    subtitle.lineBreakMode = .byTruncatingTail
    count.font = .systemFont(ofSize: 12, weight: .semibold)
    count.textColor = Theme.muted
    count.setAccessibilityIdentifier("review.submitPreview.count")
    count.cell?.setAccessibilityIdentifier("review.submitPreview.count")
    warning.font = .systemFont(ofSize: 12)
    warning.textColor = Theme.statusModified
    warning.setAccessibilityIdentifier("review.submitPreview.warning")
    warning.cell?.setAccessibilityIdentifier("review.submitPreview.warning")
    failure.font = .systemFont(ofSize: 12)
    failure.textColor = Theme.statusDeleted
    failure.setAccessibilityIdentifier("review.submitPreview.error")
    failure.cell?.setAccessibilityIdentifier("review.submitPreview.error")
    empty.font = .systemFont(ofSize: 12)
    empty.textColor = Theme.faint
    list.orientation = .vertical
    list.alignment = .leading
    list.spacing = 12
    list.translatesAutoresizingMaskIntoConstraints = false
    let document = FlippedView()
    document.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(list)
    let scroll = NSScrollView()
    scroll.documentView = document
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.borderType = .lineBorder
    scroll.translatesAutoresizingMaskIntoConstraints = false
    picker.autoenablesItems = false
    picker.target = self
    picker.action = #selector(verdictPicked)
    picker.setAccessibilityIdentifier("review.verdict")
    picker.cell?.setAccessibilityIdentifier("review.verdict")
    picker.setAccessibilityLabel("Verdict")
    summary.font = ReviewMetrics.textFont
    summary.textColor = Theme.text
    summary.drawsBackground = true
    summary.backgroundColor = Theme.card
    summary.insertionPointColor = Theme.text
    summary.isRichText = false
    summary.isVerticallyResizable = true
    summary.isHorizontallyResizable = false
    summary.autoresizingMask = .width
    summary.textContainerInset = NSSize(width: 4, height: 4)
    summary.textContainer?.widthTracksTextView = true
    summary.delegate = self
    summary.onSave = { [weak self] in self?.sendPressed() }
    summary.onCancel = { [weak self] in self?.cancelPressed() }
    summary.setAccessibilityIdentifier("review.summary")
    summary.setAccessibilityLabel("Summary")
    let summaryScroll = NSScrollView()
    summaryScroll.documentView = summary
    summaryScroll.hasVerticalScroller = true
    summaryScroll.borderType = .lineBorder
    summaryScroll.translatesAutoresizingMaskIntoConstraints = false
    for button in [send, cancel] {
      button.target = self
      button.bezelStyle = .rounded
    }
    send.action = #selector(sendPressed)
    send.keyEquivalent = "\r"
    send.keyEquivalentModifierMask = .command
    send.setAccessibilityIdentifier("review.submitPreview.send")
    send.cell?.setAccessibilityIdentifier("review.submitPreview.send")
    cancel.action = #selector(cancelPressed)
    cancel.keyEquivalent = "\u{1B}"
    cancel.setAccessibilityIdentifier("review.submitPreview.cancel")
    cancel.cell?.setAccessibilityIdentifier("review.submitPreview.cancel")
    let verdictLabel = NSTextField(labelWithString: "Verdict")
    let summaryLabel = NSTextField(labelWithString: "Summary (optional)")
    for label in [verdictLabel, summaryLabel] {
      label.font = .systemFont(ofSize: 12, weight: .semibold)
      label.textColor = Theme.muted
    }
    let buttons = NSStackView(views: [NSView(), cancel, send])
    buttons.orientation = .horizontal
    buttons.spacing = 8
    let stack = NSStackView(views: [heading, subtitle, count, warning, failure, scroll, verdictLabel, picker, summaryLabel, summaryScroll, buttons])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.setCustomSpacing(14, after: subtitle)
    stack.setCustomSpacing(14, after: scroll)
    stack.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
      stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
      stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
      scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
      warning.widthAnchor.constraint(equalTo: stack.widthAnchor),
      failure.widthAnchor.constraint(equalTo: stack.widthAnchor),
      scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 160),
      summaryScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
      summaryScroll.heightAnchor.constraint(equalToConstant: 64),
      buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
      picker.widthAnchor.constraint(equalToConstant: 200),
      list.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 10),
      list.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -10),
      list.topAnchor.constraint(equalTo: document.topAnchor, constant: 10),
      list.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -10),
      document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
    ])
    view = root
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    observe { [weak self] in self?.sync() }
  }

  func textDidChange(_ notification: Notification) {
    review.remote.summary = summary.string
  }

  private func sync() {
    let remote = review.remote
    let drafts = review.drafts
    let found = remote.review
    subtitle.stringValue = found.map { "\($0.title) \u{00B7} into \($0.target)" } ?? ""
    let stale = drafts.count - review.sendable.count
    let plan = review.plan
    count.stringValue = "Comments: \(plan.comments.count) to send"
      + (stale > 0 ? ", \(stale) outdated (not sent until re-placed)" : "")
      + (plan.unplaced.isEmpty ? "" : ", \(plan.unplaced.count) not on the head of the \(remote.kind == .gitlab ? "merge" : "pull") request")
    var notes: [String] = []
    if let message = review.divergenceMessage {
      notes.append(message)
    }
    if !plan.unplaced.isEmpty, plan.blocker == nil {
      notes.append("Comments that can't be placed on the \(remote.kind == .gitlab ? "merge" : "pull") request's head are not sent.")
    }
    warning.stringValue = notes.joined(separator: "\n")
    warning.isHidden = notes.isEmpty
    failure.stringValue = remote.error ?? ""
    failure.isHidden = remote.error == nil
    syncRows(drafts)
    picker.removeAllItems()
    for option in remote.options {
      picker.addItem(withTitle: option.title)
      picker.lastItem?.isEnabled = option.enabled
      picker.lastItem?.representedObject = option.verdict.rawValue
    }
    if let index = remote.options.firstIndex(where: { $0.verdict == remote.verdict }) {
      picker.selectItem(at: index)
    }
    if summary.string != remote.summary {
      summary.string = remote.summary
    }
    send.isEnabled = !review.planning && plan.blocker == nil && remote.canSend(comments: plan.comments.count)
  }

  private func syncRows(_ drafts: [ReviewDraft]) {
    if rows.map(\.id) != drafts.map(\.id) {
      for row in rows {
        list.removeArrangedSubview(row)
        row.removeFromSuperview()
      }
      empty.removeFromSuperview()
      rows = drafts.map { draft in
        DraftRow(
          draft: draft,
          onText: { [review] in review.setText($0, $1) },
          onRemove: { [review] in review.delete($0) }
        )
      }
      for row in rows {
        list.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
      }
      if rows.isEmpty {
        list.addArrangedSubview(empty)
      }
    }
    for (row, draft) in zip(rows, drafts) {
      row.update(draft, unplaced: review.plan.unplaced.contains(draft.id))
    }
  }

  @objc private func verdictPicked(_ sender: NSPopUpButton) {
    guard let name = sender.selectedItem?.representedObject as? String, let verdict = Verdict(rawValue: name) else { return }
    review.remote.choose(verdict)
  }

  @objc private func sendPressed() {
    Task {
      await review.submit()
    }
  }

  @objc private func cancelPressed() {
    review.hideSubmit()
  }
}

private final class FlippedView: NSView {
  override var isFlipped: Bool {
    true
  }
}

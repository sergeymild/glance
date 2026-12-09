import AppKit

@MainActor
final class CommitSummaryView: NSView {
  var onToggle: @MainActor () -> Void = {}
  private(set) var expanded = false

  private let subject = NSTextField(wrappingLabelWithString: "")
  private let bodyScroll = NSTextView.scrollableTextView()
  private let avatar = NSImageView()
  private let author = NSTextField(labelWithString: "")
  private let time = NSTextField(labelWithString: "")
  private let chip = ShaChip()
  private let copy = IconButton(symbol: "doc.on.doc", label: "Copy full SHA", id: "commit.copySha", size: 12)
  private let stats = NSTextField(labelWithString: "")
  private let toggle = IconButton(symbol: "chevron.up.chevron.down", label: "Expand commit message", id: "commit.summaryToggle")
  private lazy var left = NSStackView(views: [avatar, author, time, chip, copy])
  private lazy var avatarWidth = avatar.widthAnchor.constraint(equalToConstant: 24)
  private lazy var avatarHeight = avatar.heightAnchor.constraint(equalToConstant: 24)
  private var detail: CommitDetail?
  private var avatarTask: Task<Void, Never>?

  private var bodyView: NSTextView? {
    bodyScroll.documentView as? NSTextView
  }

  override init(frame: NSRect) {
    super.init(frame: frame)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("commit.summary")
    subject.isSelectable = true
    subject.textColor = Theme.text
    bodyScroll.drawsBackground = false
    bodyScroll.hasVerticalScroller = true
    bodyScroll.autohidesScrollers = true
    bodyScroll.verticalScrollElasticity = .none
    if let text = bodyView {
      text.isEditable = false
      text.isSelectable = true
      text.drawsBackground = false
      text.textContainerInset = .zero
      text.textContainer?.lineFragmentPadding = 0
    }
    avatar.imageScaling = .scaleAxesIndependently
    avatar.wantsLayer = true
    avatar.setAccessibilityElement(false)
    avatar.translatesAutoresizingMaskIntoConstraints = false
    avatarWidth.isActive = true
    avatarHeight.isActive = true
    author.font = .systemFont(ofSize: 13, weight: .medium)
    author.textColor = Theme.text
    author.lineBreakMode = .byTruncatingTail
    author.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    time.font = .systemFont(ofSize: 13)
    time.textColor = Theme.muted
    time.lineBreakMode = .byTruncatingTail
    time.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    copy.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      copy.widthAnchor.constraint(equalToConstant: 24),
      copy.heightAnchor.constraint(equalToConstant: 22),
    ])
    copy.target = self
    copy.action = #selector(copySha)
    toggle.target = self
    toggle.action = #selector(toggleExpanded)
    left.orientation = .horizontal
    left.alignment = .centerY
    left.spacing = 8
    left.setCustomSpacing(6, after: time)
    for view in [subject, bodyScroll, left, stats, toggle] {
      addSubview(view)
    }
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var isFlipped: Bool {
    true
  }

  isolated deinit {
    avatarTask?.cancel()
  }

  func configure(detail: CommitDetail, stats commitStats: CommitStats?, expanded: Bool) {
    self.expanded = expanded
    if self.detail?.id != detail.id {
      self.detail = detail
      subject.stringValue = detail.summary
      let body = detail.body
      bodyView?.textStorage?.setAttributedString(NSAttributedString(string: body, attributes: Self.bodyAttributes))
      bodyScroll.isHidden = body.isEmpty
      author.stringValue = detail.authorName
      chip.text = detail.shortId
      loadAvatar(Person(name: detail.authorName, email: detail.authorEmail))
    }
    time.stringValue = expanded ? "committed \(RelativeTime.ago(detail.timeUnix))" : RelativeTime.ago(detail.timeUnix)
    stats.attributedStringValue = Self.statsText(files: detail.files.count, stats: commitStats)
    let size: CGFloat = expanded ? 20 : 18
    avatarWidth.constant = size
    avatarHeight.constant = size
    avatar.layer?.cornerRadius = size / 2
    subject.font = .systemFont(ofSize: expanded ? 17 : 13, weight: .semibold)
    subject.maximumNumberOfLines = expanded ? 3 : 1
    subject.lineBreakMode = expanded ? .byWordWrapping : .byTruncatingTail
    let label = expanded ? "Collapse commit message" : "Expand commit message"
    toggle.toolTip = label
    toggle.setAccessibilityLabel(label)
    needsLayout = true
  }

  static func height(detail: CommitDetail, expanded: Bool, width: CGFloat) -> CGFloat {
    guard expanded else { return 44 }
    let sizes = heights(detail, width)
    return Self.top + sizes.subject + (sizes.body > 0 ? 8 + sizes.body : 0) + 14 + 24 + 14
  }

  private struct HeightKey: Hashable {
    let id: String
    let width: Int
  }

  private static var cache: [HeightKey: (subject: CGFloat, body: CGFloat)] = [:]

  private static func heights(_ detail: CommitDetail, _ width: CGFloat) -> (subject: CGFloat, body: CGFloat) {
    let key = HeightKey(id: detail.id, width: Int(width.rounded()))
    if let hit = cache[key] {
      return hit
    }
    if cache.count > 64 {
      cache.removeAll()
    }
    let sizes = (subject: subjectHeight(detail.summary, width), body: bodyHeight(detail.body, width))
    cache[key] = sizes
    return sizes
  }

  override func layout() {
    super.layout()
    let width = bounds.width
    left.frame.size = left.fittingSize
    stats.sizeToFit()
    if expanded {
      let sizes = detail.map { Self.heights($0, width) } ?? (subject: Self.subjectHeight("", width), body: 0)
      let subjectHeight = sizes.subject
      subject.frame = NSRect(x: Self.edge - 1, y: Self.top, width: max(0, width - Self.edge - 48), height: subjectHeight)
      toggle.frame = NSRect(x: width - 10 - 28, y: 9, width: 28, height: 26)
      var y = Self.top + subjectHeight
      let body = sizes.body
      bodyScroll.isHidden = body == 0
      if body > 0 {
        bodyScroll.frame = NSRect(x: Self.edge, y: y + 8, width: Self.bodyWidth(width), height: body)
        y += 8 + body
      }
      y += 14
      left.frame.origin = NSPoint(x: Self.edge, y: y + (24 - left.frame.height) / 2)
      stats.frame.origin = NSPoint(x: width - 16 - stats.frame.width, y: y + (24 - stats.frame.height) / 2)
    } else {
      bodyScroll.isHidden = true
      toggle.frame = NSRect(x: width - 10 - 28, y: 9, width: 28, height: 26)
      stats.frame.origin = NSPoint(x: toggle.frame.minX - 8 - stats.frame.width, y: (44 - stats.frame.height) / 2)
      left.frame.origin = NSPoint(x: stats.frame.minX - 16 - left.frame.width, y: (44 - left.frame.height) / 2)
      let available = max(0, left.frame.minX - 12 - Self.edge + 1)
      subject.frame = NSRect(x: Self.edge - 1, y: 0, width: available, height: 44)
      subject.frame.size.height = subject.intrinsicContentSize.height
      subject.frame.origin.y = (44 - subject.frame.height) / 2
    }
  }

  private static let edge: CGFloat = 19
  private static let rowHeight: CGFloat = 44
  private static let subjectFont = NSFont.systemFont(ofSize: 17, weight: .semibold)
  private static let top = (rowHeight - ceil(subjectFont.ascender - subjectFont.descender + subjectFont.leading)) / 2

  private static func bodyWidth(_ width: CGFloat) -> CGFloat {
    max(1, width - edge - 16)
  }

  private static func subjectHeight(_ text: String, _ width: CGFloat) -> CGFloat {
    let line = ceil(subjectFont.ascender - subjectFont.descender + subjectFont.leading)
    let rect = NSAttributedString(string: text, attributes: [.font: subjectFont])
      .boundingRect(with: NSSize(width: max(1, width - edge - 48), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
    return min(max(line, ceil(rect.height)), line * 3)
  }

  private static func bodyHeight(_ body: String, _ width: CGFloat) -> CGFloat {
    guard !body.isEmpty else { return 0 }
    let rect = NSAttributedString(string: body, attributes: bodyAttributes)
      .boundingRect(with: NSSize(width: bodyWidth(width), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
    return min(ceil(rect.height), lineHeight * 20)
  }

  private func loadAvatar(_ person: Person) {
    avatarTask?.cancel()
    avatar.image = AvatarStore.shared.cached(person.email) ?? AvatarStore.shared.placeholder(person)
    guard AvatarStore.shared.canLoad(person.email) else { return }
    avatarTask = Task { [weak self] in
      let image = await AvatarStore.shared.load(person.email)
      guard let self, !Task.isCancelled, let image else { return }
      avatar.image = image
    }
  }

  @objc private func copySha() {
    guard let detail else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(detail.id, forType: .string)
  }

  @objc private func toggleExpanded() {
    onToggle()
  }

  private static let lineHeight: CGFloat = 18

  private static let bodyAttributes: [NSAttributedString.Key: Any] = {
    let style = NSMutableParagraphStyle()
    style.minimumLineHeight = lineHeight
    style.maximumLineHeight = lineHeight
    return [
      .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
      .foregroundColor: Theme.muted,
      .paragraphStyle: style,
    ]
  }()

  private static func statsText(files: Int, stats: CommitStats?) -> NSAttributedString {
    let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    let text = NSMutableAttributedString(
      string: files == 1 ? "1 file" : "\(files) files",
      attributes: [.font: font, .foregroundColor: Theme.muted]
    )
    if let stats {
      text.append(NSAttributedString(string: " +\(stats.additions)", attributes: [.font: font, .foregroundColor: Theme.statusAdded]))
      text.append(NSAttributedString(string: " −\(stats.deletions)", attributes: [.font: font, .foregroundColor: Theme.statusDeleted]))
    }
    return text
  }
}

@MainActor
private final class ShaChip: NSView {
  private let label = NSTextField(labelWithString: "")

  var text: String {
    get { label.stringValue }
    set {
      label.stringValue = newValue
      invalidateIntrinsicContentSize()
    }
  }

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerRadius = 6
    label.font = .monospacedSystemFont(ofSize: 11.5, weight: .medium)
    label.textColor = Theme.text
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
      label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var intrinsicContentSize: NSSize {
    NSSize(width: max(62.5, ceil(label.intrinsicContentSize.width) + 14), height: 17)
  }

  override var wantsUpdateLayer: Bool {
    true
  }

  override func updateLayer() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = Theme.field.cgColor
    }
  }
}

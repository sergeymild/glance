import AppKit

@MainActor
final class DiffHeader: NSView {
  static let height: CGFloat = 40

  let toggle = IconButton(symbol: "sidebar.left", label: "Hide Commit Files", id: "commit.filesToggle", size: 13)
  let fullFile = IconButton(
    symbol: "arrow.up.and.down.text.horizontal",
    label: "Show Full File",
    id: "diff.fullFileToggle",
    size: 13
  )
  var onToggle: (() -> Void)?
  var hasToggle = false {
    didSet {
      toggle.isHidden = !hasToggle
      leading.constant = hasToggle ? 8 : 16
    }
  }

  private let badge = StatusBadgeView()
  private let path = label()
  private let stats = label()
  private var leading: NSLayoutConstraint!
  private var counted: (UUID, Int, Int)?
  private var tooLarge = false

  init() {
    super.init(frame: .zero)
    toggle.isHidden = true
    toggle.target = self
    toggle.action = #selector(onTogglePress)
    fullFile.isHidden = true
    fullFile.target = self
    fullFile.action = #selector(onFullFilePress)
    NotificationCenter.default.addObserver(self, selector: #selector(syncFullFile), name: DiffOptions.changed, object: nil)
    syncFullFile()
    path.setAccessibilityIdentifier("diff.path")
    path.cell?.setAccessibilityIdentifier("diff.path")
    path.lineBreakMode = .byTruncatingHead
    path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    stats.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    let spacer = NSView()
    spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
    spacer.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
    let row = NSStackView(views: [toggle, badge, path, stats, spacer, fullFile])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 8
    row.setCustomSpacing(10, after: path)
    row.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    leading = row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16)
    NSLayoutConstraint.activate([
      leading,
      row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      row.centerYAnchor.constraint(equalTo: centerYAnchor),
      toggle.widthAnchor.constraint(equalToConstant: 28),
      toggle.heightAnchor.constraint(equalToConstant: 26),
      fullFile.widthAnchor.constraint(equalToConstant: 28),
      fullFile.heightAnchor.constraint(equalToConstant: 26),
      badge.widthAnchor.constraint(equalToConstant: 18),
      badge.heightAnchor.constraint(equalToConstant: 18)
    ])
  }

  required init?(coder: NSCoder) {
    nil
  }

  @objc private func onTogglePress() {
    onToggle?()
  }

  @objc private func onFullFilePress() {
    DiffOptions.fullFile.toggle()
  }

  @objc private func syncFullFile() {
    let on = DiffOptions.fullFile
    let label = on ? "Show Changes Only" : "Show Full File"
    let symbol = on ? "text.line.first.and.arrowtriangle.forward" : "arrow.up.and.down.text.horizontal"
    let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
    fullFile.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(config)
    fullFile.toolTip = tooLarge ? "File is too large for full view" : label
    fullFile.setAccessibilityLabel(label)
    fullFile.restTint = on ? Theme.accent : Theme.muted
  }

  func show(file: (any FileItem)?, path value: String?, diff: DiffDocument?) {
    guard let value else {
      badge.isHidden = true
      path.isHidden = true
      stats.isHidden = true
      return
    }
    tooLarge = diff?.fullFileTooLarge ?? false
    syncFullFile()
    path.isHidden = false
    badge.isHidden = file == nil
    badge.item = file
    path.attributedStringValue = Self.title(value, old: file?.oldPath)
    stats.isHidden = true
    guard let diff else { return }
    if counted?.0 != diff.id {
      var added = 0
      var removed = 0
      for hunk in diff.hunks {
        for line in hunk.lines {
          switch line.kind {
          case .added: added += 1
          case .removed: removed += 1
          case .context: break
          }
        }
      }
      counted = (diff.id, added, removed)
    }
    guard let (_, added, removed) = counted, added + removed > 0 else { return }
    let font = NSFont.systemFont(ofSize: 11.5)
    let text = NSMutableAttributedString(
      string: "+\(added)",
      attributes: [.font: font, .foregroundColor: Theme.statusAdded]
    )
    text.append(NSAttributedString(
      string: " \u{2212}\(removed)",
      attributes: [.font: font, .foregroundColor: Theme.statusDeleted]
    ))
    stats.attributedStringValue = text
    stats.isHidden = false
  }

  private static func label() -> NSTextField {
    let field = NSTextField(labelWithString: "")
    field.isSelectable = false
    field.maximumNumberOfLines = 1
    return field
  }

  private static func title(_ path: String, old: String?) -> NSAttributedString {
    let result = NSMutableAttributedString()
    if let old, old != path {
      result.append(part(old))
      result.append(NSAttributedString(
        string: " \u{2192} ",
        attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Theme.muted]
      ))
    }
    result.append(part(path))
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingHead
    result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: result.length))
    return result
  }

  private static func part(_ path: String) -> NSAttributedString {
    let folder = (path as NSString).deletingLastPathComponent
    let name = (path as NSString).lastPathComponent
    let result = NSMutableAttributedString()
    if !folder.isEmpty {
      result.append(NSAttributedString(
        string: folder + "/",
        attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Theme.muted]
      ))
    }
    result.append(NSAttributedString(
      string: name,
      attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: Theme.text]
    ))
    return result
  }
}

@MainActor
private final class StatusBadgeView: NSView {
  var item: (any FileItem)? {
    didSet {
      setAccessibilityLabel(item?.badge.name)
      toolTip = item?.badge.name
      needsDisplay = true
    }
  }

  init() {
    super.init(frame: .zero)
    setAccessibilityElement(true)
    setAccessibilityRole(.image)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func draw(_ dirtyRect: NSRect) {
    item?.badge.draw(in: bounds)
  }
}

@MainActor
final class DiffMessageView: NSView {
  private let icon = NSImageView()
  private let title = NSTextField(wrappingLabelWithString: "")
  private let detail = NSTextField(wrappingLabelWithString: "")

  init() {
    super.init(frame: .zero)
    icon.contentTintColor = Theme.muted
    icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 24, weight: .regular)
    for field in [title, detail] {
      field.alignment = .center
      field.isSelectable = true
    }
    title.font = .systemFont(ofSize: 13, weight: .semibold)
    title.textColor = Theme.text
    detail.font = .systemFont(ofSize: 12)
    detail.textColor = Theme.muted
    let stack = NSStackView(views: [icon, title, detail])
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 6
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20)
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    setAccessibilityIdentifier("diff.message")
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var wantsUpdateLayer: Bool {
    true
  }

  override func updateLayer() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = Theme.card.cgColor
    }
  }

  func show(_ text: String, failed: Bool) {
    wantsLayer = true
    let symbol = failed ? "exclamationmark.triangle" : "doc.text"
    icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    title.stringValue = failed ? "Can't Read Diff" : text
    detail.stringValue = failed ? text : ""
    detail.isHidden = !failed
    setAccessibilityLabel(text)
    needsDisplay = true
  }
}

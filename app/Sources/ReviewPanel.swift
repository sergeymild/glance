import AppKit

@MainActor
final class ReviewPanel: NSView {
  private let model: RepoModel
  private let title = NSTextField(wrappingLabelWithString: "")
  private let meta = NSTextField(wrappingLabelWithString: "")
  private let target = NSTextField(wrappingLabelWithString: "")
  private let status = NSTextField(wrappingLabelWithString: "")
  private let note = NSTextField(wrappingLabelWithString: "")
  private let failure = NSTextField(wrappingLabelWithString: "")
  private let link = NSButton(title: "Open in browser", target: nil, action: nil)
  private let submit = NSButton(title: "Submit review\u{2026}", target: nil, action: nil)
  private let mark = NSButton(title: "Mark as reviewed", target: nil, action: nil)
  private let sshToken = NSButton(title: "Get a temporary token over SSH", target: nil, action: nil)
  private let openAccounts = NSButton(title: "Open Settings", target: nil, action: nil)
  private let signIn = NSButton(title: "Sign in\u{2026}", target: nil, action: nil)
  private let stack = NSStackView()
  private let discussion = NSTextField(labelWithString: "")
  private let list = NSStackView()
  private let scroll = NSScrollView()
  private let badge = NSTextField(labelWithString: "")
  private let agentSection: ReviewAgentSection
  private var listKey: [String] = []
  private let accountRow = NSStackView()
  private let accountPopup = NSPopUpButton(frame: .zero, pullsDown: false)
  private var accountKey: [String] = []

  private var review: ReviewModel {
    model.review
  }

  init(model: RepoModel) {
    self.model = model
    agentSection = ReviewAgentSection(review: model.review)
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    title.font = .systemFont(ofSize: 14, weight: .semibold)
    title.textColor = Theme.text
    for field in [meta, target, status, note] {
      field.font = .systemFont(ofSize: 12)
      field.textColor = Theme.muted
    }
    failure.font = .systemFont(ofSize: 12)
    failure.textColor = Theme.statusDeleted
    badge.font = .systemFont(ofSize: 11, weight: .bold)
    badge.textColor = .white
    badge.drawsBackground = true
    badge.isHidden = true
    identify(badge, "review.state")
    badge.isSelectable = false
    identify(title, "review.title")
    identify(meta, "review.meta")
    identify(target, "review.target")
    identify(status, "review.status")
    identify(note, "review.note")
    identify(failure, "review.submitError")
    configure(link, id: "review.open", action: #selector(openPressed))
    configure(submit, id: "review.submit", action: #selector(submitPressed))
    configure(mark, id: "review.markReviewed", action: #selector(markPressed))
    configure(signIn, id: "review.cloudflareSignIn", action: #selector(signInPressed))
    signIn.isHidden = true
    configure(sshToken, id: "review.sshToken", action: #selector(sshTokenPressed))
    sshToken.isHidden = true
    configure(openAccounts, id: "review.openAccounts", action: #selector(openAccountsPressed))
    openAccounts.isHidden = true
    let accountCaption = NSTextField(labelWithString: "Account:")
    accountCaption.font = .systemFont(ofSize: 12)
    accountCaption.textColor = Theme.muted
    accountPopup.controlSize = .small
    accountPopup.font = .systemFont(ofSize: 12)
    accountPopup.menu?.autoenablesItems = false
    accountPopup.target = self
    accountPopup.action = #selector(accountPicked)
    accountPopup.setAccessibilityIdentifier("review.account")
    accountPopup.cell?.setAccessibilityIdentifier("review.account")
    accountPopup.setAccessibilityLabel("Account")
    accountRow.orientation = .horizontal
    accountRow.spacing = 6
    accountRow.addArrangedSubview(accountCaption)
    accountRow.addArrangedSubview(accountPopup)
    accountRow.isHidden = true
    link.isBordered = false
    link.attributedTitle = NSAttributedString(
      string: "Open in browser",
      attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.accent]
    )
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    stack.translatesAutoresizingMaskIntoConstraints = false
    for view in [badge, title, meta, target, accountRow, link, status, signIn, sshToken, openAccounts, note, failure, submit, mark] {
      stack.addArrangedSubview(view)
    }
    stack.setCustomSpacing(14, after: link)
    stack.setCustomSpacing(14, after: failure)
    discussion.font = .systemFont(ofSize: 12, weight: .semibold)
    discussion.textColor = Theme.muted
    identify(discussion, "review.discussion.title")
    list.orientation = .vertical
    list.alignment = .leading
    list.spacing = 10
    list.translatesAutoresizingMaskIntoConstraints = false
    let document = FlippedPanelView()
    document.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(stack)
    scroll.documentView = document
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.setAccessibilityIdentifier("review.panel.scroll")
    stack.addArrangedSubview(agentSection)
    stack.setCustomSpacing(14, after: agentSection)
    stack.addArrangedSubview(discussion)
    stack.addArrangedSubview(list)
    stack.setCustomSpacing(4, after: discussion)
    addSubview(scroll)
    let clip = scroll.contentView
    let shrink = document.heightAnchor.constraint(equalToConstant: 0)
    shrink.priority = .defaultLow
    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
      scroll.topAnchor.constraint(equalTo: topAnchor),
      scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
      document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
      document.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
      document.topAnchor.constraint(equalTo: clip.topAnchor),
      document.heightAnchor.constraint(greaterThanOrEqualTo: clip.heightAnchor),
      shrink,
      stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 14),
      stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -(14 + Metrics.cardInset)),
      stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 8),
      document.bottomAnchor.constraint(greaterThanOrEqualTo: stack.bottomAnchor, constant: 14),
      agentSection.widthAnchor.constraint(equalTo: stack.widthAnchor),
      list.widthAnchor.constraint(equalTo: stack.widthAnchor)
    ])
    for field in [title, meta, target, status, note, failure] {
      field.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    observe { [weak self] in self?.sync() }
  }

  required init?(coder: NSCoder) {
    nil
  }

  private func identify(_ field: NSTextField, _ id: String) {
    field.isSelectable = true
    field.translatesAutoresizingMaskIntoConstraints = false
    field.setAccessibilityIdentifier(id)
    field.cell?.setAccessibilityIdentifier(id)
  }

  private func configure(_ button: NSButton, id: String, action: Selector) {
    button.target = self
    button.action = action
    button.bezelStyle = .rounded
    button.setAccessibilityIdentifier(id)
    button.cell?.setAccessibilityIdentifier(id)
  }

  private func sync() {
    let remote = review.remote
    let found = remote.review
    var line = ""
    switch remote.lookup {
    case .idle, .loading: line = review.branch == nil ? "" : "Looking for a pull request\u{2026}"
    case .none: line = "No pull request"
    case .unavailable(let reason): line = "Pull request unavailable: \(reason)"
    case .offerToken(let reason): line = "Pull request unavailable: \(reason)"
    case .noAccess(let missing): line = missing.message
    case .signIn(let host): line = remote.signingIn ? "Waiting for the browser sign-in to \(host)\u{2026}" : "\(host) is behind Cloudflare Access"
    case .found: break
    }
    if case .signIn = remote.lookup {
      signIn.isHidden = false
      signIn.isEnabled = !remote.signingIn
    } else {
      signIn.isHidden = true
    }
    if case .offerToken = remote.lookup {
      sshToken.isHidden = false
    } else {
      sshToken.isHidden = true
    }
    if case .noAccess = remote.lookup {
      openAccounts.isHidden = false
    } else {
      openAccounts.isHidden = true
    }
    status.stringValue = line
    status.isHidden = line.isEmpty
    let noun = remote.kind == .gitlab ? "merge request" : "pull request"
    let sigil = remote.kind == .gitlab ? "!" : "#"
    title.stringValue = found.map { "\(sigil)\($0.number) \($0.title)" } ?? ""
    title.isHidden = found == nil
    meta.stringValue = found.map { "\($0.author) \u{00B7} \($0.state)" } ?? ""
    meta.isHidden = found == nil
    target.stringValue = found.map { "Target branch: \($0.target)" } ?? ""
    target.isHidden = found == nil
    link.isHidden = found == nil
    let closed = review.readOnly
    let merged = found?.state.lowercased() == "merged"
    badge.stringValue = closed ? (merged ? " Merged " : " Closed ") : ""
    badge.backgroundColor = merged ? Theme.accent : Theme.statusDeleted
    badge.isHidden = !closed
    agentSection.isHidden = closed
    syncAccounts(remote.accounts, current: remote.account, viewer: remote.viewer?.login)
    var lines: [String] = []
    let all = review.drafts.count
    let stale = all - review.sendable.count
    if closed, all > 0 {
      lines.append("\(all) unsent \(all == 1 ? "draft" : "drafts")")
    } else if all > 0 {
      lines.append("\(all) draft \(all == 1 ? "comment" : "comments")" + (stale > 0 ? " \u{00B7} \(stale) outdated" : ""))
    }
    if found != nil, !closed, remote.own {
      lines.append("This is your own \(noun): approving is unavailable")
    } else if found != nil, !closed, remote.viewer?.approved == true {
      lines.append("You approved this \(noun)")
    }
    if let message = review.divergenceMessage {
      lines.append(message)
    }
    if let problem = review.discussions.failure {
      lines.append("Couldn't load discussions: \(problem)")
    }
    note.stringValue = lines.joined(separator: "\n")
    note.isHidden = lines.isEmpty
    failure.stringValue = remote.error ?? ""
    failure.isHidden = remote.error == nil
    submit.isHidden = closed
    mark.isHidden = closed
    submit.isEnabled = found != nil && !remote.submitting
    syncList()
    self.mark.title = review.headReviewed ? "Unmark as reviewed" : "Mark as reviewed"
    self.mark.isEnabled = !review.headSha.isEmpty
  }

  private func syncAccounts(_ accounts: [ForgeAccount], current: ForgeAccount?, viewer: String?) {
    accountRow.isHidden = accounts.count < 2
    guard accounts.count > 1 else {
      accountKey = []
      return
    }
    let base = accounts.map { account in
      guard let viewer, account == current else { return account.title }
      return "\(viewer) (\(account.tool))"
    }
    let titles = accounts.indices.map { index in
      guard base.filter({ $0 == base[index] }).count > 1 else { return base[index] }
      let peers = accounts.indices.filter { base[$0] == base[index] }
      var depth = 1
      while depth < 8, Set(peers.map { Self.place(accounts[$0], depth: depth) }).count < peers.count {
        depth += 1
      }
      return "\(base[index]) \u{00B7} \(Self.place(accounts[index], depth: depth))"
    }
    if titles != accountKey {
      accountKey = titles
      accountPopup.removeAllItems()
      for title in titles {
        accountPopup.menu?.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
      }
    }
    if let current, let index = accounts.firstIndex(of: current) {
      accountPopup.selectItem(at: index)
    }
  }

  private static func place(_ account: ForgeAccount, depth: Int) -> String {
    guard let dir = account.configDir, !dir.isEmpty else { return "default config" }
    return dir.split(separator: "/").suffix(depth).joined(separator: "/")
  }

  private func syncList() {
    var entries: [(key: String, head: NSAttributedString, note: ReviewNote, label: String)] = []
    for thread in review.outsideThreads {
      guard let position = thread.position else { continue }
      let line = (position.newLine ?? position.oldLine).map { ":\($0)" } ?? ""
      for note in thread.notes {
        let where_ = "\(position.path)\(line)" + (position.outdated ? " \u{00B7} Outdated" : "")
        entries.append(("\(thread.id)/\(note.id)", Self.head(note, extra: where_), note, "\(note.author) on \(where_): \(ReviewRender.plain(note))"))
      }
    }
    for thread in review.generalThreads {
      for note in thread.notes {
        entries.append(("\(thread.id)/\(note.id)", Self.head(note, extra: nil), note, "\(note.author): \(ReviewRender.plain(note))"))
      }
    }
    let scope = review.remote.review?.url ?? ""
    if review.discussions.loaded {
      ReviewRender.expandedNotes.formIntersection(entries.map { "\(scope)|\($0.note.id)" })
    }
    discussion.stringValue = entries.isEmpty ? "" : "Discussion (\(entries.count))"
    discussion.isHidden = entries.isEmpty
    list.isHidden = entries.isEmpty
    let key = entries.map { "\($0.key)|\($0.note.body)|\($0.note.updated)|\($0.note.html?.hashValue ?? 0)" }
    guard key != listKey else { return }
    listKey = key
    for row in list.arrangedSubviews {
      list.removeArrangedSubview(row)
      row.removeFromSuperview()
    }
    for entry in entries {
      let row = ReviewCommentRow(head: entry.head, note: entry.note, scope: scope, label: entry.label)
      list.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
    }
  }

  private static func head(_ note: ReviewNote, extra: String?) -> NSAttributedString {
    let text = NSMutableAttributedString(
      string: note.author,
      attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: Theme.text]
    )
    text.append(NSAttributedString(
      string: "  " + ReviewTime.text(note.created) + (extra.map { "  \($0)" } ?? ""),
      attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: Theme.muted]
    ))
    return text
  }

  @objc private func accountPicked() {
    let accounts = review.remote.accounts
    let index = accountPopup.indexOfSelectedItem
    guard accounts.indices.contains(index) else { return }
    review.selectAccount(accounts[index])
  }

  @objc private func sshTokenPressed() {
    review.acceptSSHToken()
  }

  @objc private func openAccountsPressed() {
    SettingsController.show()
  }

  @objc private func signInPressed() {
    review.signIn()
  }

  @objc private func openPressed() {
    guard let url = review.remote.review.flatMap({ URL(string: $0.url) }) else { return }
    NSWorkspace.shared.open(url)
  }

  @objc private func submitPressed() {
    review.showSubmit()
  }

  @objc private func markPressed() {
    review.markReviewed(!review.headReviewed)
  }
}

@MainActor
private final class ReviewCommentRow: NSView {
  init(head: NSAttributedString, note: ReviewNote, scope: String, label: String) {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    let title = NSTextField(labelWithAttributedString: head)
    title.lineBreakMode = .byTruncatingTail
    let text: NSView
    if ReviewRender.rich(note) {
      text = ReviewRichBlock(note: note, scope: scope, size: 12)
    } else {
      let field = NSTextField(wrappingLabelWithString: note.body)
      field.font = .systemFont(ofSize: 12)
      field.textColor = Theme.text
      field.isSelectable = true
      text = field
    }
    let column = NSStackView(views: [title, text])
    column.orientation = .vertical
    column.alignment = .leading
    column.spacing = 2
    column.translatesAutoresizingMaskIntoConstraints = false
    addSubview(column)
    NSLayoutConstraint.activate([
      column.leadingAnchor.constraint(equalTo: leadingAnchor),
      column.trailingAnchor.constraint(equalTo: trailingAnchor),
      column.topAnchor.constraint(equalTo: topAnchor),
      column.bottomAnchor.constraint(equalTo: bottomAnchor),
      title.widthAnchor.constraint(equalTo: column.widthAnchor),
      text.widthAnchor.constraint(equalTo: column.widthAnchor)
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("review.general.comment")
    setAccessibilityLabel(label)
  }

  required init?(coder: NSCoder) {
    nil
  }
}

private final class FlippedPanelView: NSView {
  override var isFlipped: Bool {
    true
  }
}

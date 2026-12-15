import AppKit

@MainActor
final class ReviewAgentSection: NSStackView {
  private let review: ReviewModel
  private let heading = NSTextField(labelWithString: "AI review")
  private let agentPicker = NSPopUpButton(frame: .zero, pullsDown: false)
  private let levelPicker = NSPopUpButton(frame: .zero, pullsDown: false)
  private let modelPicker = NSPopUpButton(frame: .zero, pullsDown: false)
  private let mode = NSSegmentedControl(labels: ReviewAgentMode.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
  private let run = NSButton(title: "Run review", target: nil, action: nil)
  private let cancel = NSButton(title: "Cancel", target: nil, action: nil)
  private let status = NSTextField(labelWithString: "")
  private let failure = NSTextField(wrappingLabelWithString: "")
  private let summary = NSTextField(wrappingLabelWithString: "")
  private let apply = NSButton(title: "Apply fixes", target: nil, action: nil)
  private let fixNote = NSTextField(wrappingLabelWithString: "")
  private let list = NSStackView()
  private var listKey: [String] = []

  private var agent: ReviewAgentModel {
    review.agent
  }

  init(review: ReviewModel) {
    self.review = review
    super.init(frame: .zero)
    orientation = .vertical
    alignment = .leading
    spacing = 6
    translatesAutoresizingMaskIntoConstraints = false
    heading.font = .systemFont(ofSize: 12, weight: .semibold)
    heading.textColor = Theme.muted
    heading.setAccessibilityIdentifier("review.agent.title")
    for (picker, id, label, action) in [
      (agentPicker, "review.agentPicker", "Agent", #selector(agentPicked)),
      (levelPicker, "review.levelPicker", "Level", #selector(levelPicked)),
      (modelPicker, "review.modelPicker", "Model", #selector(modelPicked))
    ] {
      picker.controlSize = .small
      picker.font = .systemFont(ofSize: 12)
      picker.target = self
      picker.action = action
      picker.setAccessibilityIdentifier(id)
      picker.cell?.setAccessibilityIdentifier(id)
      picker.setAccessibilityLabel(label)
      picker.translatesAutoresizingMaskIntoConstraints = false
      picker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    agentPicker.autoenablesItems = false
    agentPicker.cell?.lineBreakMode = .byTruncatingTail
    agentPicker.widthAnchor.constraint(lessThanOrEqualToConstant: 170).isActive = true
    levelPicker.setContentCompressionResistancePriority(.required, for: .horizontal)
    levelPicker.setContentHuggingPriority(.required, for: .horizontal)
    levelPicker.addItems(withTitles: ReviewLevel.allCases.map { $0.rawValue.capitalized })
    mode.target = self
    mode.action = #selector(modePicked)
    mode.controlSize = .small
    mode.segmentStyle = .rounded
    mode.setAccessibilityIdentifier("review.agentMode")
    mode.setAccessibilityLabel("Mode")
    mode.cell?.setAccessibilityIdentifier("review.agentMode")
    mode.translatesAutoresizingMaskIntoConstraints = false
    for (button, id, action) in [(run, "review.runAgent", #selector(runPressed)), (cancel, "review.cancelAgent", #selector(cancelPressed))] {
      button.target = self
      button.action = action
      button.bezelStyle = .rounded
      button.controlSize = .small
      button.setAccessibilityIdentifier(id)
      button.cell?.setAccessibilityIdentifier(id)
    }
    status.font = .systemFont(ofSize: 12)
    status.textColor = Theme.muted
    status.setAccessibilityIdentifier("review.agentStatus")
    status.cell?.setAccessibilityIdentifier("review.agentStatus")
    failure.font = .systemFont(ofSize: 12)
    failure.textColor = Theme.statusDeleted
    failure.isSelectable = true
    failure.setAccessibilityIdentifier("review.agentError")
    failure.cell?.setAccessibilityIdentifier("review.agentError")
    summary.font = .systemFont(ofSize: 12)
    summary.textColor = Theme.muted
    summary.isSelectable = true
    summary.setAccessibilityIdentifier("review.findings.summary")
    summary.cell?.setAccessibilityIdentifier("review.findings.summary")
    apply.target = self
    apply.action = #selector(applyPressed)
    apply.bezelStyle = .rounded
    apply.controlSize = .small
    apply.setAccessibilityIdentifier("review.applyFixes")
    apply.cell?.setAccessibilityIdentifier("review.applyFixes")
    fixNote.font = .systemFont(ofSize: 12)
    fixNote.textColor = Theme.muted
    fixNote.isSelectable = true
    fixNote.setAccessibilityIdentifier("review.fixReason")
    fixNote.cell?.setAccessibilityIdentifier("review.fixReason")
    for field in [heading, status, failure, summary, fixNote] {
      field.translatesAutoresizingMaskIntoConstraints = false
    }
    let pickers = NSStackView(views: [agentPicker, levelPicker])
    pickers.orientation = .horizontal
    pickers.spacing = 6
    let controls = NSStackView(views: [run, cancel, status])
    controls.orientation = .horizontal
    controls.spacing = 6
    controls.alignment = .centerY
    list.orientation = .vertical
    list.alignment = .leading
    list.spacing = 2
    list.translatesAutoresizingMaskIntoConstraints = false
    for view in [heading, pickers, modelPicker, mode, controls, failure, summary, apply, fixNote, list] {
      addArrangedSubview(view)
    }
    setCustomSpacing(14, after: controls)
    NSLayoutConstraint.activate([
      list.widthAnchor.constraint(equalTo: widthAnchor),
      failure.widthAnchor.constraint(equalTo: widthAnchor),
      summary.widthAnchor.constraint(equalTo: widthAnchor),
      fixNote.widthAnchor.constraint(equalTo: widthAnchor),
      modelPicker.widthAnchor.constraint(equalTo: widthAnchor)
    ])
    observe { [weak self] in self?.sync() }
  }

  required init?(coder: NSCoder) {
    nil
  }

  private func sync() {
    let running = agent.running
    agentPicker.removeAllItems()
    for name in ReviewAgentModel.tools {
      agentPicker.addItem(withTitle: name)
      guard let item = agentPicker.lastItem else { continue }
      item.toolTip = ReviewAgentModel.confinement(name)
      if let reason = agent.reason(name) {
        item.title = "\(name) (\(reason))"
        item.isEnabled = false
        item.toolTip = reason
      }
      item.representedObject = name
    }
    if let index = ReviewAgentModel.tools.firstIndex(of: agent.tool) {
      agentPicker.selectItem(at: index)
    }
    levelPicker.selectItem(at: ReviewLevel.allCases.firstIndex(of: agent.level) ?? 1)
    modelPicker.removeAllItems()
    for model in agent.models {
      modelPicker.addItem(withTitle: model.id == nil ? "Model: \(model.title)" : model.title)
      modelPicker.lastItem?.representedObject = model.id
    }
    modelPicker.selectItem(at: agent.models.firstIndex { $0.id == agent.modelId } ?? 0)
    mode.selectedSegment = ReviewAgentMode.allCases.firstIndex(of: agent.mode) ?? 0
    for control in [agentPicker, levelPicker, modelPicker] {
      control.isEnabled = !running
    }
    mode.isEnabled = !running
    run.isEnabled = agent.canRun
    run.isHidden = running
    cancel.isHidden = !running
    status.isHidden = !running
    status.stringValue = running ? String(format: "Running\u{2026} %d:%02d", agent.elapsed / 60, agent.elapsed % 60) : ""
    failure.stringValue = agent.error ?? ""
    failure.isHidden = agent.error == nil
    syncFindings()
  }

  private func syncFindings() {
    let found = agent.findings
    var counts: [String] = []
    for severity in [FindingSeverity.critical, .major, .minor, .nit] {
      let count = found.filter { $0.severity == severity }.count
      if count > 0 {
        counts.append("\(count) \(severity.rawValue)")
      }
    }
    var lines: [String] = []
    if !found.isEmpty {
      lines.append("\(found.count) \(found.count == 1 ? "finding" : "findings"): " + counts.joined(separator: ", "))
    }
    if agent.staleCount > 0 {
      lines.append("\(agent.staleCount) from an older revision hidden")
    }
    summary.stringValue = lines.joined(separator: "\n")
    summary.isHidden = lines.isEmpty
    list.isHidden = found.isEmpty
    let done = agent.applied
    let open = found.filter { !done.contains($0.id) }
    let count = agent.pending.count
    apply.title = "Apply fixes (\(count))"
    apply.isEnabled = agent.canApply
    apply.isHidden = open.isEmpty
    if agent.applying {
      fixNote.stringValue = "Applying fixes\u{2026}"
    } else {
      fixNote.stringValue = agent.fixReason ?? ""
    }
    fixNote.isHidden = open.isEmpty || fixNote.stringValue.isEmpty
    let key = found.map { done.contains($0.id) ? "\($0.id)+" : $0.id }
    guard key != listKey else { return }
    listKey = key
    for row in list.arrangedSubviews {
      list.removeArrangedSubview(row)
      row.removeFromSuperview()
    }
    for finding in found {
      let button = NSButton(title: "", target: self, action: #selector(findingPressed(_:)))
      button.isBordered = false
      button.alignment = .left
      button.identifier = NSUserInterfaceItemIdentifier(finding.id)
      let text = NSMutableAttributedString(
        string: finding.severity.title.uppercased() + "  ",
        attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .bold), .foregroundColor: finding.severity.color]
      )
      text.append(NSAttributedString(
        string: "\(finding.path):\(finding.startLine)  \(finding.title)" + (done.contains(finding.id) ? "  (applied)" : ""),
        attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.text]
      ))
      button.attributedTitle = text
      button.lineBreakMode = .byTruncatingTail
      button.setAccessibilityIdentifier("review.findings.item")
      button.cell?.setAccessibilityIdentifier("review.findings.item")
      button.setAccessibilityLabel("\(finding.severity.rawValue) \(finding.path):\(finding.startLine) \(finding.title)")
      button.translatesAutoresizingMaskIntoConstraints = false
      list.addArrangedSubview(button)
      button.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
    }
  }

  @objc private func agentPicked(_ sender: NSPopUpButton) {
    guard let name = sender.selectedItem?.representedObject as? String else { return }
    agent.selectTool(name)
  }

  @objc private func levelPicked(_ sender: NSPopUpButton) {
    agent.level = ReviewLevel.allCases[max(0, sender.indexOfSelectedItem)]
  }

  @objc private func modelPicked(_ sender: NSPopUpButton) {
    agent.modelId = sender.selectedItem?.representedObject as? String
  }

  @objc private func modePicked(_ sender: NSSegmentedControl) {
    agent.mode = ReviewAgentMode.allCases[max(0, sender.selectedSegment)]
  }

  @objc private func runPressed() {
    agent.run()
  }

  @objc private func cancelPressed() {
    agent.cancel()
  }

  @objc private func applyPressed() {
    agent.applySelected()
  }

  @objc private func findingPressed(_ sender: NSButton) {
    guard let id = sender.identifier?.rawValue, let finding = agent.findings.first(where: { $0.id == id }) else { return }
    agent.reveal(finding)
  }
}

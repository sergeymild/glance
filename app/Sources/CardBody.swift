import AppKit

@MainActor
final class CardBodyController: NSViewController {
  private let model: RepoModel
  private let diffPane = DiffPaneController()
  private let empty = EmptyState()

  init(model: RepoModel) {
    self.model = model
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func loadView() {
    addChild(diffPane)
    diffPane.changes = model.changes
    let root = NSView()
    root.translatesAutoresizingMaskIntoConstraints = false
    for view in [diffPane.view, empty] {
      view.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(view)
      NSLayoutConstraint.activate([
        view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
        view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        view.topAnchor.constraint(equalTo: root.topAnchor),
        view.bottomAnchor.constraint(equalTo: root.bottomAnchor)
      ])
    }
    diffPane.view.isHidden = true
    empty.isHidden = true
    empty.onAction = { [weak self] in self?.model.showOpenPanel() }
    view = root
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    observe { [weak self] in self?.sync() }
  }

  private func sync() {
    var diff = false
    var message: (symbol: String, title: String, detail: String, action: String?, id: String)?
    if model.tab == .changes, model.repo != nil {
      let changes = model.changes
      if let error = changes.error {
        message = ("exclamationmark.triangle", "Can't Read Changes", error, nil, "changes.error")
      } else if changes.loaded && changes.changes.isEmpty {
        message = (
          "doc.on.doc",
          "No local changes",
          "There are no uncommitted changes in this repository.",
          nil,
          "changes.empty"
        )
      } else if changes.loaded {
        diff = true
        let path = changes.selectedPath
        diffPane.show(
          file: changes.selected,
          path: path,
          diff: changes.diff.flatMap { $0.path == path ? $0 : nil },
          error: changes.diffError,
          dirty: path != nil && changes.dirtyPath == path,
          saving: changes.saving,
          editing: changes.isEditing ? changes.session : nil,
          onShown: { changes.diffShown() }
        )
      }
    } else if model.detail != nil {
      message = nil
    } else if let error = model.errorText {
      message = ("exclamationmark.triangle", "Can't Open Repository", error, nil, "card.error")
    } else if let error = model.detailError {
      message = ("exclamationmark.triangle", "Can't Load Commit", error, nil, "card.error")
    } else if model.repo != nil && model.commits.isEmpty {
      message = ("clock", "No commits yet", "Commits made in this repository will show up here.", nil, "card.empty")
    } else if model.repo == nil {
      message = ("folder", "No Repository", "Open a folder with a git repository.", "Open…", "card.empty")
    }
    diffPane.view.isHidden = !diff
    empty.isHidden = message == nil
    if let message {
      empty.show(
        symbol: message.symbol,
        title: message.title,
        detail: message.detail,
        action: message.action,
        id: message.id
      )
    }
  }
}

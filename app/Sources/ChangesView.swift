import AppKit
import SwiftUI

enum RepoTab: String {
  case changes
  case history
}

struct TabBar: View {
  let selected: RepoTab
  let changes: ChangesModel
  let onSelect: @MainActor (RepoTab) -> Void
  @Namespace private var selection

  var body: some View {
    HStack(spacing: 0) {
      TabItem(title: "Changes", count: changes.changes.count, selected: selected == .changes, selection: selection) {
        onSelect(.changes)
      }
      .accessibilityIdentifier("tabs.changes")
      TabItem(title: "History", count: 0, selected: selected == .history, selection: selection) {
        onSelect(.history)
      }
      .accessibilityIdentifier("tabs.history")
    }
    .padding(3)
    .glassEffect(.regular, in: .capsule)
    .padding(.horizontal, 10)
    .padding(.top, 6)
    .padding(.bottom, 8)
    .animation(.snappy(duration: 0.25), value: selected)
  }
}

private struct TabItem: View {
  let title: String
  let count: Int
  let selected: Bool
  let selection: Namespace.ID
  let action: () -> Void
  @State private var hovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Text(title)
          .font(.system(size: 12, weight: selected ? .semibold : .regular))
          .foregroundStyle(selected ? Color.primary : Color.secondary)
        if count > 0 {
          Text(count.formatted(.number.notation(.compactName)))
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Color(nsColor: Palette.text))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color(nsColor: Palette.tabCount), in: .capsule)
        }
      }
      .frame(maxWidth: .infinity)
      .frame(height: 24)
      .background {
        if selected {
          Capsule()
            .fill(Color.primary.opacity(0.1))
            .matchedGeometryEffect(id: "selection", in: selection)
        } else if hovered {
          Capsule()
            .fill(Color.primary.opacity(0.05))
        }
      }
      .contentShape(.capsule)
    }
    .buttonStyle(.plain)
    .onHover { hovered = $0 }
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

struct ChangesSidebar: View {
  @Bindable var model: RepoModel

  var body: some View {
    let changes = model.changes
    let visible = changes.visible
    VStack(spacing: 0) {
      FilterHeader(
        files: changes.changes,
        visible: visible.count,
        kinds: StatusKind.allCases,
        filter: changes.filter,
        loaded: changes.loaded,
        countId: "changes.fileCount",
        shown: $model.filterShown,
        onChange: { model.setChangesFilter($0) }
      )
      if visible.isEmpty && !changes.changes.isEmpty {
        NoMatches()
      } else {
        FileListView(
          listId: String(changes.listId),
          revision: changes.revision << 6 | changes.filter.mask,
          files: visible,
          selectedPath: changes.selectedPath,
          tableId: "changes.fileList",
          onSelect: { changes.select($0) },
          onShown: { model.changesShown() }
        )
      }
    }
    .background(Color(nsColor: Palette.background), ignoresSafeAreaEdges: [])
  }
}

struct ChangesDetail: View {
  let model: ChangesModel

  var body: some View {
    if let error = model.error {
      ContentUnavailableView("Can't Read Changes", systemImage: "exclamationmark.triangle", description: Text(error))
    } else if model.loaded && model.changes.isEmpty {
      ContentUnavailableView(
        "No local changes",
        systemImage: "doc.on.doc",
        description: Text("There are no uncommitted changes in this repository.")
      )
      .accessibilityIdentifier("changes.empty")
    } else if model.loaded {
      DiffPane(
        file: model.selected,
        path: model.selectedPath,
        diff: model.diff.flatMap { $0.path == model.selectedPath ? $0 : nil },
        error: model.diffError
      )
    } else {
      Color(nsColor: Palette.background)
    }
  }
}

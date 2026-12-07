import AppKit
import SwiftUI

struct RepoButton: View {
  @Bindable var model: RepoModel

  var body: some View {
    Button {
      model.togglePicker()
    } label: {
      HStack(spacing: 8) {
        VStack(alignment: .leading, spacing: 0) {
          Text(title)
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
          if let subtitle {
            Text(subtitle)
              .font(.system(size: 10))
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
        Image(systemName: "chevron.down")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(.secondary)
      }
      .padding(.horizontal, 6)
      .frame(maxWidth: 260, alignment: .leading)
    }
    .help("Switch Repository")
    .accessibilityIdentifier("repos.button")
    .popover(isPresented: $model.pickerShown, arrowEdge: .bottom) {
      RepoPicker(model: model)
    }
  }

  private var title: String {
    if !model.name.isEmpty {
      return model.name
    }
    if let missing = model.missingPath {
      return (missing as NSString).lastPathComponent
    }
    return "No Repository"
  }

  private var subtitle: String? {
    if model.repo != nil {
      return model.branch
    }
    return model.missingPath == nil ? nil : "Missing"
  }
}

private struct RepoPicker: View {
  let model: RepoModel
  @State private var query = LaunchArgs.current.repoSearch ?? ""
  @State private var highlighted: String?

  private static let rowHeight: CGFloat = 42
  private static let maxListHeight: CGFloat = 440

  var body: some View {
    let items = model.repositories.items.filter { $0.matches(query) }
    let active = active(in: items)
    VStack(spacing: 0) {
      SearchField(text: $query, onMove: { move($0, in: items) }, onSubmit: { submit(active, in: items) }, onCancel: close)
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 6)
      list(items, active: active)
      Divider()
      Button(action: model.addFromPicker) {
        Label("Add…", systemImage: "plus")
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(.rect)
      }
      .buttonStyle(.borderless)
      .padding(.horizontal, 14)
      .padding(.vertical, 9)
      .accessibilityIdentifier("repos.add")
    }
    .frame(width: 380)
    .onAppear {
      DispatchQueue.main.async {
        model.pickerAppeared()
      }
    }
    .onChange(of: query) {
      highlighted = nil
    }
  }

  @ViewBuilder
  private func list(_ items: [RepositoryItem], active: String?) -> some View {
    if items.isEmpty {
      Text(placeholder)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .frame(height: Self.rowHeight * 2)
        .accessibilityIdentifier("repos.list")
    } else {
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(items) { item in
              RepoRow(item: item, current: item.path == model.path, highlighted: item.path == active)
                .frame(height: Self.rowHeight)
                .onHover { inside in
                  if inside, !item.missing {
                    highlighted = item.path
                  }
                }
                .onTapGesture {
                  model.switchTo(item)
                }
                .contextMenu {
                  Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                  }
                  .disabled(item.missing)
                  Button("Remove from List") {
                    model.repositories.remove(item.path)
                  }
                }
            }
          }
          .padding(.horizontal, 6)
          .padding(.bottom, 6)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(CGFloat(items.count) * Self.rowHeight + 6, Self.maxListHeight))
        .accessibilityIdentifier("repos.list")
        .onChange(of: active) {
          guard let active else { return }
          proxy.scrollTo(active)
        }
        .onAppear {
          guard let active else { return }
          proxy.scrollTo(active, anchor: .center)
        }
      }
    }
  }

  private var placeholder: String {
    if !model.repositories.loaded {
      return "Loading…"
    }
    return query.isEmpty ? "No Repositories" : "No Matches"
  }

  private func active(in items: [RepositoryItem]) -> String? {
    let available = items.filter { !$0.missing }
    for path in [highlighted, query.isEmpty ? model.path : nil] {
      if let path, available.contains(where: { $0.path == path }) {
        return path
      }
    }
    return available.first?.path
  }

  private func move(_ step: Int, in items: [RepositoryItem]) {
    let available = items.filter { !$0.missing }
    guard !available.isEmpty else { return }
    let current = active(in: items)
    let index = available.firstIndex { $0.path == current }
    let next = index.map { min(max($0 + step, 0), available.count - 1) } ?? (step > 0 ? 0 : available.count - 1)
    highlighted = available[next].path
  }

  private func submit(_ active: String?, in items: [RepositoryItem]) {
    guard let item = items.first(where: { $0.path == active }) else { return }
    model.switchTo(item)
  }

  private func close() {
    model.pickerShown = false
  }
}

private struct RepoRow: View {
  let item: RepositoryItem
  let current: Bool
  let highlighted: Bool

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "checkmark")
        .font(.system(size: 11, weight: .semibold))
        .frame(width: 14)
        .opacity(current ? 1 : 0)
      VStack(alignment: .leading, spacing: 1) {
        Text(item.name)
          .fontWeight(.semibold)
          .lineLimit(1)
        Text(item.shortPath)
          .font(.subheadline)
          .foregroundStyle(highlighted ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
          .lineLimit(1)
          .truncationMode(.middle)
      }
      Spacer(minLength: 8)
      if item.missing {
        Text("Missing")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
    }
    .foregroundStyle(highlighted ? AnyShapeStyle(.white) : item.missing ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
    .padding(.horizontal, 8)
    .frame(maxHeight: .infinity)
    .background {
      if highlighted {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(Color.accentColor)
      }
    }
    .contentShape(.rect)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(current ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("repos.row")
  }
}

private struct SearchField: NSViewRepresentable {
  @Binding var text: String
  let onMove: (Int) -> Void
  let onSubmit: () -> Void
  let onCancel: () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(self)
  }

  func makeNSView(context: Context) -> NSSearchField {
    let field = NSSearchField()
    field.placeholderString = "Search"
    field.sendsSearchStringImmediately = true
    field.focusRingType = .none
    field.delegate = context.coordinator
    field.setAccessibilityIdentifier("repos.search")
    DispatchQueue.main.async {
      field.window?.makeFirstResponder(field)
    }
    return field
  }

  func updateNSView(_ nsView: NSSearchField, context: Context) {
    context.coordinator.parent = self
    if nsView.stringValue != text {
      nsView.stringValue = text
    }
  }

  @MainActor
  final class Coordinator: NSObject, NSSearchFieldDelegate {
    var parent: SearchField

    init(_ parent: SearchField) {
      self.parent = parent
    }

    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSSearchField else { return }
      parent.text = field.stringValue
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
      switch selector {
      case #selector(NSResponder.moveUp(_:)):
        parent.onMove(-1)
      case #selector(NSResponder.moveDown(_:)):
        parent.onMove(1)
      case #selector(NSResponder.insertNewline(_:)):
        parent.onSubmit()
      case #selector(NSResponder.cancelOperation(_:)):
        parent.onCancel()
      default:
        return false
      }
      return true
    }
  }
}

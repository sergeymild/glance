import AppKit
import SwiftUI

enum StatusKind: Int, CaseIterable, Hashable, Sendable {
  case new
  case modified
  case deleted
  case renamed
  case copied
  case untracked

  static let committed: [StatusKind] = [.new, .modified, .deleted, .renamed, .copied]

  var label: String {
    switch self {
    case .new: "New files"
    case .modified: "Modified files"
    case .deleted: "Deleted files"
    case .renamed: "Renamed files"
    case .copied: "Copied files"
    case .untracked: "Untracked files"
    }
  }

  static func named(_ name: String) -> StatusKind? {
    allCases.first { "\($0)" == name }
  }

  init(_ status: FileStatus) {
    switch status {
    case .added: self = .new
    case .modified, .typeChanged: self = .modified
    case .deleted: self = .deleted
    case .renamed: self = .renamed
    case .copied: self = .copied
    }
  }

  init?(_ status: WorkingStatus) {
    switch status {
    case .new: self = .new
    case .modified, .typeChanged: self = .modified
    case .deleted: self = .deleted
    case .renamed: self = .renamed
    case .copied: self = .copied
    case .untracked: self = .untracked
    case .conflicted: return nil
    }
  }
}

typealias StatusFilter = Set<StatusKind>

@MainActor
extension Set where Element == StatusKind {
  var mask: Int {
    reduce(0) { $0 | 1 << $1.rawValue }
  }

  func apply<Item: FileItem>(_ files: [Item]) -> [Item] {
    guard !isEmpty else { return files }
    return files.filter { file in
      file.kind.map(contains) ?? true
    }
  }

  func toggled(_ kind: StatusKind) -> StatusFilter {
    var next = self
    if next.remove(kind) == nil {
      next.insert(kind)
    }
    return next
  }

  static func counts<Item: FileItem>(_ files: [Item]) -> [StatusKind: Int] {
    var counts: [StatusKind: Int] = [:]
    for file in files {
      guard let kind = file.kind else { continue }
      counts[kind, default: 0] += 1
    }
    return counts
  }
}

struct FilterHeader<Item: FileItem>: View {
  let files: [Item]
  let visible: Int
  let kinds: [StatusKind]
  let filter: StatusFilter
  let loaded: Bool
  let countId: String
  @Binding var shown: Bool
  let onChange: @MainActor (StatusFilter) -> Void

  var body: some View {
    PaneHeader(border: Palette.border) {
      Text(verbatim: title)
        .foregroundStyle(Color(nsColor: Palette.text))
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier(countId)
      FilterButton(active: !filter.isEmpty, applied: filter.count) {
        shown.toggle()
      }
      .popover(isPresented: $shown, arrowEdge: .bottom) {
        FilterPopover(
          counts: StatusFilter.counts(files),
          kinds: kinds,
          filter: filter,
          onChange: onChange,
          onClose: { shown = false }
        )
      }
    }
  }

  private var title: String {
    guard loaded else { return "" }
    let total = files.count
    let noun = total == 1 ? "file" : "files"
    return filter.isEmpty ? "\(total) changed \(noun)" : "\(visible) of \(total) changed \(noun)"
  }
}

struct FilterButton: View {
  let active: Bool
  let applied: Int
  let action: () -> Void
  @State private var hovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 0) {
        OcticonView(icon: .filter, color: active ? Palette.selectedActive : color)
        OcticonView(icon: .triangleDown, color: color)
      }
      .padding(.leading, 11)
      .padding(.trailing, 6)
      .frame(height: 24)
      .overlay(alignment: .topTrailing) {
        if active {
          Circle()
            .fill(Color(nsColor: Palette.selectedActive))
            .frame(width: 5, height: 5)
            .padding(.top, 5)
            .padding(.trailing, 19)
        }
      }
      .contentShape(.capsule)
      .glassEffect(.regular.interactive(), in: .capsule)
    }
    .buttonStyle(.plain)
    .onHover { hovered = $0 }
    .help(label)
    .accessibilityLabel(label)
    .accessibilityIdentifier("filter.button")
  }

  private var color: NSColor {
    hovered ? Palette.secondaryText : Palette.text
  }

  private var label: String {
    active ? "Filter Options (\(applied) applied)" : "Filter Options"
  }
}

private struct FilterPopover: View {
  let counts: [StatusKind: Int]
  let kinds: [StatusKind]
  let filter: StatusFilter
  let onChange: @MainActor (StatusFilter) -> Void
  let onClose: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("Filter Options")
          .font(.system(size: 13, weight: .semibold))
        Spacer(minLength: 10)
        Button(action: onClose) {
          OcticonView(icon: .x, color: Palette.secondaryText)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
      }
      VStack(alignment: .leading, spacing: 6) {
        ForEach(kinds, id: \.self) { kind in
          let count = counts[kind] ?? 0
          Toggle(
            "\(kind.label) (\(count))",
            isOn: Binding(
              get: { filter.contains(kind) },
              set: { _ in onChange(filter.toggled(kind)) }
            )
          )
          .toggleStyle(.checkbox)
          .disabled(count == 0 && !filter.contains(kind))
          .accessibilityIdentifier("filter.\(kind)")
        }
      }
      .padding(.vertical, 10)
      if !filter.isEmpty {
        Button("Clear filters") {
          onChange([])
          onClose()
        }
        .padding(.top, 2)
        .padding(.bottom, 10)
        .accessibilityIdentifier("filter.clear")
      }
    }
    .font(.system(size: 12))
    .padding([.horizontal, .top], 10)
    .frame(minWidth: 200, alignment: .leading)
    .fixedSize()
    .accessibilityIdentifier("filter.popover")
  }
}

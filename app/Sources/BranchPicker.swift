import SwiftUI

struct BranchButton: View {
  @Bindable var git: GitModel
  let fallback: String?

  var body: some View {
    Button {
      git.toggleBranches()
    } label: {
      ToolbarLabel(icon: "arrow.triangle.branch", caption: caption, value: value, width: ToolbarWidth.branch, spinning: switching != nil)
    }
    .buttonStyle(.toolbarGlass)
    .help(switching.map { "Switching to \($0)" } ?? "Current branch is \(value)")
    .disabled(git.operation != nil)
    .accessibilityIdentifier("branches.button")
    .popover(isPresented: $git.branchesShown, arrowEdge: .bottom) {
      BranchList(git: git)
    }
  }

  private var switching: String? {
    if case .checkout(let name) = git.operation {
      return name
    }
    return nil
  }

  private var caption: String {
    switching == nil ? "Current Branch" : "Switching to Branch"
  }

  private var value: String {
    if let switching {
      return switching
    }
    if let sync = git.sync {
      if sync.detached {
        return fallback ?? "Detached HEAD"
      }
      if let branch = sync.branch {
        return branch
      }
    }
    return fallback ?? "—"
  }
}

private struct BranchList: View {
  let git: GitModel
  @State private var query = ""
  @State private var highlighted: String?

  private static let rowHeight: CGFloat = 30
  private static let headerHeight: CGFloat = 26
  private static let maxListHeight: CGFloat = 480

  var body: some View {
    let sections = sections()
    let rows = sections.flatMap(\.rows)
    let active = active(in: rows)
    VStack(spacing: 0) {
      SearchField(
        text: $query,
        identifier: "branches.search",
        onMove: { move($0, in: rows) },
        onSubmit: { submit(active, in: rows) },
        onCancel: { git.branchesShown = false }
      )
      .padding(.horizontal, 10)
      .padding(.top, 10)
      .padding(.bottom, 6)
      if rows.isEmpty {
        Text(placeholder)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity)
          .frame(height: Self.rowHeight * 2)
          .accessibilityIdentifier("branches.list")
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(sections) { section in
                Text(section.title)
                  .font(.system(size: 11, weight: .semibold))
                  .foregroundStyle(.secondary)
                  .padding(.horizontal, 10)
                  .frame(height: Self.headerHeight, alignment: .bottomLeading)
                  .padding(.bottom, 2)
                ForEach(section.rows, id: \.fullName) { branch in
                  BranchRow(branch: branch, highlighted: branch.fullName == active)
                    .frame(height: Self.rowHeight)
                    .id(branch.fullName)
                    .onHover { inside in
                      if inside {
                        highlighted = branch.fullName
                      }
                    }
                    .onTapGesture {
                      git.checkout(branch)
                    }
                }
              }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 6)
          }
          .scrollBounceBehavior(.basedOnSize)
          .frame(height: min(height(sections), Self.maxListHeight))
          .accessibilityIdentifier("branches.list")
          .onChange(of: active) {
            guard let active else { return }
            proxy.scrollTo(active)
          }
        }
      }
    }
    .frame(width: 380)
    .onChange(of: query) {
      highlighted = nil
    }
  }

  private var placeholder: String {
    if !git.branchesLoaded {
      return "Loading…"
    }
    return query.isEmpty ? "No Branches" : "No Matches"
  }

  private func height(_ sections: [BranchSection]) -> CGFloat {
    let rows = sections.reduce(0) { $0 + $1.rows.count }
    return CGFloat(rows) * Self.rowHeight + CGFloat(sections.count) * (Self.headerHeight + 2) + 6
  }

  private func sections() -> [BranchSection] {
    let local = git.branches.filter { !$0.isRemote }
    let tracked = Set(local.compactMap(\.upstream))
    let remote = git.branches.filter { branch in
      branch.isRemote && !tracked.contains(branch.name) && !tracked.contains(branch.fullName)
    }
    let matches = { (branch: BranchInfo) in
      query.isEmpty || branch.name.localizedCaseInsensitiveContains(query)
    }
    return [
      BranchSection(id: "local", title: "Local", rows: local.filter(matches)),
      BranchSection(id: "remote", title: "Remote", rows: remote.filter(matches)),
    ]
    .filter { !$0.rows.isEmpty }
  }

  private func active(in rows: [BranchInfo]) -> String? {
    let current = query.isEmpty ? rows.first(where: \.isCurrent)?.fullName : nil
    for name in [highlighted, current] {
      if let name, rows.contains(where: { $0.fullName == name }) {
        return name
      }
    }
    return rows.first?.fullName
  }

  private func move(_ step: Int, in rows: [BranchInfo]) {
    guard !rows.isEmpty else { return }
    let current = active(in: rows)
    let index = rows.firstIndex { $0.fullName == current }
    let next = index.map { min(max($0 + step, 0), rows.count - 1) } ?? (step > 0 ? 0 : rows.count - 1)
    highlighted = rows[next].fullName
  }

  private func submit(_ active: String?, in rows: [BranchInfo]) {
    guard let branch = rows.first(where: { $0.fullName == active }) else { return }
    git.checkout(branch)
  }
}

private struct BranchSection: Identifiable {
  let id: String
  let title: String
  let rows: [BranchInfo]
}

private struct BranchRow: View {
  let branch: BranchInfo
  let highlighted: Bool

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "checkmark")
        .font(.system(size: 11, weight: .semibold))
        .frame(width: 14)
        .opacity(branch.isCurrent ? 1 : 0)
      Image(systemName: "arrow.triangle.branch")
        .font(.system(size: 11))
        .foregroundStyle(highlighted ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
      Text(branch.name)
        .fontWeight(branch.isCurrent ? .semibold : .regular)
        .lineLimit(1)
        .truncationMode(.middle)
      Spacer(minLength: 8)
      if branch.upstream != nil, branch.ahead > 0 || branch.behind > 0 {
        AheadBehind(ahead: branch.ahead, behind: branch.behind, capped: branch.countsCapped)
          .foregroundStyle(highlighted ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
      }
      Text(age)
        .font(.subheadline)
        .foregroundStyle(highlighted ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
        .lineLimit(1)
    }
    .foregroundStyle(highlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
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
    .accessibilityAddTraits(branch.isCurrent ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("branches.row")
  }

  private var age: String {
    guard branch.tipTimeUnix > 0 else { return "" }
    let date = Date(timeIntervalSince1970: TimeInterval(branch.tipTimeUnix))
    return date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow))
  }
}

struct AheadBehind: View {
  let ahead: UInt32
  let behind: UInt32
  var capped = false

  var body: some View {
    HStack(spacing: 4) {
      if ahead > 0 {
        count(ahead, "arrow.up")
      }
      if behind > 0 {
        count(behind, "arrow.down")
      }
    }
    .font(.system(size: 11, weight: .medium).monospacedDigit())
  }

  private func count(_ value: UInt32, _ symbol: String) -> some View {
    HStack(spacing: 1) {
      Text(capped && value >= 10000 ? "10000+" : Int(value).formatted(.number.notation(.compactName)))
      Image(systemName: symbol)
        .font(.system(size: 9, weight: .bold))
    }
  }
}

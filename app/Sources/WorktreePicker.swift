import SwiftUI

struct WorktreeButton: View {
  @Bindable var git: GitModel

  var body: some View {
    Button {
      git.toggleWorktrees()
    } label: {
      ToolbarLabel(icon: "folder.badge.gearshape", caption: "Current Worktree", value: title, width: ToolbarWidth.worktree)
    }
    .buttonStyle(.toolbarGlass)
    .help("Current worktree is \(title)")
    .accessibilityIdentifier("worktrees.button")
    .popover(isPresented: $git.worktreesShown, arrowEdge: .bottom) {
      WorktreeList(git: git)
    }
  }

  private var title: String {
    guard let current = git.currentWorktree else { return "—" }
    return (current.path as NSString).lastPathComponent
  }
}

private struct WorktreeList: View {
  let git: GitModel
  @State private var highlighted: String?

  private static let rowHeight: CGFloat = 42
  private static let maxListHeight: CGFloat = 440

  var body: some View {
    let rows = git.worktrees
    ScrollView {
      LazyVStack(spacing: 0) {
        ForEach(rows, id: \.path) { worktree in
          WorktreeRow(worktree: worktree, highlighted: worktree.path == highlighted && !worktree.isPrunable)
            .frame(height: Self.rowHeight)
            .onHover { inside in
              if inside {
                highlighted = worktree.path
              } else if highlighted == worktree.path {
                highlighted = nil
              }
            }
            .onTapGesture {
              git.open(worktree)
            }
        }
      }
      .padding(6)
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(width: 480)
    .frame(height: min(CGFloat(rows.count) * Self.rowHeight + 12, Self.maxListHeight))
    .accessibilityIdentifier("worktrees.list")
  }
}

private struct WorktreeRow: View {
  let worktree: WorktreeInfo
  let highlighted: Bool

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "checkmark")
        .font(.system(size: 11, weight: .semibold))
        .frame(width: 14)
        .opacity(worktree.isCurrent ? 1 : 0)
      VStack(alignment: .leading, spacing: 1) {
        Text((worktree.path as NSString).lastPathComponent)
          .fontWeight(.semibold)
          .lineLimit(1)
        Text(RepositoryList.shorten(worktree.path))
          .font(.subheadline)
          .foregroundStyle(secondary)
          .lineLimit(1)
          .truncationMode(.middle)
      }
      Spacer(minLength: 8)
      if worktree.isLocked {
        Image(systemName: "lock.fill")
          .font(.system(size: 10))
          .foregroundStyle(secondary)
          .help("Locked")
      }
      if worktree.isPrunable {
        Label("Missing", systemImage: "exclamationmark.triangle")
          .font(.subheadline)
          .foregroundStyle(secondary)
      }
      Text(branch)
        .font(.subheadline)
        .foregroundStyle(secondary)
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: 160, alignment: .trailing)
    }
    .foregroundStyle(highlighted ? AnyShapeStyle(.white) : worktree.isPrunable ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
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
    .accessibilityAddTraits(worktree.isCurrent ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("worktrees.row")
  }

  private var secondary: AnyShapeStyle {
    highlighted ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary)
  }

  private var branch: String {
    worktree.branch ?? String(worktree.headSha.prefix(9))
  }
}

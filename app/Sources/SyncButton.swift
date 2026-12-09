import SwiftUI

struct SyncButton: View {
  let git: GitModel

  var body: some View {
    if let sync = git.sync, let remote = sync.remote {
      TimelineView(.periodic(from: .now, by: 30)) { context in
        let look = look(sync, remote: remote, now: context.date)
        Button {
          git.runAction()
        } label: {
          ToolbarLabel(
            icon: look.icon,
            caption: look.description,
            value: look.title,
            width: ToolbarWidth.sync,
            spinning: look.spinning,
            chevron: false,
            valueFirst: true
          ) {
            if look.counts {
              AheadBehind(ahead: sync.ahead, behind: sync.behind, capped: sync.countsCapped)
            }
          }
        }
        .buttonStyle(.toolbarGlass)
        .disabled(look.disabled)
        .help(look.description)
        .accessibilityIdentifier("sync.button")
        .accessibilityValue(look.title)
      }
    }
  }

  private struct Look {
    var title: String
    var description: String
    var icon = "arrow.triangle.2.circlepath"
    var spinning = false
    var disabled = false
    var counts = false
  }

  private func look(_ sync: SyncState, remote: String, now: Date) -> Look {
    let fetched = lastFetched(sync, now: now)
    if case .sync(let op) = git.operation {
      let title = switch op {
      case .fetch: "Fetching \(remote)…"
      case .pull: "Pulling \(remote)…"
      case .push: "Pushing to \(remote)…"
      }
      return Look(title: title, description: "Hang on…", spinning: true, disabled: true)
    }
    let busy = git.operation != nil
    if sync.unborn {
      return Look(title: "Fetch \(remote)", description: fetched, disabled: busy)
    }
    if sync.detached {
      return Look(title: "Publish branch", description: "Cannot publish detached HEAD", icon: "square.and.arrow.up", disabled: true)
    }
    if sync.upstream == nil {
      return Look(title: "Publish branch", description: "Publish this branch to the remote", icon: "square.and.arrow.up", disabled: busy)
    }
    if sync.ahead == 0, sync.behind == 0 {
      return Look(title: "Fetch \(remote)", description: fetched, disabled: busy)
    }
    if sync.behind > 0 {
      return Look(title: "Pull \(remote)", description: fetched, icon: "arrow.down", disabled: busy, counts: true)
    }
    return Look(title: "Push \(remote)", description: fetched, icon: "arrow.up", disabled: busy, counts: true)
  }

  private func lastFetched(_ sync: SyncState, now: Date) -> String {
    guard let unix = sync.lastFetchUnix else { return "Never fetched" }
    let date = Date(timeIntervalSince1970: TimeInterval(unix))
    if now.timeIntervalSince(date) < 60 {
      return "Last fetched just now"
    }
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .full
    return "Last fetched \(formatter.localizedString(for: date, relativeTo: now))"
  }
}

import AppKit
import SwiftUI

struct CommitSummaryView: View {
  let detail: CommitDetail
  let stats: CommitStats?
  @AppStorage("summaryExpanded") private var expanded = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if expanded {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          title
            .lineLimit(3)
          toggle
        }
        if !detail.body.isEmpty {
          ScrollView {
            Text(detail.body)
              .font(.system(size: 12, design: .monospaced))
              .foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, alignment: .leading)
              .textSelection(.enabled)
          }
          .scrollBounceBehavior(.basedOnSize)
          .frame(height: bodyHeight)
        }
        HStack(spacing: 6) {
          meta
        }
        .font(.callout)
        .monospacedDigit()
      } else {
        HStack(spacing: 6) {
          title
            .lineLimit(1)
            .layoutPriority(1)
          toggle
          Spacer(minLength: 12)
          meta
        }
        .font(.callout)
        .monospacedDigit()
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, expanded ? 10 : 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("commit.summary")
  }

  private var title: some View {
    Text(detail.summary)
      .font(expanded ? .title3.weight(.semibold) : .body.weight(.semibold))
      .textSelection(.enabled)
  }

  private var toggle: some View {
    Button(expanded ? "Collapse" : "Expand", systemImage: "chevron.down") {
      withAnimation(.snappy(duration: 0.2)) {
        expanded.toggle()
      }
    }
    .labelStyle(.iconOnly)
    .buttonStyle(.borderless)
    .imageScale(.small)
    .fontWeight(.semibold)
    .foregroundStyle(.secondary)
    .rotationEffect(.degrees(expanded ? 180 : 0))
    .help(expanded ? "Collapse commit message" : "Expand commit message")
    .accessibilityIdentifier("commit.summaryToggle")
  }

  @ViewBuilder
  private var meta: some View {
    Avatar(person: Person(name: detail.authorName, email: detail.authorEmail), size: 16)
      .id(detail.authorEmail)
    Text(detail.authorName)
      .lineLimit(1)
    Image(systemName: "circle.and.line.horizontal")
      .foregroundStyle(.secondary)
      .padding(.leading, 6)
    Text(detail.shortId)
      .font(.system(size: 12, design: .monospaced))
      .foregroundStyle(.secondary)
    Button("Copy SHA", systemImage: "document.on.document") {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(detail.id, forType: .string)
    }
    .labelStyle(.iconOnly)
    .buttonStyle(.borderless)
    .foregroundStyle(.secondary)
    .help("Copy full SHA")
    if expanded {
      Spacer(minLength: 12)
    }
    if let stats {
      Text(verbatim: "+\(stats.additions)")
        .foregroundStyle(Palette.statsAdded)
      Text(verbatim: "−\(stats.deletions)")
        .foregroundStyle(Palette.statsRemoved)
    }
  }

  private var bodyHeight: CGFloat {
    let lines = detail.body.split(separator: "\n", omittingEmptySubsequences: false).count
    return CGFloat(min(lines, 20)) * 15 + 2
  }
}

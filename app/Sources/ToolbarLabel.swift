import SwiftUI

struct ToolbarLabel<Trailing: View>: View {
  let icon: String
  let caption: String
  let value: String
  let width: CGFloat
  var spinning = false
  var chevron = true
  var valueFirst = false
  @ViewBuilder let trailing: Trailing

  var body: some View {
    HStack(spacing: 8) {
      ZStack {
        if spinning {
          ProgressView()
            .controlSize(.small)
        } else {
          Image(systemName: icon)
            .font(.system(size: 14))
        }
      }
      .frame(width: 18, height: 18)
      VStack(alignment: .leading, spacing: 0) {
        if valueFirst {
          valueText
          captionText
        } else {
          captionText
          valueText
        }
      }
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      trailing
      if chevron {
        Image(systemName: "chevron.down")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(.secondary)
          .frame(width: 12, height: 18)
      }
    }
    .padding(.horizontal, 6)
    .frame(width: width, height: 24)
    .contentShape(.rect)
  }
}

extension ToolbarLabel {
  private var captionText: some View {
    Text(caption)
      .font(.system(size: 10))
      .foregroundStyle(.secondary)
      .frame(height: 11, alignment: .leading)
  }

  private var valueText: some View {
    Text(value)
      .font(.system(size: 12, weight: .semibold))
      .truncationMode(.middle)
      .frame(height: 13, alignment: .leading)
  }
}

extension ToolbarLabel where Trailing == EmptyView {
  init(icon: String, caption: String, value: String, width: CGFloat, spinning: Bool = false, chevron: Bool = true) {
    self.init(icon: icon, caption: caption, value: value, width: width, spinning: spinning, chevron: chevron) {
      EmptyView()
    }
  }
}

enum ToolbarWidth {
  static let repository: CGFloat = 230
  static let module: CGFloat = 200
  static let worktree: CGFloat = 200
  static let branch: CGFloat = 230
  static let sync: CGFloat = 210
}

struct ToolbarGlassStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .padding(.horizontal, 4)
      .padding(.vertical, 6)
      .opacity(isEnabled ? 1 : 0.5)
      .contentShape(.capsule)
      .glassEffect(.regular.interactive(isEnabled), in: .capsule)
  }
}

extension ButtonStyle where Self == ToolbarGlassStyle {
  static var toolbarGlass: ToolbarGlassStyle { ToolbarGlassStyle() }
}

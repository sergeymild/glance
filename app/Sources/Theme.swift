import AppKit

@MainActor
enum Theme {
  static let window = token("window", light: 0xF9F9F9, dark: 0x232631)
  static let card = token("card", light: 0xFFFFFF, dark: 0x282A37)
  static let cardBorder = token("cardBorder", light: (0x000000, 0.085), dark: (0xFFFFFF, 0.14))
  static let cardEdge = token("cardEdge", light: 0xE7E9EB, dark: 0x474A56)
  static let popover = token("popover", light: 0xFFFFFF, dark: 0x545B6F)
  static let popoverBorder = token("popoverBorder", light: (0x000000, 0.12), dark: (0xFFFFFF, 0.17))
  static let popoverShadow = token("popoverShadow", light: (0x000000, 0.16), dark: (0x000000, 0.5))

  static let text = token("text", light: 0x1F2328, dark: 0xF7F7EE)
  static let muted = token("muted", light: 0x696D71, dark: 0xA4A6A7)
  static let faint = token("faint", light: 0x878A8E, dark: 0x84868B)
  static let accent = token("accent", light: 0x0667D8, dark: 0xB696F7)

  static let repoDirty = token("repoDirty", light: 0x1F8A3B, dark: 0x3FB950)
  static let rowHover = token("rowHover", light: (0x000000, 0.045), dark: (0xF7F7EE, 0.05))
  static let rowSelected = token("rowSelected", light: 0xFFFFFF, dark: 0x545B6F)
  static let rowSelectedBorder = token("rowSelectedBorder", light: (0x000000, 0.13), dark: (0xFFFFFF, 0.17))
  static let rowSelectedFocused = token("rowSelectedFocused", light: (0x0667D8, 0.12), dark: (0xB696F7, 0.22))
  static let rowSelectedInCard = token("rowSelectedInCard", light: 0xF0F0F3, dark: 0x343746)

  static let field = token("field", light: (0x000000, 0.055), dark: (0xFFFFFF, 0.08))
  static let segmentActive = rowSelected
  static let badge = field

  static let statusAdded = token("statusAdded", light: 0x1F8A3B, dark: 0x3FB950)
  static let statusModified = token("statusModified", light: 0xB07D05, dark: 0xD9A40B)
  static let statusDeleted = token("statusDeleted", light: 0xCF2C36, dark: 0xF0606A)
  static let statusRenamed = token("statusRenamed", light: 0x0A66D6, dark: 0x58A6FF)
  static let statusConflicted = token("statusConflicted", light: 0xC24E00, dark: 0xF66A0A)

  static let lineNumber = token("lineNumber", light: 0xA8A8AD, dark: 0x5E5E64)
  static let addedLine = token("addedLine", light: 0xEBF8EE, dark: 0x2C3F3B)
  static let addedGutter = token("addedGutter", light: 0xDAF2E0, dark: 0x2E4E3D)
  static let addedWord = token("addedWord", light: 0xBFE9C9, dark: 0x30634A)
  static let removedLine = token("removedLine", light: 0xFDF0F1, dark: 0x46323F)
  static let removedGutter = token("removedGutter", light: 0xFADFE2, dark: 0x5A3744)
  static let removedWord = token("removedWord", light: 0xF7C6CC, dark: 0x6E3A46)
  static let gutterBorder = NSColor.clear
  static let hunkLine = token("hunkLine", light: 0xF6F7F9, dark: 0x30323F)
  static let hunkText = token("hunkText", light: 0x8A8F98, dark: 0x7D7D85)
  static let expandHover = token("expandHover", light: (0x0667D8, 0.12), dark: (0xB696F7, 0.22))

  static func token(_ name: String, light: UInt32, dark: UInt32) -> NSColor {
    token(name, light: (light, 1), dark: (dark, 1))
  }

  static func token(_ name: String, light: (UInt32, CGFloat), dark: (UInt32, CGFloat)) -> NSColor {
    NSColor(name: nil) { appearance in
      let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      if let custom = Themes.color(name, dark: isDark) {
        return custom
      }
      let (hex, alpha) = isDark ? dark : light
      return rgb(hex).withAlphaComponent(alpha)
    }
  }

  static func color(light: UInt32, dark: UInt32) -> NSColor {
    color(light: (light, 1), dark: (dark, 1))
  }

  static func color(light: (UInt32, CGFloat), dark: (UInt32, CGFloat)) -> NSColor {
    NSColor(name: nil) { appearance in
      let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      let (hex, alpha) = isDark ? dark : light
      return rgb(hex).withAlphaComponent(alpha)
    }
  }

  static func rgb(_ hex: UInt32) -> NSColor {
    NSColor(
      srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
      green: CGFloat((hex >> 8) & 0xFF) / 255,
      blue: CGFloat(hex & 0xFF) / 255,
      alpha: 1
    )
  }
}

enum Metrics {
  static let windowWidth: CGFloat = 1440
  static let windowHeight: CGFloat = 900

  static let sidebarWidth: CGFloat = 300
  static let sidebarMin: CGFloat = 260
  static let sidebarMax: CGFloat = 720
  static let tabsTop: CGFloat = 46

  static let cardInset: CGFloat = 8
  static let cardRadius: CGFloat = 15
  static let cardBorder: CGFloat = 0.5
  static let cardEdge: CGFloat = 1
  static let headerHeight: CGFloat = 46
  static let collapsedHeaderInset: CGFloat = 110
  static let headerPadding: CGFloat = 8
  static let pillHeight: CGFloat = 28
  static let pillRadius: CGFloat = 8
  static let pillPadding: CGFloat = 9
  static let pillTitleMax: CGFloat = 220

  static let lightsLeft: CGFloat = 20
  static let lightsStep: CGFloat = 20
  static let lightsCenterY: CGFloat = 25
  static let titlebarHeight: CGFloat = 52

  static let toggleX: CGFloat = 90
  static let toggleY: CGFloat = 13
  static let toggleWidth: CGFloat = 28
  static let toggleHeight: CGFloat = 26
  static let iconRadius: CGFloat = 7
  static let rowRadius: CGFloat = 12
}

@MainActor
class PopoverView: NSView {
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var wantsUpdateLayer: Bool {
    true
  }

  override func updateLayer() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = Theme.popover.cgColor
    }
  }
}

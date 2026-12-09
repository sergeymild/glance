import AppKit
import SwiftUI

@MainActor
enum Palette {
  static let background = dynamic(light: 0xFFFFFF, dark: 0x24292E)
  static let text = dynamic(light: 0x24292E, dark: 0xF6F8FA)
  static let secondaryText = dynamic(light: 0x6A737D, dark: 0x959DA5)
  static let border = dynamic(light: 0xE1E4E8, dark: 0x141414)
  static let header = dynamic(light: 0xF6F8FA, dark: 0x2B3137)
  static let selected = dynamic(light: 0xEBEEF1, dark: 0x444D56)
  static let selectedActive = rgb(0x0366D6)
  static let selectedActiveText = NSColor.white
  static let sidebarSeparator = dynamic(light: (0x000000, 0.1), dark: (0x000000, 0.45))
  static let sidebarSelected = dynamic(light: (0x24292E, 0.08), dark: (0xFFFFFF, 0.13))

  static let statusAdded = dynamic(light: 0x22863A, dark: 0x28A745)
  static let statusModified = dynamic(light: 0xAA8507, dark: 0xDBAB09)
  static let statusDeleted = dynamic(light: 0xCB2431, dark: 0xD73A49)
  static let statusRenamed = rgb(0x0366D6)
  static let statusConflicted = dynamic(light: 0xC24E00, dark: 0xF66A0A)

  static let tabActive = rgb(0x0366D6)
  static let tabCount = dynamic(light: 0xE1E4E8, dark: 0x444D56)

  static let diffText = text
  static let diffBorder = dynamic(light: 0xE1E4E8, dark: 0x2F363D)
  static let diffGutter = dynamic(light: 0xFFFFFF, dark: 0x1D2125)
  static let lineNumber = dynamic(light: 0x444D56, dark: 0x959DA5)
  static let addedLine = dynamic(light: 0xE6FFED, dark: 0x113A1B)
  static let addedGutter = dynamic(light: 0xCDFFD8, dark: 0x0B2611)
  static let addedBorder = dynamic(light: 0x85E89D, dark: 0x123E1C)
  static let addedWord = dynamic(light: 0xACF2BD, dark: 0x22863A)
  static let addedText = text
  static let removedLine = dynamic(light: 0xFFEEF0, dark: 0x450C0F)
  static let removedGutter = dynamic(light: 0xFFDCE0, dark: 0x2F090A)
  static let removedBorder = dynamic(light: 0xFDAEB7, dark: 0x5B1014)
  static let removedWord = dynamic(light: 0xFDB8C0, dark: 0xB31D28)
  static let removedText = dynamic(light: 0x24292E, dark: 0xFFDCE0)
  static let hunkLine = dynamic(light: 0xF1F8FF, dark: 0x1D2125)
  static let hunkGutter = dynamic(light: 0xDBEDFF, dark: 0x171A1D)
  static let noNewlineText = dynamic(light: 0x6A737D, dark: 0x959DA5)
  static let noNewlineIcon = dynamic(light: 0xCB2431, dark: 0xD73A49)
  static let hunkText = dynamic(light: 0x586069, dark: 0x959DA5)
  static let expandHover = dynamic(light: 0x79B8FF, dark: 0x0366D6)
  static let expandHoverIcon = dynamic(light: 0xFFFFFF, dark: 0xF6F8FA)

  static let syntaxVariable = dynamic(light: 0x6F42C1, dark: 0xB392F0)
  static let syntaxAltVariable = dynamic(light: 0x24292E, dark: 0x79B8FF)
  static let syntaxKeyword = dynamic(light: 0xD73A49, dark: 0xF97583)
  static let syntaxAtom = dynamic(light: 0x005CC5, dark: 0x79B8FF)
  static let syntaxString = dynamic(light: 0x032F62, dark: 0xFFAB70)
  static let syntaxComment = dynamic(light: 0x6A737D, dark: 0x959DA5)
  static let syntaxTag = dynamic(light: 0x22863A, dark: 0x34D058)
  static let syntaxAttribute = dynamic(light: 0x6F42C1, dark: 0xB392F0)

  static func syntax(_ kind: TokenKind) -> NSColor? {
    switch kind {
    case .keyword: syntaxKeyword
    case .string: syntaxString
    case .comment: syntaxComment
    case .type, .function: syntaxVariable
    case .variable: syntaxAltVariable
    case .constant: syntaxAtom
    case .tag: syntaxTag
    case .attribute: syntaxAttribute
    case .number, .operator, .punctuation, .property: nil
    }
  }

  static let statsAdded = Color(nsColor: statusAdded)
  static let statsRemoved = Color(nsColor: statusDeleted)

  static func status(_ status: FileStatus) -> NSColor {
    switch status {
    case .added, .copied: statusAdded
    case .modified, .typeChanged: statusModified
    case .deleted: statusDeleted
    case .renamed: statusRenamed
    }
  }

  static func status(_ status: WorkingStatus) -> NSColor {
    switch status {
    case .new, .untracked, .copied: statusAdded
    case .modified, .typeChanged: statusModified
    case .deleted: statusDeleted
    case .renamed: statusRenamed
    case .conflicted: statusConflicted
    }
  }

  static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
    dynamic(light: (light, 1), dark: (dark, 1))
  }

  static func dynamic(light: (UInt32, CGFloat), dark: (UInt32, CGFloat)) -> NSColor {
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

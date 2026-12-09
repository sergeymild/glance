import AppKit

@MainActor
enum Palette {
  static let background = Theme.card
  static let text = Theme.text
  static let secondaryText = Theme.muted
  static let border = Theme.cardBorder
  static let header = NSColor.clear
  static let selected = Theme.rowSelectedInCard
  static let selectedActive = Theme.rowSelectedFocused
  static let selectedActiveText = Theme.text
  static let sidebarSeparator = Theme.cardBorder
  static let sidebarSelected = Theme.rowSelected

  static let statusAdded = Theme.statusAdded
  static let statusModified = Theme.statusModified
  static let statusDeleted = Theme.statusDeleted
  static let statusRenamed = Theme.statusRenamed
  static let statusConflicted = Theme.statusConflicted

  static let tabActive = Theme.segmentActive
  static let tabCount = Theme.badge

  static let diffText = Theme.text
  static let diffBorder = Theme.cardBorder
  static let diffGutter = Theme.card
  static let lineNumber = Theme.lineNumber
  static let addedLine = Theme.addedLine
  static let addedGutter = Theme.addedGutter
  static let addedBorder = Theme.gutterBorder
  static let addedWord = Theme.addedWord
  static let addedText = Theme.text
  static let removedLine = Theme.removedLine
  static let removedGutter = Theme.removedGutter
  static let removedBorder = Theme.gutterBorder
  static let removedWord = Theme.removedWord
  static let removedText = Theme.text
  static let hunkLine = Theme.hunkLine
  static let hunkGutter = Theme.hunkLine
  static let noNewlineText = Theme.muted
  static let noNewlineIcon = Theme.statusDeleted
  static let hunkText = Theme.hunkText
  static let expandHover = Theme.expandHover
  static let expandHoverIcon = Theme.accent

  static let syntaxVariable = Theme.token("syntaxVariable", light: 0x6F42C1, dark: 0xB392F0)
  static let syntaxAltVariable = Theme.token("syntaxAltVariable", light: 0x24292E, dark: 0x79B8FF)
  static let syntaxKeyword = Theme.token("syntaxKeyword", light: 0xD73A49, dark: 0xF97583)
  static let syntaxAtom = Theme.token("syntaxAtom", light: 0x005CC5, dark: 0x79B8FF)
  static let syntaxString = Theme.token("syntaxString", light: 0x032F62, dark: 0xFFAB70)
  static let syntaxComment = Theme.token("syntaxComment", light: 0x6A737D, dark: 0x959DA5)
  static let syntaxTag = Theme.token("syntaxTag", light: 0x22863A, dark: 0x34D058)
  static let syntaxAttribute = Theme.token("syntaxAttribute", light: 0x6F42C1, dark: 0xB392F0)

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

  static let statsAdded = Theme.statusAdded
  static let statsRemoved = Theme.statusDeleted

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
}

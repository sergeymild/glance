import AppKit

enum ConflictChoice {
  case keepMine
  case useDisk
  case cancel
}

enum DeletedChoice {
  case recreate
  case discard
}

enum SaveErrorChoice {
  case stay
  case discard
}

@MainActor
enum EditAlerts {
  static func conflict(window: NSWindow?, name: String, prefix: String) async -> ConflictChoice {
    guard let window else { return .cancel }
    let alert = NSAlert()
    alert.messageText = "\(name) changed on disk."
    alert.informativeText = "Keep your edits and overwrite the file, or drop them and use the version on disk."
    tag(alert.addButton(withTitle: "Keep My Version"), "\(prefix).keepMine")
    let disk = alert.addButton(withTitle: "Use Disk Version")
    tag(disk, "\(prefix).useDisk")
    disk.hasDestructiveAction = true
    tag(alert.addButton(withTitle: "Cancel"), "\(prefix).cancel")
    switch await alert.beginSheetModal(for: window) {
    case .alertFirstButtonReturn: return .keepMine
    case .alertSecondButtonReturn: return .useDisk
    default: return .cancel
    }
  }

  static func deleted(window: NSWindow?, name: String, prefix: String) async -> DeletedChoice? {
    guard let window else { return nil }
    let alert = NSAlert()
    alert.messageText = "File was deleted"
    alert.informativeText = "\(name) was deleted on disk while you were editing it."
    tag(alert.addButton(withTitle: "Recreate with My Edits"), "\(prefix).recreate")
    let discard = alert.addButton(withTitle: "Discard Edits")
    tag(discard, "\(prefix).discard")
    discard.hasDestructiveAction = true
    switch await alert.beginSheetModal(for: window) {
    case .alertFirstButtonReturn: return .recreate
    case .alertSecondButtonReturn: return .discard
    default: return nil
    }
  }

  static func saveError(window: NSWindow?, name: String, message: String, prefix: String) async -> SaveErrorChoice {
    guard let window else { return .stay }
    let alert = NSAlert()
    alert.messageText = "Couldn't save \(name)"
    alert.informativeText = message
    alert.addButton(withTitle: "Stay").setAccessibilityIdentifier("\(prefix).stay")
    let discard = alert.addButton(withTitle: "Discard Changes")
    discard.setAccessibilityIdentifier("\(prefix).discard")
    discard.hasDestructiveAction = true
    return await alert.beginSheetModal(for: window) == .alertSecondButtonReturn ? .discard : .stay
  }

  static func saveFailed(window: NSWindow?, name: String, message: String) {
    guard let window else { return }
    let alert = NSAlert()
    alert.messageText = "Couldn't save \(name)"
    alert.informativeText = message
    alert.beginSheetModal(for: window, completionHandler: nil)
  }

  static func refused(name: String, reason: String) {
    let alert = NSAlert()
    alert.messageText = "Glance can't edit \"\(name)\""
    alert.informativeText = reason
    alert.window.setAccessibilityIdentifier("quickEdit.refused")
    tag(alert.addButton(withTitle: "OK"), "quickEdit.refused.ok")
    NSApp.activate()
    alert.runModal()
  }

  @discardableResult
  private static func tag(_ button: NSButton, _ id: String) -> NSButton {
    button.setAccessibilityIdentifier(id)
    button.cell?.setAccessibilityIdentifier(id)
    return button
  }
}

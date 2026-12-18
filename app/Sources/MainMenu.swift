import AppKit

@MainActor
enum MainMenu {
  static func build(target: AppDelegate) -> NSMenu {
    let main = NSMenu()
    main.addItem(top(appMenu(target)))
    main.addItem(top(fileMenu(target)))
    main.addItem(top(editMenu()))
    main.addItem(top(viewMenu(target)))
    main.addItem(top(repositoryMenu(target)))
    let window = windowMenu()
    main.addItem(top(window))
    NSApp.windowsMenu = window
    let help = helpMenu()
    main.addItem(top(help))
    NSApp.helpMenu = help
    return main
  }

  private static func top(_ menu: NSMenu) -> NSMenuItem {
    let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
    item.submenu = menu
    return item
  }

  private static func item(
    _ title: String,
    _ action: Selector?,
    _ key: String = "",
    _ mask: NSEvent.ModifierFlags = .command,
    target: AnyObject? = nil
  ) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    item.keyEquivalentModifierMask = mask
    item.target = target
    return item
  }

  private static func appMenu(_ target: AppDelegate) -> NSMenu {
    let menu = NSMenu(title: "Glance")
    menu.addItem(item("About Glance", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
    menu.addItem(.separator())
    menu.addItem(item("Settings…", #selector(AppDelegate.openSettings), ",", target: target))
    menu.addItem(.separator())
    let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
    let servicesMenu = NSMenu(title: "Services")
    services.submenu = servicesMenu
    NSApp.servicesMenu = servicesMenu
    menu.addItem(services)
    menu.addItem(.separator())
    menu.addItem(item("Hide Glance", #selector(NSApplication.hide(_:)), "h"))
    menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
    menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
    menu.addItem(.separator())
    menu.addItem(item("Quit Glance", #selector(NSApplication.terminate(_:)), "q"))
    return menu
  }

  private static func fileMenu(_ target: AppDelegate) -> NSMenu {
    let menu = NSMenu(title: "File")
    menu.addItem(item("Open…", #selector(AppDelegate.openRepo), "o", target: target))
    menu.addItem(item("Save", #selector(AppDelegate.save), "s", target: target))
    menu.addItem(item("Edit File", #selector(AppDelegate.toggleEdit), "e", target: target))
    menu.addItem(item("Open in Default App", #selector(AppDelegate.openInEditor), "o", [.command, .shift], target: target))
    menu.addItem(item("Switch Repository…", #selector(AppDelegate.switchRepo), "t", target: target))
    menu.addItem(.separator())
    menu.addItem(item("Import from GitHub Desktop", #selector(AppDelegate.importDesktop), target: target))
    menu.addItem(.separator())
    menu.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
    let closeAll = item("Close All", #selector(AppDelegate.closeAll), "w", [.command, .option], target: target)
    closeAll.isAlternate = true
    menu.addItem(closeAll)
    return menu
  }

  private static func editMenu() -> NSMenu {
    let menu = NSMenu(title: "Edit")
    menu.addItem(item("Undo", Selector(("undo:")), "z"))
    menu.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
    menu.addItem(.separator())
    menu.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
    menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
    menu.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
    menu.addItem(item("Delete", #selector(NSText.delete(_:))))
    menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
    menu.addItem(.separator())
    menu.addItem(item("Toggle Comment", #selector(FileEditorView.toggleComment(_:)), "/"))
    menu.addItem(.separator())
    let find = NSMenu(title: "Find")
    find.addItem(finder("Find…", .showFindInterface, "f"))
    find.addItem(finder("Find Next", .nextMatch, "g"))
    find.addItem(finder("Find Previous", .previousMatch, "G"))
    find.addItem(finder("Use Selection for Find", .setSearchString))
    menu.addItem(top(find))
    return menu
  }

  private static func finder(
    _ title: String,
    _ action: NSTextFinder.Action,
    _ key: String = "",
    _ mask: NSEvent.ModifierFlags = .command
  ) -> NSMenuItem {
    let item = item(title, #selector(NSResponder.performTextFinderAction(_:)), key, mask)
    item.tag = action.rawValue
    return item
  }

  private static func arrow(_ key: Int) -> String {
    String(UnicodeScalar(UInt32(key)).map(Character.init) ?? " ")
  }

  private static func viewMenu(_ target: AppDelegate) -> NSMenu {
    let menu = NSMenu(title: "View")
    menu.addItem(item("Changes", #selector(AppDelegate.showChanges), "1", target: target))
    menu.addItem(item("History", #selector(AppDelegate.showHistory), "2", target: target))
    menu.addItem(item("Review", #selector(AppDelegate.showReview), "3", target: target))
    menu.addItem(item("Show Branches", #selector(AppDelegate.showBranches), "b", target: target))
    menu.addItem(.separator())
    menu.addItem(item("Hide Sidebar", #selector(AppDelegate.toggleSidebar), "s", [.command, .control], target: target))
    menu.addItem(
      item("Hide Commit Files", #selector(AppDelegate.toggleCommitFiles), "s", [.command, .option], target: target)
    )
    menu.addItem(.separator())
    menu.addItem(item("Show Clean File", #selector(AppDelegate.toggleCleanFile), "l", [.command, .option], target: target))
    menu.addItem(item("Show Full File", #selector(AppDelegate.toggleFullFile), "f", [.command, .option], target: target))
    menu.addItem(item("Show Markdown Source", #selector(AppDelegate.toggleMarkdown), "m", [.command, .shift], target: target))
    menu.addItem(.separator())
    menu.addItem(item("Next Change", #selector(AppDelegate.nextChange), arrow(NSDownArrowFunctionKey), [.command, .option], target: target))
    menu.addItem(item("Previous Change", #selector(AppDelegate.prevChange), arrow(NSUpArrowFunctionKey), [.command, .option], target: target))
    menu.addItem(.separator())
    menu.addItem(AppearanceMenu.shared.item())
    for themeItem in ThemeMenu.shared.items() {
      menu.addItem(themeItem)
    }
    return menu
  }

  private static func repositoryMenu(_ target: AppDelegate) -> NSMenu {
    let menu = NSMenu(title: "Repository")
    menu.addItem(item("Push", #selector(AppDelegate.push), "p", target: target))
    menu.addItem(item("Pull", #selector(AppDelegate.pull), "p", [.command, .shift], target: target))
    menu.addItem(item("Fetch", #selector(AppDelegate.fetch), "t", [.command, .shift], target: target))
    menu.addItem(item("Refresh", #selector(AppDelegate.refresh), "r", target: target))
    menu.addItem(.separator())
    menu.addItem(item("Open in Terminal", #selector(AppDelegate.openTerminal), "`", .control, target: target))
    menu.addItem(item("Show in Finder", #selector(AppDelegate.showFinder), "f", [.command, .shift], target: target))
    menu.addItem(item("Copy Path", #selector(AppDelegate.copyPath), target: target))
    menu.addItem(.separator())
    menu.addItem(item("Open in Editor", #selector(AppDelegate.openProjectEditor), "e", [.command, .shift], target: target))
    let more = item("Open in…", #selector(AppDelegate.chooseEditor), target: target)
    let submenu = NSMenu(title: "Open in…")
    submenu.delegate = EditorSubmenu.shared
    more.submenu = submenu
    menu.addItem(more)
    return menu
  }

  private static func windowMenu() -> NSMenu {
    let menu = NSMenu(title: "Window")
    menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
    menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
    menu.addItem(.separator())
    menu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
    return menu
  }

  private static func helpMenu() -> NSMenu {
    let menu = NSMenu(title: "Help")
    menu.addItem(item("Glance Help", #selector(NSApplication.showHelp(_:)), "?"))
    return menu
  }
}

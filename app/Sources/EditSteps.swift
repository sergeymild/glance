import AppKit

@MainActor
enum EditSteps {
  private static var started = false
  static weak var model: RepoModel?
  static weak var pane: DiffPaneController?
  static weak var reviewPane: DiffPaneController?

  static var waiting: Bool {
    !started && !LaunchArgs.current.steps.isEmpty
  }

  static func tableSettled() {
    guard waiting else { return }
    started = true
    report("edit-objects=\((model?.changes.session == nil ? 0 : 1) + (pane?.editor == nil ? 0 : 1))")
    runSteps()
  }

  static func editorReady() {
    guard waiting else { return }
    started = true
    runSteps()
  }

  private static func runSteps() {
    let steps = LaunchArgs.current.steps
    Task {
      for step in steps {
        report("edit-step=\(step.name) \(step.detail)".trimmingCharacters(in: .whitespaces))
        if step == .quitAfter {
          RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
          continue
        }
        if step == .closeAll {
          (NSApp.delegate as? AppDelegate)?.closeAll(nil)
          continue
        }
        if step == .saveBg {
          if let quick = QuickEdit.target {
            Task { await quick.save() }
          }
          continue
        }
        if step == .closeWindow {
          targetWindow?.performClose(nil)
          continue
        }
        guard await run(step) else {
          if case .editLine = step {
            report("edit-line-unavailable \(step.detail)")
            exit(3)
          }
          report("edit-step-unsupported \(step.name)")
          continue
        }
      }
      report("edit-steps-done")
    }
  }

  static var targetWindow: NSWindow? {
    QuickEdit.target?.window ?? NSApp.windows.first { $0.isVisible }
  }

  private static func menuItem(_ action: Selector, in menu: NSMenu?) -> NSMenuItem? {
    for item in menu?.items ?? [] {
      if item.action == action {
        return item
      }
      if let found = menuItem(action, in: item.submenu) {
        return found
      }
    }
    return nil
  }

  private static func run(_ step: EditStep) async -> Bool {
    switch step {
    case .pull, .fetch:
      guard let git = await syncedGit() else { return false }
      git.run(step == .pull ? .pull : .fetch)
      return true
    case .checkout(let name):
      guard let git = await syncedGit() else { return false }
      git.checkout(name: name)
      return true
    case .openRepo(let path):
      guard let model else { return false }
      model.open(path: path)
      return true
    case .switchTab(let name):
      guard let model, let tab = RepoTab(rawValue: name) else { return false }
      model.selectTab(tab)
      return true
    case .setFilter(let names):
      guard let model else { return false }
      let parts = names.split(separator: ",").map(String.init)
      let status = Set(parts.compactMap(StatusKind.named))
      if model.tab == .review {
        model.review.setFilter(ReviewFilter(status: status, flags: Set(parts.compactMap(ReviewFlag.named))))
      } else {
        model.setChangesFilter(status)
      }
      return true
    case .pressFilter(let name):
      let id = "filter.\(name)"
      func find(_ view: NSView) -> NSView? {
        if view.accessibilityIdentifier() == id {
          return view
        }
        return view.subviews.lazy.compactMap(find).first
      }
      guard let row = NSApp.windows.lazy.compactMap({ $0.contentView.flatMap(find) }).first else { return false }
      let pressed = row.accessibilityPerformPress()
      try? await Task.sleep(for: .milliseconds(200))
      return pressed
    case .editor(let spec):
      return await editor(spec)
    case .answer(let name):
      return await answer(name)
    case .waitMs(let ms):
      try? await Task.sleep(for: .milliseconds(ms))
      return true
    case .waitFile(let path):
      let tries = 3000
      let pollMs = 20
      for _ in 0..<tries where !FileManager.default.fileExists(atPath: path) {
        try? await Task.sleep(for: .milliseconds(pollMs))
      }
      return FileManager.default.fileExists(atPath: path)
    case .resizeWindow(let delta):
      guard let window = NSApp.windows.first(where: { $0 is MainWindow }) ?? QuickEdit.target?.window else { return false }
      var frame = window.frame
      frame.size.width = max(window.minSize.width, frame.width + CGFloat(delta))
      window.setFrame(frame, display: true)
      try? await Task.sleep(for: .milliseconds(300))
      return true
    case .reviewWaitFound:
      guard let review = model?.review else { return false }
      await review.waitLookup()
      return review.remote.review != nil
    case .reviewWaitReadOnly:
      guard let review = model?.review else { return false }
      for _ in 0..<3000 where !review.readOnly || review.submitShown {
        try? await Task.sleep(for: .milliseconds(20))
      }
      guard review.readOnly, !review.submitShown else { return false }
      await review.waitLookup()
      for _ in 0..<3000 where !review.discussions.settled {
        try? await Task.sleep(for: .milliseconds(20))
      }
      guard review.discussions.settled else { return false }
      try? await Task.sleep(for: .milliseconds(300))
      report("review-read-only")
      return true
    case .reviewWaitThreads:
      guard let review = model?.review else { return false }
      await review.waitLookup()
      for _ in 0..<3000 where !review.discussions.settled {
        try? await Task.sleep(for: .milliseconds(20))
      }
      return review.discussions.settled
    case .reviewWaitFilter:
      for _ in 0..<1500 where !NSApp.windows.contains(where: { $0.isVisible && $0.className.contains("Popover") }) {
        try? await Task.sleep(for: .milliseconds(20))
      }
      try? await Task.sleep(for: .milliseconds(300))
      return NSApp.windows.contains { $0.isVisible && $0.className.contains("Popover") }
    case .reviewReturn:
      guard
        let window = NSApp.windows.lazy.compactMap(\.attachedSheet).first ?? NSApp.keyWindow,
        let event = NSEvent.keyEvent(
          with: .keyDown,
          location: .zero,
          modifierFlags: [],
          timestamp: 0,
          windowNumber: window.windowNumber,
          context: nil,
          characters: "\r",
          charactersIgnoringModifiers: "\r",
          isARepeat: false,
          keyCode: 36
        )
      else { return false }
      if let field = Self.view(in: window.contentView, id: "review.summary") {
        window.makeFirstResponder(field)
      }
      window.sendEvent(event)
      report("review-return window=\(window.title.isEmpty ? "sheet" : window.title)")
      return true
    case .externalWrite(let path):
      guard let url = workdirFile(path), let handle = try? FileHandle(forWritingTo: url) else { return false }
      _ = try? handle.seekToEnd()
      try? handle.write(contentsOf: Data("external\n".utf8))
      try? handle.close()
      return true
    case .externalDelete(let path):
      guard let url = workdirFile(path) else { return false }
      return (try? FileManager.default.removeItem(at: url)) != nil
    case .capture:
      await UICapture.captureNow()
      return true
    case .captureTo(let prefix):
      await UICapture.captureNow(to: (prefix as NSString).expandingTildeInPath)
      return true
    case .activate:
      NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
      return true
    case .toggleFullFile:
      DiffOptions.fullFile.toggle()
      return true
    case .toggleCleanFile:
      DiffOptions.cleanFile.toggle()
      return true
    case .nextChange, .prevChange:
      let down = step == .nextChange
      let action = down ? #selector(AppDelegate.nextChange) : #selector(AppDelegate.prevChange)
      let enabled = menuItem(action, in: NSApp.mainMenu).map { ($0.target as? AppDelegate)?.validateMenuItem($0) == true } ?? false
      report("diff-nav-key dir=\(down ? "next" : "prev") menu=\(enabled ? 1 : 0)")
      guard press(down ? "\u{F701}" : "\u{F700}", [.command, .option, .numericPad, .function]) else { return false }
      try? await Task.sleep(for: .milliseconds(150))
      report("diff-nav \(navSummary())")
      return true
    case .pressNextChange, .pressPrevChange:
      guard let header = DiffPaneController.active?.header else { return false }
      let button = step == .pressNextChange ? header.nextChange : header.prevChange
      report("diff-nav-press button=\(step == .pressNextChange ? "next" : "prev") enabled=\(button.isEnabled ? 1 : 0)")
      button.performClick(nil)
      try? await Task.sleep(for: .milliseconds(150))
      report("diff-nav \(navSummary())")
      return true
    case .checkNav:
      report("diff-nav \(navSummary())")
      return true
    case .checkView:
      report("diff-view \(viewSummary())")
      return true
    case .focusDiff:
      guard let pane = DiffPaneController.active, let window = pane.view.window else { return false }
      return window.makeFirstResponder(pane.table.table)
    case .scrollDiff(let points):
      guard let table = DiffPaneController.active?.table else { return false }
      let clip = table.contentView
      let proposed = NSRect(origin: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + CGFloat(points)), size: clip.bounds.size)
      clip.scroll(to: clip.constrainBoundsRect(proposed).origin)
      table.reflectScrolledClipView(clip)
      try? await Task.sleep(for: .milliseconds(150))
      return true
    case .openInEditor:
      (NSApp.delegate as? AppDelegate)?.openInEditor(nil)
      return true
    case .editLine(let line):
      guard model?.changes.beginEdit(line: line) == true else { return false }
      return await editor() != nil
    case .doubleClickLine(let line):
      guard let pane, pane.doubleClick(line: line) else { return false }
      return await editor() != nil
    case .selectText(let spec), .doubleClickText(let spec), .tripleClickText(let spec):
      let points = spec.split(separator: "-").map { part in
        part.split(separator: ":").compactMap { Int($0) }
      }
      guard
        let from = points.first, from.count == 2,
        let pane,
        pane.textGesture(
          from: (from[0], from[1]),
          to: points.count > 1 && points[1].count == 2 ? (points[1][0], points[1][1]) : nil,
          clicks: step == .doubleClickText(spec) ? 2 : step == .tripleClickText(spec) ? 3 : 1
        )
      else { return false }
      DiffTableView.board = NSPasteboard.withUniqueName()
      try? await Task.sleep(for: .milliseconds(300))
      return true
    case .selectCommit(let id):
      guard let model else { return false }
      model.selectCommit(id)
      try? await Task.sleep(for: .milliseconds(500))
      return true
    case .copySelection:
      guard let responder = NSApp.windows.first(where: { $0 is MainWindow })?.firstResponder else { return false }
      return NSApp.sendAction(#selector(NSText.copy(_:)), to: responder, from: nil)
    case .toggleEdit:
      (NSApp.delegate as? AppDelegate)?.toggleEdit(nil)
      await settled()
      guard model?.changes.isEditing == true else { return true }
      return await editor() != nil
    case .type(let text):
      guard let editor = await editor() else { return false }
      await editor.type(text, gapMs: LaunchArgs.current.typeGapMs)
      return true
    case .escape:
      if let quick = QuickEdit.target {
        quick.editor.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        return true
      }
      guard let editor = await editor() else { return false }
      editor.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
      await settled()
      return true
    case .undo, .redo:
      let name = step == .undo ? "undo" : "redo"
      let current = QuickEdit.target?.editor ?? pane?.editor
      guard let manager = current?.session.flatMap({ _ in current?.textView.undoManager }),
            step == .undo ? manager.canUndo : manager.canRedo
      else {
        report("\(name)-empty")
        return true
      }
      step == .undo ? manager.undo() : manager.redo()
      report("\(name)-done")
      return true
    case .find(let text):
      guard let editor = await editor() else { return false }
      FindPasteboard.useOwn(text)
      guard press("f", .command) else { return false }
      try? await Task.sleep(for: .milliseconds(300))
      report("find-bar visible=\(editor.isFindBarVisible) string=\(editor.findString)")
      return true
    case .findKey:
      guard let editor = await editor() else { return false }
      FindPasteboard.isolate()
      guard press("f", .command) else { return false }
      try? await Task.sleep(for: .milliseconds(300))
      let range = editor.textView.selectedRange()
      report(
        "find-bar visible=\(editor.isFindBarVisible) string=\(editor.findString) line=\(editor.line(of: range.location)) length=\(range.length) matches=\(editor.findMatches)"
      )
      return true
    case .findNext, .findPrevious:
      guard let editor = await editor() else { return false }
      let before = editor.textView.selectedRange()
      guard press(step == .findNext ? "g" : "G", step == .findNext ? .command : [.command, .shift]) else { return false }
      try? await Task.sleep(for: .milliseconds(200))
      let after = editor.textView.selectedRange()
      report(
        "find-selection from=\(editor.line(of: before.location)) line=\(editor.line(of: after.location)) length=\(after.length)"
      )
      return true
    case .checkHighlight:
      guard let editor = await editor() else { return false }
      report("edit-highlight-fresh=\(await editor.highlightsAreFresh() ? "ok" : "fail")")
      return true
    case .select(let text):
      guard let editor = await editor() else { return false }
      let content = editor.textView.string as NSString
      var needle = text
      var nth = 1
      if let at = text.lastIndex(of: "@"), let count = Int(text[text.index(after: at)...]) {
        needle = String(text[..<at])
        nth = count
      }
      var range = NSRange(location: NSNotFound, length: 0)
      var from = 0
      for _ in 0..<nth {
        range = content.range(of: needle, range: NSRange(location: from, length: content.length - from))
        guard range.location != NSNotFound else { return false }
        from = NSMaxRange(range)
      }
      editor.textView.setSelectedRange(range)
      return true
    case .selectLines(let value):
      let bounds = value.split(separator: "-").compactMap { Int($0) }
      guard let editor = await editor(), bounds.count == 2 else { return false }
      let start = editor.offset(ofLine: bounds[0])
      editor.textView.setSelectedRange(NSRange(location: start, length: editor.offset(ofLine: bounds[1] + 1) - start))
      return true
    case .toggleMarkdown:
      guard let quick = QuickEdit.target, quick.canToggleMarkdown else { return false }
      (NSApp.delegate as? AppDelegate)?.toggleMarkdown(nil)
      try? await Task.sleep(for: .milliseconds(400))
      return true
    case .checkMenu:
      guard let delegate = NSApp.delegate as? AppDelegate,
            let item = menuItem(#selector(AppDelegate.toggleMarkdown), in: NSApp.mainMenu)
      else { return false }
      let enabled = delegate.validateMenuItem(item)
      report("menu-toggle-markdown enabled=\(enabled ? 1 : 0) title=\(item.title)")
      return true
    case .toggleComment:
      guard let editor = await editor() else { return false }
      guard editor.hasCommentStyle || QuickEdit.target == nil else {
        report("toggle-comment-disabled")
        return true
      }
      guard press("/", .command) else { return false }
      let range = editor.textView.selectedRange()
      report(
        "comment-selection from=\(editor.line(of: range.location)) to=\(editor.line(of: NSMaxRange(range))) length=\(range.length)"
      )
      return true
    case .checkGutter:
      guard let editor = await editor() else { return false }
      report(editor.checkGutter())
      return true
    case .save:
      if let quick = QuickEdit.target {
        await quick.save()
        return true
      }
      guard let changes = model?.changes else { return false }
      let progress = SaveProgress()
      Task {
        await changes.save()
        progress.done = true
      }
      while !progress.done, NSApp.windows.allSatisfy({ $0.attachedSheet == nil }) {
        try? await Task.sleep(for: .milliseconds(20))
      }
      return true
    case .saveTwice(let text):
      guard let quick = QuickEdit.target else { return false }
      let first = Task { await quick.save() }
      await Task.yield()
      quick.editor.textView.insertText(text, replacementRange: quick.editor.textView.selectedRange())
      await quick.save()
      await first.value
      return true
    case .dumpText(let path):
      guard let quick = QuickEdit.target else { return false }
      return (try? quick.editor.textView.string.write(toFile: path, atomically: true, encoding: .utf8)) != nil
    case .dumpStyle(let path):
      guard let quick = QuickEdit.target else { return false }
      await quick.editor.highlighted()
      return (try? quick.editor.styleDump().write(toFile: path, atomically: true, encoding: .utf8)) != nil
    case .dumpTable(let path):
      guard let quick = QuickEdit.target else { return false }
      await quick.editor.highlighted()
      return (try? quick.editor.tableDump().write(toFile: path, atomically: true, encoding: .utf8)) != nil
    case .findType(let text):
      guard let editor = await editor() else { return false }
      let done = editor.typeFind(text)
      try? await Task.sleep(for: .milliseconds(300))
      return done
    case .clickCell(let spec):
      guard let quick = QuickEdit.target else { return false }
      let parts = spec.split(separator: ":")
      guard parts.count >= 2, let row = Int(parts[0]), let column = Int(parts[1]) else { return false }
      await quick.editor.highlighted()
      let done = quick.editor.clickCell(row: row, column: column, command: parts.contains("cmd"), end: parts.contains("end"))
      try? await Task.sleep(for: .milliseconds(150))
      return done
    case .caretLine(let line):
      guard let quick = QuickEdit.target else { return false }
      quick.editor.reveal(line: line)
      await quick.editor.highlighted()
      return true
    case .burst(let text):
      guard let quick = QuickEdit.target else { return false }
      await quick.editor.burst(text, gapMs: LaunchArgs.current.typeGapMs)
      return true
    case .switchFile(let path):
      return switchFile(path)
    case .target(let name):
      return QuickEdit.pin(name)
    case .reviewSelect(let path):
      guard let review = model?.review else { return false }
      review.select(path)
      for _ in 0..<250 where review.diff?.path != path && review.diffError == nil {
        try? await Task.sleep(for: .milliseconds(20))
      }
      return true
    case .reviewComment(let spec, let text):
      guard let review = model?.review else { return false }
      await review.comment(spec: spec, text: text)
      return true
    case .reviewSetText(let index, let text):
      guard let review = model?.review, review.drafts.indices.contains(index) else { return false }
      review.setText(review.drafts[index].id, text)
      return true
    case .reviewDeleteComment(let index):
      guard let review = model?.review else { return false }
      review.delete(index: index)
      return true
    case .reviewEditComment(let index):
      guard let review = model?.review, review.drafts.indices.contains(index) else { return false }
      review.edit(review.drafts[index].id)
      return true
    case .reviewGutter(let spec):
      let bounds = spec.split(separator: "-").compactMap { Int($0) }
      guard let first = bounds.first, let pane = reviewPane, pane.gutterDrag(from: first, to: bounds.last ?? first) else { return false }
      for _ in 0..<250 where model?.review.composer == nil {
        try? await Task.sleep(for: .milliseconds(20))
      }
      try? await Task.sleep(for: .milliseconds(200))
      return model?.review.composer != nil
    case .reviewType(let text):
      var found = await reviewView("review.thread.replyEditor.text", wait: 25)
      if found == nil {
        found = await reviewView("review.commentEditor.text")
      }
      guard let input = found as? NSTextView else { return false }
      input.string = text
      input.didChangeText()
      return true
    case .reviewPress(let id):
      guard let button = await reviewView(id, wait: 400) as? NSButton else { return false }
      button.performClick(nil)
      try? await Task.sleep(for: .milliseconds(200))
      return true
    case .reviewBranch(let name):
      guard let review = model?.review else { return false }
      review.setBranch(name)
      try? await Task.sleep(for: .milliseconds(200))
      return true
    case .reviewAccount(let text):
      for _ in 0..<250 {
        if let popup = await reviewView("review.account", wait: 1) as? NSPopUpButton,
          let index = popup.itemTitles.firstIndex(where: { $0.contains(text) }) {
          popup.selectItem(at: index)
          _ = popup.sendAction(popup.action, to: popup.target)
          try? await Task.sleep(for: .milliseconds(200))
          return true
        }
        try? await Task.sleep(for: .milliseconds(20))
      }
      return false
    case .reviewAddAccountFolder(let path), .reviewRemoveAccountFolder(let path):
      guard let review = model?.review else { return false }
      let changed: Bool
      if case .reviewAddAccountFolder = step {
        changed = ForgeAccountStore.add(path)
      } else {
        changed = ForgeAccountStore.remove(path)
      }
      try? await Task.sleep(for: .milliseconds(100))
      await review.waitLookup()
      return changed
    case .reviewSubmit(let verdict):
      guard let review = model?.review else { return false }
      return await review.openSubmit(verdict)
    case .reviewSubmitSend:
      guard let review = model?.review else { return false }
      await review.submit()
      report("review-submit-send")
      return true
    case .reviewSummary(let text):
      guard let review = model?.review else { return false }
      review.remote.summary = text
      return true
    case .reviewMark:
      guard let review = model?.review else { return false }
      for _ in 0..<250 where review.headSha.isEmpty {
        try? await Task.sleep(for: .milliseconds(20))
      }
      review.markReviewed(true)
      return true
    case .reviewReply(let index, let text):
      guard let review = model?.review else { return false }
      return await review.reply(index: index, text)
    case .reviewResolve(let index), .reviewUnresolve(let index):
      guard let review = model?.review else { return false }
      return await review.resolve(index: index, resolved: step == .reviewResolve(index))
    case .reviewRunAgent(let tool, let wait):
      guard let review = model?.review else { return false }
      for _ in 0..<500 where review.headSha.isEmpty || review.agent.availability[tool] == nil {
        try? await Task.sleep(for: .milliseconds(20))
      }
      let agent = review.agent
      agent.selectTool(tool)
      if let level = LaunchArgs.current.reviewAgentLevel {
        agent.level = level
      }
      if let mode = LaunchArgs.current.reviewAgentMode {
        agent.mode = mode
      }
      agent.run()
      if wait {
        await agent.waitIdle()
      }
      return true
    case .reviewCancelAgent:
      guard let review = model?.review else { return false }
      for _ in 0..<250 where !review.agent.running {
        try? await Task.sleep(for: .milliseconds(20))
      }
      try? await Task.sleep(for: .milliseconds(1200))
      review.agent.cancel()
      await review.agent.waitIdle()
      return true
    case .reviewDismissFinding(let index):
      guard let review = model?.review else { return false }
      await review.agent.waitIdle()
      review.agent.dismiss(index: index)
      return true
    case .reviewFindingToComment(let index):
      guard let review = model?.review else { return false }
      await review.agent.waitIdle()
      await review.agent.toComment(index: index)
      return true
    case .reviewFix(let index):
      guard let review = model?.review else { return false }
      await review.agent.waitIdle()
      review.agent.fix(index: index)
      if !LaunchArgs.current.reviewAgentNoWait {
        await review.agent.waitFixIdleOrConfirm()
      }
      return true
    case .reviewSelectFinding(let index):
      guard let review = model?.review else { return false }
      await review.agent.waitIdle()
      review.agent.select(index: index)
      return true
    case .reviewApplyFixes:
      guard let review = model?.review else { return false }
      await review.agent.waitIdle()
      review.agent.applySelected()
      if !LaunchArgs.current.reviewAgentNoWait {
        await review.agent.waitFixIdleOrConfirm()
      }
      return true
    case .reviewReload:
      guard let review = model?.review else { return false }
      let loaded = await review.reloadThreads(wait: true, settle: true)
      report("review-reload-done loaded=\(loaded)")
      return loaded
    case .reviewScrollPanel:
      guard let scroll = await reviewView("review.panel.scroll", wait: 400) as? NSScrollView, let document = scroll.documentView else { return false }
      scroll.layoutSubtreeIfNeeded()
      let clip = scroll.contentView
      clip.scroll(to: NSPoint(x: 0, y: max(0, document.frame.height - clip.bounds.height)))
      scroll.reflectScrolledClipView(clip)
      try? await Task.sleep(for: .milliseconds(300))
      return true
    case .reviewFetched:
      guard let review = model?.review else { return false }
      review.fetched()
      return true
    case .reportMemory:
      report("memory-footprint-mb=\(footprintMb())")
      return true
    case .clickTask(let line):
      guard let editor = await editor() else { return false }
      _ = await editor.highlightsAreFresh()
      report("click-task line=\(line) toggled=\(editor.clickTask(line: line))")
      return true
    case .clickLink(let line):
      guard let editor = await editor() else { return false }
      _ = await editor.highlightsAreFresh()
      _ = editor.clickTask(line: line, link: true)
      return true
    case .quitAfter, .closeWindow, .closeAll, .saveBg:
      return false
    }
  }

  private static func reviewView(_ id: String, wait: Int = 100) async -> NSView? {
    func find(_ view: NSView, into found: inout [NSView]) {
      if view.accessibilityIdentifier() == id {
        found.append(view)
      }
      for child in view.subviews {
        find(child, into: &found)
      }
    }
    for _ in 0..<wait {
      var found: [NSView] = []
      if let content = NSApp.windows.first(where: { $0 is MainWindow })?.contentView {
        find(content, into: &found)
      }
      if let top = found.max(by: { $0.convert($0.bounds, to: nil).maxY < $1.convert($1.bounds, to: nil).maxY }) {
        return top
      }
      try? await Task.sleep(for: .milliseconds(20))
    }
    return nil
  }

  private static func footprintMb() -> String {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    guard result == KERN_SUCCESS else { return "-" }
    return String(format: "%.1f", Double(info.phys_footprint) / 1_048_576)
  }

  private static func viewSummary() -> String {
    let delegate = NSApp.delegate as? AppDelegate
    func menu(_ action: Selector) -> Int {
      guard let item = menuItem(action, in: NSApp.mainMenu), delegate?.validateMenuItem(item) == true else { return 0 }
      return 1
    }
    guard let pane = DiffPaneController.active else {
      return [
        "pane=none",
        "menuFull=\(menu(#selector(AppDelegate.toggleFullFile)))",
        "menuClean=\(menu(#selector(AppDelegate.toggleCleanFile)))"
      ].joined(separator: " ")
    }
    let header = pane.header
    let button: String
    if header.cleanFile.isHidden {
      button = "hidden"
    } else if !header.cleanFile.isEnabled {
      button = "disabled"
    } else {
      button = pane.cleanActive ? "on" : "off"
    }
    let rows = pane.table.document?.rows ?? []
    var changed = 0
    var hunks = 0
    for row in rows {
      switch row {
      case .hunk: hunks += 1
      case .line(let line): changed += line.kind == .context ? 0 : 1
      default: break
      }
    }
    return [
      "top=\(pane.table.topLineNumber().map(String.init) ?? "-")",
      "clean=\(pane.table.document?.clean == true ? 1 : 0)",
      "rows=\(rows.count)",
      "changed=\(changed)",
      "hunks=\(hunks)",
      "button=\(button)",
      "full=\(header.fullFile.isHidden ? "hidden" : "shown")",
      "menuFull=\(menu(#selector(AppDelegate.toggleFullFile)))",
      "menuClean=\(menu(#selector(AppDelegate.toggleCleanFile)))",
      "checkedClean=\(menuItem(#selector(AppDelegate.toggleCleanFile), in: NSApp.mainMenu)?.state == .on ? 1 : 0)",
      "tip=\((header.cleanFile.toolTip ?? "").replacingOccurrences(of: " ", with: "_"))"
    ].joined(separator: " ")
  }

  private static func navSummary() -> String {
    guard let pane = DiffPaneController.active else { return "pane=none" }
    let header = pane.header
    let delegate = NSApp.delegate as? AppDelegate
    func menu(_ action: Selector) -> Int {
      guard let item = menuItem(action, in: NSApp.mainMenu), delegate?.validateMenuItem(item) == true else { return 0 }
      return 1
    }
    let shown = header.nextChange.isHidden ? 0 : 1
    return [
      "shown=\(shown)",
      "counter=\"\(header.navText)\"",
      "up=\(header.prevChange.isEnabled ? 1 : 0)",
      "down=\(header.nextChange.isEnabled ? 1 : 0)",
      "menuUp=\(menu(#selector(AppDelegate.prevChange)))",
      "menuDown=\(menu(#selector(AppDelegate.nextChange)))",
      "flash=\(pane.table.table.subviews.filter { $0 is DiffFlashView }.count)",
      pane.table.nav.describe()
    ].joined(separator: " ")
  }

  private static func press(_ key: String, _ flags: NSEvent.ModifierFlags) -> Bool {
    guard
      let window = QuickEdit.target?.window ?? pane?.view.window,
      let event = NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: flags,
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        characters: key,
        charactersIgnoringModifiers: key,
        isARepeat: false,
        keyCode: ["f": 3, "/": 44, "\u{F701}": 125, "\u{F700}": 126][key.lowercased()] ?? 5
      )
    else { return false }
    KeyWindow.pin(window)
    report("key-event key=\(key) responder=\(window.firstResponder.map { String(describing: type(of: $0)) } ?? "-")")
    NSApp.sendEvent(event)
    return true
  }

  private static func settled() async {
    for _ in 0..<250 {
      guard let changes = model?.changes, changes.leaving || changes.saving else { return }
      guard NSApp.windows.allSatisfy({ $0.attachedSheet == nil }) else { return }
      try? await Task.sleep(for: .milliseconds(20))
    }
  }

  private static func editor() async -> FileEditorView? {
    if let quick = QuickEdit.target {
      return quick.editor.session == nil ? nil : quick.editor
    }
    for _ in 0..<150 {
      if let editor = pane?.editor,
         editor.session != nil,
         let changes = model?.changes,
         changes.isEditing,
         pane?.editRevision == changes.editRevision {
        return editor
      }
      try? await Task.sleep(for: .milliseconds(20))
    }
    return nil
  }

  private static func switchFile(_ path: String) -> Bool {
    guard let changes = model?.changes else { return false }
    let window = NSApp.windows.first { $0 is MainWindow }
    guard
      let list = window?.contentView.flatMap({ table(id: "changes.fileList", in: $0) }),
      let row = (list.dataSource as? FileListCoordinator)?.files.firstIndex(where: { $0.path == path })
    else {
      changes.select(path)
      return true
    }
    list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    return true
  }

  private static func table(id: String, in view: NSView) -> NSTableView? {
    if let table = view as? NSTableView, table.accessibilityIdentifier() == id {
      return table
    }
    return view.subviews.lazy.compactMap { table(id: id, in: $0) }.first
  }

  private static func workdirFile(_ path: String) -> URL? {
    LaunchArgs.current.repo.map { URL(fileURLWithPath: $0).appending(path: path) }
  }

  private static func editor(_ spec: String) async -> Bool {
    guard let model else { return false }
    let editors = model.editors
    let immediate = spec.hasSuffix("-now")
    var waited = 0
    while waited < 100 {
      let synced = editors.root == model.editorRoot
      let scanned = immediate || editors.root == nil || editors.scanned == editors.root
      if synced && scanned {
        break
      }
      try? await Task.sleep(for: .milliseconds(100))
      waited += 1
    }
    switch spec {
    case "menu", "menu-now":
      editors.dump()
      NSApp.windows.lazy.compactMap { $0.contentView.flatMap(editorButton) }.first?.reportPopup()
    case "click", "click-now":
      report("editor-click primary=\(editors.primary?.key ?? "none")")
      editors.openPrimary()
    case _ where spec.hasPrefix("other:"):
      guard let app = Editors.app(at: URL(fileURLWithPath: String(spec.dropFirst(6)))) else { return false }
      editors.add(app)
    case _ where spec.hasPrefix("pick:"):
      guard let entry = editors.entry(key: String(spec.dropFirst(5))) else { return false }
      editors.open(entry)
    default:
      return false
    }
    return true
  }

  private static func editorButton(in view: NSView) -> EditorButton? {
    if let button = view as? EditorButton {
      return button
    }
    return view.subviews.lazy.compactMap(editorButton).first
  }

  private static func syncedGit() async -> GitModel? {
    for _ in 0..<50 {
      if let git = model?.git, git.sync != nil {
        return git
      }
      try? await Task.sleep(for: .milliseconds(100))
    }
    return nil
  }

  private static func answer(_ name: String) async -> Bool {
    let ids = ["diff", "quickEdit"].flatMap { prefix in
      ["saveError", "conflict", "deleted"].map { "\(prefix).\($0).\(name)" }
    } + ["review.submitPreview.\(name)", "review.fixConfirm.\(name)"]
    for _ in 0..<50 {
      let sheets = NSApp.windows.compactMap(\.attachedSheet) + NSApp.windows.filter { $0.isVisible && $0.level == .modalPanel }
      for sheet in sheets {
        let buttons = Self.buttons(in: sheet.contentView)
        guard let button = buttons.first(where: { ids.contains($0.accessibilityIdentifier()) }) else { continue }
        let ids = buttons.map { $0.accessibilityIdentifier() }.filter { !$0.isEmpty }.sorted()
        report("edit-alert title=\(sheet.title.isEmpty ? alertTitle(sheet.contentView) : sheet.title) ids=\(ids.joined(separator: ","))")
        let confirm = button.accessibilityIdentifier().hasPrefix("review.fixConfirm")
        button.performClick(nil)
        if confirm {
          await model?.review.agent.waitFixIdle()
        }
        return true
      }
      try? await Task.sleep(for: .milliseconds(100))
    }
    return false
  }

  private static func view(in view: NSView?, id: String) -> NSView? {
    guard let view else { return nil }
    if view.accessibilityIdentifier() == id { return view }
    return view.subviews.lazy.compactMap { Self.view(in: $0, id: id) }.first
  }

  private static func buttons(in view: NSView?) -> [NSButton] {
    guard let view else { return [] }
    return (view as? NSButton).map { [$0] } ?? view.subviews.flatMap { buttons(in: $0) }
  }

  private static func isTitle(_ text: String) -> Bool {
    text.hasPrefix("Couldn't") || text.hasSuffix("changed on disk.") || text == "File was deleted"
  }

  private static func alertTitle(_ view: NSView?) -> String {
    guard let view else { return "" }
    if let field = view as? NSTextField, Self.isTitle(field.stringValue) {
      return field.stringValue
    }
    return view.subviews.lazy.map(alertTitle).first { !$0.isEmpty } ?? ""
  }
}

@MainActor
enum KeyWindow {
  private static weak var pinned: NSWindow?
  private static var installed = false

  static func pin(_ window: NSWindow) {
    pinned = window
    guard !installed else { return }
    installed = true
    let selector = #selector(getter: NSApplication.keyWindow)
    guard let method = class_getInstanceMethod(NSApplication.self, selector) else { return }
    typealias Getter = @convention(c) (AnyObject, Selector) -> NSWindow?
    let original = unsafeBitCast(method_getImplementation(method), to: Getter.self)
    let getter: @convention(block) (AnyObject) -> NSWindow? = { app in
      MainActor.assumeIsolated { pinned } ?? original(app, selector)
    }
    method_setImplementation(method, imp_implementationWithBlock(getter))
  }
}

@MainActor
enum FindPasteboard {
  private static var own: NSPasteboard?

  static func isolate() {
    _ = own ?? install()
  }

  static func useOwn(_ text: String) {
    let board = own ?? install()
    board.clearContents()
    board.setString(text, forType: .string)
  }

  private static func install() -> NSPasteboard {
    let board = NSPasteboard.withUniqueName()
    own = board
    let selector = NSSelectorFromString("pasteboardWithName:")
    guard let method = class_getClassMethod(NSPasteboard.self, selector) else { return board }
    typealias Named = @convention(c) (AnyObject, Selector, NSString) -> NSPasteboard
    let original = unsafeBitCast(method_getImplementation(method), to: Named.self)
    let named: @convention(block) (AnyObject, NSString) -> NSPasteboard = { type, name in
      name as String == NSPasteboard.Name.find.rawValue ? board : original(type, selector, name)
    }
    method_setImplementation(method, imp_implementationWithBlock(named))
    return board
  }
}

@MainActor
private final class SaveProgress {
  var done = false
}

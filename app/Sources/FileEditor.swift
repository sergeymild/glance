import AppKit

@MainActor
enum EditMetrics {
  static let enabled = !LaunchArgs.current.steps.isEmpty

  static func ms(since start: ContinuousClock.Instant) -> Double {
    let d = ContinuousClock.now - start
    return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
  }
}

@MainActor
final class FileEditorView: NSView, NSTextViewDelegate, NSMenuItemValidation {
  let textView = EditorTextView(usingTextLayoutManager: false)
  private let scroll = NSScrollView()
  private let gutter: EditorGutter
  private let idPrefix: String
  private var gutterWidth: NSLayoutConstraint!
  private var barsTask: Task<Void, Never>?
  private var changes: [Int: LineChangeKind] = [:]
  private var deletions = Set<Int>()
  private var shownLines = 0
  private var scrollAnchor: Int?
  private var hasBase = false
  var loadBase: ((String) async -> String?)?
  var nilIsEmpty = true
  var onBars: (() -> Void)?
  private(set) var session: EditSession?
  private(set) var buffer: EditBuffer?
  var onEscape: (() -> Void)?
  var onEdited: (() -> Void)?
  var onHighlighted: (() -> Void)?
  private var pending: [(start: Int, length: Int, text: String)] = []
  private var generation = 0
  private var reparsing = false
  private var reparseAgain = false
  private var reparseScheduled = false
  private var loadTask: Task<Void, Never>?
  private var appliedWaiters: [CheckedContinuation<Void, Never>] = []
  private var drawn: [(char: Int, label: Int, rolling: Bool)] = []
  private var comment: CommentStyle?
  private var lastEdit: CFTimeInterval = 0
  private let layoutManager = MarkdownLayoutManager()
  private lazy var styler = MarkdownStyler(textView: textView)
  private(set) var markdown = false

  init(idPrefix: String = "diff") {
    self.idPrefix = idPrefix
    gutter = EditorGutter(idPrefix: idPrefix)
    super.init(frame: .zero)
    setup()
  }

  required init?(coder: NSCoder) {
    nil
  }

  deinit {
    scroll.removeObserver(self, forKeyPath: "findBarVisible")
  }

  private func setup() {
    clipsToBounds = true
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("\(idPrefix).editorPane")
    textView.isRichText = false
    textView.importsGraphics = false
    textView.allowsUndo = true
    textView.usesFindBar = true
    textView.isIncrementalSearchingEnabled = true
    textView.isAutomaticQuoteSubstitutionEnabled = false
    textView.isAutomaticDashSubstitutionEnabled = false
    textView.isAutomaticTextReplacementEnabled = false
    textView.isAutomaticSpellingCorrectionEnabled = false
    textView.isContinuousSpellCheckingEnabled = false
    textView.isGrammarCheckingEnabled = false
    textView.isAutomaticLinkDetectionEnabled = false
    textView.isAutomaticDataDetectionEnabled = false
    textView.isAutomaticTextCompletionEnabled = false
    textView.smartInsertDeleteEnabled = false
    textView.font = DiffMetrics.font
    textView.textColor = Theme.text
    textView.backgroundColor = Theme.card
    textView.insertionPointColor = Theme.text
    textView.defaultParagraphStyle = EditorStyle.paragraph
    textView.typingAttributes = EditorStyle.attributes
    textView.selectedTextAttributes = [.backgroundColor: Theme.rowSelectedFocused]
    textView.textContainerInset = NSSize(width: 4, height: 4)
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = true
    textView.autoresizingMask = [.width, .height]
    textView.minSize = .zero
    textView.maxSize = NSSize(width: Self.huge, height: Self.huge)
    textView.textContainer?.widthTracksTextView = false
    textView.textContainer?.containerSize = NSSize(width: Self.huge, height: Self.huge)
    textView.textContainer?.replaceLayoutManager(layoutManager)
    textView.layoutManager?.allowsNonContiguousLayout = true
    textView.delegate = self
    textView.onMouseDown = { [weak self] event in
      guard let self, markdown else { return false }
      return styler.click(event)
    }
    styler.onLink = { [weak self] index in
      guard let self, let buffer, let path = session?.path,
            let target = buffer.markdownLink(offset: UInt32(index))
      else { return false }
      return MarkdownLink.open(target, from: path, in: self)
    }
    textView.setAccessibilityIdentifier("\(idPrefix).editor")
    textView.setAccessibilityLabel("Editor")
    scroll.documentView = textView
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = true
    scroll.backgroundColor = Theme.card
    scroll.findBarPosition = .aboveContent
    scroll.contentView.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(scrolled),
      name: NSView.boundsDidChangeNotification,
      object: scroll.contentView
    )
    scroll.addObserver(self, forKeyPath: "findBarVisible", options: [.new], context: nil)
    gutter.editor = self
    gutter.translatesAutoresizingMaskIntoConstraints = false
    scroll.translatesAutoresizingMaskIntoConstraints = false
    addSubview(gutter)
    addSubview(scroll)
    gutterWidth = gutter.widthAnchor.constraint(equalToConstant: EditorGutter.width(lines: 1))
    NSLayoutConstraint.activate([
      gutter.topAnchor.constraint(equalTo: topAnchor),
      gutter.bottomAnchor.constraint(equalTo: bottomAnchor),
      gutter.leadingAnchor.constraint(equalTo: leadingAnchor),
      gutterWidth,
      scroll.topAnchor.constraint(equalTo: topAnchor),
      scroll.leadingAnchor.constraint(equalTo: gutter.trailingAnchor),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: bottomAnchor)
    ])
  }

  private static let huge: CGFloat = 10_000_000

  override func observeValue(
    forKeyPath keyPath: String?,
    of object: Any?,
    change: [NSKeyValueChangeKey: Any]?,
    context: UnsafeMutableRawPointer?
  ) {
    guard keyPath == "findBarVisible" else {
      super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
      return
    }
    MainActor.assumeIsolated {
      watchFind()
      syncFind()
    }
  }

  @objc private func findEdited(_ note: Notification) {
    syncFind()
  }

  private func watchFind() {
    guard scroll.isFindBarVisible else {
      if let watched = watchedFind {
        NotificationCenter.default.removeObserver(self, name: NSControl.textDidChangeNotification, object: watched)
        watchedFind = nil
      }
      return
    }
    guard watchedFind == nil, let field = findField else { return }
    watchedFind = field
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(findEdited),
      name: NSControl.textDidChangeNotification,
      object: field
    )
  }

  private func syncFind() {
    guard markdown else { return }
    styler.findChanged(scroll.isFindBarVisible ? (watchedFind ?? findField)?.stringValue ?? "" : "")
  }

  override func layout() {
    super.layout()
    if markdown, scroll.isFindBarVisible || !layoutManager.findText.isEmpty {
      watchFind()
      syncFind()
    }
    textView.minSize = scroll.contentSize
    if markdown {
      let inset = max(28, floor((scroll.contentSize.width - MarkdownStyle.maxWidth) / 2))
      if textView.textContainerInset.width != inset {
        textView.textContainerInset = NSSize(width: inset, height: 22)
      }
    }
  }

  private func setMarkdown(_ on: Bool) {
    guard on != markdown else { return }
    markdown = on
    layoutManager.markdown = on
    layoutManager.delegate = on ? styler : nil
    styler.reset()
    textView.isHorizontallyResizable = !on
    textView.textContainer?.widthTracksTextView = on
    if on {
      textView.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: Self.huge)
      textView.frame.size.width = scroll.contentSize.width
      textView.textContainerInset = NSSize(width: 28, height: 22)
      textView.defaultParagraphStyle = MarkdownStyle.paragraph
    } else {
      textView.textContainer?.containerSize = NSSize(width: Self.huge, height: Self.huge)
      textView.textContainerInset = NSSize(width: 4, height: 4)
      textView.defaultParagraphStyle = EditorStyle.paragraph
    }
    scroll.hasHorizontalScroller = !on
    needsLayout = true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    textView.needsDisplay = true
    gutter.needsDisplay = true
  }

  var isFindBarVisible: Bool {
    scroll.isFindBarVisible
  }

  private weak var watchedFind: NSSearchField?

  private var findField: NSSearchField? {
    func field(in view: NSView?) -> NSSearchField? {
      guard let view else { return nil }
      return view as? NSSearchField ?? view.subviews.lazy.compactMap { field(in: $0) }.first
    }
    return field(in: scroll.findBarView)
  }

  var findString: String {
    findField?.stringValue ?? ""
  }

  var findMatches: String {
    guard EditMetrics.enabled, let cell = findField?.cell, cell.responds(to: NSSelectorFromString("statusString")) else { return "" }
    return cell.value(forKey: "statusString") as? String ?? ""
  }

  private var source: NSString {
    textView.textStorage?.mutableString ?? ""
  }

  func attach(_ next: EditSession, line: Int?, started: ContinuousClock.Instant?) {
    if session !== next {
      detach()
      session = next
      comment = commentStyle(path: next.path)
      next.onEdit = { [weak self] range, delta in self?.edited(range, delta: delta) }
      setMarkdown(next.markdown)
      textView.layoutManager?.replaceTextStorage(next.storage)
      textView.typingAttributes = next.markdown ? MarkdownStyle.base : EditorStyle.attributes
      changes = [:]
      deletions = []
      linesChanged()
      load(next, started: started)
    }
    window?.layoutIfNeeded()
    textView.minSize = scroll.contentSize
    let start = offset(ofLine: line ?? caretLine)
    let caret = NSRange(location: firstText(start), length: 0)
    textView.setSelectedRange(caret)
    center(caret)
    window?.makeFirstResponder(textView)
    highlightVisible()
    if EditMetrics.enabled {
      let x = caretX(caret.location) + textView.textContainerOrigin.x
      let visible = scroll.contentView.bounds
      report("edit-caret line=\(caretLine) column=\(caret.location - start + 1) visible=\(x >= visible.minX && x <= visible.maxX)")
    }
    guard let started else { return }
    displayIfNeeded()
    if EditMetrics.enabled {
      report("edit-start-ms=\(Timing.preciseMs(since: started)) lines=\(next.lineCount) markdown=\(markdown)")
    }
  }

  func reveal(line: Int) {
    guard let session else { return }
    attach(session, line: line, started: nil)
  }

  var canToggleMarkdown: Bool {
    session?.canLive == true
  }

  func toggleMarkdown() {
    guard let session, session.canLive else { return }
    let selection = textView.selectedRange()
    let anchor = visibleRange().location
    session.setMarkdown(!session.markdown)
    detach()
    shownLines = 0
    attach(session, line: nil, started: nil)
    textView.setSelectedRange(selection)
    scrollAnchor = anchor
    scrollToAnchor()
    highlightVisible()
    report("quick-markdown live=\(session.markdown ? 1 : 0) line=\(caretLine)")
  }

  private func scrollToAnchor() {
    guard let anchor = scrollAnchor, let manager = textView.layoutManager else { return }
    let location = min(anchor, max(0, source.length - 1))
    manager.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(source.length, location + 1)))
    let glyph = manager.glyphIndexForCharacter(at: location)
    let rect = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
    let limit = max(0, textView.frame.height - scroll.contentSize.height)
    let y = min(limit, rect.minY + textView.textContainerOrigin.y)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
    scroll.reflectScrolledClipView(scroll.contentView)
  }

  func detach() {
    guard let session else { return }
    onHighlighted = nil
    gutter.stopRoll()
    textView.breakUndoCoalescing()
    loadTask?.cancel()
    loadTask = nil
    barsTask?.cancel()
    barsTask = nil
    session.onEdit = nil
    self.session = nil
    buffer = nil
    hasBase = false
    pending = []
    generation += 1
    reparseScheduled = false
    textView.layoutManager?.replaceTextStorage(NSTextStorage())
    resumeWaiters()
  }

  private func load(_ session: EditSession, started: ContinuousClock.Instant?) {
    let text = session.storage.string
    let path = session.path
    let live = session.markdown
    loadTask = Task { [weak self] in
      let created = await Task.detached(priority: .userInitiated) {
        live ? EditBuffer.markdown(text: text) : EditBuffer(path: path, text: text)
      }.value
      guard let self, !Task.isCancelled, self.session === session else { return }
      for edit in pending {
        _ = created.editDeferred(start: UInt32(edit.start), length: UInt32(edit.length), text: edit.text)
      }
      let edited = !pending.isEmpty
      pending = []
      buffer = created
      linesChanged()
      highlightVisible()
      if scrollAnchor != nil {
        scrollToAnchor()
        scrollAnchor = nil
        highlightVisible()
      }
      if let started, EditMetrics.enabled {
        displayIfNeeded()
        report("edit-styled-ms=\(Timing.preciseMs(since: started)) markdown=\(markdown)")
      }
      if edited {
        scheduleReparse()
      }
      await reloadBase()
    }
  }

  func reloadBase() async {
    guard let loadBase, let session, let created = buffer else { return }
    let found = await loadBase(session.path)
    guard !Task.isCancelled, self.session === session, buffer === created else { return }
    guard let base = found ?? (nilIsEmpty ? "" : nil) else {
      hasBase = false
      changes = [:]
      deletions = []
      gutter.needsDisplay = true
      return
    }
    created.setBase(text: base)
    hasBase = true
    refreshBars()
  }

  private func linesChanged() {
    let lines = buffer.map { Int($0.lineCount()) } ?? session?.lineCount ?? 1
    guard lines != shownLines else { return }
    shownLines = lines
    let width = markdown ? EditorGutter.barGap : EditorGutter.width(lines: lines)
    if gutterWidth.constant != width {
      gutterWidth.constant = width
    }
    gutter.needsDisplay = true
  }

  private func scheduleBars() {
    barsTask?.cancel()
    barsTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(150))
      guard !Task.isCancelled else { return }
      self?.refreshBars()
    }
  }

  private func refreshBars() {
    guard hasBase, let buffer else { return }
    let start = ContinuousClock.now
    barsTask = Task { [weak self] in
      let found = await Task.detached(priority: .userInitiated) { buffer.changedLines() }.value
      guard let self, !Task.isCancelled, self.buffer === buffer else { return }
      var next: [Int: LineChangeKind] = [:]
      var deleted = Set<Int>()
      for change in found {
        let line = Int(change.line)
        guard change.kind != .deleted else {
          deleted.insert(line)
          continue
        }
        for index in line..<(line + Int(change.count)) {
          next[index] = change.kind
        }
      }
      changes = next
      deletions = deleted
      gutter.needsDisplay = true
      onBars?()
      if EditMetrics.enabled {
        let added = next.values.count { $0 == .added }
        report(
          "change-bars added=\(added) modified=\(next.count - added) deleted=\(deleted.count) ms=\(Timing.preciseMs(since: start))"
        )
      }
    }
  }

  func drawGutter(in view: NSView) {
    guard session != nil, let manager = textView.layoutManager, let container = textView.textContainer else { return }
    let attributes: [NSAttributedString.Key: Any] = [
      .font: DiffMetrics.numberFont,
      .foregroundColor: Theme.lineNumber
    ]
    let width = view.bounds.width
    let text = source
    let current = gutter.current
    drawn = []
    let origin = textView.textContainerOrigin
    let rect = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
    let glyphs = manager.glyphRange(forBoundingRect: rect, in: container)
    var line = -1
    let markdown = markdown
    manager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, range, _ in
      let char = manager.characterIndexForGlyph(at: range.location)
      if markdown {
        let next = self.line(of: char) - 1
        guard next != line else { return }
        line = next
      } else {
        guard char == 0 || text.character(at: char - 1) == 0x0A else { return }
        line = line < 0 ? self.line(of: char) - 1 : line + 1
      }
      let top = view.convert(NSPoint(x: 0, y: fragment.minY + origin.y), from: self.textView).y
      let roll = current.flatMap { $0.rows.contains(fragment.minY + origin.y) ? $0 : nil }
      self.drawLine(line, char: char, top: top, height: fragment.height, width: width, roll: roll, attributes: attributes)
    }
    if text.length == 0 || text.character(at: text.length - 1) == 0x0A {
      let extra = manager.extraLineFragmentRect
      guard extra.height > 0 else { return }
      let top = view.convert(NSPoint(x: 0, y: extra.minY + origin.y), from: textView).y
      let roll = current.flatMap { $0.rows.contains(extra.minY + origin.y) ? $0 : nil }
      drawLine(
        self.line(of: text.length) - 1,
        char: text.length,
        top: top,
        height: extra.height,
        width: width,
        roll: roll,
        attributes: attributes
      )
    }
  }

  private func drawLine(
    _ line: Int,
    char: Int,
    top: CGFloat,
    height: CGFloat,
    width: CGFloat,
    roll: EditorGutter.Roll?,
    attributes: [NSAttributedString.Key: Any]
  ) {
    let y = top + floor((height - DiffMetrics.numberHeight) / 2)
    let right = width - EditorGutter.barGap
    let rolling = roll.map { line + 1 > $0.line && line + 1 - $0.delta > 0 } ?? false
    if EditMetrics.enabled {
      drawn.append((char, line + 1, rolling))
    }
    if let roll, rolling {
      drawRoll(from: line + 1 - roll.delta, to: line + 1, roll: roll, right: right, y: y, top: top, height: height, attributes: attributes)
    } else if !markdown {
      let label = "\(line + 1)" as NSString
      let size = label.size(withAttributes: attributes)
      label.draw(at: NSPoint(x: right - size.width, y: y), withAttributes: attributes)
    }
    if let kind = changes[line] {
      (kind == .added ? Theme.statusAdded : Theme.statusModified).setFill()
      NSRect(x: width - EditorGutter.barWidth - 2, y: top, width: EditorGutter.barWidth, height: height).fill()
    }
    if deletions.contains(line) {
      Theme.statusDeleted.setFill()
      let tick = NSBezierPath()
      tick.move(to: NSPoint(x: width - 8, y: top - 4))
      tick.line(to: NSPoint(x: width - 2, y: top))
      tick.line(to: NSPoint(x: width - 8, y: top + 4))
      tick.close()
      tick.fill()
    }
  }

  private func drawRoll(
    from old: Int,
    to new: Int,
    roll: EditorGutter.Roll,
    right: CGFloat,
    y: CGFloat,
    top: CGFloat,
    height: CGFloat,
    attributes: [NSAttributedString.Key: Any]
  ) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let before = Array(String(old).reversed())
    let after = Array(String(new).reversed())
    let shift = roll.delta > 0 ? -height : height
    context.saveGState()
    context.clip(to: NSRect(x: 0, y: top, width: right, height: height))
    for index in 0..<max(before.count, after.count) {
      let x = right - CGFloat(index + 1) * DiffMetrics.numberCharWidth
      let was = index < before.count ? String(before[index]) : ""
      let now = index < after.count ? String(after[index]) : ""
      guard was != now else {
        (now as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
        continue
      }
      context.saveGState()
      context.setAlpha(1 - roll.progress)
      (was as NSString).draw(at: NSPoint(x: x, y: y + shift * roll.progress), withAttributes: attributes)
      context.restoreGState()
      context.saveGState()
      context.setAlpha(roll.progress)
      (now as NSString).draw(at: NSPoint(x: x, y: y - shift * (1 - roll.progress)), withAttributes: attributes)
      context.restoreGState()
    }
    context.restoreGState()
  }

  func checkGutter() -> String {
    if let rep = gutter.bitmapImageRepForCachingDisplay(in: gutter.bounds) {
      gutter.cacheDisplay(in: gutter.bounds, to: rep)
    }
    let text = source
    var line = 1
    var scanned = 0
    var wrong = 0
    for entry in drawn {
      let end = min(entry.char, text.length)
      while scanned < end {
        if text.character(at: scanned) == 0x0A {
          line += 1
        }
        scanned += 1
      }
      if entry.label != line {
        wrong += 1
      }
    }
    let state = wrong == 0 && !drawn.isEmpty ? "ok" : "fail"
    return "gutter-numbers=\(state) first=\(drawn.first?.label ?? 0) last=\(drawn.last?.label ?? 0) rolling=\(drawn.count { $0.rolling })"
  }

  var caretLine: Int {
    line(of: textView.selectedRange().location)
  }

  func line(of location: Int) -> Int {
    if let buffer, pending.isEmpty {
      return Int(buffer.lineOf(offset: UInt32(min(location, source.length)))) + 1
    }
    let text = source
    var count = 1
    var search = NSRange(location: 0, length: min(location, text.length))
    while true {
      let next = text.range(of: "\n", options: .literal, range: search)
      guard next.location != NSNotFound else { return count }
      count += 1
      search = NSRange(location: NSMaxRange(next), length: NSMaxRange(search) - NSMaxRange(next))
    }
  }

  func offset(ofLine line: Int) -> Int {
    let text = source
    var location = 0
    var remaining = max(0, line - 1)
    while remaining > 0 {
      let next = text.range(
        of: "\n",
        options: .literal,
        range: NSRange(location: location, length: text.length - location)
      )
      guard next.location != NSNotFound else { break }
      location = NSMaxRange(next)
      remaining -= 1
    }
    return location
  }

  private func lineEnd(_ location: Int) -> Int {
    var end = 0
    source.getLineStart(nil, end: nil, contentsEnd: &end, for: NSRange(location: location, length: 0))
    return end
  }

  private func firstText(_ location: Int) -> Int {
    let text = source
    let end = lineEnd(location)
    var index = location
    while index < end, text.character(at: index) == 0x20 || text.character(at: index) == 0x09 {
      index += 1
    }
    return index
  }

  private func caretX(_ location: Int) -> CGFloat {
    guard let manager = textView.layoutManager, let container = textView.textContainer else { return 0 }
    let glyph = manager.glyphIndexForCharacter(at: location)
    if glyph < manager.numberOfGlyphs {
      return manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).minX
    }
    guard glyph > 0 else { return 0 }
    return manager.boundingRect(forGlyphRange: NSRange(location: glyph - 1, length: 1), in: container).maxX
  }

  private func center(_ range: NSRange) {
    textView.scrollRangeToVisible(range)
    guard let manager = textView.layoutManager, let container = textView.textContainer else { return }
    let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
    let rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
    let visible = scroll.contentView.bounds
    let origin = textView.textContainerOrigin
    let y = max(0, rect.midY + origin.y - visible.height / 2)
    let caret = caretX(range.location) + origin.x
    let x = caret < visible.width - DiffMetrics.charWidth * 4 ? 0 : max(0, caret - visible.width / 2)
    scroll.contentView.scroll(to: NSPoint(x: x, y: y))
    scroll.reflectScrolledClipView(scroll.contentView)
  }

  private func visibleRange() -> NSRange {
    guard let manager = textView.layoutManager, let container = textView.textContainer else {
      return NSRange(location: 0, length: 0)
    }
    let origin = textView.textContainerOrigin
    let rect = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
    let glyphs = manager.glyphRange(forBoundingRect: rect, in: container)
    return manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
  }

  private func visibleLines() -> NSRange {
    let text = source
    let visible = visibleRange()
    guard NSMaxRange(visible) <= text.length else { return NSRange(location: 0, length: text.length) }
    return text.lineRange(for: visible)
  }

  func highlightVisible() {
    guard let buffer, !isHiddenOrHasHiddenAncestor else { return }
    if markdown {
      if styler.styleVisible(buffer, visible: { visibleLines() }) {
        gutter.needsDisplay = true
      }
      styler.caretMoved()
      return
    }
    let range = visibleLines()
    for piece in pieces(range) {
      paint(piece, buffer.highlights(start: UInt32(piece.location), length: UInt32(piece.length)))
    }
    if comment != nil, let notify = onHighlighted {
      onHighlighted = nil
      notify()
    }
  }

  private func pieces(_ range: NSRange) -> [NSRange] {
    let limit = Int(textView.visibleRect.maxX / DiffMetrics.charWidth) + 256
    guard range.length > limit else { return [range] }
    let text = source
    var out: [NSRange] = []
    var run: NSRange?
    var location = range.location
    while location < NSMaxRange(range) {
      let line = text.lineRange(for: NSRange(location: location, length: 0))
      location = max(NSMaxRange(line), location + 1)
      guard line.length > limit else {
        run = run.map { NSUnionRange($0, line) } ?? line
        continue
      }
      if let current = run {
        out.append(current)
        run = nil
      }
      out.append(NSRange(location: line.location, length: limit))
    }
    if let run {
      out.append(run)
    }
    return out
  }

  private func paint(_ range: NSRange, _ tokens: [SyntaxToken]) {
    guard let manager = textView.layoutManager else { return }
    let length = source.length
    let clamped = NSIntersectionRange(range, NSRange(location: 0, length: length))
    manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: clamped)
    for token in tokens {
      guard let color = Palette.syntax(token.kind) else { continue }
      let span = NSRange(location: Int(token.range.start), length: Int(token.range.length))
      guard NSMaxRange(span) <= length else { continue }
      manager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: span)
    }
  }

  @objc private func scrolled() {
    highlightVisible()
    gutter.needsDisplay = true
  }

  private func edited(_ range: NSRange, delta: Int) {
    guard let storage = textView.textStorage else { return }
    let inserted = storage.mutableString.substring(with: range)
    let start = range.location
    let length = range.length - delta
    if let buffer {
      _ = buffer.editDeferred(start: UInt32(start), length: UInt32(length), text: inserted)
      generation += 1
      scheduleReparse()
    } else {
      pending.append((start, length, inserted))
    }
    let before = shownLines
    linesChanged()
    let delta = shownLines - before
    let now = CACurrentMediaTime()
    let burst = now - lastEdit < Self.burstGap
    if delta != 0 {
      lastEdit = now
    }
    roll(after: NSMaxRange(range), by: delta, burst: burst)
    scheduleBars()
    onEdited?()
  }

  private func roll(after location: Int, by delta: Int, burst: Bool) {
    guard delta != 0 else { return }
    guard
      !burst,
      abs(delta) <= Self.rollLimit,
      window != nil,
      !isHiddenOrHasHiddenAncestor,
      !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    else {
      gutter.stopRoll()
      return
    }
    let line = line(of: location)
    let visible = textView.visibleRect
    gutter.roll(after: line, by: delta, rows: visible.minY...visible.maxY)
    if EditMetrics.enabled {
      report("gutter-roll line=\(line) delta=\(delta)")
    }
  }

  private static let rollLimit = 300
  private static let burstGap: CFTimeInterval = 0.3

  private func scheduleReparse() {
    guard !reparseScheduled else { return }
    reparseScheduled = true
    Task { [weak self] in
      self?.reparse()
    }
  }

  func textDidChange(_ notification: Notification) {
    if markdown {
      styler.changed()
    }
    reparse()
  }

  private func reparse() {
    guard reparseScheduled else { return }
    reparseScheduled = false
    guard let buffer else { return }
    guard !reparsing else {
      reparseAgain = true
      return
    }
    reparsing = true
    let current = generation
    let visible = visibleLines()
    if markdown {
      restyle(buffer, visible: visible, current: current)
      return
    }
    let ranges = pieces(visible)
    Task { [weak self] in
      let result = await Task.detached(priority: .userInitiated) { () -> [(NSRange, [SyntaxToken])]? in
        guard buffer.reparse() != nil else { return nil }
        return ranges.map { ($0, buffer.highlights(start: UInt32($0.location), length: UInt32($0.length))) }
      }.value
      guard let self else { return }
      reparsing = false
      guard self.buffer === buffer else {
        resumeWaiters()
        return
      }
      if current == generation {
        for (range, tokens) in result ?? [] {
          paint(range, tokens)
        }
        if visibleLines() != visible {
          highlightVisible()
        }
      } else {
        reparseAgain = true
      }
      if reparseAgain {
        reparseAgain = false
        reparseScheduled = true
        reparse()
        return
      }
      resumeWaiters()
    }
  }

  private func restyle(_ buffer: EditBuffer, visible: NSRange, current: Int) {
    Task { [weak self] in
      let result = await Task.detached(priority: .userInitiated) { () -> (dirty: [NSRange], styled: [(NSRange, [MdRun])])? in
        guard let dirty = buffer.reparse() else { return nil }
        var styled: [(NSRange, [MdRun])] = []
        let ranges = dirty.map { NSRange(location: Int($0.start), length: Int($0.length)) }
        for range in ranges {
          let clip = range.length == 0 ? range : NSIntersectionRange(range, visible)
          if range.length == 0 {
            guard NSLocationInRange(range.location, visible) else { continue }
          } else {
            guard clip.length > 0 else { continue }
          }
          let first = buffer.lineStart(line: buffer.lineOf(offset: UInt32(clip.location)))
          let last = buffer.lineOf(offset: UInt32(NSMaxRange(clip) - (clip.length > 0 ? 1 : 0)))
          let end = buffer.lineStart(line: last + 1)
          let piece = NSRange(location: Int(first), length: Int(end - first))
          guard let runs = buffer.markdownRuns(start: first, length: UInt32(piece.length)) else { return nil }
          styled.append((piece, runs))
        }
        return (ranges, styled)
      }.value
      guard let self else { return }
      reparsing = false
      guard self.buffer === buffer else {
        resumeWaiters()
        return
      }
      if current == generation, let result {
        let applying = ContinuousClock.now
        defer {
          if EditMetrics.enabled {
            report(String(format: "md-restyle-apply-ms=%.3f", EditMetrics.ms(since: applying)))
          }
        }
        for range in result.dirty {
          styler.markStale(range)
        }
        buffer.markdownAckDirty()
        for (range, runs) in result.styled {
          styler.apply(range, runs)
        }
        _ = styler.styleVisible(buffer) { visibleLines() }
        gutter.needsDisplay = true
      } else {
        reparseAgain = true
        if EditMetrics.enabled {
          report("md-restyle-dropped generation=\(current)/\(generation)")
        }
      }
      if reparseAgain {
        reparseAgain = false
        reparseScheduled = true
        reparse()
        return
      }
      resumeWaiters()
    }
  }

  private func resumeWaiters() {
    let waiters = appliedWaiters
    appliedWaiters.removeAll()
    for waiter in waiters {
      waiter.resume()
    }
  }

  func highlighted() async {
    guard EditMetrics.enabled else { return }
    while buffer == nil, session != nil {
      try? await Task.sleep(for: .milliseconds(10))
    }
    guard reparsing || reparseScheduled || reparseAgain else { return }
    await withCheckedContinuation { appliedWaiters.append($0) }
  }

  func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
    guard let replacementString else { return true }
    if markdown {
      styler.willChange(affectedCharRange, replacementString)
    }
    let clean = EditFormat.normalizedBreaks(replacementString)
    guard clean != replacementString else { return true }
    textView.insertText(clean, replacementRange: affectedCharRange)
    return false
  }

  func textViewDidChangeSelection(_ notification: Notification) {
    guard markdown else { return }
    styler.caretMoved()
  }

  func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
    if markdown {
      switch commandSelector {
      case #selector(NSResponder.insertNewline(_:)): return styler.newline(buffer)
      case #selector(NSResponder.insertTab(_:)): return styler.indent(back: false, buffer)
      case #selector(NSResponder.insertBacktab(_:)): return styler.indent(back: true, buffer)
      default: break
      }
    }
    guard commandSelector == #selector(NSResponder.cancelOperation(_:)) else { return false }
    if scroll.isFindBarVisible {
      finder(.hideFindInterface)
      return true
    }
    onEscape?()
    return true
  }

  func undoManager(for view: NSTextView) -> UndoManager? {
    session?.history
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    guard item.action == #selector(toggleComment(_:)) else { return true }
    guard let comment, session != nil, textView.isEditable, window?.firstResponder === textView else { return false }
    if case .block = comment {
      return selectedLines().contains { indent($0) < $0.length }
    }
    return true
  }

  private func selectedLines() -> [NSRange] {
    let selection = textView.selectedRange()
    var end = NSMaxRange(selection)
    if selection.length > 0, source.character(at: end - 1) == 0x0A {
      end -= 1
    }
    return lineRanges(NSRange(location: selection.location, length: end - selection.location))
  }

  @objc func toggleComment(_ sender: Any?) {
    guard let comment, session != nil, textView.isEditable, window?.firstResponder === textView else { return }
    let text = source
    let selection = textView.selectedRange()
    let lines = selectedLines()
    let edits = switch comment {
    case .line(let token): lineCommentEdits(lines, token: token)
    case .block(let open, let close): blockCommentEdits(lines, open: open, close: close)
    }
    guard let first = edits.first, let last = edits.last, let storage = textView.textStorage else { return }
    let range = NSRange(location: first.location, length: last.location + last.length - first.location)
    var replacement = ""
    var cursor = range.location
    for edit in edits {
      replacement += text.substring(with: NSRange(location: cursor, length: edit.location - cursor))
      replacement += edit.text
      cursor = edit.location + edit.length
    }
    replacement += text.substring(with: NSRange(location: cursor, length: NSMaxRange(range) - cursor))
    textView.breakUndoCoalescing()
    guard textView.shouldChangeText(in: range, replacementString: replacement) else { return }
    storage.replaceCharacters(in: range, with: replacement)
    textView.didChangeText()
    textView.breakUndoCoalescing()
    textView.undoManager?.setActionName("Toggle Comment")
    func moved(_ location: Int, start: Bool) -> Int {
      var shift = 0
      for edit in edits {
        let added = (edit.text as NSString).length
        if edit.length == 0 {
          if edit.location < location || (edit.location == location && !start) {
            shift += added
          }
        } else if edit.location + edit.length <= location {
          shift += added - edit.length
        } else if edit.location < location {
          shift += edit.location - location
        }
      }
      return location + shift
    }
    guard selection.length > 0 else {
      textView.setSelectedRange(NSRange(location: moved(selection.location, start: false), length: 0))
      return
    }
    let from = moved(selection.location, start: true)
    textView.setSelectedRange(NSRange(location: from, length: moved(NSMaxRange(selection), start: false) - from))
  }

  private func lineRanges(_ range: NSRange) -> [NSRange] {
    let text = source
    let block = text.lineRange(for: range)
    var lines: [NSRange] = []
    var location = block.location
    repeat {
      var next = 0
      var contents = 0
      text.getLineStart(nil, end: &next, contentsEnd: &contents, for: NSRange(location: location, length: 0))
      lines.append(NSRange(location: location, length: contents - location))
      location = next
    } while location < NSMaxRange(block)
    return lines
  }

  private func indent(_ line: NSRange) -> Int {
    firstText(line.location) - line.location
  }

  private func lineCommentEdits(_ lines: [NSRange], token: String) -> [(location: Int, length: Int, text: String)] {
    let text = source
    let size = (token as NSString).length
    let shebang = token == "#" && text.hasPrefix("#!")
    let filled = lines.filter { indent($0) < $0.length && !(shebang && $0.location == 0) }
    let commented = !filled.isEmpty && filled.allSatisfy { line in
      let start = line.location + indent(line)
      return NSMaxRange(line) - start >= size && text.substring(with: NSRange(location: start, length: size)) == token
    }
    guard !commented else {
      return filled.map { line in
        let start = line.location + indent(line)
        let after = start + size
        let space = after < NSMaxRange(line) && text.character(at: after) == 0x20
        return (start, size + (space ? 1 : 0), "")
      }
    }
    let targets = filled.isEmpty ? lines.filter { !(shebang && $0.location == 0) } : filled
    let column = targets.map(indent).min() ?? 0
    return targets.map { ($0.location + column, 0, token + " ") }
  }

  private func blockCommentEdits(_ lines: [NSRange], open: String, close: String) -> [(location: Int, length: Int, text: String)] {
    let text = source
    let filled = lines.filter { indent($0) < $0.length }
    guard let first = filled.first, let last = filled.last else { return [] }
    let start = first.location + indent(first)
    var stop = NSMaxRange(last)
    while stop > start, text.character(at: stop - 1) == 0x20 || text.character(at: stop - 1) == 0x09 {
      stop -= 1
    }
    let body = text.substring(with: NSRange(location: start, length: stop - start))
    let opens = (open as NSString).length
    let closes = (close as NSString).length
    let length = (body as NSString).length
    let firstClose = length >= opens + closes
      ? (body as NSString).range(of: close, range: NSRange(location: opens, length: length - opens)).location
      : NSNotFound
    guard body.hasPrefix(open), firstClose == length - closes else {
      return [(start, 0, open + " "), (stop, 0, " " + close)]
    }
    let head = start + opens < stop - closes && text.character(at: start + opens) == 0x20 ? opens + 1 : opens
    let tail = stop - closes - 1 >= start + head && text.character(at: stop - closes - 1) == 0x20 ? closes + 1 : closes
    return [(start, head, ""), (stop - tail, tail, "")]
  }

  func finder(_ action: NSTextFinder.Action) {
    let item = NSMenuItem()
    item.tag = action.rawValue
    textView.performTextFinderAction(item)
  }

  func type(_ text: String, gapMs: Int) async {
    guard EditMetrics.enabled else { return }
    let keys = text
      .replacingOccurrences(of: "\\n", with: "\n")
      .replacingOccurrences(of: "\\e", with: "\u{5}")
      .replacingOccurrences(of: "\\b", with: "\u{8}")
      .replacingOccurrences(of: "\\h", with: "\u{1}")
      .replacingOccurrences(of: "\\r", with: "\r")
      .replacingOccurrences(of: "\\t", with: "\t")
      .replacingOccurrences(of: "\\u", with: "\u{2}")
    for key in keys {
      if gapMs > 0 {
        try? await Task.sleep(for: .milliseconds(gapMs))
      }
      let start = ContinuousClock.now
      switch key {
      case "\n": textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
      case "\t": textView.doCommand(by: #selector(NSResponder.insertTab(_:)))
      case "\u{2}": textView.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
      case "\u{8}": textView.deleteBackward(nil)
      case "\u{1}": textView.moveToBeginningOfLine(nil)
      case "\u{5}": textView.moveToEndOfLine(nil)
      default: textView.insertText(String(key), replacementRange: textView.selectedRange())
      }
      textView.displayIfNeeded()
      let main = EditMetrics.ms(since: start)
      await highlighted()
      textView.displayIfNeeded()
      if EditMetrics.enabled {
        let kind = key == "\n" ? "enter" : "char"
        report(String(format: "edit-keystroke-ms=%.3f key=%@", main, kind))
        report(String(format: "edit-highlight-ms=%.3f key=%@", EditMetrics.ms(since: start), kind))
      }
    }
    textView.breakUndoCoalescing()
    let event = NSEvent.otherEvent(
      with: .applicationDefined,
      location: .zero,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: 0,
      context: nil,
      subtype: 0,
      data1: 0,
      data2: 0
    )
    if let event {
      NSApp.postEvent(event, atStart: false)
    }
    try? await Task.sleep(for: .milliseconds(20))
  }

  var hasCommentStyle: Bool {
    comment != nil
  }

  func styleDump() -> String {
    guard EditMetrics.enabled, let storage = textView.textStorage else { return "" }
    if let container = textView.textContainer {
      textView.layoutManager?.ensureLayout(forBoundingRect: textView.visibleRect, in: container)
    }
    let text = source
    let visible = visibleLines()
    var out = ""
    var at = visible.location
    var number = line(of: at)
    while at < NSMaxRange(visible), at < text.length {
      let range = text.lineRange(for: NSRange(location: at, length: 0))
      let attributes = storage.attributes(at: range.location, effectiveRange: nil)
      let font = attributes[.font] as? NSFont
      let name = font?.fontName ?? "-"
      let size = font?.pointSize ?? 0
      let code = attributes[.mdCodeBlock] != nil ? 1 : 0
      let stale = attributes[.mdStale] != nil ? 1 : 0
      let quote = attributes[.mdQuote].map { $0 as? Int ?? 1 } ?? 0
      out += "\(number) font=\(name) size=\(size) code=\(code) stale=\(stale) quote=\(quote)\n"
      at = NSMaxRange(range)
      number += 1
    }
    return out
  }

  func tableDump() -> String {
    guard EditMetrics.enabled else { return "" }
    layoutManager.monoDrawn = 0
    layoutManager.counting = true
    textView.setNeedsDisplay(textView.visibleRect)
    textView.displayIfNeeded()
    layoutManager.counting = false
    return layoutManager.tableDump(mono: layoutManager.monoDrawn)
  }

  func burst(_ text: String, gapMs: Int = 0) async {
    guard EditMetrics.enabled else { return }
    await highlighted()
    for key in text.replacingOccurrences(of: "\\n", with: "\n") {
      let start = ContinuousClock.now
      textView.insertText(String(key), replacementRange: textView.selectedRange())
      textView.displayIfNeeded()
      report(String(format: "edit-keystroke-ms=%.3f key=burst", EditMetrics.ms(since: start)))
      if gapMs > 0 {
        try? await Task.sleep(for: .milliseconds(gapMs))
      }
    }
    await highlighted()
  }

  func clickTask(line: Int, link: Bool = false) -> Bool {
    guard EditMetrics.enabled, let window, let storage = textView.textStorage,
          let manager = textView.layoutManager, let container = textView.textContainer
    else { return false }
    let start = offset(ofLine: line)
    let range = source.lineRange(for: NSRange(location: start, length: 0))
    var task: NSRange?
    storage.enumerateAttribute(link ? .mdLink : .mdTask, in: range) { value, found, stop in
      guard value != nil else { return }
      task = found
      stop.pointee = true
    }
    guard let task else { return false }
    let before = source.substring(with: task)
    let glyphs = manager.glyphRange(forCharacterRange: task, actualCharacterRange: nil)
    let rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
    let origin = textView.textContainerOrigin
    let point = textView.convert(NSPoint(x: rect.midX + origin.x, y: rect.midY + origin.y), to: nil)
    for type in [NSEvent.EventType.leftMouseUp, .leftMouseDown] {
      let event = NSEvent.mouseEvent(
        with: type,
        location: point,
        modifierFlags: link ? .command : [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: 1
      )
      guard let event else { return false }
      if type == .leftMouseUp {
        NSApp.postEvent(event, atStart: false)
      } else {
        textView.mouseDown(with: event)
      }
    }
    return source.substring(with: task) != before
  }

  func typeFind(_ text: String) -> Bool {
    guard EditMetrics.enabled, scroll.isFindBarVisible, let field = findField, let window,
          window.makeFirstResponder(field), let editor = field.currentEditor()
    else { return false }
    editor.selectAll(nil)
    editor.insertText(text)
    return true
  }

  func clickCell(row: Int, column: Int, command: Bool, end: Bool) -> Bool {
    guard EditMetrics.enabled, let window, let container = textView.textContainer,
          let center = layoutManager.cellCenter(row: row, column: column, end: end, in: container)
    else { return false }
    let origin = textView.textContainerOrigin
    let point = textView.convert(NSPoint(x: center.x + origin.x, y: center.y + origin.y), to: nil)
    guard let event = NSEvent.mouseEvent(
      with: .leftMouseDown,
      location: point,
      modifierFlags: command ? .command : [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1
    ) else { return false }
    textView.mouseDown(with: event)
    return true
  }

  func highlightsAreFresh() async -> Bool {
    guard EditMetrics.enabled else { return false }
    await highlighted()
    guard let buffer, let session, let manager = textView.layoutManager else { return false }
    let text = textView.string
    guard buffer.text() == text else { return false }
    let range = visibleLines()
    let tokens = EditBuffer(path: session.path, text: text).highlights(start: UInt32(range.location), length: UInt32(range.length))
    guard buffer.highlights(start: UInt32(range.location), length: UInt32(range.length)) == tokens else { return false }
    var expected = [NSColor?](repeating: nil, count: range.length)
    for token in tokens {
      guard let color = Palette.syntax(token.kind) else { continue }
      let start = Int(token.range.start) - range.location
      for index in max(0, start)..<min(range.length, start + Int(token.range.length)) {
        expected[index] = color
      }
    }
    for index in 0..<range.length {
      let applied = manager.temporaryAttribute(.foregroundColor, atCharacterIndex: range.location + index, effectiveRange: nil)
      guard (applied as? NSColor) === expected[index] else {
        report("edit-highlight-mismatch at=\(range.location + index)")
        return false
      }
    }
    return true
  }
}

@MainActor
final class EditorGutter: NSView {
  struct Roll {
    let line: Int
    let delta: Int
    let progress: CGFloat
    let rows: ClosedRange<CGFloat>
  }

  weak var editor: FileEditorView?
  static let barWidth: CGFloat = 3
  static let barGap: CGFloat = 12
  private static let duration: CFTimeInterval = 0.18
  private var rollLine = 0
  private var rollDelta = 0
  private var rollStart: CFTimeInterval = 0
  private var rollRows: ClosedRange<CGFloat> = 0...0
  private var link: CADisplayLink?

  var current: Roll? {
    guard link != nil else { return nil }
    let t = max(0, (CACurrentMediaTime() - rollStart) / Self.duration)
    guard t < 1 else { return nil }
    let eased = 1 - pow(1 - t, 3)
    return Roll(line: rollLine, delta: rollDelta, progress: CGFloat(eased), rows: rollRows)
  }

  func roll(after line: Int, by delta: Int, rows: ClosedRange<CGFloat>) {
    rollLine = line
    rollDelta = delta
    rollRows = rows
    rollStart = CACurrentMediaTime()
    if link == nil {
      let next = displayLink(target: self, selector: #selector(tick))
      next.add(to: .main, forMode: .common)
      link = next
    }
    needsDisplay = true
  }

  func stopRoll() {
    guard let link else { return }
    link.invalidate()
    self.link = nil
    needsDisplay = true
  }

  @objc private func tick(_ sender: CADisplayLink) {
    needsDisplay = true
    guard CACurrentMediaTime() - rollStart >= Self.duration else { return }
    stopRoll()
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    super.viewWillMove(toWindow: newWindow)
    if newWindow == nil {
      stopRoll()
    }
  }

  static func width(lines: Int) -> CGFloat {
    let digits = max(3, String(lines).count)
    return ceil(CGFloat(digits) * DiffMetrics.numberCharWidth) + 14 + barGap
  }

  init(idPrefix: String) {
    super.init(frame: .zero)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("\(idPrefix).editorGutter")
    setAccessibilityLabel("Line numbers")
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var isFlipped: Bool {
    true
  }

  override func draw(_ dirtyRect: NSRect) {
    Theme.card.setFill()
    dirtyRect.fill()
    editor?.drawGutter(in: self)
  }
}

@MainActor
final class EditorTextView: NSTextView {
  var onMouseDown: ((NSEvent) -> Bool)?

  override func mouseDown(with event: NSEvent) {
    if onMouseDown?(event) == true {
      return
    }
    super.mouseDown(with: event)
  }

  override func performTextFinderAction(_ sender: Any?) {
    let show = (sender as? NSValidatedUserInterfaceItem)?.tag == NSTextFinder.Action.showFindInterface.rawValue
    let range = selectedRange()
    guard show, range.length > 0, !(string as NSString).substring(with: range).contains("\n") else {
      super.performTextFinderAction(sender)
      return
    }
    let item = NSMenuItem()
    item.tag = NSTextFinder.Action.setSearchString.rawValue
    super.performTextFinderAction(item)
    super.performTextFinderAction(sender)
  }
}

import AppKit

@MainActor
final class DiffPaneController: NSViewController {
  let header = DiffHeader()
  private let hair = HairView()
  let table = DiffTableView()
  var changes: ChangesModel? {
    didSet {
      header.inChanges = changes != nil
      header.onSave = { [weak changes] in
        Task {
          await changes?.save()
        }
      }
      header.onEdit = { [weak changes] in changes?.toggleEdit() }
      table.onDoubleClick = { [weak changes] line in changes?.beginEdit(line: line) }
      changes?.onRefused = { [weak header] in header?.flashReadOnlyNote() }
      changes?.onWrite = { [weak self] in self?.editor?.textView.breakUndoCoalescing() }
      changes?.editorWindow = { [weak self] in self?.view.window ?? NSApp.mainWindow ?? NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible) }
      changes?.caretLine = { [weak self] in
        guard let editor = self?.editor, editor.session != nil else { return nil }
        return editor.caretLine
      }
      changes?.visibleLine = { [weak table] in table?.topLineNumber().map(Int.init) }
      EditSteps.pane = self
    }
  }
  private static let live = NSHashTable<DiffPaneController>.weakObjects()

  static var active: DiffPaneController? {
    live.allObjects.first { pane in
      pane.isViewLoaded && pane.view.window != nil && !pane.view.isHiddenOrHasHiddenAncestor && !pane.table.isHidden
    }
  }

  private let message = DiffMessageView()
  private let blank = NSView()
  private(set) var editor: FileEditorView?
  private(set) var editRevision = -1
  private var reveal: (line: Int, after: UUID?)?

  override func loadView() {
    let root = NSView()
    root.setAccessibilityElement(true)
    root.setAccessibilityRole(.group)
    for view in [header, hair, blank, table, message] {
      view.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(view)
    }
    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: root.topAnchor),
      header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      header.heightAnchor.constraint(equalToConstant: DiffHeader.height),
      hair.topAnchor.constraint(equalTo: header.bottomAnchor),
      hair.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      hair.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      hair.heightAnchor.constraint(equalToConstant: Metrics.cardBorder)
    ])
    for view in [blank, table, message] {
      NSLayoutConstraint.activate([
        view.topAnchor.constraint(equalTo: hair.bottomAnchor),
        view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
        view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        view.bottomAnchor.constraint(equalTo: root.bottomAnchor)
      ])
    }
    table.isHidden = true
    message.isHidden = true
    view = root
    Self.live.add(self)
    header.onPrevChange = { [weak self] in self?.goChange(.prev) }
    header.onNextChange = { [weak self] in self?.goChange(.next) }
    table.nav.onChange = { [weak self] in self?.syncNav() }
    table.onCleanState = { [weak self] in
      guard let self else { return }
      header.cleanState = table.cleanState
    }
  }

  var cleanActive: Bool {
    table.cleanActive
  }

  var cleanAvailable: Bool {
    !header.cleanFile.isHidden && (header.cleanFile.isEnabled || table.cleanState == .failed)
  }

  var cleanChecked: Bool {
    table.cleanActive || table.cleanState == .failed
  }

  var navState: DiffChangeState {
    table.nav.state
  }

  @discardableResult
  func goChange(_ direction: DiffChangeNav.Direction) -> Bool {
    table.nav.go(direction)
  }

  private func syncNav() {
    guard !table.isHidden else {
      header.showNav(nil)
      return
    }
    header.showNav(table.nav.state)
  }

  func show(
    file: (any FileItem)?,
    path: String?,
    diff: DiffDocument?,
    error: String?,
    dirty: Bool = false,
    saving: Bool = false,
    editing: EditSession? = nil,
    annotations: DiffAnnotations = .empty,
    onShown: @escaping @MainActor () -> Void
  ) {
    _ = self.view
    header.show(file: file, path: path, diff: diff, dirty: dirty, saving: saving, editing: editing != nil)
    if let editing {
      showEditor(editing)
      header.showNav(nil)
      table.nav.refresh()
      return
    }
    hideEditor()
    defer {
      table.nav.refresh()
      syncNav()
    }
    let text: String? = if let error {
      error
    } else if let diff, diff.tooLarge {
      "The diff is too large to be displayed."
    } else if let diff, diff.isBinary {
      "This binary file has changed."
    } else if let diff, diff.rows.isEmpty {
      file?.renamed == true ? "The file was renamed but not changed" : "No content changes found"
    } else {
      nil
    }
    if let text {
      message.show(text, failed: error != nil)
    }
    message.isHidden = text == nil
    let showTable = text == nil && diff != nil
    table.isHidden = !showTable
    blank.isHidden = text != nil || showTable
    header.hasFileOptions = showTable
    if showTable, let diff {
      table.show(diff, onShown: onShown)
      table.setAnnotations(annotations)
      if let reveal, reveal.after != diff.id {
        self.reveal = nil
        table.reveal(line: reveal.line)
      }
    }
  }

  private func showEditor(_ session: EditSession) {
    let editor = editor ?? makeEditor()
    table.isHidden = true
    message.isHidden = true
    blank.isHidden = true
    header.hasFileOptions = false
    editor.isHidden = false
    guard let changes, changes.editRevision != editRevision else { return }
    editRevision = changes.editRevision
    editor.attach(session, line: changes.takeEditLine(), started: changes.editStart)
  }

  private func hideEditor() {
    guard let editor, !editor.isHidden else { return }
    editor.detach()
    editor.isHidden = true
    editRevision = -1
    if let line = changes?.takeEditLine() {
      reveal = (line, table.document?.id)
    }
  }

  private func makeEditor() -> FileEditorView {
    let editor = FileEditorView()
    editor.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(editor)
    NSLayoutConstraint.activate([
      editor.topAnchor.constraint(equalTo: hair.bottomAnchor),
      editor.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      editor.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      editor.bottomAnchor.constraint(equalTo: view.bottomAnchor)
    ])
    editor.onEscape = { [weak self] in self?.changes?.endEdit() }
    editor.onEdited = { [weak self] in self?.changes?.editChanged() }
    editor.loadBase = { [weak self] path in await self?.changes?.headText(path: path) }
    self.editor = editor
    view.layoutSubtreeIfNeeded()
    return editor
  }

  func gutterDrag(from first: Int, to last: Int) -> Bool {
    guard
      EditMetrics.enabled,
      let from = table.row(forLine: first),
      let to = table.row(forLine: last),
      let window = view.window
    else { return false }
    let list = table.table
    list.scrollRowToVisible(from)
    list.layoutSubtreeIfNeeded()
    let point = { (row: Int) in
      let rect = list.rect(ofRow: row)
      return list.convert(NSPoint(x: 10, y: rect.midY), to: nil)
    }
    let event = { (type: NSEvent.EventType, row: Int) in
      NSEvent.mouseEvent(
        with: type,
        location: point(row),
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: type == .leftMouseUp ? 0 : 1
      )
    }
    guard
      let down = event(.leftMouseDown, from),
      let drag = event(.leftMouseDragged, to),
      let up = event(.leftMouseUp, to)
    else { return false }
    NSApp.postEvent(down, atStart: false)
    NSApp.postEvent(drag, atStart: false)
    NSApp.postEvent(up, atStart: false)
    return true
  }

  func textGesture(from: (line: Int, col: Int), to: (line: Int, col: Int)?, clicks: Int) -> Bool {
    guard
      EditMetrics.enabled,
      let first = table.row(forLine: from.line),
      let last = to.map({ table.row(forLine: $0.line) }) ?? first,
      let window = view.window
    else { return false }
    let list = table.table
    list.scrollRowToVisible(first)
    list.layoutSubtreeIfNeeded()
    let digits = table.document?.digits ?? 3
    let diff = table
    let point = { (row: Int, col: Int) in
      let rect = list.rect(ofRow: row)
      let offset = diff.document.map { diff.text(row, $0.rows[row]).layout.x(col) } ?? 0
      return list.convert(NSPoint(x: DiffMetrics.textX(digits, clean: diff.document?.clean == true) + offset, y: rect.midY), to: nil)
    }
    let event = { (type: NSEvent.EventType, at: NSPoint, count: Int) in
      NSEvent.mouseEvent(
        with: type,
        location: at,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: count,
        pressure: type == .leftMouseUp ? 0 : 1
      )
    }
    let start = point(first, from.col)
    let end = to.map { point(last, $0.col) } ?? start
    var events: [NSEvent?] = []
    for count in 1..<clicks {
      events.append(event(.leftMouseDown, start, count))
      events.append(event(.leftMouseUp, start, count))
    }
    events.append(event(.leftMouseDown, start, clicks))
    if to != nil {
      events.append(event(.leftMouseDragged, end, clicks))
    }
    events.append(event(.leftMouseUp, to == nil ? start : end, clicks))
    guard !events.contains(where: { $0 == nil }) else { return false }
    for next in events.compactMap({ $0 }) {
      NSApp.postEvent(next, atStart: false)
    }
    return true
  }

  func doubleClick(line: Int) -> Bool {
    guard EditMetrics.enabled, let row = table.row(forLine: line), let window = view.window else { return false }
    let list = table.table
    list.scrollRowToVisible(row)
    list.layoutSubtreeIfNeeded()
    let rect = list.rect(ofRow: row)
    let point = list.convert(NSPoint(x: rect.minX + 160, y: rect.midY), to: nil)
    for clicks in 1...2 {
      let event = { (type: NSEvent.EventType) in
        NSEvent.mouseEvent(
          with: type,
          location: point,
          modifierFlags: [.option],
          timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: window.windowNumber,
          context: nil,
          eventNumber: 0,
          clickCount: clicks,
          pressure: type == .leftMouseDown ? 1 : 0
        )
      }
      guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return false }
      NSApp.postEvent(down, atStart: false)
      NSApp.postEvent(up, atStart: false)
    }
    return true
  }
}

@MainActor
enum DiffOptions {
  static let key = "diffFullFile"
  static let cleanKey = "diffCleanFile"
  static let changed = Notification.Name("diffFileModeChanged")

  private static let launched: Void = {
    if LaunchArgs.current.fullFile {
      defaults.set(true, forKey: key)
    }
    if LaunchArgs.current.cleanFile {
      defaults.set(true, forKey: cleanKey)
    }
  }()

  static var fullFile: Bool {
    get {
      _ = launched
      return defaults.bool(forKey: key)
    }
    set {
      defaults.set(newValue, forKey: key)
      NotificationCenter.default.post(name: changed, object: nil)
    }
  }

  static var cleanFile: Bool {
    get {
      _ = launched
      return defaults.bool(forKey: cleanKey)
    }
    set {
      defaults.set(newValue, forKey: cleanKey)
      NotificationCenter.default.post(name: changed, object: nil)
    }
  }
}

@MainActor
enum DiffMetrics {
  static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
  static let numberFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
  static let lineHeight: CGFloat = 20
  static let hunkHeight: CGFloat = 28
  static let bothHeight: CGFloat = 28
  static let signWidth: CGFloat = 18
  static let wordRadius: CGFloat = 3
  static let charWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
  static let numberCharWidth = ("0" as NSString).size(withAttributes: [.font: numberFont]).width
  static let fontHeight = ceil(font.ascender - font.descender)
  static let numberHeight = ceil(numberFont.ascender - numberFont.descender)

  static let cleanPad: CGFloat = 10

  static func oldWidth(_ digits: Int, clean: Bool) -> CGFloat {
    clean ? 0 : max(44, ceil(CGFloat(digits) * numberCharWidth) + 20)
  }

  static func newWidth(_ digits: Int) -> CGFloat {
    max(40, ceil(CGFloat(digits) * numberCharWidth) + 16)
  }

  static func gutterWidth(_ digits: Int, clean: Bool) -> CGFloat {
    oldWidth(digits, clean: clean) + newWidth(digits)
  }

  static func textX(_ digits: Int, clean: Bool) -> CGFloat {
    gutterWidth(digits, clean: clean) + (clean ? cleanPad : signWidth)
  }

  static func width(_ doc: DiffDocument) -> CGFloat {
    ceil(textX(doc.digits, clean: doc.clean) + CGFloat(doc.columns) * charWidth + 16)
  }

  static func height(_ row: DiffDocument.Row) -> CGFloat {
    switch row {
    case .hunk(_, .both, _): bothHeight
    case .hunk: hunkHeight
    case .line: lineHeight
    case .editor: ReviewMetrics.editorHeight
    case .thread(let draft): ReviewMetrics.threadHeight(draft)
    case .remote(let item): ReviewMetrics.remoteHeight(item)
    case .reply: ReviewMetrics.replyHeight
    case .finding(let item): ReviewMetrics.findingHeight(item)
    }
  }

  static let noNewlineAttributes: [NSAttributedString.Key: Any] = [
    .font: NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask),
    .foregroundColor: Palette.noNewlineText,
  ]

  static let noNewlineLabel = " No newline at end of file" as NSString

  static let noNewlineWidth = ceil(4 + 16 + noNewlineLabel.size(withAttributes: noNewlineAttributes).width)

  static let paragraph: NSParagraphStyle = {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byClipping
    style.tabStops = []
    style.defaultTabInterval = charWidth * 4
    return style
  }()
}

final class DiffTable: NSTableView {
  weak var owner: DiffTableView?

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      NotificationCenter.default.removeObserver(self, name: name, object: nil)
      if let window {
        NotificationCenter.default.addObserver(self, selector: #selector(keyChanged), name: name, object: window)
      }
    }
  }

  @objc private func keyChanged(_ notification: Notification) {
    owner?.redrawText()
  }

  override func becomeFirstResponder() -> Bool {
    let result = super.becomeFirstResponder()
    owner?.redrawText()
    return result
  }

  override func resignFirstResponder() -> Bool {
    let result = super.resignFirstResponder()
    owner?.redrawText()
    return result
  }

  override func mouseDown(with event: NSEvent) {
    guard let owner else { return }
    owner.textDown(event)
    guard owner.selecting, let window else { return }
    NSEvent.startPeriodicEvents(afterDelay: 0.05, withPeriod: 0.05)
    defer {
      NSEvent.stopPeriodicEvents()
    }
    let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp, .periodic]
    while let next = window.nextEvent(matching: mask, until: .distantFuture, inMode: .eventTracking, dequeue: true) {
      switch next.type {
      case .leftMouseUp:
        owner.textUp(next)
        return
      case .leftMouseDragged:
        owner.textDragged(next)
        autoscroll(with: next)
      default:
        guard
          NSEvent.pressedMouseButtons & 1 != 0,
          let held = NSEvent.mouseEvent(
            with: .leftMouseDragged,
            location: window.mouseLocationOutsideOfEventStream,
            modifierFlags: [],
            timestamp: next.timestamp,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
          )
        else { continue }
        owner.textDragged(held)
        autoscroll(with: held)
      }
    }
  }

  @objc func copy(_ sender: Any?) {
    owner?.copySelection()
  }

  override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
    if item.action == #selector(copy(_:)) {
      return owner?.hasTextSelection ?? false
    }
    return super.validateUserInterfaceItem(item)
  }
}

struct DiffPosition: Equatable {
  let row: Int
  let col: Int

  static func < (a: DiffPosition, b: DiffPosition) -> Bool {
    (a.row, a.col) < (b.row, b.col)
  }
}

final class DiffTableView: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
  static var board = NSPasteboard.general
  let table = DiffTable()
  private(set) lazy var nav = DiffChangeNav(self)
  var document: DiffDocument? {
    didSet {
      nav.invalidate()
      if EditMetrics.enabled {
        var added = 0
        var removed = 0
        var words = 0
        for row in document?.rows ?? [] {
          guard case .line(let line) = row else { continue }
          switch line.kind {
          case .added: added += 1
          case .removed: removed += 1
          case .context: break
          }
          words += line.highlights.isEmpty ? 0 : 1
        }
        report("diff-doc clean=\(document?.clean == true ? 1 : 0) rows=\(document?.rows.count ?? 0) changed=\(added + removed) added=\(added) removed=\(removed) words=\(words)")
      }
    }
  }
  var onCleanState: (() -> Void)?
  private(set) var cleanState = CleanState.off {
    didSet {
      guard cleanState != oldValue else { return }
      onCleanState?()
    }
  }
  var onDoubleClick: ((Int) -> Void)?
  var review: ReviewActions?
  private(set) var annotations = DiffAnnotations.empty
  private var drag: (anchor: Int, current: Int)?
  private var textAnchor: DiffPosition?
  private var textHead: DiffPosition?
  private(set) var selecting = false
  private var textUnit = 1
  private var anchorStart: DiffPosition?
  private var anchorEnd: DiffPosition?
  private var annotatedWidth: CGFloat = 0
  private var base: DiffDocument?
  var cache: [Int: DiffText] = [:]
  var task: Task<Void, Never>?
  private var autoExpanded = false
  private var busy = false
  private var wasClean = false
  private var appliedFull = false

  enum CleanState {
    case off
    case loading
    case on
    case failed
  }

  var cleanActive: Bool {
    cleanState == .loading || cleanState == .on
  }

  init() {
    super.init(frame: .zero)
    table.headerView = nil
    table.style = .plain
    table.rowHeight = DiffMetrics.lineHeight
    table.intercellSpacing = .zero
    table.usesAutomaticRowHeights = false
    table.selectionHighlightStyle = .none
    table.gridStyleMask = []
    table.backgroundColor = Theme.card
    table.columnAutoresizingStyle = .noColumnAutoresizing
    table.allowsColumnResizing = false
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("line"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.dataSource = self
    table.delegate = self
    table.setAccessibilityIdentifier("diff.view")
    table.owner = self
    documentView = table
    NotificationCenter.default.addObserver(self, selector: #selector(fileModeChanged), name: DiffOptions.changed, object: nil)
    postsFrameChangedNotifications = true
    NotificationCenter.default.addObserver(self, selector: #selector(widthChanged), name: NSView.frameDidChangeNotification, object: self)
    contentView.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: contentView)
    hasVerticalScroller = true
    hasHorizontalScroller = true
    autohidesScrollers = true
    drawsBackground = true
    backgroundColor = Theme.card
  }

  required init?(coder: NSCoder) {
    nil
  }

  func show(_ next: DiffDocument, onShown: @escaping @MainActor () -> Void) {
    guard document?.id != next.id, base?.id != next.id else { return }
    let samePlace = document?.path == next.path && document?.commitId == next.commitId
    let clean = DiffOptions.cleanFile && next.canClean && review == nil
    let keep = clean && samePlace && document?.clean == true
    let anchor = keep ? topLineNumber() : nil
    wasClean = clean
    appliedFull = DiffOptions.fullFile
    cleanState = clean ? .loading : .off
    task?.cancel()
    task = nil
    base = next
    if !keep {
      document = clean ? nil : next
    }
    annotations = .empty
    clearTextSelection()
    cache.removeAll()
    resize()
    table.reloadData()
    if !samePlace {
      table.scroll(.zero)
    }
    if clean || DiffOptions.fullFile {
      fillFull(anchor: anchor, clean: clean)
    } else {
      autoExpand()
    }
    onShown()
    guard EditSteps.waiting else { return }
    let pending = task
    Task {
      await pending?.value
      table.layoutSubtreeIfNeeded()
      EditSteps.tableSettled()
    }
  }

  @objc private func scrolled() {
    nav.refresh()
  }

  @objc private func fileModeChanged() {
    guard let base else { return }
    let clean = DiffOptions.cleanFile && base.canClean && review == nil
    let full = DiffOptions.fullFile
    guard clean != wasClean || full != appliedFull || cleanState == .failed else { return }
    task?.cancel()
    task = nil
    let anchor = topLineNumber()
    let left = wasClean && !clean
    wasClean = clean
    appliedFull = full
    cleanState = clean ? .loading : .off
    if clean {
      fillFull(anchor: anchor, clean: true)
      return
    }
    if DiffOptions.fullFile {
      fillFull(anchor: left ? anchor : nil, clean: false)
      return
    }
    document = base
    clearTextSelection()
    cache.removeAll()
    resize()
    table.reloadData()
    scrollToLine(anchor)
    autoExpanded = false
    autoExpand()
  }

  private func edit(row: Int) {
    guard let document, document.rows.indices.contains(row), let line = line(at: row, in: document) else { return }
    onDoubleClick?(line)
  }

  private func line(at row: Int, in document: DiffDocument) -> Int? {
    func newNo(_ index: Int) -> Int? {
      guard case .line(let line) = document.rows[index], let number = line.newNo else { return nil }
      return Int(number)
    }
    guard case .line = document.rows[row] else { return nil }
    if let number = newNo(row) {
      return number
    }
    for index in row..<document.rows.count {
      if case .hunk = document.rows[index] {
        break
      }
      if let number = newNo(index) {
        return number
      }
    }
    for index in stride(from: row, through: 0, by: -1) {
      if let number = newNo(index) {
        return number + 1
      }
    }
    return 1
  }

  func row(forLine number: Int) -> Int? {
    document?.rows.firstIndex { row in
      guard case .line(let line) = row else { return false }
      return line.newNo == UInt32(number)
    }
  }

  func reveal(line number: Int) {
    let pending = task
    Task {
      await pending?.value
      guard let document else { return }
      let row = document.rows.firstIndex { row in
        guard case .line(let line) = row, let newNo = line.newNo else { return false }
        return newNo >= number
      }
      guard let row else { return }
      let y = table.rect(ofRow: row).midY - contentView.bounds.height / 2
      contentView.scroll(to: NSPoint(x: 0, y: max(0, y)))
      reflectScrolledClipView(contentView)
      if EditMetrics.enabled {
        report("diff-reveal line=\(number) top=\(topLineNumber().map(String.init) ?? "-")")
      }
    }
  }

  func topLineNumber() -> UInt32? {
    guard let document else { return nil }
    let visible = table.rows(in: table.visibleRect)
    for index in visible.location..<min(document.rows.count, NSMaxRange(visible)) {
      if case .line(let line) = document.rows[index], let number = line.newNo {
        return number
      }
    }
    return nil
  }

  private func scrollToLine(_ number: UInt32?) {
    guard let document, let number else {
      table.scroll(.zero)
      return
    }
    let row = document.rows.firstIndex { row in
      guard case .line(let line) = row, let newNo = line.newNo else { return false }
      return newNo >= number
    }
    guard let row else {
      table.scroll(.zero)
      return
    }
    contentView.scroll(to: NSPoint(x: 0, y: table.rect(ofRow: row).minY))
    reflectScrolledClipView(contentView)
  }

  private func fallBack() {
    cleanState = .failed
    if document == nil || document?.clean == true {
      document = base
      clearTextSelection()
      cache.removeAll()
      resize()
      table.reloadData()
    }
    if DiffOptions.fullFile {
      fillFull(anchor: nil, clean: false)
    } else {
      autoExpanded = false
      autoExpand()
    }
  }

  private func fillFull(anchor: UInt32?, clean: Bool) {
    guard let current = base, current.canFill, let source = current.source else {
      if clean {
        fallBack()
      }
      return
    }
    let id = current.id
    let start = ContinuousClock.now
    let fails = clean && LaunchArgs.current.failCleanFill
    task = Task {
      let lines = await Task.detached {
        fails ? nil : try? source.repo.fileLines(id: source.rev, path: source.path, side: .new, start: 1, count: UInt32.max)
      }.value
      guard !Task.isCancelled, var next = self.base, next.id == id else { return }
      if let lines {
        next.fill(lines: lines.lines, total: lines.total, clean: clean)
      }
      guard let lines, next.isFull else {
        if clean {
          fallBack()
        }
        return
      }
      let target = next.rows.firstIndex { row in
        guard case .line(let line) = row else { return false }
        return line.kind != .context
      }
      document = next
      cleanState = clean ? .on : .off
      clearTextSelection()
      cache.removeAll()
      resize()
      table.reloadData()
      if let anchor {
        scrollToLine(anchor)
      } else if !clean, let target {
        let y = table.rect(ofRow: max(0, target - 3)).minY
        contentView.scroll(to: NSPoint(x: 0, y: y))
        reflectScrolledClipView(contentView)
      }
      report("diff-full-ms=\(Timing.ms(since: start)) lines=\(lines.lines.count)")
    }
  }

  func resize() {
    guard let document, let column = table.tableColumns.first else { return }
    var width = DiffMetrics.width(document)
    for (index, row) in document.rows.enumerated() {
      guard case .line(let line) = row, line.noNewline else { continue }
      let text = text(index, row)
      width = max(width, ceil(DiffMetrics.textX(document.digits, clean: document.clean) + text.width + DiffMetrics.noNewlineWidth + 16))
    }
    column.minWidth = width
    fit()
  }

  private func fit() {
    guard let column = table.tableColumns.first else { return }
    let width = max(column.minWidth, contentSize.width)
    if column.width != width {
      column.width = width
    }
    var cells = 0
    table.enumerateAvailableRowViews { rowView, _ in
      guard let cell = rowView.view(atColumn: 0) as? NSView else { return }
      if cell.frame.width != width {
        cell.setFrameSize(NSSize(width: width, height: cell.frame.height))
      }
      cells = Int(cell.frame.width)
    }
    if EditMetrics.enabled {
      report("diff-width need=\(Int(column.minWidth)) column=\(Int(column.width)) table=\(Int(table.frame.width)) visible=\(Int(contentSize.width)) cells=\(cells)")
    }
  }

  func press(_ button: ExpandButton) {
    let row = table.row(for: button)
    guard row >= 0 else { return }
    task = Task {
      await expand(row, button.direction)
    }
  }

  func autoExpand() {
    let count = LaunchArgs.current.expand
    guard count > 0, !autoExpanded else { return }
    autoExpanded = true
    task = Task {
      for _ in 0..<count {
        guard let document, let row = document.rows.firstIndex(where: Self.expandable) else { return }
        guard case .hunk(_, let expansion, _) = document.rows[row] else { return }
        await expand(row, expansion == .down ? .down : .up)
        guard !Task.isCancelled else { return }
      }
    }
  }

  private static func expandable(_ row: DiffDocument.Row) -> Bool {
    guard case .hunk(_, let expansion, _) = row else { return false }
    return expansion != .none
  }

  private func expand(_ row: Int, _ direction: DiffDocument.Direction) async {
    guard !busy, let document, let source = document.source, document.rows.indices.contains(row) else { return }
    guard case .hunk(_, let expansion, let index) = document.rows[row] else { return }
    let target: (Int, DiffDocument.Direction)? = switch expansion {
    case .none: nil
    case .up, .short: (index, .up)
    case .down: (index, .down)
    case .both: direction == .down ? (index - 1, .down) : (index, .up)
    }
    guard let target, let request = document.request(target.0, target.1) else { return }
    let start = ContinuousClock.now
    busy = true
    defer {
      busy = false
    }
    let lines = await Task.detached {
      try? source.repo.fileLines(id: source.rev, path: source.path, side: .new, start: UInt32(request.start), count: UInt32(request.count))
    }.value
    guard !Task.isCancelled, let lines, var next = self.document, next.id == document.id else { return }
    next.expand(request, lines: lines.lines, total: lines.total)
    apply(next, anchor: row)
    report("diff-expand-ms=\(Timing.ms(since: start)) lines=\(lines.lines.count)")
  }

  private func apply(_ next: DiffDocument, anchor: Int) {
    guard let old = document else { return }
    let clip = table.enclosingScrollView?.contentView
    let offset = table.rect(ofRow: anchor).minY - (clip?.bounds.minY ?? 0)
    let a = old.rows
    let b = next.rows
    var prefix = 0
    while prefix < a.count, prefix < b.count, Self.same(a[prefix], b[prefix]) {
      prefix += 1
    }
    var suffix = 0
    while suffix < a.count - prefix, suffix < b.count - prefix, Self.same(a[a.count - 1 - suffix], b[b.count - 1 - suffix]) {
      suffix += 1
    }
    let delta = b.count - a.count
    var changed = IndexSet()
    for i in 0..<prefix where Self.differs(a[i], b[i]) {
      changed.insert(i)
    }
    for i in (a.count - suffix)..<a.count where Self.differs(a[i], b[i + delta]) {
      changed.insert(i + delta)
    }
    let mapped = anchor < prefix ? anchor : anchor >= a.count - suffix ? anchor + delta : prefix
    document = next
    clearTextSelection()
    cache.removeAll()
    table.beginUpdates()
    table.removeRows(at: IndexSet(prefix..<(a.count - suffix)), withAnimation: [])
    table.insertRows(at: IndexSet(prefix..<(b.count - suffix)), withAnimation: [])
    table.endUpdates()
    if !changed.isEmpty {
      table.noteHeightOfRows(withIndexesChanged: changed)
      table.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integer: 0))
    }
    if old.digits != next.digits {
      table.reloadData()
    }
    resize()
    guard let clip, let scroll = table.enclosingScrollView else { return }
    let y = table.rect(ofRow: min(mapped, b.count - 1)).minY - offset
    let bounds = clip.constrainBoundsRect(NSRect(origin: NSPoint(x: clip.bounds.minX, y: y), size: clip.bounds.size))
    clip.scroll(to: bounds.origin)
    scroll.reflectScrolledClipView(clip)
  }

  private static func same(_ a: DiffDocument.Row, _ b: DiffDocument.Row) -> Bool {
    switch (a, b) {
    case (.hunk, .hunk):
      true
    case (.line(let x), .line(let y)):
      x.kind == y.kind && x.oldNo == y.oldNo && x.newNo == y.newNo
    case (.editor(let x), .editor(let y)):
      x == y
    case (.thread(let x), .thread(let y)):
      x == y
    case (.remote(let x), .remote(let y)):
      x == y
    case (.reply(let x), .reply(let y)):
      x == y
    case (.finding(let x), .finding(let y)):
      x == y
    default:
      false
    }
  }

  private static func differs(_ a: DiffDocument.Row, _ b: DiffDocument.Row) -> Bool {
    guard case .hunk(let x, let e, _) = a, case .hunk(let y, let f, _) = b else { return false }
    return x != y || e != f
  }

  private func cardWidth(_ document: DiffDocument) -> CGFloat {
    ReviewMetrics.width(visible: contentSize.width, inset: DiffMetrics.gutterWidth(document.digits, clean: document.clean) + 8)
  }

  @objc private func widthChanged() {
    fit()
    guard let document, !annotations.isEmpty else { return }
    let width = contentSize.width
    guard width != annotatedWidth else { return }
    annotatedWidth = width
    let rows = IndexSet((0..<document.rows.count).filter { index in
      switch document.rows[index] {
      case .editor, .thread, .remote, .reply, .finding: true
      default: false
      }
    })
    guard !rows.isEmpty else { return }
    table.noteHeightOfRows(withIndexesChanged: rows)
    table.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integer: 0))
  }

  var dragging: Bool {
    drag != nil
  }

  private var selectedRows: ClosedRange<Int>? {
    drag.map { min($0.anchor, $0.current)...max($0.anchor, $0.current) }
  }

  func setAnnotations(_ next: DiffAnnotations) {
    guard next != annotations else { return }
    annotations = next
    annotatedWidth = contentSize.width
    base?.annotate(next)
    guard let current = document else { return }
    var updated = current
    updated.annotate(next)
    let visible = table.rows(in: table.visibleRect)
    apply(updated, anchor: min(max(0, visible.location), max(0, current.rows.count - 1)))
    let lines = IndexSet((0..<updated.rows.count).filter { index in
      if case .line = updated.rows[index] {
        return true
      }
      return false
    })
    table.reloadData(forRowIndexes: lines, columnIndexes: IndexSet(integer: 0))
  }

  private func side(of row: Int) -> (side: ReviewSide, number: Int)? {
    guard let document, document.rows.indices.contains(row), case .line(let line) = document.rows[row] else { return nil }
    if line.kind == .removed {
      return line.oldNo.map { (.old, Int($0)) }
    }
    return line.newNo.map { (.new, Int($0)) }
  }

  private func rowAt(_ event: NSEvent) -> Int {
    let point = table.convert(event.locationInWindow, from: nil)
    let row = table.row(at: point)
    if row >= 0 {
      return row
    }
    return point.y < 0 ? 0 : max(0, table.numberOfRows - 1)
  }

  func gutterDown(_ event: NSEvent) -> Bool {
    guard review?.writable() == true else { return false }
    let row = rowAt(event)
    guard side(of: row) != nil else { return false }
    if event.modifierFlags.contains(.shift), let composer = annotations.composer {
      let target = composer.target
      if let document, document.rows.indices.contains(row), case .line(let line) = document.rows[row],
        let number = DiffDocument.number(line, target.side) {
        commit(side: target.side, start: min(target.start, number), end: max(target.end, number))
        return true
      }
    }
    drag = (row, row)
    refreshSelection()
    return true
  }

  func gutterDragged(_ event: NSEvent) {
    guard var current = drag else { return }
    current.current = rowAt(event)
    drag = current
    refreshSelection()
  }

  func gutterUp(_ event: NSEvent) {
    guard let current = drag, let document, let origin = side(of: current.anchor) else { return }
    drag = nil
    refreshSelection()
    var numbers: [Int] = []
    for index in min(current.anchor, current.current)...max(current.anchor, current.current) {
      if case .line(let line) = document.rows[index], let number = DiffDocument.number(line, origin.side) {
        numbers.append(number)
      }
    }
    commit(side: origin.side, start: numbers.min() ?? origin.number, end: numbers.max() ?? origin.number)
  }

  private func commit(side: ReviewSide, start: Int, end: Int) {
    guard let document, let review else { return }
    if let target = document.target(side: side, start: start, end: end) {
      review.compose(target)
    } else {
      review.refuse(document.path, side, start, end)
    }
  }

  private func isLine(_ row: Int) -> Bool {
    guard let document, document.rows.indices.contains(row), case .line = document.rows[row] else { return false }
    return true
  }

  private func length(of row: Int) -> Int {
    guard let document, document.rows.indices.contains(row) else { return 0 }
    return text(row, document.rows[row]).string.length
  }

  private func textPosition(_ event: NSEvent) -> DiffPosition {
    let point = table.convert(event.locationInWindow, from: nil)
    guard let document, !document.rows.isEmpty else { return DiffPosition(row: 0, col: 0) }
    if point.y < 0 {
      return DiffPosition(row: 0, col: 0)
    }
    let row = table.row(at: point)
    guard row >= 0 else {
      let last = document.rows.count - 1
      return DiffPosition(row: last, col: length(of: last))
    }
    return DiffPosition(row: row, col: index(atX: point.x, row: row))
  }

  private func index(atX x: CGFloat, row: Int) -> Int {
    guard let document, document.rows.indices.contains(row) else { return 0 }
    let line = text(row, document.rows[row])
    let local = x - DiffMetrics.textX(document.digits, clean: document.clean)
    guard local > 0 else { return 0 }
    return line.layout.index(atX: local)
  }

  private func wordRange(_ position: DiffPosition) -> Range<Int> {
    guard let document else { return 0..<0 }
    let string = text(position.row, document.rows[position.row]).string.string as NSString
    guard string.length > 0 else { return 0..<0 }
    let at = min(position.col, string.length - 1)
    func kind(_ i: Int) -> Int {
      let c = string.character(at: i)
      if c == 32 || c == 9 {
        return 1
      }
      if c == 95 || (c < 128 ? CharacterSet.alphanumerics.contains(Unicode.Scalar(c)!) : true) {
        return 0
      }
      return 2 + Int(c)
    }
    let want = kind(at)
    var from = at
    var to = at + 1
    while from > 0, kind(from - 1) == want {
      from -= 1
    }
    while to < string.length, kind(to) == want {
      to += 1
    }
    return from..<to
  }

  func textDown(_ event: NSEvent) {
    window?.makeFirstResponder(table)
    guard let document else { return }
    let point = table.convert(event.locationInWindow, from: nil)
    let row = table.row(at: point)
    if event.clickCount == 2, event.modifierFlags.contains(.option) {
      edit(row: row)
      return
    }
    guard point.x >= DiffMetrics.textX(document.digits, clean: document.clean), isLine(row) else {
      clearTextSelection()
      return
    }
    let position = textPosition(event)
    if event.modifierFlags.contains(.shift), textAnchor != nil, anchorStart != nil {
      selecting = true
      extendText(to: position)
      return
    }
    textUnit = min(event.clickCount, 3)
    let (start, end) = unit(at: position)
    anchorStart = start
    anchorEnd = end
    selecting = true
    setTextSelection(start, end)
  }

  func textDragged(_ event: NSEvent) {
    guard selecting else { return }
    extendText(to: textPosition(event))
  }

  private func extendText(to position: DiffPosition) {
    guard let anchorStart, let anchorEnd else { return }
    let (start, end) = unit(at: position)
    if position < anchorStart {
      setTextSelection(start, anchorEnd)
    } else {
      setTextSelection(anchorStart, end)
    }
  }

  private func unit(at position: DiffPosition) -> (DiffPosition, DiffPosition) {
    switch textUnit {
    case 1:
      return (position, position)
    case 2:
      guard length(of: position.row) > 0 else { return lineUnit(position.row) }
      let range = wordRange(position)
      return (DiffPosition(row: position.row, col: range.lowerBound), DiffPosition(row: position.row, col: range.upperBound))
    default:
      return lineUnit(position.row)
    }
  }

  private func lineUnit(_ row: Int) -> (DiffPosition, DiffPosition) {
    let start = DiffPosition(row: row, col: 0)
    if isLine(row + 1) {
      return (start, DiffPosition(row: row + 1, col: 0))
    }
    return (start, DiffPosition(row: row, col: length(of: row)))
  }

  func textUp(_ event: NSEvent) {
    selecting = false
  }

  private func setTextSelection(_ anchor: DiffPosition?, _ head: DiffPosition?) {
    guard anchor != textAnchor || head != textHead else { return }
    textAnchor = anchor
    textHead = head
    refreshTextSelection()
  }

  private func clearTextSelection() {
    selecting = false
    anchorStart = nil
    anchorEnd = nil
    guard textAnchor != nil || textHead != nil else { return }
    textAnchor = nil
    textHead = nil
    refreshTextSelection()
  }

  private func refreshTextSelection() {
    table.enumerateAvailableRowViews { rowView, row in
      (rowView.view(atColumn: 0) as? DiffLineView)?.highlight = textSelection(row)
    }
  }

  private func textSelection(_ row: Int) -> TextHighlight? {
    guard let anchor = textAnchor, let head = textHead, anchor != head, isLine(row) else { return nil }
    let (first, last) = anchor < head ? (anchor, head) : (head, anchor)
    guard row >= first.row, row <= last.row else { return nil }
    let size = length(of: row)
    let from = row == first.row ? min(first.col, size) : 0
    let to = row == last.row ? min(last.col, size) : size
    return TextHighlight(range: NSRange(location: from, length: max(0, to - from)), newline: row < last.row)
  }

  var hasTextSelection: Bool {
    textAnchor != nil && textHead != nil && textAnchor != textHead
  }

  func redrawText() {
    table.enumerateAvailableRowViews { rowView, _ in
      (rowView.view(atColumn: 0) as? DiffLineView)?.needsDisplay = true
    }
  }

  func copySelection() {
    guard let document, let anchor = textAnchor, let head = textHead, anchor != head else { return }
    let (first, last) = anchor < head ? (anchor, head) : (head, anchor)
    var parts: [String] = []
    for row in first.row...last.row {
      guard let highlight = textSelection(row) else { continue }
      let string = text(row, document.rows[row]).string.string as NSString
      parts.append(string.substring(with: highlight.range))
    }
    guard !parts.isEmpty else { return }
    let value = parts.joined(separator: "\n")
    Self.board.clearContents()
    Self.board.setString(value, forType: .string)
    if EditMetrics.enabled {
      report("diff-copied=\(value.replacingOccurrences(of: "\n", with: "\\n"))")
    }
  }

  private func refreshSelection() {
    let range = selectedRows
    table.enumerateAvailableRowViews { rowView, row in
      (rowView.view(atColumn: 0) as? DiffLineView)?.selected = range?.contains(row) ?? false
    }
  }

  func numberOfRows(in tableView: NSTableView) -> Int {
    document?.rows.count ?? 0
  }

  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
    guard let document else { return DiffMetrics.lineHeight }
    switch document.rows[row] {
    case .thread(let draft):
      return ReviewMetrics.threadHeight(draft, width: cardWidth(document))
    case .remote(let item):
      return ReviewMetrics.remoteHeight(item, width: cardWidth(document))
    case .finding(let item):
      return ReviewMetrics.findingHeight(item, width: cardWidth(document))
    default:
      return DiffMetrics.height(document.rows[row])
    }
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard let document else { return nil }
    let inset = DiffMetrics.gutterWidth(document.digits, clean: document.clean) + 8
    let width = cardWidth(document)
    switch document.rows[row] {
    case .editor(let composer):
      guard let review else { return nil }
      return ReviewEditorView(composer: composer, inset: inset, width: width, actions: review)
    case .thread(let draft):
      guard let review else { return nil }
      return ReviewThreadView(draft: draft, inset: inset, width: width, actions: review)
    case .remote(let item):
      guard let review else { return nil }
      return ReviewRemoteThreadView(item: item, inset: inset, width: width, actions: review)
    case .reply(let reply):
      guard let review else { return nil }
      return ReviewReplyView(item: reply, inset: inset, width: width, actions: review)
    case .finding(let item):
      guard let review else { return nil }
      return ReviewFindingView(item: item, inset: inset, width: width, actions: review)
    default:
      break
    }
    let id = NSUserInterfaceItemIdentifier(review == nil ? "diffLine" : "reviewLine")
    let view = tableView.makeView(withIdentifier: id, owner: nil) as? DiffLineView
      ?? (review == nil ? DiffLineView(id) : ReviewLineView(id))
    view.digits = document.digits
    view.clean = document.clean
    view.row = document.rows[row]
    view.text = text(row, document.rows[row])
    view.last = row == document.rows.count - 1
    view.onPress = { [weak self] in self?.press($0) }
    (view as? ReviewLineView)?.owner = self
    if case .line(let line) = document.rows[row] {
      view.marked = document.isMarked(line)
    } else {
      view.marked = false
    }
    view.selected = selectedRows?.contains(row) ?? false
    view.highlight = textSelection(row)
    view.needsDisplay = true
    return view
  }

  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
    false
  }

  func text(_ index: Int, _ row: DiffDocument.Row) -> DiffText {
    if let cached = cache[index] {
      return cached
    }
    let text = DiffText(row)
    cache[index] = text
    return text
  }
}

@MainActor
final class DiffLayout {
  private let string: NSAttributedString
  private let tabs: Bool
  private(set) lazy var plain = !tabs && string.string.utf8.allSatisfy { $0 < 128 }
  private lazy var offsets: [CGFloat] = measure()
  private lazy var bounds: [Int] = boundaries()

  init(_ string: NSAttributedString, tabs: Bool) {
    self.string = string
    self.tabs = tabs
  }

  func x(_ index: Int) -> CGFloat {
    let index = min(max(index, 0), string.length)
    if plain {
      return CGFloat(index) * DiffMetrics.charWidth
    }
    return offsets[index]
  }

  func index(atX x: CGFloat) -> Int {
    if plain {
      return min(max(Int((x / DiffMetrics.charWidth).rounded()), 0), string.length)
    }
    var low = 0
    var high = bounds.count - 1
    while low < high {
      let mid = (low + high) / 2
      if offsets[bounds[mid]] < x {
        low = mid + 1
      } else {
        high = mid
      }
    }
    guard low > 0 else { return bounds[0] }
    let before = offsets[bounds[low - 1]]
    return x - before < offsets[bounds[low]] - x ? bounds[low - 1] : bounds[low]
  }

  private func boundaries() -> [Int] {
    var result: [Int] = []
    let ns = string.string as NSString
    ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byComposedCharacterSequences) { _, range, _, _ in
      result.append(range.location)
    }
    result.append(ns.length)
    return result
  }

  private func measure() -> [CGFloat] {
    let ns = string.string as NSString
    let length = ns.length
    let interval = DiffMetrics.charWidth * 4
    var result = [CGFloat](repeating: 0, count: length + 1)
    var base: CGFloat = 0
    var location = 0
    while true {
      let tab = ns.range(of: "\t", range: NSRange(location: location, length: length - location)).location
      let end = tab == NSNotFound ? length : tab
      if end > location {
        let line = CTLineCreateWithAttributedString(string.attributedSubstring(from: NSRange(location: location, length: end - location)))
        let count = end - location
        var local = [CGFloat](repeating: -1, count: count + 1)
        CTLineEnumerateCaretOffsets(line) { offset, index, leading, _ in
          if leading, index >= 0, index <= count {
            local[index] = offset
          }
        }
        local[count] = CTLineGetTypographicBounds(line, nil, nil, nil)
        var next = local[count]
        for index in stride(from: count, through: 0, by: -1) {
          if local[index] < 0 {
            local[index] = next
          }
          next = local[index]
          result[location + index] = base + local[index]
        }
        base = result[end]
      } else {
        result[location] = base
      }
      guard end < length else { break }
      base = ((base / interval).rounded(.down) + 1) * interval
      location = end + 1
    }
    return result
  }
}

@MainActor
struct DiffText {
  let string: NSAttributedString
  let tabs: Bool
  let layout: DiffLayout
  let width: CGFloat
  var words: [NSRange] = []
  var wordColor: NSColor?

  init(_ row: DiffDocument.Row) {
    switch row {
    case .hunk(let header, _, _):
      string = Self.make(header, color: Palette.hunkText)
      tabs = header.contains("\t")
      width = 0
    case .editor, .thread, .remote, .reply, .finding:
      string = NSAttributedString()
      tabs = false
      width = 0
    case .line(let line):
      let color = line.kind == .removed ? Palette.removedText : Palette.diffText
      let s = Self.make(line.text, color: color)
      let length = s.length
      for token in line.tokens {
        let start = Int(token.range.start)
        guard start < length, let syntax = Palette.syntax(token.kind) else { continue }
        s.addAttribute(.foregroundColor, value: syntax, range: NSRange(location: start, length: min(Int(token.range.length), length - start)))
      }
      let word: NSColor? = switch line.kind {
      case .added: Palette.addedWord
      case .removed: Palette.removedWord
      case .context: nil
      }
      if let word {
        wordColor = word
        for r in line.highlights {
          let start = Int(r.start)
          guard start < length else { continue }
          words.append(NSRange(location: start, length: min(Int(r.length), length - start)))
        }
      }
      string = s
      tabs = line.text.contains("\t")
      width = line.noNewline ? ceil(s.size().width) : 0
    }
    layout = DiffLayout(string, tabs: tabs)
  }

  private static func make(_ text: String, color: NSColor) -> NSMutableAttributedString {
    let ns = text as NSString
    let clipped = ns.length > DiffDocument.maxColumns ? ns.substring(to: DiffDocument.maxColumns) : text
    return NSMutableAttributedString(
      string: clipped,
      attributes: [.font: DiffMetrics.font, .foregroundColor: color, .paragraphStyle: DiffMetrics.paragraph]
    )
  }
}

struct TextHighlight: Equatable {
  let range: NSRange
  let newline: Bool
}

private class DiffLineView: NSView {
  var row: DiffDocument.Row? {
    didSet {
      layoutButtons()
      describe()
    }
  }
  var digits = 3
  var clean = false
  var text: DiffText?
  var last = false
  var onPress: ((ExpandButton) -> Void)?
  var marked = false
  var highlight: TextHighlight? {
    didSet {
      if highlight != oldValue {
        needsDisplay = true
      }
    }
  }
  var selected = false {
    didSet {
      if selected != oldValue {
        needsDisplay = true
      }
    }
  }
  fileprivate var hovering = false {
    didSet {
      if hovering != oldValue {
        needsDisplay = true
      }
    }
  }
  private var buttons: [ExpandButton] = []

  init(_ id: NSUserInterfaceItemIdentifier) {
    super.init(frame: .zero)
    identifier = id
  }

  required init?(coder: NSCoder) {
    fatalError()
  }

  override var isFlipped: Bool {
    true
  }

  override var isOpaque: Bool {
    true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func setFrameSize(_ newSize: NSSize) {
    let resized = newSize != frame.size
    super.setFrameSize(newSize)
    layoutButtons()
    if resized {
      needsDisplay = true
    }
  }

  private func drawPlus() {
    let size: CGFloat = 16
    let rect = NSRect(x: 4, y: floor((bounds.height - size) / 2), width: size, height: size)
    Theme.accent.setFill()
    NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
    NSColor.white.setStroke()
    let plus = NSBezierPath()
    plus.lineWidth = 1.5
    plus.move(to: NSPoint(x: rect.midX - 4, y: rect.midY))
    plus.line(to: NSPoint(x: rect.midX + 4, y: rect.midY))
    plus.move(to: NSPoint(x: rect.midX, y: rect.midY - 4))
    plus.line(to: NSPoint(x: rect.midX, y: rect.midY + 4))
    plus.stroke()
  }

  private func layoutButtons() {
    let up = "chevron.up.chevron.down"
    let specs: [(String, CGFloat, DiffDocument.Direction, CGFloat, CGFloat)] = switch row {
    case .some(.hunk(_, .up, _)): [(up, 9, .up, 0, DiffMetrics.hunkHeight)]
    case .some(.hunk(_, .down, _)): [(up, 9, .down, 0, DiffMetrics.hunkHeight)]
    case .some(.hunk(_, .short, _)): [(up, 9, .up, 0, DiffMetrics.hunkHeight)]
    case .some(.hunk(_, .both, _)): [
      ("chevron.down", 6, .down, 0, DiffMetrics.bothHeight / 2),
      ("chevron.up", 6, .up, DiffMetrics.bothHeight / 2, DiffMetrics.bothHeight / 2)
    ]
    default: []
    }
    while buttons.count < specs.count {
      let button = ExpandButton()
      addSubview(button)
      buttons.append(button)
    }
    let width = DiffMetrics.gutterWidth(digits, clean: clean)
    for (i, button) in buttons.enumerated() {
      guard i < specs.count else {
        button.isHidden = true
        continue
      }
      let (symbol, size, direction, y, h) = specs[i]
      button.isHidden = false
      button.configure(symbol: symbol, size: size, direction: direction, short: row.map(Self.isShort) ?? false)
      button.frame = NSRect(x: 0, y: y, width: width, height: h)
      button.onPress = { [weak self] in self?.onPress?($0) }
    }
  }

  private func describe() {
    guard case .some(.line(let line)) = row else {
      setAccessibilityElement(false)
      return
    }
    let kind = switch line.kind {
    case .added: "added"
    case .removed: "removed"
    case .context: "context"
    }
    setAccessibilityElement(true)
    setAccessibilityRole(.row)
    setAccessibilityLabel("line \((line.newNo ?? line.oldNo).map(String.init) ?? ""), \(kind)")
  }

  private static func isShort(_ row: DiffDocument.Row) -> Bool {
    if case .hunk(_, .short, _) = row {
      return true
    }
    return false
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let row else { return }
    let oldW = DiffMetrics.oldWidth(digits, clean: clean)
    let gutterW = DiffMetrics.gutterWidth(digits, clean: clean)
    let textX = DiffMetrics.textX(digits, clean: clean)
    let h = bounds.height
    let y = floor((h - DiffMetrics.fontHeight) / 2)

    switch row {
    case .hunk:
      Theme.hunkLine.setFill()
      bounds.fill()
      if last {
        Palette.diffBorder.setFill()
        NSRect(x: 0, y: h - 0.5, width: bounds.width, height: 0.5).fill()
      }
      drawText(x: textX + 4, y: y, dirtyRect: dirtyRect)

    case .editor, .thread, .remote, .reply, .finding:
      break

    case .line(let line):
      let (lineColor, gutterColor, numberColor, sign): (NSColor, NSColor, NSColor, String) = switch line.kind {
      case .added: (Theme.addedLine, Theme.addedGutter, Theme.statusAdded, "+")
      case .removed: (Theme.removedLine, Theme.removedGutter, Theme.statusDeleted, "\u{2212}")
      case .context: (Theme.card, Theme.card, Theme.lineNumber, "")
      }
      lineColor.setFill()
      bounds.fill()
      gutterColor.setFill()
      NSRect(x: 0, y: 0, width: gutterW, height: h).fill()
      let numberY = floor((h - DiffMetrics.numberHeight) / 2)
      if let old = line.oldNo {
        drawNumber(old, right: oldW - 10, y: numberY, color: numberColor)
      }
      if let new = line.newNo {
        drawNumber(new, right: gutterW - 10, y: numberY, color: numberColor)
      }
      if !sign.isEmpty && !clean {
        let attrs: [NSAttributedString.Key: Any] = [.font: DiffMetrics.font, .foregroundColor: numberColor]
        let w = (sign as NSString).size(withAttributes: attrs).width
        (sign as NSString).draw(at: NSPoint(x: gutterW + (DiffMetrics.signWidth - w) / 2, y: y), withAttributes: attrs)
      }
      drawWords(x: textX, dirtyRect: dirtyRect)
      drawHighlight(x: textX)
      drawText(x: textX, y: y, dirtyRect: dirtyRect)
      if line.noNewline {
        drawNoNewline(x: textX + (text?.width ?? 0), y: y)
      }
      if selected {
        Theme.expandHover.setFill()
        bounds.fill()
      }
      if marked {
        Theme.accent.setFill()
        NSRect(x: 0, y: 0, width: 3, height: h).fill()
      }
      if hovering {
        drawPlus()
      }
    }
  }

  private func drawHighlight(x: CGFloat) {
    guard let highlight, let text else { return }
    let cw = DiffMetrics.charWidth
    let from = text.layout.x(highlight.range.location)
    let to = text.layout.x(NSMaxRange(highlight.range))
    let extra = highlight.newline ? cw : 0
    let active = window?.isKeyWindow == true && window?.firstResponder is DiffTable
    (active ? NSColor.selectedTextBackgroundColor : NSColor.unemphasizedSelectedTextBackgroundColor).setFill()
    NSRect(x: x + from, y: 0, width: to - from + extra, height: bounds.height).fill()
  }

  private func drawWords(x: CGFloat, dirtyRect: NSRect) {
    guard let text, let color = text.wordColor, !text.words.isEmpty else { return }
    color.setFill()
    for range in text.words {
      let from = text.layout.x(range.location)
      let to = text.layout.x(range.location + range.length)
      let rect = NSRect(x: x + from, y: 2, width: to - from, height: bounds.height - 4)
      guard rect.intersects(dirtyRect) else { continue }
      NSBezierPath(roundedRect: rect, xRadius: DiffMetrics.wordRadius, yRadius: DiffMetrics.wordRadius).fill()
    }
  }

  private func drawNoNewline(x: CGFloat, y: CGFloat) {
    let left = x + 4
    OcticonRenderer.draw(.noNewline, in: NSRect(x: left, y: floor((bounds.height - 8) / 2) - 0.5, width: 16, height: 16), color: Palette.noNewlineIcon)
    DiffMetrics.noNewlineLabel.draw(at: NSPoint(x: left + 16, y: y), withAttributes: DiffMetrics.noNewlineAttributes)
  }

  private func drawNumber(_ n: UInt32, right: CGFloat, y: CGFloat, color: NSColor) {
    let s = String(n) as NSString
    let attrs: [NSAttributedString.Key: Any] = [.font: DiffMetrics.numberFont, .foregroundColor: color]
    let w = CGFloat(s.length) * DiffMetrics.numberCharWidth
    s.draw(at: NSPoint(x: right - w, y: y), withAttributes: attrs)
  }

  private func drawText(x: CGFloat, y: CGFloat, dirtyRect: NSRect) {
    guard let text, text.string.length > 0 else { return }
    let s = text.string
    let cw = DiffMetrics.charWidth
    if s.length > 1000, text.layout.plain {
      let first = max(0, Int(floor((dirtyRect.minX - x) / cw)) - 1)
      let end = min(s.length, Int(ceil((dirtyRect.maxX - x) / cw)) + 1)
      guard first < end else { return }
      let part = s.attributedSubstring(from: NSRange(location: first, length: end - first))
      let px = x + CGFloat(first) * cw
      part.draw(with: NSRect(x: px, y: y, width: CGFloat(end - first + 1) * cw, height: DiffMetrics.fontHeight), options: [.usesLineFragmentOrigin])
      return
    }
    s.draw(with: NSRect(x: x, y: y, width: bounds.width - x, height: DiffMetrics.fontHeight), options: [.usesLineFragmentOrigin])
  }
}

private final class ReviewLineView: DiffLineView {
  weak var owner: DiffTableView?
  private var tracking: NSTrackingArea?

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking {
      removeTrackingArea(tracking)
      self.tracking = nil
    }
    let area = NSTrackingArea(
      rect: .zero,
      options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
      owner: self
    )
    addTrackingArea(area)
    tracking = area
  }

  private func inGutter(_ point: NSPoint) -> Bool {
    point.x < DiffMetrics.gutterWidth(digits, clean: clean)
  }

  private var isLine: Bool {
    if case .some(.line) = row {
      return true
    }
    return false
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  override func mouseMoved(with event: NSEvent) {
    hovering = isLine && inGutter(convert(event.locationInWindow, from: nil)) && owner?.review?.writable() == true
  }

  override func mouseEntered(with event: NSEvent) {
    mouseMoved(with: event)
  }

  override func mouseExited(with event: NSEvent) {
    hovering = false
  }

  override func mouseDown(with event: NSEvent) {
    guard let owner, isLine, inGutter(convert(event.locationInWindow, from: nil)), owner.gutterDown(event) else {
      super.mouseDown(with: event)
      return
    }
  }

  override func mouseDragged(with event: NSEvent) {
    guard let owner, owner.dragging else {
      super.mouseDragged(with: event)
      return
    }
    owner.gutterDragged(event)
  }

  override func mouseUp(with event: NSEvent) {
    guard let owner, owner.dragging else {
      super.mouseUp(with: event)
      return
    }
    owner.gutterUp(event)
  }

}

final class ExpandButton: NSView {
  private(set) var direction = DiffDocument.Direction.up
  var onPress: ((ExpandButton) -> Void)?
  private var symbol: NSImage?
  private var symbolSize: CGFloat = 14
  private var hover = false
  private var tracking: NSTrackingArea?

  override var isFlipped: Bool {
    true
  }

  func configure(symbol: String, size: CGFloat, direction: DiffDocument.Direction, short: Bool) {
    self.symbol = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    symbolSize = size
    self.direction = direction
    hover = false
    let title = short ? "Expand All" : direction == .up ? "Expand Up" : "Expand Down"
    toolTip = title
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(title)
    setAccessibilityIdentifier(direction == .up ? "diff.expandUp" : "diff.expandDown")
    needsDisplay = true
  }

  override func accessibilityPerformPress() -> Bool {
    onPress?(self)
    return true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking {
      removeTrackingArea(tracking)
    }
    let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
    addTrackingArea(area)
    tracking = area
  }

  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .pointingHand)
  }

  override func mouseEntered(with event: NSEvent) {
    hover = true
    needsDisplay = true
  }

  override func mouseExited(with event: NSEvent) {
    hover = false
    needsDisplay = true
  }

  override func mouseDown(with event: NSEvent) {}

  override func mouseUp(with event: NSEvent) {
    guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    onPress?(self)
  }

  override func draw(_ dirtyRect: NSRect) {
    if hover {
      Theme.expandHover.setFill()
      bounds.fill()
    }
    let color = hover ? Theme.accent : Theme.muted
    let config = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .regular)
      .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
    guard let image = symbol?.withSymbolConfiguration(config) else { return }
    let size = image.size
    image.draw(
      in: NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height),
      from: .zero,
      operation: .sourceOver,
      fraction: 1,
      respectFlipped: true,
      hints: nil
    )
  }
}

@MainActor
enum Highlighting {
  private static var started = false

  static func warmUp() {
    guard !started else { return }
    started = true
    Task.detached(priority: .background) {
      let start = ContinuousClock.now
      warmUpHighlighting()
      report("highlight-warmup-ms=\(Timing.ms(since: start))")
    }
  }
}

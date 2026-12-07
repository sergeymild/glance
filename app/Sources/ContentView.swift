import AppKit
import SwiftUI

struct ContentView: View {
  let model: RepoModel
  @State private var dropTargeted = false

  var body: some View {
    NavigationSplitView {
      CommitListView(
        commits: model.commits,
        authors: model.authors,
        selectedId: model.selectedCommitId,
        pageFailed: model.pageFailed,
        onSelect: { model.selectCommit($0) },
        onNearEnd: { model.loadMore() },
        onRetry: { model.retryLoadMore() },
        onShown: { model.commitsShown() }
      )
      .navigationSplitViewColumnWidth(min: 260, ideal: 400, max: 720)
    } detail: {
      DetailView(model: model)
    }
    .navigationTitle(model.name.isEmpty ? "Glance" : model.name)
    .toolbar(removing: .title)
    .toolbar {
      ToolbarItem(placement: .navigation) {
        RepoButton(model: model)
      }
      ToolbarItem(placement: .primaryAction) {
        Button("Open Repository", systemImage: "folder") { model.showOpenPanel() }
      }
    }
    .overlay(alignment: .bottom) {
      if let notice = model.notice {
        Text(notice)
          .padding(.horizontal, 16)
          .padding(.vertical, 10)
          .glassEffect(.regular, in: .capsule)
          .padding(.bottom, 24)
          .transition(.opacity)
          .accessibilityIdentifier("repos.notice")
      }
    }
    .animation(.default, value: model.notice)
    .overlay {
      if dropTargeted {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(Color.accentColor, lineWidth: 3)
          .padding(4)
          .allowsHitTesting(false)
      }
    }
    .dropDestination(for: URL.self) { urls, _ in
      model.drop(urls)
    } isTargeted: { targeted in
      dropTargeted = targeted
    }
    .background(WindowReader())
  }
}

private struct DetailView: View {
  let model: RepoModel

  var body: some View {
    if let detail = model.detail {
      VStack(spacing: 0) {
        CommitSummaryView(detail: detail, stats: model.stats)
        Divider()
        ColumnSplit(key: "fileListWidth", initial: 290, min: 200, trailingMin: 320) {
          FilePane(model: model, detail: detail)
        } trailing: {
          DiffPane(
            file: model.selectedFile,
            path: model.selectedPath,
            diff: model.diff.flatMap { $0.path == model.selectedPath && $0.commitId == detail.id ? $0 : nil },
            error: model.diffError
          )
        }
      }
    } else if let error = model.errorText {
      ContentUnavailableView("Can't Open Repository", systemImage: "exclamationmark.triangle", description: Text(error))
    } else if model.repo == nil, let missing = model.missingPath {
      ContentUnavailableView {
        Label("Repository Not Found", systemImage: "questionmark.folder")
      } description: {
        Text("\(RepositoryList.shorten(missing)) can't be found. It may have been moved or deleted.")
      } actions: {
        Button("Choose Repository…") { model.showPicker() }
      }
    } else if let error = model.detailError {
      ContentUnavailableView("Can't Load Commit", systemImage: "exclamationmark.triangle", description: Text(error))
    } else if model.repo != nil && model.commits.isEmpty {
      ContentUnavailableView(
        "No commits yet",
        systemImage: "clock",
        description: Text("Commits made in this repository will show up here.")
      )
    } else if model.repo == nil {
      ContentUnavailableView {
        Label("No Repository", systemImage: "folder")
      } description: {
        Text("Open a folder with a git repository.")
      } actions: {
        Button("Open…") { model.showOpenPanel() }
      }
    } else {
      Color.clear
    }
  }
}

private struct ColumnSplit<Leading: View, Trailing: View>: View {
  let key: String
  let min: CGFloat
  let trailingMin: CGFloat
  @ViewBuilder let leading: Leading
  @ViewBuilder let trailing: Trailing
  @State private var width: CGFloat
  @State private var cursorPushed = false
  @GestureState private var dragStart: CGFloat?

  init(
    key: String,
    initial: CGFloat,
    min: CGFloat,
    trailingMin: CGFloat,
    @ViewBuilder leading: () -> Leading,
    @ViewBuilder trailing: () -> Trailing
  ) {
    self.key = key
    self.min = min
    self.trailingMin = trailingMin
    self.leading = leading()
    self.trailing = trailing()
    let saved = UserDefaults.standard.double(forKey: key)
    _width = State(initialValue: saved > 0 ? saved : initial)
  }

  var body: some View {
    GeometryReader { proxy in
      let shown = clamp(width, total: proxy.size.width)
      HStack(spacing: 0) {
        leading
          .frame(width: shown)
        Color(nsColor: Palette.border)
          .frame(width: 1)
          .overlay {
            Color.clear
              .frame(width: 7)
              .contentShape(.rect)
              .overlay {
                ResizeCursor()
              }
              .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                  .updating($dragStart) { _, start, _ in
                    if start == nil {
                      start = shown
                    }
                  }
                  .onChanged { value in
                    if !cursorPushed {
                      NSCursor.resizeLeftRight.push()
                      cursorPushed = true
                    }
                    width = clamp((dragStart ?? shown) + value.translation.width, total: proxy.size.width)
                  }
                  .onEnded { _ in
                    UserDefaults.standard.set(Double(width), forKey: key)
                  }
              )
          }
          .zIndex(1)
          .accessibilityIdentifier("commit.splitDivider")
        trailing
          .frame(maxWidth: .infinity)
      }
    }
    .onChange(of: dragStart == nil) { _, idle in
      if idle {
        popCursor()
      }
    }
    .onDisappear {
      popCursor()
    }
  }

  private func popCursor() {
    guard cursorPushed else { return }
    NSCursor.pop()
    cursorPushed = false
  }

  private func clamp(_ value: CGFloat, total: CGFloat) -> CGFloat {
    Swift.max(min, Swift.min(value, total - trailingMin - 1))
  }
}

private struct ResizeCursor: NSViewRepresentable {
  func makeNSView(context: Context) -> CursorView {
    CursorView()
  }

  func updateNSView(_ nsView: CursorView, context: Context) {}

  final class CursorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
      nil
    }

    override func resetCursorRects() {
      addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func setFrameSize(_ newSize: NSSize) {
      super.setFrameSize(newSize)
      window?.invalidateCursorRects(for: self)
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      window?.invalidateCursorRects(for: self)
    }
  }
}

private struct WindowReader: NSViewRepresentable {
  func makeNSView(context: Context) -> ReaderView {
    ReaderView()
  }

  func updateNSView(_ nsView: ReaderView, context: Context) {}

  final class ReaderView: NSView {
    private var reported = false

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let window, !reported else { return }
      reported = true
      DispatchQueue.main.async {
        report("window-id=\(window.windowNumber)")
      }
    }
  }
}

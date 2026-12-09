import CoreServices
import Foundation

@MainActor
final class RepoWatcher {
  private var stream: FSEventStreamRef?
  private let ignored: [String]
  private let onChange: @MainActor ([String]) -> Void

  init(
    paths: [String],
    ignored: [String],
    latency: TimeInterval,
    since: FSEventStreamEventId = FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
    onChange: @escaping @MainActor ([String]) -> Void
  ) {
    self.ignored = ignored.map(Self.resolve)
    self.onChange = onChange
    let roots = Self.roots(paths.map(Self.resolve))
    var context = FSEventStreamContext(
      version: 0,
      info: Unmanaged.passUnretained(self).toOpaque(),
      retain: nil,
      release: nil,
      copyDescription: nil
    )
    let flags = FSEventStreamCreateFlags(
      kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
    )
    guard let stream = FSEventStreamCreate(
      nil,
      { _, info, count, paths, _, _ in
        guard let info else { return }
        let watcher = Unmanaged<RepoWatcher>.fromOpaque(info).takeUnretainedValue()
        let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
        MainActor.assumeIsolated {
          watcher.received(list, count: count)
        }
      },
      &context,
      roots as CFArray,
      since,
      latency,
      flags
    ) else { return }
    self.stream = stream
    FSEventStreamSetDispatchQueue(stream, .main)
    FSEventStreamStart(stream)
  }

  func stop() {
    guard let stream else { return }
    self.stream = nil
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
  }

  private func received(_ paths: [String], count: Int) {
    guard stream != nil else { return }
    if paths.count < count {
      onChange([])
      return
    }
    let fresh = paths.filter { !isIgnored($0) }
    if !fresh.isEmpty {
      onChange(fresh)
    }
  }

  private func isIgnored(_ path: String) -> Bool {
    ignored.contains { path == $0 || path.hasPrefix($0 + "/") }
  }

  static func resolve(_ path: String) -> String {
    URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
  }

  private static func roots(_ paths: [String]) -> [String] {
    let unique = Array(Set(paths)).sorted()
    return unique.filter { path in
      !unique.contains { other in other != path && path.hasPrefix(other + "/") }
    }
  }
}

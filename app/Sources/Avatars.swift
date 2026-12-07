import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct Person: Sendable, Hashable {
  let name: String
  let email: String

  static func authors(name: String, email: String, body: String) -> [Person] {
    var people = [Person(name: name, email: email)]
    var seen: Set<String> = [email.lowercased()]
    for line in body.split(whereSeparator: \.isNewline) {
      guard let person = coAuthor(line), seen.insert(person.email.lowercased()).inserted else { continue }
      people.append(person)
    }
    return people
  }

  private static func coAuthor(_ line: Substring) -> Person? {
    let prefix = "co-authored-by:"
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    guard
      trimmed.lowercased().hasPrefix(prefix),
      let open = trimmed.lastIndex(of: "<"),
      let close = trimmed.lastIndex(of: ">"),
      open < close
    else { return nil }
    let name = trimmed[trimmed.index(trimmed.startIndex, offsetBy: prefix.count)..<open]
      .trimmingCharacters(in: .whitespaces)
    let email = String(trimmed[trimmed.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
    guard !email.isEmpty else { return nil }
    return Person(name: name.isEmpty ? email : name, email: email)
  }
}

private struct LoadedImage: @unchecked Sendable {
  let image: CGImage
}

private enum Fetched: Sendable {
  case image(LoadedImage)
  case missing
  case failed
}

private struct Waiter {
  let id: Int
  let continuation: CheckedContinuation<NSImage?, Never>
}

@MainActor
final class AvatarStore {
  static let shared = AvatarStore()

  private var images: [String: NSImage] = [:]
  private var missing: Set<String> = []
  private var cooldown: [String: ContinuousClock.Instant] = [:]
  private var queue: [String] = []
  private var running: Set<String> = []
  private var waiters: [String: [Waiter]] = [:]
  private var nextId = 0
  private var placeholders: [String: NSImage] = [:]

  private static let maxRunning = 4
  private static let retryDelay: Duration = .seconds(60)
  nonisolated private static let missingTTL: TimeInterval = 7 * 24 * 3600
  nonisolated private static let pixels = 64
  private static let palette: [NSColor] = [
    .systemBlue,
    .systemGreen,
    .systemOrange,
    .systemPink,
    .systemPurple,
    .systemTeal,
    .systemIndigo,
    .systemMint,
    .systemBrown,
    .systemCyan,
  ]

  func cached(_ email: String) -> NSImage? {
    images[Self.key(email)]
  }

  func canLoad(_ email: String) -> Bool {
    let key = Self.key(email)
    guard !key.isEmpty, images[key] == nil, !missing.contains(key) else { return false }
    if let until = cooldown[key], until > .now {
      return false
    }
    return true
  }

  func load(_ email: String) async -> NSImage? {
    let key = Self.key(email)
    if let image = images[key] {
      return image
    }
    guard canLoad(email) else { return nil }
    let id = nextId
    nextId += 1
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        if Task.isCancelled {
          continuation.resume(returning: nil)
          return
        }
        waiters[key, default: []].append(Waiter(id: id, continuation: continuation))
        if !running.contains(key) {
          queue.removeAll { $0 == key }
          queue.append(key)
          pump()
        }
      }
    } onCancel: {
      Task { @MainActor in
        self.cancel(key, id)
      }
    }
  }

  private func cancel(_ key: String, _ id: Int) {
    guard let index = waiters[key]?.firstIndex(where: { $0.id == id }) else { return }
    let waiter = waiters[key]?.remove(at: index)
    waiter?.continuation.resume(returning: nil)
    if waiters[key]?.isEmpty == true {
      waiters[key] = nil
      queue.removeAll { $0 == key }
    }
  }

  private func pump() {
    while running.count < Self.maxRunning, let key = queue.popLast() {
      running.insert(key)
      Task {
        let fetched = await Task.detached(priority: .utility) { await Self.fetch(key) }.value
        finish(key, fetched)
      }
    }
  }

  private func finish(_ key: String, _ fetched: Fetched) {
    running.remove(key)
    var image: NSImage?
    switch fetched {
    case .image(let loaded):
      image = NSImage(cgImage: loaded.image, size: NSSize(width: 32, height: 32))
      images[key] = image
    case .missing:
      missing.insert(key)
    case .failed:
      cooldown[key] = .now + Self.retryDelay
    }
    for waiter in waiters.removeValue(forKey: key) ?? [] {
      waiter.continuation.resume(returning: image)
    }
    pump()
  }

  func placeholder(_ person: Person) -> NSImage {
    let key = "\(Self.key(person.email))|\(person.name)"
    if let image = placeholders[key] {
      return image
    }
    let color = Self.palette[Self.hash(person.email) % Self.palette.count]
    let initials = Self.initials(person.name)
    let image = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
      color.setFill()
      NSBezierPath(ovalIn: rect).fill()
      let font = NSFont.systemFont(ofSize: rect.height * 0.42, weight: .semibold)
      let s = initials as NSString
      let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
      let size = s.size(withAttributes: attrs)
      s.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attrs)
      return true
    }
    placeholders[key] = image
    return image
  }

  private static func key(_ email: String) -> String {
    email.trimmingCharacters(in: .whitespaces).lowercased()
  }

  private static func initials(_ name: String) -> String {
    let words = name.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "." }).prefix(2)
    return words.compactMap(\.first).map(String.init).joined().uppercased()
  }

  private static func hash(_ s: String) -> Int {
    s.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff }
  }

  nonisolated private static func fetch(_ email: String) async -> Fetched {
    let dir = FileManager.default.homeDirectoryForCurrentUser
      .appending(path: "Library/Caches/org.golishnikov.glance/avatars")
    let digest = SHA256.hash(data: Data(email.utf8)).map { String(format: "%02x", $0) }.joined()
    let file = dir.appending(path: "\(digest).png")
    let negative = dir.appending(path: "\(digest).404")
    if let data = try? Data(contentsOf: file), let image = thumbnail(data) {
      return .image(LoadedImage(image: image))
    }
    if
      let date = try? negative.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
      Date().timeIntervalSince(date) < missingTTL
    {
      return .missing
    }
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~@")
    guard
      let encoded = email.addingPercentEncoding(withAllowedCharacters: allowed),
      let url = URL(string: "https://avatars.githubusercontent.com/u/e?email=\(encoded)&s=\(pixels)"),
      let (data, response) = try? await URLSession.shared.data(from: url),
      let status = (response as? HTTPURLResponse)?.statusCode
    else { return .failed }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    if status == 404 {
      try? Data().write(to: negative)
      return .missing
    }
    guard status == 200, let image = thumbnail(data) else { return .failed }
    if let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) {
      CGImageDestinationAddImage(out, image, nil)
      CGImageDestinationFinalize(out)
    }
    return .image(LoadedImage(image: image))
  }

  nonisolated private static func thumbnail(_ data: Data) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: pixels,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }
}

struct Avatar: View {
  let person: Person
  let size: CGFloat
  @State private var image: NSImage?

  init(person: Person, size: CGFloat) {
    self.person = person
    self.size = size
    _image = State(initialValue: AvatarStore.shared.cached(person.email))
  }

  var body: some View {
    Image(nsImage: image ?? AvatarStore.shared.placeholder(person))
      .resizable()
      .interpolation(.high)
      .frame(width: size, height: size)
      .clipShape(Circle())
      .id(person.email)
      .task(id: person.email) {
        image = AvatarStore.shared.cached(person.email)
        guard image == nil else { return }
        image = await AvatarStore.shared.load(person.email)
      }
  }
}

import Foundation

enum EditRefusal: String, Error {
  case missing
  case noFolder = "no-folder"
  case symlink
  case directory
  case notRegular = "not-regular"
  case tooLarge = "too-large"
  case unreadable
  case noPermission = "no-permission"
  case binary
  case notUTF8 = "not-utf8"
  case unusualLineBreaks = "unusual-line-breaks"
  case tooManyLines = "too-many-lines"
  case lineTooLong = "line-too-long"

  var reason: String {
    switch self {
    case .missing: "The file doesn't exist."
    case .noFolder: "The folder doesn't exist."
    case .symlink: "The file is a symbolic link."
    case .directory: "It is a folder."
    case .notRegular: "It is not a regular file."
    case .tooLarge, .tooManyLines: "The file is too large to edit."
    case .unreadable, .noPermission: "The file can't be read."
    case .binary: "It is a binary file."
    case .notUTF8: "The file is not UTF-8."
    case .unusualLineBreaks: "The file has unusual line breaks."
    case .lineTooLong: "The file has a line that is too long."
    }
  }
}

enum EditCheck {
  struct Loaded {
    let data: Data
    let format: EditFormat
  }

  static let nulProbeBytes = 8192

  nonisolated private static func linkRefusal(_ path: String) -> EditRefusal {
    var link = stat()
    guard lstat(path, &link) == 0, link.st_mode & S_IFMT == S_IFLNK else { return .symlink }
    var target = stat()
    if stat(path, &target) == 0 { return .symlink }
    return errno == ENOENT || errno == ENOTDIR ? .missing : .unreadable
  }

  nonisolated private static func hasWideBOM(_ data: Data) -> Bool {
    let head = [UInt8](data.prefix(4))
    return head.starts(with: [0xFF, 0xFE]) || head.starts(with: [0xFE, 0xFF]) || head == [0x00, 0x00, 0xFE, 0xFF]
  }

  nonisolated static func run(path: String, maxLines: Int, maxBytes: Int?) -> Result<Loaded, EditRefusal> {
    var didRead = false
    defer { report("edit-check-read=\(didRead ? 1 : 0)") }
    let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
    guard fd >= 0 else {
      switch errno {
      case ENOENT, ENOTDIR: return .failure(.missing)
      case ELOOP: return .failure(linkRefusal(path))
      case EPERM: return .failure(.noPermission)
      default: return .failure(.unreadable)
      }
    }
    defer { close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0 else { return .failure(.unreadable) }
    if info.st_mode & S_IFMT == S_IFDIR { return .failure(.directory) }
    guard info.st_mode & S_IFMT == S_IFREG else { return .failure(.notRegular) }
    if let maxBytes, info.st_size > maxBytes { return .failure(.tooLarge) }
    didRead = true
    var bytes: [UInt8] = []
    var chunk = [UInt8](repeating: 0, count: 1 << 16)
    while true {
      let count = read(fd, &chunk, chunk.count)
      if count < 0 {
        if errno == EINTR { continue }
        return .failure(errno == EPERM ? .noPermission : .unreadable)
      }
      if count == 0 { break }
      bytes.append(contentsOf: chunk[0..<count])
      if let maxBytes, bytes.count > maxBytes { return .failure(.tooLarge) }
    }
    let data = Data(bytes)
    if hasWideBOM(data) { return .failure(.notUTF8) }
    if data.prefix(nulProbeBytes).contains(0) { return .failure(.binary) }
    switch EditFormat.parse(data) {
    case .success(let format):
      if format.lines.count > maxLines { return .failure(.tooManyLines) }
      if format.lines.contains(where: { $0.utf16.count > DiffDocument.maxColumns }) { return .failure(.lineTooLong) }
      return .success(Loaded(data: data, format: format))
    case .failure(.notUTF8): return .failure(.notUTF8)
    case .failure(.unusualLineBreaks): return .failure(.unusualLineBreaks)
    }
  }
}

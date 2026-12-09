import Foundation

enum IgnoreFilter {
  static func hasTracked(_ paths: [String], workdir: String, gitDirs: [String]) -> Bool {
    var candidates: [String] = []
    for path in paths {
      let inside = path.hasPrefix(workdir + "/")
      let special = path.hasSuffix("/.git") || path.hasSuffix("/.gitignore")
      let inGit = gitDirs.contains { path == $0 || path.hasPrefix($0 + "/") }
      if !inside || special || inGit {
        return true
      }
      candidates.append(path)
    }
    guard let ignored = ignored(candidates, workdir: workdir) else { return true }
    return candidates.contains { !ignored.contains($0) }
  }

  private static func ignored(_ paths: [String], workdir: String) -> Set<String>? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["git", "-C", workdir, "check-ignore", "--stdin", "-z"]
    process.environment = ProcessInfo.processInfo.environment.merging([
      "GIT_OPTIONAL_LOCKS": "0",
      "PATH": gitToolsPath(),
    ]) { $1 }
    let input = Pipe()
    let output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    let data = Data(paths.joined(separator: "\0").utf8 + [0])
    DispatchQueue.global().async {
      try? input.fileHandleForWriting.write(contentsOf: data)
      try? input.fileHandleForWriting.close()
    }
    let result = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus <= 1 else { return nil }
    return Set(result.split(separator: 0).compactMap { String(data: $0, encoding: .utf8) })
  }
}

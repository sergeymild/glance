import Foundation

struct Suggestion: Sendable, Hashable {
  let editor: String
  let sub: String
}

enum ProjectScan {
  private static let skipped: Set<String> = [
    "node_modules", ".build", "build", "Pods", ".git", "DerivedData", "vendor", "dist", ".venv", "venv", "target"
  ]

  private static let bundles: Set<String> = [
    "xcodeproj", "xcworkspace", "app", "framework", "xcframework", "bundle", "xcassets", "appex", "playground", "plugin"
  ]

  private static let general = ["vscode", "cursor", "zed", "sublime"]

  private struct Found {
    let kind: String
    let editors: [String]
    let sub: String
    var native = false
  }

  static func suggestions(root: String) -> [Suggestion] {
    let top = scan(dir: root, sub: "", native: false)
    let native = top.contains { $0.native }
    let seen = Set(top.map(\.kind))
    var found = top
    for sub in children(root) {
      let dir = (root as NSString).appendingPathComponent(sub)
      found += scan(dir: dir, sub: sub, native: native).filter { !seen.contains($0.kind) }
    }
    var result: [Suggestion] = []
    for item in found {
      for editor in item.editors {
        let suggestion = Suggestion(editor: editor, sub: general.contains(editor) ? "" : item.sub)
        if !result.contains(suggestion) {
          result.append(suggestion)
        }
      }
    }
    return result.isEmpty ? general.map { Suggestion(editor: $0, sub: "") } : result
  }

  private static func children(_ root: String) -> [String] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
    return names.sorted().filter { name in
      var isDir: ObjCBool = false
      return !name.hasPrefix(".")
        && !skipped.contains(name)
        && !bundles.contains((name as NSString).pathExtension)
        && FileManager.default.fileExists(atPath: (root as NSString).appendingPathComponent(name), isDirectory: &isDir)
        && isDir.boolValue
    }
  }

  private static func scan(dir: String, sub: String, native: Bool) -> [Found] {
    let names = Set((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
    var result: [Found] = []
    if names.contains("package.json") {
      let rn = reactNative(dir)
      let editors = rn ? ["webstorm", "vscode"] : ["webstorm", "vscode", "cursor", "zed"]
      result.append(Found(kind: "js", editors: editors, sub: sub, native: rn))
    }
    let apple = names.sorted().first { $0.hasSuffix(".xcworkspace") }
      ?? names.sorted().first { $0.hasSuffix(".xcodeproj") }
      ?? (names.contains("Package.swift") ? "Package.swift" : nil)
    if let apple {
      result.append(Found(kind: "apple", editors: ["xcode"], sub: sub.isEmpty ? apple : "\(sub)/\(apple)"))
    } else if names.contains("project.yml"), xcodeGen(dir) {
      result.append(Found(kind: "apple", editors: ["xcode"], sub: sub))
    }
    if !names.isDisjoint(with: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]) {
      result.append(Found(kind: "gradle", editors: native ? ["android"] : ["android", "idea"], sub: sub))
    }
    if !names.isDisjoint(with: ["pyproject.toml", "requirements.txt", "setup.py"]) {
      result.append(Found(kind: "python", editors: ["pycharm", "vscode"], sub: sub))
    }
    if names.contains("Cargo.toml") {
      result.append(Found(kind: "rust", editors: ["rustrover", "vscode", "zed"], sub: sub))
    }
    if names.contains("go.mod") {
      result.append(Found(kind: "go", editors: ["goland", "vscode"], sub: sub))
    }
    return result
  }

  private static func reactNative(_ dir: String) -> Bool {
    let path = (dir as NSString).appendingPathComponent("package.json")
    guard
      let data = FileManager.default.contents(atPath: path),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return false }
    return ["dependencies", "devDependencies", "peerDependencies"].contains { key in
      (json[key] as? [String: Any])?["react-native"] != nil
    }
  }

  private static func xcodeGen(_ dir: String) -> Bool {
    let path = (dir as NSString).appendingPathComponent("project.yml")
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
    return "\n\(text)".contains("\ntargets:")
  }
}

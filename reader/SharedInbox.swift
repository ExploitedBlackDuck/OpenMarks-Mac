import Foundation

// The extension can only stage a URL after confirmation. The working copy
// and its passphrase never enter the app group.
enum SharedInbox {
  static let group = "group.org.offbydefault.OpenMarks.dev"
  enum Problem: Error { case unavailable, invalid, full }

  static func address(_ text: String) -> String? {
    guard text.utf8.count <= 16384 else { return nil }
    let candidates = text.split(whereSeparator: { $0.isWhitespace }).filter {
      $0.lowercased().hasPrefix("https://") || $0.lowercased().hasPrefix("http://")
    }
    guard candidates.count == 1 else { return nil }
    let value = String(candidates[0])
    guard !value.contains("\\"), value.rangeOfCharacter(from: .controlCharacters) == nil,
      let url = URL(string: value), url.host?.isEmpty == false, url.user == nil, url.password == nil
    else { return nil }
    return value
  }

  #if os(iOS)
    static func folder() throws -> URL {
      guard
        let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
      else { throw Problem.unavailable }
      var dir = root.appendingPathComponent("Incoming", isDirectory: true)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      var flags = URLResourceValues()
      flags.isExcludedFromBackup = true
      try dir.setResourceValues(flags)
      return dir
    }
    static func files() throws -> [URL] {
      try FileManager.default.contentsOfDirectory(at: folder(), includingPropertiesForKeys: nil)
        .filter {
          $0.pathExtension == "link"
            && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil
        }
    }
    static func add(_ url: String) throws {
      guard address(url) == url else { throw Problem.invalid }
      guard try files().count < 100 else { throw Problem.full }
      let file = try folder().appendingPathComponent(UUID().uuidString + ".link")
      try Data(url.utf8).write(to: file, options: [.atomic, .completeFileProtection])
    }
    static func list() throws -> [[String: String]] {
      try files().map { file in
        let url = try String(contentsOf: file, encoding: .utf8)
        guard address(url) == url else { throw Problem.invalid }
        return ["id": file.deletingPathExtension().lastPathComponent, "url": url]
      }
    }
    static func remove(_ id: String) throws {
      guard let uuid = UUID(uuidString: id) else { throw Problem.invalid }
      try FileManager.default.removeItem(
        at: folder().appendingPathComponent(uuid.uuidString + ".link"))
    }
  #endif
}

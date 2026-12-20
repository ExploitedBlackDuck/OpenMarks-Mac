import Foundation

// Shared with the native messaging executable. It never opens Library.sqlite.
struct BrowserLink: Codable {
  var title: String
  var url: String
  var collection: String?
  var id: String?

  func valid() -> Bool {
    guard let link = URL(string: url), ["http", "https"].contains(link.scheme?.lowercased() ?? ""),
      link.host?.isEmpty == false, link.user == nil, link.password == nil,
      !url.contains("\\"), url.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
      url.rangeOfCharacter(from: .controlCharacters) == nil
    else { return false }
    return true
  }
}
struct BrowserBatch: Codable {
  var name: String
  var links: [BrowserLink]
  var session: Bool
}
struct BrowserExchange {
  let root: URL
  static let limit = 900_000
  var inbox: URL { root.appendingPathComponent("Inbox", isDirectory: true) }
  var receivers: URL { root.appendingPathComponent("Browsers", isDirectory: true) }
  func snapshot(_ value: Any?) throws -> URL {
    guard let key = value as? String, let uuid = UUID(uuidString: key),
      FileManager.default.fileExists(atPath: receivers.appendingPathComponent(uuid.uuidString).path)
    else { throw CocoaError(.fileReadNoSuchFile) }
    return receivers.appendingPathComponent(uuid.uuidString + ".json")
  }
  func targets() throws -> [String] {
    guard FileManager.default.fileExists(atPath: receivers.path) else { return [] }
    return try FileManager.default.contentsOfDirectory(atPath: receivers.path).filter {
      UUID(uuidString: $0) != nil
    }.sorted()
  }
  static func home() throws -> URL {
    try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
    )
    .appendingPathComponent("OffByDefault/OpenMarks-Development")
  }
  func receive(_ data: Data) throws -> Data {
    guard data.count <= Self.limit,
      let request = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      throw CocoaError(.fileReadCorruptFile)
    }
    if request["op"] as? String == "register" {
      let id = UUID().uuidString
      try FileManager.default.createDirectory(
        at: receivers, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      try Data().write(to: receivers.appendingPathComponent(id), options: .withoutOverwriting)
      return try JSONSerialization.data(withJSONObject: ["target": id])
    }
    if request["op"] as? String == "profile" {
      let snapshot = try snapshot(request["target"])
      let file = try FileHandle(forReadingFrom: snapshot)
      defer { try? file.close() }
      guard let bytes = try file.read(upToCount: Self.limit + 1), bytes.count <= Self.limit else {
        throw CocoaError(.fileReadTooLarge)
      }
      let batch = try JSONDecoder().decode(BrowserBatch.self, from: bytes)
      guard batch.links.allSatisfy({ $0.valid() && $0.collection != nil && $0.id == nil }) else {
        throw CocoaError(.fileReadCorruptFile)
      }
      return try JSONEncoder().encode(batch)
    }
    guard request["op"] as? String == "capture" else {
      throw CocoaError(.fileReadUnsupportedScheme)
    }
    var batch = try JSONDecoder().decode(BrowserBatch.self, from: data)
    guard !batch.links.isEmpty, batch.links.count <= 250, !batch.name.isEmpty,
      batch.name.count <= 160,
      batch.links.allSatisfy({ $0.valid() })
    else { throw CocoaError(.fileReadCorruptFile) }
    for i in batch.links.indices {
      batch.links[i].id = UUID().uuidString
      batch.links[i].collection = nil
    }
    try FileManager.default.createDirectory(
      at: inbox, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let bytes = try JSONEncoder().encode(batch)
    guard bytes.count <= Self.limit else { throw CocoaError(.fileReadTooLarge) }
    try bytes.write(to: inbox.appendingPathComponent(UUID().uuidString + ".json"), options: .atomic)
    return Data("{\"queued\":true}".utf8)
  }
}

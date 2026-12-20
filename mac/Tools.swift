import CryptoKit
import Foundation

func hashData(_ data: Data) -> String {
  SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}
func object(_ bytes: Data) throws -> Object {
  guard let row = try JSONSerialization.jsonObject(with: bytes) as? Object else {
    throw Failure("Invalid library response.")
  }
  return row
}
extension Library {
  var snapshots: URL { directory.appendingPathComponent("History", isDirectory: true) }
  func checkpoint() throws {
    try files.createDirectory(
      at: snapshots, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    _ = try run("publish", folder: snapshots.path)
    _ = try run("verify", folder: snapshots.path)
    if let id = options["seenLibrary"] as? String { try prune(snapshots, id: id) }
  }
  func history(_ id: String) throws -> Object {
    var locations = [("Local", snapshots)]
    var warning = ""
    if let path = options["folder"] as? String {
      if let dest = try? destination(path), dest.identity == options["folderID"] as? String {
        locations.append(("Recovery", URL(fileURLWithPath: path)))
      } else {
        warning = "The recovery folder is unavailable or has changed. Showing local history."
      }
    }
    historyPaths.removeAll()
    var copies = [[String: String]]()
    let prefix = "OpenMarks-" + hashData(Data(id.utf8)).prefix(16) + "-"
    for (label, folder) in locations {
      if folder == snapshots && !files.fileExists(atPath: folder.path) { continue }
      let keys: Set<URLResourceKey> = [.creationDateKey, .isDirectoryKey, .isSymbolicLinkKey]
      let urls = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
      for url in urls where url.lastPathComponent.hasPrefix(prefix) {
        guard let values = try? url.resourceValues(forKeys: keys),
          values.isDirectory == true || url.pathExtension == "omlock",
          values.isSymbolicLink != true,
          let raw = url.lastPathComponent.dropFirst(prefix.count).split(separator: "-").first,
          let n = Int(raw),
          url.pathExtension == "omlock"
            || files.fileExists(atPath: url.appendingPathComponent("COMPLETE").path)
        else { continue }
        let key = UUID().uuidString
        historyPaths[key] = url
        let date = values.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? ""
        let kind = url.pathExtension == "omlock" ? "encrypted" : "plain"
        copies.append([
          "key": key, "order": String(raw), "label": "Revision \(n) · \(date) · \(label) · \(kind)",
        ])
      }
    }
    return [
      "copies": copies.sorted {
        ($0["order"] ?? "").compare($1["order"] ?? "", options: .numeric) == .orderedDescending
      }, "warning": warning,
    ]
  }
  func checked(_ request: Object) throws -> String {
    if let digest = sealedDigest,
      try hashData(Self.read(sealedFile, limit: Self.sealedLimit)) != digest
    {
      throw Failure("Encrypted library changed. Reopen before continuing.")
    }
    let state = try object(run("identity"))
    guard let id = state["library"] as? String, let wanted = request["library"] as? String,
      id.utf8.elementsEqual(wanted.utf8), let rev = state["revision"] as? Int,
      rev == request["revision"] as? Int
    else { throw Failure("This library changed. Reopen it before continuing.") }
    try checkHistory(id, rev, working: true)
    return id
  }
  func tools(_ message: Object, op: String) throws -> Object {
    let id = try checked(message)
    let exchange = BrowserExchange(root: directory)
    switch op {
    case "applyMobile": return try applyMobile(message)
    case "cancelMobile": pendingMobile = nil
    case "finishSync": return try finishSync(message)
    case "cancelSync": pendingSync = nil
    case "profiles":
      guard let list = message["profiles"] as? [Object],
        list.allSatisfy({
          $0["name"] is String && $0["folders"] is [String] && $0["skip"] is [String]
        })
      else { throw Failure("Invalid profile.") }
      var next = options
      next["profiles"] = list
      next["profileLibrary"] = id
      try persist(next)
    case "history": return try history(id)
    case "checkpoint": try checkpoint()
    case "readHistory", "recoverRows":
      guard let key = message["key"] as? String, let path = historyPaths[key] else {
        throw Failure("Refresh the revision list.")
      }
      let bytes: Data
      if path.pathExtension == "omlock" {
        guard let key = protection else {
          throw Failure("Unlock the matching encrypted library first.")
        }
        let (_, doc) = try unpack(Self.read(path, limit: Self.sealedLimit), key, "backup")
        bytes = try memory("inspect", archive: doc)
      } else {
        bytes = try run("inspect-copy", at: path)
      }
      let previous = try object(bytes)
      guard let oldID = previous["library"] as? String, id.utf8.elementsEqual(oldID.utf8),
        let rows = previous["bookmarks"] as? [Object]
      else { throw Failure("This copy belongs to a different library.") }
      if op == "readHistory" {
        if message["comparison"] as? Bool != true { historyDigest = (key, hashData(bytes)) }
        return previous
      }
      guard historyDigest?.0 == key, historyDigest?.1 == hashData(bytes),
        let ids = message["ids"] as? [String]
      else {
        throw Failure("The copy changed. Review it again.")
      }
      let selected = Set(ids.map { Data($0.utf8) })
      let items = rows.filter { selected.contains(Data((($0["id"] as? String) ?? "").utf8)) }
      guard !items.isEmpty, items.count == ids.count else {
        throw Failure("Choose bookmarks from this revision.")
      }
      try checkpoint()
      return try service([
        "op": "merge", "library": id, "revision": message["revision"]!, "items": items,
      ])
    case "receivers": return ["ids": try exchange.targets()]
    case "publishLinks":
      guard let name = message["name"] as? String, let data = message["links"] as? [Object] else {
        throw Failure("Choose links.")
      }
      let links = try JSONDecoder().decode(
        [BrowserLink].self, from: JSONSerialization.data(withJSONObject: data))
      guard !links.isEmpty, links.allSatisfy({ $0.valid() && $0.collection != nil && $0.id == nil })
      else { throw Failure("Invalid links.") }
      let encoded = try JSONEncoder().encode(BrowserBatch(name: name, links: links, session: false))
      guard encoded.count <= BrowserExchange.limit else {
        throw Failure("Select fewer links for the browser.")
      }
      try encoded.write(to: exchange.snapshot(message["target"]), options: .atomic)
    case "clearLinks":
      let url = try exchange.snapshot(message["target"])
      if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
    case "inbox":
      var batches = [Object]()
      if files.fileExists(atPath: exchange.inbox.path) {
        for file in try files.contentsOfDirectory(
          at: exchange.inbox, includingPropertiesForKeys: nil)
        where file.pathExtension == "json"
          && UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil
        {
          let bytes = try Self.read(file, limit: BrowserExchange.limit)
          let batch = try JSONDecoder().decode(BrowserBatch.self, from: bytes)
          var row = try object(JSONEncoder().encode(batch))
          row["key"] = file.deletingPathExtension().lastPathComponent
          batches.append(row)
        }
      }
      return ["batches": batches]
    case "discardBatch":
      guard let key = message["key"] as? String, let uuid = UUID(uuidString: key) else {
        throw Failure("Refresh the inbox.")
      }
      try files.removeItem(at: exchange.inbox.appendingPathComponent(uuid.uuidString + ".json"))
    default: return try extra(message, op: op)
    }
    return [:]
  }
}

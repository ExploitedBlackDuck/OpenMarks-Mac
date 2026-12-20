import Foundation

// The original format contains editable bookmark fields only. Version 2 adds reviewed
// attachments. Neither includes original source files, profile rules or credentials.
struct SyncRow: Codable {
  let id, title, url, collection, notes, description, status, created: String
  let tags: [String]
  let favorite: Bool
  let trashed: String?
  func fields() throws -> Object {
    var row = try object(syncBytes(self))
    if trashed == nil { row["trashed"] = NSNull() }
    return row
  }
}
func syncBytes<T: Encodable>(_ value: T) throws -> Data {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
  return try encoder.encode(value)
}
struct SyncPayload: Codable {
  let format: String
  let library: String
  let bookmarks: [SyncRow]
  var deleted: [String]? = nil
  var files: [SharedFile]? = nil
  func packet() throws -> Data {
    let data = try syncBytes(self)
    let result = try JSONSerialization.data(
      withJSONObject: ["payload": object(data), "sha256": hashData(data)],
      options: [.sortedKeys, .withoutEscapingSlashes])
    guard result.count <= Library.textLimit else { throw Failure("This sync file exceeds 32 MiB.") }
    return result
  }
  static func read(_ data: Data, id: String) throws -> SyncPayload {
    struct Packet: Decodable {
      let payload: SyncPayload
      let sha256: String
    }
    let packet = try JSONDecoder().decode(Packet.self, from: data)
    let p = packet.payload
    guard p.library.utf8.elementsEqual(id.utf8),
      p.format == (p.files == nil ? "openmarks-links-1" : "openmarks-links-2"),
      !p.bookmarks.isEmpty || !(p.deleted ?? []).isEmpty,
      try hashData(syncBytes(p)) == packet.sha256
    else {
      throw Failure("Empty, unrelated or damaged sync file. Both copies are unchanged.")
    }
    let ids = (p.deleted ?? []).map { Data($0.utf8) }
    guard Set(ids).count == ids.count, ids.allSatisfy({ !$0.isEmpty && $0.count <= 256 }),
      Set(ids).isDisjoint(with: p.bookmarks.map { Data($0.id.utf8) })
    else { throw Failure("Invalid deletion records.") }
    return p
  }
}
struct Versioned: Equatable {
  let bytes: Data
  let tag: String
}
protocol Peer {
  var location: String { get }
  func read() throws -> Versioned?
  func put(_ data: Data, replacing: Versioned?) throws
}
struct FolderPeer: Peer {
  let folder: URL
  let pin: String
  var encrypted = false
  var file: URL {
    folder.appendingPathComponent(encrypted ? "OpenMarks.sync.omlock" : "OpenMarks.sync.json")
  }
  var location: String { file.path }
  private func check() throws {
    let attrs = try FileManager.default.attributesOfItem(atPath: folder.path)
    let found =
      "\((attrs[.systemNumber] as? NSNumber)?.uint32Value ?? 0):\((attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0)"
    guard pin == found else { throw Failure("The folder changed. Select it again.") }
  }
  func read() throws -> Versioned? {
    try check()
    var status = stat()
    if lstat(file.path, &status) != 0 && errno == ENOENT { return nil }
    let data = try Library.read(file, limit: Library.textLimit)
    return Versioned(bytes: data, tag: hashData(data))
  }
  func put(_ data: Data, replacing old: Versioned?) throws {
    let fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard fd >= 0 else { throw Failure("Reconnect the selected folder.") }
    defer { close(fd) }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0, try read() == old else {
      throw Failure("The folder is busy or changed. Review again.")
    }
    try data.write(to: file, options: old == nil ? [.withoutOverwriting] : [.atomic])
  }
}

// Each HTTPS request uses a temporary session. Never follow a redirect with
// a credential or a bookmark payload. Stop on a missing strong validator.
final class WebDAVRequest: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  let limit: Int
  init(limit: Int = Library.textLimit) {
    self.limit = limit
    super.init()
  }
  private let finished = DispatchSemaphore(value: 0)
  private var data = Data()
  private var error: Error?
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive bytes: Data) {
    guard data.count + bytes.count <= limit else {
      error = Failure("Response exceeds the download limit.")
      dataTask.cancel()
      return
    }
    data.append(bytes)
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
    if error == nil { error = e }
    finished.signal()
  }
  func perform(_ request: URLRequest, configuration: URLSessionConfiguration) throws -> (
    HTTPURLResponse, Data
  ) {
    configuration.timeoutIntervalForRequest = 20
    configuration.timeoutIntervalForResource = 60
    configuration.httpShouldSetCookies = false
    configuration.urlCredentialStorage = nil
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let task = session.dataTask(with: request)
    task.resume()
    guard finished.wait(timeout: .now() + 65) == .success else {
      throw Failure("Sync timed out. Review again.")
    }
    if let failure = error as? Failure { throw failure }
    if error != nil { throw Failure("Network request failed. Check the connection and review before retrying.") }
    guard let response = task.response as? HTTPURLResponse else {
      throw Failure("Unexpected server reply.")
    }
    return (response, data)
  }
}
struct DAVPeer: Peer {
  let url: URL
  private let auth: String
  var location: String { url.absoluteString }
  var config: URLSessionConfiguration = .ephemeral
  init(_ file: String, user: String, secret: String) throws {
    guard let url = URL(string: file), url.scheme?.lowercased() == "https",
      url.host?.isEmpty == false,
      url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
      ["OpenMarks.sync.json", "OpenMarks.sync.omlock"].contains(url.lastPathComponent),
      !user.contains(":"), !user.isEmpty,
      !secret.isEmpty
    else {
      throw Failure(
        "Enter a full HTTPS file address ending in /OpenMarks.sync.json or /OpenMarks.sync.omlock and an account with an app password."
      )
    }
    self.url = url
    auth = "Basic " + Data((user + ":" + secret).utf8).base64EncodedString()
  }
  private func call(_ body: Data? = nil, _ old: Versioned? = nil) throws -> (HTTPURLResponse, Data)
  {
    var request = URLRequest(url: url)
    request.setValue(auth, forHTTPHeaderField: "Authorization")
    request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
    if let body {
      request.httpMethod = "PUT"
      request.httpBody = body
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.setValue(
        old?.tag ?? "*", forHTTPHeaderField: old == nil ? "If-None-Match" : "If-Match")
    }
    let (response, bytes) = try WebDAVRequest().perform(request, configuration: config)
    guard (body == nil ? [200, 404] : [200, 201, 204]).contains(response.statusCode) else {
      throw Failure("WebDAV returned HTTP \(response.statusCode). Check access and review again.")
    }
    return (response, bytes)
  }
  func read() throws -> Versioned? {
    let (response, bytes) = try call()
    if response.statusCode == 404 { return nil }
    guard let tag = response.value(forHTTPHeaderField: "ETag"), tag.count >= 2,
      tag.hasPrefix("\""), tag.hasSuffix("\""), !tag.dropFirst().dropLast().contains("\"")
    else {
      throw Failure(
        "This server didn't supply a strong ETag. Use a server with conditional updates.")
    }
    return Versioned(bytes: bytes, tag: tag)
  }
  func put(_ data: Data, replacing old: Versioned?) throws { _ = try call(data, old) }
}

struct SyncReview {
  struct Row {
    let here, there: SyncRow?
    let preference: String
  }
  let peer: any Peer
  let baseline: URL
  let original: Versioned?
  let token = UUID().uuidString
  let revision: Int
  let library: String
  let deleted: [String]
  let same: [SyncRow]
  let changes: [Row]
  let requireCheck: Bool
  let filePlan: FileReview?
  let switching: Bool
  let start: Date = Date()
}
extension Library {
  func reviewSync(_ request: Object, peer: any Peer) throws -> Object {
    pendingSync = nil
    let library = try checked(request)
    let revision = request["revision"] as! Int
    let name = hashData(Data((library + "\u{0}" + peer.location).utf8))
    let baseline = directory.appendingPathComponent(
      "Sync-" + name + (protection == nil ? ".json" : ".omlock"))
    var base = [String: String]()
    if files.fileExists(atPath: baseline.path) {
      let bytes = try Self.read(baseline, limit: Self.textLimit)
      base = try JSONDecoder().decode(
        [String: String].self, from: protection?.open(bytes, "baseline") ?? bytes)
    }
    if let dav = peer as? DAVPeer, (dav.url.pathExtension == "omlock") != (protection != nil) {
      throw Failure(
        "Use OpenMarks.sync.omlock for encrypted libraries and OpenMarks.sync.json for unencrypted libraries."
      )
    }
    if let folder = peer as? FolderPeer, folder.encrypted != (protection != nil) {
      throw Failure("Compare the folder again using this library’s current protection.")
    }
    let original = try peer.read()
    guard original != nil || base.isEmpty else {
      throw Failure(
        "A previously synced file is missing. Reconnect it or choose a new destination.")
    }
    let remote = try original.map {
      try SyncPayload.read(protection?.open($0.bytes, "sync") ?? $0.bytes, id: library)
    }
    let withFiles = request["withFiles"] as? Bool == true
    guard withFiles || remote?.files == nil else {
      throw Failure("This destination includes files. Enable file review and compare again.")
    }
    let incoming = remote?.bookmarks ?? []
    let state = try object(run("inspect"))
    guard state["revision"] as? Int == revision, state["library"] as? String == library,
      let raw = state["bookmarks"] as? [Object],
      !raw.isEmpty || !(state["deletedIDs"] as? [String] ?? []).isEmpty
    else { throw Failure("Open a nonempty copy of the original library before syncing.") }
    let local = try JSONDecoder().decode(
      [SyncRow].self, from: JSONSerialization.data(withJSONObject: raw))
    let deleted = Set(
      ((state["deletedIDs"] as? [String] ?? []) + (remote?.deleted ?? [])).map { Data($0.utf8) })
    let blocked = Set(deleted.map { $0.base64EncodedString() })
    let removed = deleted.map { String(decoding: $0, as: UTF8.self) }.sorted()
    func index(_ rows: [SyncRow]) throws -> [String: SyncRow] {
      var map = [String: SyncRow]()
      for b in rows {
        let key = Data(b.id.utf8)
        guard !key.isEmpty,
          map.updateValue(b, forKey: key.base64EncodedString()) == nil
        else {
          throw Failure("Duplicate or permanently deleted ID in the sync file. Review the source.")
        }
      }
      return map
    }
    let left = try index(local)
    let right = try index(incoming)
    // Validate all incoming fields in an isolated Rust database before preview.
    if !incoming.isEmpty {
      var trial = try object(memory("identity"))
      // A new in-memory SQLite library gets its own random ID. Bind the request
      // to that same instance inside the helper.
      trial["op"] = "merge"
      trial["items"] = try incoming.map { try $0.fields() }
      let validated = try object(
        memory("trial", input: JSONSerialization.data(withJSONObject: trial)))
      let values = try JSONDecoder().decode(
        [SyncRow].self, from: JSONSerialization.data(withJSONObject: validated["bookmarks"]!))
      let normalized = try index(values)
      for (key, item) in right {
        guard try syncBytes(normalized[key]) == syncBytes(item) else {
          throw Failure("Sync data would change on import. Review the source.")
        }
      }
    }
    var same = [SyncRow]()
    var changes = [SyncReview.Row]()
    var preview = [Object]()
    var removals = 0
    let keys = Set(left.keys).union(right.keys)
    guard Set(base.keys).isSubset(of: keys.union(blocked)) else {
      throw Failure("Records are missing on both sides. Check your recovery copies.")
    }
    for key in keys.sorted() {
      let a = left[key]
      let b = right[key]
      if blocked.contains(key) {
        if let a, a.trashed == nil {
          throw Failure(
            "Another device permanently deleted “" + a.title
              + "”. Save a separate duplicate if needed, then move the original to Trash before reviewing again."
          )
        }
        if a != nil || b != nil {
          var change: Object = ["preference": "purge"]
          if let a { change["local"] = try a.fields() }
          if let b { change["peer"] = try b.fields() }
          changes.append(.init(here: a, there: b, preference: "purge"))
          preview.append(change)
          removals += 1
        }
        continue
      }
      let aHash = try a.map { hashData(try syncBytes($0)) }
      let bHash = try b.map { hashData(try syncBytes($0)) }
      if let a, aHash == bHash {
        same.append(a)
        continue
      }
      let pref: String
      if b == nil {
        pref = "local"
      } else if a == nil {
        pref = "peer"
      } else if let prior = base[key], prior == aHash {
        pref = "peer"
      } else if let prior = base[key], prior == bHash {
        pref = "local"
      } else {
        pref = "conflict"
      }
      if a != nil && b != nil && (a?.trashed == nil) != (b?.trashed == nil) { removals += 1 }
      var row: Object = ["preference": pref]
      if let a { row["local"] = try a.fields() }
      if let b { row["peer"] = try b.fields() }
      preview.append(row)
      changes.append(.init(here: a, there: b, preference: pref))
    }
    let requireCheck =
      removals > 0 || (original != nil && changes.count >= 10 && changes.count * 4 >= keys.count)
    let filePlan = withFiles ? try FileReview(raw, remote: remote, blocked: blocked) : nil
    let previous = lastSyncLocation ?? options["lastSyncLocation"] as? String
    let switching = previous.map { !$0.utf8.elementsEqual(peer.location.utf8) } ?? false
    _ = try checked(request)
    let plan = SyncReview(
      peer: peer, baseline: baseline, original: original, revision: revision, library: library,
      deleted: removed, same: same, changes: changes, requireCheck: requireCheck,
      filePlan: filePlan, switching: switching)
    pendingSync = plan
    return [
      "token": plan.token, "location": peer.location, "rows": preview, "unchanged": same.count,
      "fileMode": withFiles, "offers": filePlan?.offers.map(\.preview) ?? [],
      "previous": switching ? (previous ?? "") : "",
      "creating": original == nil, "check": requireCheck, "trash": removals,
    ]
  }

  func finishSync(_ request: Object) throws -> Object {
    guard let plan = pendingSync, plan.token == request["token"] as? String,
      Date().timeIntervalSince(plan.start) < 600, plan.revision == request["revision"] as? Int,
      try checked(request) == plan.library, let picks = request["choices"] as? [String],
      picks.count == plan.changes.count, !plan.requireCheck || request["confirmed"] as? Bool == true
    else { throw Failure("Review all changes and confirm the current preview.") }
    guard !plan.switching || request["confirmSwitch"] as? Bool == true else {
      throw Failure("Confirm the destination switch before applying changes.")
    }
    guard plan.filePlan == nil || request["auto"] as? Bool != true else {
      throw Failure("File transfers require manual review.")
    }
    var merged = plan.same
    var patch = [Object]()
    var purge = [String]()
    for (row, pick) in zip(plan.changes, picks) {
      if row.preference == "purge" {
        guard pick == "purge" else { throw Failure("Review permanently deleted items.") }
        if let id = row.here?.id { purge.append(id) }
        continue
      }
      switch pick {
      case "local" where row.here != nil: merged.append(row.here!)
      case "peer" where row.there != nil:
        merged.append(row.there!)
        patch.append(try row.there!.fields())
      default: throw Failure("Choose a version for every conflict.")
      }
    }
    pendingSync = nil
    merged.sort { $0.id.utf8.lexicographicallyPrecedes($1.id.utf8) }
    let (outgoing, incoming) =
      try plan.filePlan?.apply(
        request["selectedFiles"] as? [Int] ?? [], store: self, merged: merged) ?? ([], [])
    let filesToSend: [SharedFile]? = outgoing.isEmpty ? nil : outgoing
    let plain = try SyncPayload(
      format: filesToSend == nil ? "openmarks-links-1" : "openmarks-links-2",
      library: plan.library, bookmarks: merged,
      deleted: plan.deleted.isEmpty ? nil : plan.deleted, files: filesToSend
    ).packet()
    let bytes: Data
    if let key = protection {
      if let old = plan.original, try key.open(old.bytes, "sync") == plain {
        bytes = old.bytes
      } else {
        bytes = try key.seal(plain, "sync")
      }
    } else {
      bytes = plain
    }
    guard bytes.count <= Self.textLimit else { throw Failure("Sync exceeds 32 MiB.") }
    let base = try Dictionary(
      uniqueKeysWithValues: merged.map {
        (Data($0.id.utf8).base64EncodedString(), hashData(try syncBytes($0)))
      })
    let encoded = try syncBytes(base)
    let baseBytes = try protection?.seal(encoded, "baseline") ?? encoded
    guard baseBytes.count <= Self.textLimit else { throw Failure("Sync history exceeds 32 MiB.") }
    try checkpoint()
    if let original = plan.original {
      let backup = snapshots.appendingPathComponent("Peer-" + hashData(original.bytes) + ".json")
      if !files.fileExists(atPath: backup.path) {
        try original.bytes.write(to: backup, options: .atomic)
      }
      guard try Self.read(backup, limit: Self.textLimit) == original.bytes else {
        throw Failure("Couldn't verify the previous remote file.")
      }
    }
    guard try plan.peer.read() == plan.original else {
      throw Failure("Destination changed during review. Compare again.")
    }
    _ = try checked(request)
    if bytes != plan.original?.bytes { try plan.peer.put(bytes, replacing: plan.original) }
    guard try plan.peer.read()?.bytes == bytes else {
      throw Failure("Couldn't verify the destination. Recheck both copies.")
    }
    var response: Object
    do {
      if patch.isEmpty && purge.isEmpty && incoming.isEmpty {
        _ = try checked(request)
        response = [:]
      } else {
        response = try service([
          "op": purge.isEmpty && incoming.isEmpty ? "merge" : "manage", "action": "syncPatch",
          "ids": purge, "incoming": incoming,
          "items": patch, "library": plan.library, "revision": plan.revision,
        ])
      }
    } catch {
      throw Failure(
        "The destination was verified but the local merge failed. Reopen and compare again.")
    }
    do { try baseBytes.write(to: plan.baseline, options: .atomic) } catch {
      response["syncWarning"] =
        "Saved both copies. Couldn't save the comparison history. Check for conflicts next time."
    }
    lastSyncLocation = plan.peer.location
    if options["lastSyncLocation"] as? String != plan.peer.location {
      var updated = options
      updated["lastSyncLocation"] = plan.peer.location
      do { try persist(updated) } catch {
        response["syncWarning"] = "Both copies verified. Couldn’t save the last destination."
      }
    }
    if request["auto"] as? Bool == true { automaticPeer = plan.peer } else { automaticPeer = nil }
    response["automatic"] = automaticPeer != nil
    return response
  }
  func background(_ request: Object) throws -> Object {
    guard let peer = automaticPeer, pendingSync == nil else { return [:] }
    defer { pendingSync = nil }
    let review = try reviewSync(request, peer: peer)
    guard let plan = pendingSync, plan.original != nil, !plan.requireCheck, !plan.switching,
      !plan.changes.contains(where: {
        $0.preference == "conflict" || $0.preference == "purge" || $0.here?.trashed != nil
          || $0.there?.trashed != nil
      }),
      plan.changes.count < 10
    else {
      automaticPeer = nil
      throw Failure("Automatic sync paused. Compare the copies to review changes.")
    }
    if plan.changes.isEmpty { return ["matched": true] }
    var action = request
    action["token"] = review["token"]
    action["choices"] = plan.changes.map { $0.preference }
    action["auto"] = true
    return try finishSync(action)
  }
}

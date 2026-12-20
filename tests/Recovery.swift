// Linked only into the disposable recovery test target.
import Foundation

func verifyTransfers() throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(
    "Transfers-" + UUID().uuidString)
  let fs = FileManager.default
  defer { try? fs.removeItem(at: root) }
  func check(_ ok: Bool, _ what: String) throws {
    if !ok { throw Failure("Check failed for " + what) }
  }
  func refused(_ what: String, _ operation: () throws -> Void) throws {
    do { try operation() } catch { return }
    throw Failure("Accepted " + what)
  }
  let dir = root.appendingPathComponent("local")
  let local = try Library(directory: dir)
  let state = try local.service(["op": "load"])["state"] as! Object
  let copies = root.appendingPathComponent("copies")
  try fs.createDirectory(at: copies, withIntermediateDirectories: false)
  let item: Object = [
    "title": "Offline", "url": "https://example.org/%2F#n", "description": "", "tags": ["Café"],
    "notes": "Café", "favorite": true, "collection": "Saved/Books", "status": "unread",
  ]
  func save(_ revision: Int) throws {
    _ = try local.service([
      "op": "save", "item": item, "revision": revision, "library": state["library"]!,
    ])
  }
  func publish() throws -> URL {
    let reply = try local.run("publish", folder: copies.path)
    return URL(
      fileURLWithPath: String(decoding: reply, as: UTF8.self).trimmingCharacters(in: .newlines))
  }
  func restore(_ store: Library, _ plan: Object) throws {
    _ = try store.service(["op": "restorePrepared", "token": plan["token"]!])
  }
  // A path can reappear on a different device or point at an unrelated folder.
  let destination = root.appendingPathComponent("destination")
  let retained = root.appendingPathComponent("retained")
  let unexpected = root.appendingPathComponent("other")
  let destProfile = root.appendingPathComponent("destination-test")
  let writer = try Library(directory: destProfile)
  let initial = try writer.service(["op": "load"])["state"] as! Object
  try fs.createDirectory(at: destination, withIntermediateDirectories: false)
  let first = try writer.service(["op": "choose"], chosen: destination.path)
  try check((first["copy"] as? Object)?["verified"] as? Int == 0, "initial copy")
  var legacy = writer.options
  legacy.removeValue(forKey: "folderID")
  try writer.persist(legacy)
  let upgrade = try Library(directory: destProfile)
  _ = try upgrade.service(["op": "load"])
  try check(upgrade.options["folderID"] != nil, "verified old destination adopted")
  let nested = destProfile.appendingPathComponent("nested")
  try fs.createDirectory(at: nested, withIntermediateDirectories: false)
  try refused("working folder as destination") {
    _ = try upgrade.service(["op": "choose"], chosen: destProfile.path)
  }
  try refused("nested destination") {
    _ = try upgrade.service(["op": "choose"], chosen: nested.path)
  }
  try check(
    upgrade.options["folder"] as? String == destination.path,
    "retained destination after failed switch")
  let prior = try fs.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil).first!
  let snapshot = try writer.run("read-copy", at: prior)
  let checkRequest: Object = [
    "op": "checkCopy", "library": initial["library"]!, "revision": 0,
  ]
  let priorPrefs = try Data(contentsOf: writer.settings)
  let firstCheck = try writer.service(checkRequest)
  try check(
    (firstCheck["copy"] as? Object)?["verified"] as? Int == 0 && firstCheck["state"] == nil,
    "lightweight verification")
  let marker = prior.appendingPathComponent("COMPLETE")
  let digest = try Data(contentsOf: marker)
  try fs.removeItem(at: marker)
  let incomplete = try writer.service(checkRequest)
  try check((incomplete["copy"] as? Object)?["error"] != nil, "missing marker detected")
  try check(
    try fs.contentsOfDirectory(atPath: destination.path).count == 1 &&
      !fs.fileExists(atPath: marker.path), "checking never publishes a new copy")
  try digest.write(to: marker)
  try fs.moveItem(at: destination, to: retained)
  let offline = try writer.service(checkRequest)
  try check((offline["copy"] as? Object)?["verified"] == nil, "check detects disconnection")
  try fs.moveItem(at: retained, to: destination)
  let online = try writer.service(checkRequest)
  try check((online["copy"] as? Object)?["verified"] as? Int == 0, "check after reconnect")
  try check(try Data(contentsOf: writer.settings) == priorPrefs, "check preserved preferences")
  try refused("verification against an obsolete UI revision") {
    _ = try writer.service(["op": "checkCopy", "library": initial["library"]!, "revision": 1])
  }
  print("PASS read-only checks detected missing marker and offline folder, verified reconnect without publication")
  try fs.moveItem(at: destination, to: retained)
  try fs.createDirectory(at: destination, withIntermediateDirectories: false)
  let legacyDir = root.appendingPathComponent("legacy")
  let oldBuild = try Library(directory: legacyDir)
  try fs.copyItem(at: writer.database, to: oldBuild.database)
  try oldBuild.persist(legacy)
  _ = try oldBuild.service(["op": "load"])
  _ = try oldBuild.service(["op": "retry"])
  try check(
    oldBuild.options["folderID"] == nil && fs.contentsOfDirectory(atPath: destination.path).isEmpty,
    "legacy folder without a verified generation needs confirmation")
  print(
    "PASS older preferences, confirmation for unrecognized destination and failed folder switch")
  let restart = try Library(directory: destProfile)
  let reopened = try restart.service(["op": "load"])
  try check((reopened["copy"] as? Object)?["verified"] == nil, "replacement unverified")
  let saved = try restart.service([
    "op": "save", "item": item, "library": initial["library"]!, "revision": 0,
  ])
  try check((saved["changes"] as? Object)?["revision"] as? Int == 1, "saved locally")
  try check(
    try fs.contentsOfDirectory(atPath: destination.path).isEmpty, "no copy in a replacement folder")
  let unverified = try restart.service(["op": "retry"])
  try check((unverified["copy"] as? Object)?["error"] != nil, "retry refused replacement")
  try fs.moveItem(at: destination, to: unexpected)
  try fs.createSymbolicLink(at: destination, withDestinationURL: unexpected)
  _ = try restart.service(["op": "retry"])
  try check(
    try fs.contentsOfDirectory(atPath: unexpected.path).isEmpty,
    "no copy through a redirected folder")
  try fs.removeItem(at: destination)
  let gone = try restart.service(["op": "retry"])
  try check((gone["copy"] as? Object)?["error"] != nil, "offline folder")
  try fs.moveItem(at: retained, to: destination)
  let recovered = try restart.service(["op": "retry"])
  try check((recovered["copy"] as? Object)?["verified"] as? Int == 1, "original folder reconnected")
  try check(try restart.run("read-copy", at: prior) == snapshot, "previous generation intact")
  let switched = try restart.service(["op": "choose"], chosen: unexpected.path)
  try check((switched["copy"] as? Object)?["verified"] as? Int == 1, "explicit switch")
  _ = try restart.service(["op": "stop"])
  try check(restart.options["folder"] == nil && restart.options["folderID"] == nil, "detached")
  print(
    "PASS offline save, replacement folder, redirected folder, reconnect, previous copy and explicit switch"
  )

  try save(0)
  let old = try publish()
  try save(1)
  let latest = try publish()
  let expected = try local.run("export")
  try refused("restore into an active library") { _ = try local.prepare(old, generation: true) }
  try fs.removeItem(at: local.database)
  let prefs = try Data(contentsOf: local.settings)
  try fs.copyItem(at: old.appendingPathComponent("library.sqlite"), to: local.database)
  let previous = try Data(contentsOf: local.database)
  try refused("an older working database") {
    _ = try Library(directory: dir).service(["op": "load"])
  }
  try check(try Data(contentsOf: local.database) == previous, "preserved older database")
  try check(try Data(contentsOf: local.settings) == prefs, "preserved revision history")
  try fs.removeItem(at: local.database)
  _ = try local.run("init")
  try refused("a replacement working database") {
    _ = try Library(directory: dir).service(["op": "load"])
  }
  try check(try Data(contentsOf: local.settings) == prefs, "preserved identity")
  try fs.removeItem(at: local.database)
  print("PASS refused older and unrelated working databases without losing the remembered revision")
  let missing = try Library(directory: dir)
  let alert = try missing.service(["op": "load"])
  try check(alert["missing"] as? Bool == true && alert["revision"] as? Int == 2, "missing database")
  try refused("stale revision") { _ = try missing.prepare(old, generation: true) }
  let json = root.appendingPathComponent("different.json")
  let different = String(decoding: expected, as: UTF8.self).replacingOccurrences(
    of: state["library"] as! String, with: "unrelated")
  try Data(different.utf8).write(to: json)
  try refused("different library") { _ = try missing.prepare(json, generation: false) }
  let canceled = try missing.prepare(latest, generation: true)
  _ = try missing.service(["op": "cancelRestore", "token": canceled["token"]!])
  try refused("a canceled preview") { try restore(missing, canceled) }
  try check(!fs.fileExists(atPath: missing.database.path), "no implicit replacement")
  let plan = try missing.prepare(latest, generation: true)
  try check(plan["revision"] as? Int == 2 && plan["count"] as? Int == 2, "preview")
  let sentinel = Data("Keep this file".utf8)
  try sentinel.write(to: missing.database)
  try refused("a new file that arrived after preview") { try restore(missing, plan) }
  try check(try Data(contentsOf: missing.database) == sentinel, "concurrent file preserved")
  try fs.removeItem(at: missing.database)
  for suffix in ["-journal", "-shm", "-wal"] {
    let link = URL(fileURLWithPath: missing.database.path + suffix)
    try fs.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("absent"))
    try refused("dangling support file during restore") { try restore(missing, plan) }
    try check(!fs.fileExists(atPath: missing.database.path), "installation blocked")
    try fs.removeItem(at: link)
  }
  print("PASS missing database restore refused dangling journal, shared memory and WAL links")
  try restore(missing, plan)
  try check(try Library(directory: dir).run("export") == expected, "recovered data")
  try refused("reused preview") { try restore(missing, plan) }
  print(
    "PASS missing local database, stale and unrelated copies, cancellation, simultaneous file arrival and full recovery"
  )

  let clean = try Library(directory: root.appendingPathComponent("new"))
  _ = try clean.service(["op": "load"])
  try expected.write(to: json)
  let cached = try clean.prepare(json, generation: false)
  try Data("invalid".utf8).write(to: json)
  try restore(clean, cached)
  try check(try clean.run("export") == expected, "exact preview bytes")
  let other = try Library(directory: root.appendingPathComponent("boundary"))
  _ = try other.service(["op": "load"])
  try refused("bad JSON") { _ = try other.prepare(json, generation: false) }
  try refused("mixed JSON and Markdown") {
    _ = try other.pick([json, root.appendingPathComponent("b.md")], generation: false)
  }
  let boundary = root.appendingPathComponent("boundary.md")
  try Data(repeating: 32, count: Library.textLimit).write(to: boundary)
  try check(
    try Library.read(boundary, limit: Library.textLimit).count == Library.textLimit, "32 MiB text")
  let handle = try FileHandle(forWritingTo: boundary)
  try handle.truncate(atOffset: UInt64(Library.textLimit + 1))
  try refused("oversized Markdown") { _ = try Library.read(boundary, limit: Library.textLimit) }
  try handle.truncate(atOffset: UInt64(Library.jsonLimit + 1))
  try handle.close()
  try refused("oversized JSON") { _ = try Library.read(boundary, limit: Library.jsonLimit) }
  print("PASS invalid JSON, mixed import, exact preview, 32 MiB text boundary and oversized files")
  if let profile = CommandLine.arguments.dropFirst(3).first {
    let interrupted = try Library(directory: URL(fileURLWithPath: profile))
    let previous = try Data(
      contentsOf: interrupted.directory.appendingPathComponent("Expected.json"))
    let loaded = try interrupted.service(["op": "load"])["state"] as! Object
    try check(loaded["revision"] as? Int == 1, "last committed revision")
    try check(try interrupted.run("export") == previous, "all pre-interruption data")
    _ = try interrupted.service([
      "op": "favorite", "ids": ["bm-b"], "revision": 1, "library": loaded["library"]!,
    ])
    let reopened =
      try Library(directory: interrupted.directory).service(["op": "load"])["state"] as! Object
    try check(reopened["revision"] as? Int == 2, "save after rollback")
    print(
      "PASS native restart rolled back an incomplete edit and deletion, exact prior export and subsequent save"
    )
  }
  if let input = CommandLine.arguments.dropFirst(2).first {
    let big = URL(fileURLWithPath: input)
    let selected = try other.pick([big], generation: false) as! Object
    try restore(other, selected)
    let result = try other.run("export")
    try check(
      result.count == Library.jsonLimit && result == Data(contentsOf: big), "large transfer")
    print("PASS large export, native restore and byte equality at \(result.count) bytes")
  }
}

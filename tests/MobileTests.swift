import Foundation

func mobileTests() throws {
  let fm = FileManager.default
  let dir = fm.temporaryDirectory.appendingPathComponent("Mobile-" + UUID().uuidString)
  defer { try? fm.removeItem(at: dir) }
  func require(_ condition: Bool, _ label: String) throws {
    if !condition { throw Failure("Mobile check failed: " + label) }
  }
  func reject(_ label: String, _ body: () throws -> Void) throws {
    do { try body() } catch { return }
    throw Failure("Unexpectedly accepted " + label)
  }
  try require(
    SharedInbox.address("A shared page\nhttps://example.test/?x=5") == "https://example.test/?x=5",
    "URL extraction")
  for bad in [
    "file:///a", "https://a.test https://b.test", "http://user:secret@example.test", "https://",
    "javascript:invalid",
  ] {
    try require(SharedInbox.address(bad) == nil, "shared URL")
  }
  let store = try Library(directory: dir.appendingPathComponent("A"))
  _ = try store.service(["op": "load"])
  func request(_ op: String, _ extra: Object = [:]) throws -> Object {
    var result = try object(store.run("identity"))
    result["op"] = op
    return result.merging(extra) { _, new in new }
  }
  func rows() throws -> [Object] { try object(store.run("inspect"))["bookmarks"] as! [Object] }
  func row(_ id: String) throws -> Object { try rows().first { $0["id"] as? String == id }! }
  let items: [Object] = (1...11).map {
    [
      "id": "id-\($0)", "title": "Example \($0)", "url": "https://example.test/\($0)",
      "notes": "Original \($0)", "collection": "Study", "description": "", "tags": ["one"],
      "favorite": true,
      "status": "unread", "created": "2026-12-13", "source": "private.md",
      "original": "Private original",
    ]
  }
  _ = try store.service(request("import", ["items": items]))
  let pass = "OpenMarks demo 2026"
  let file = dir.appendingPathComponent("Test.omedit")
  let result = dir.appendingPathComponent("Edits.omedit")
  let fresh = dir.appendingPathComponent("New.omedit")
  func selection(_ n: Int) throws -> Object {
    try request("saveMobile", ["name": "Reference shelf", "ids": (1...n).map { "id-\($0)" }])
  }
  if let destination = ProcessInfo.processInfo.environment["OM_MOBILE_DEMO"] {
    _ = try store.saveMobile(selection(11), to: URL(fileURLWithPath: destination), password: pass)
  }
  try reject("weak passphrase") {
    _ = try store.saveMobile(selection(3), to: file, password: "weak")
  }
  _ = try store.saveMobile(selection(5), to: file, password: pass)
  try reject("mobile in reader") {
    _ = try ReadingCopy.open(Data(contentsOf: file), passphrase: pass)
  }
  try reject("wrong mobile password") {
    _ = try store.reviewMobile(request("reviewMobile"), file: file, password: "wrong")
  }
  let other = try Library(directory: dir.appendingPathComponent("B"))
  _ = try other.service(["op": "load"])
  try reject("cross-library selection") {
    _ = try other.reviewMobile(object(other.run("identity")), file: file, password: pass)
  }
  guard let modules = ProcessInfo.processInfo.environment["OM_MODULES"] else {
    print(
      "PASS Apple share parsing and mobile export checks. Set OM_MODULES for the Web Crypto round trip."
    )
    return
  }
  let node = Process()
  node.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  node.arguments = ["node", "tests/mobile.cjs", modules, file.path, result.path, fresh.path]
  try node.run()
  node.waitUntilExit()
  try require(node.terminationStatus == 0, "editor regression")
  _ = try other.enableProtection("different synthetic passphrase")
  let newPlan = try other.reviewMobile(object(other.run("identity")), file: fresh, password: pass)
  try require((newPlan["rows"] as! [Object]).count == 1, "new mobile library")
  var protectedApply = try object(other.run("identity"))
  protectedApply["op"] = "applyMobile"
  protectedApply["picks"] = [0]
  protectedApply["token"] = newPlan["token"]
  protectedApply["confirmed"] = true
  _ = try other.service(protectedApply)
  let encryptedRows = try object(other.run("inspect"))["bookmarks"] as! [Object]
  try require(
    encryptedRows.count == 1 && !fm.fileExists(atPath: other.database.path), "encrypted apply")
  let secureRequest = try object(other.run("identity")).merging(
    ["ids": [encryptedRows[0]["id"]!], "name": "Study"]) { _, new in new }
  try reject("library password reuse") {
    _ = try other.saveMobile(secureRequest, to: file, password: "different synthetic passphrase")
  }
  print("PASS mobile import to protected library and library passphrase reuse rejection")
  for id in ["id-2", "id-5"] {
    var record = try row(id)
    record["notes"] = "Newer on Mac"
    _ = try store.service(request("save", ["item": record]))
  }
  _ = try store.service(request("trash", ["ids": ["id-4"]]))
  _ = try store.service(request("manage", ["action": "purge", "ids": ["id-4"]]))
  func review() throws -> Object {
    try store.reviewMobile(request("reviewMobile"), file: result, password: pass)
  }
  let first = try review()
  let changes = first["rows"] as! [Object]
  try require(
    changes.count == 4 && first["skipped"] as? Int == 1, "unmodified, omitted and deleted entries")
  try require(changes.filter { $0["conflict"] as? Bool == true }.count == 1, "conflict count")
  let picks = changes.indices.filter { changes[$0]["conflict"] as? Bool == false }
  func apply(_ plan: Object, _ chosen: [Int], confirm: Bool = true) throws {
    _ = try store.service(
      request("applyMobile", ["token": plan["token"]!, "picks": chosen, "confirmed": confirm]))
  }
  try reject("unconfirmed changes") { try apply(first, picks, confirm: false) }
  try reject("invalid index") { try apply(first, [55]) }
  try reject("repeated index") { try apply(first, [1, 1]) }
  _ = try store.service(request("trash", ["ids": ["id-11"]]))
  try reject("stale plan with updated revision") { try apply(first, picks) }
  let again = try review()
  try reject("stale token") { try apply(first, picks) }
  try apply(again, picks)
  try reject("double apply") { try apply(again, picks) }
  let updated = try row("id-1")
  try require(
    updated["notes"] as? String == "Mobile notes 👍" && updated["created"] as? String == "2026-12-13"
      && updated["source"] as? String == "private.md"
      && updated["tags"] as? [String] == ["News", "Books"], "edit and source preservation")
  try require(try row("id-2")["notes"] as? String == "Newer on Mac", "conflict kept")
  try require(try row("id-5")["notes"] as? String == "Newer on Mac", "untouched local")
  try require(try row("id-3")["trashed"] is String, "Trash")
  try require(try rows().count == 11, "duplicate URL preserved")
  let last = try review()
  try require((last["rows"] as! [Object]).count == 1, "only unresolved conflict on replay")
  try apply(last, [0])
  try require(try (review()["rows"] as! [Object]).isEmpty, "idempotent return")
  print(
    "PASS mobile round trip, Apple share parser, library binding, deletion protection, revision and token checks, selective conflict handling, source preservation and replay"
  )
}

import Foundation

final class PageStub: URLProtocol, @unchecked Sendable {
  static var icon = Data()
  static var log = [String]()
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let path = request.url!.path
    Self.log.append(request.httpMethod! + " " + request.url!.absoluteString)
    let icon = path == "/favicon.ico"
    let status = path == "/gone" ? 404 : path == "/redirect" ? 301 : 200
    var headers = ["Content-Type": icon ? "image/png" : "text/html"]
    if status == 301 { headers["Location"] = "https://other.invalid/" }
    let reply = HTTPURLResponse(
      url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(
      self,
      didLoad: icon
        ? Self.icon
        : Data(
          "<html><body>local needle<script>secretScript</script><p>Café &amp; tea</p></body></html>"
            .utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
func protectedTests() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent("OM-cipher-" + UUID().uuidString)
  defer { try? fm.removeItem(at: root) }
  func ok(_ yes: Bool, _ label: String) throws { if !yes { throw Failure("Failed " + label) } }
  func refuse(_ label: String, _ block: () throws -> Void) throws {
    do { try block() } catch { return }
    throw Failure("Accepted " + label)
  }
  let a = try Library(directory: root.appendingPathComponent("A"))
  let b = try Library(directory: root.appendingPathComponent("B"))
  let pass = "synthetic checkpoint only"
  _ = try a.service(["op": "load"])
  _ = try b.service(["op": "load"])
  let capture = root.appendingPathComponent("Safari.omcapture")
  let inboxLibrary = try Library(directory: root.appendingPathComponent("Safari"))
  _ = try inboxLibrary.service(["op": "load"])
  let testCapture: Object = [
    "op": "capture", "session": false, "name": "Safari",
    "links": [
      ["title": "Title", "url": "https://example.test/", "notes": "omit", "id": "ignore"]
    ],
  ]
  try JSONSerialization.data(withJSONObject: testCapture).write(to: capture)
  let importRequest = try request(inboxLibrary, "safariCapture")
  _ = try inboxLibrary.readAction(importRequest, file: capture)
  let inbox = try act(inboxLibrary, "inbox")["batches"] as! [Object]
  let link = (inbox.first!["links"] as! [Object])[0]
  try ok(link["id"] as? String != "ignore" && link["notes"] == nil, "capture strips metadata")
  try Data(#"{"op":"register"}"#.utf8).write(to: capture)
  try refuse("non-capture Safari message") {
    _ = try inboxLibrary.readAction(importRequest, file: capture)
  }
  print("PASS Safari file review, ID isolation and non-capture refusal")
  func request(_ store: Library, _ op: String, _ extra: Object = [:]) throws -> Object {
    var req = try object(store.run("identity"))
    req["op"] = op
    return req.merging(extra) { _, v in v }
  }
  @discardableResult func act(_ store: Library, _ op: String, _ extra: Object = [:]) throws
    -> Object
  {
    try store.service(request(store, op, extra))
  }
  let original: Object = [
    "id": "abc", "title": "Private report", "url": "https://example.org/article?q=private#frag",
    "notes": "private marker", "tags": ["news", "shared"], "description": "Desc",
    "collection": "Work/Guides", "status": "read", "favorite": true,
  ]
  let items = ["abc", "second", "gone", "redirect"].map { item -> Object in
    var row = original
    row["id"] = item
    if ["gone", "redirect"].contains(item) { row["url"] = "https://example.org/" + item }
    return row
  }
  try act(a, "import", ["items": items])
  let config = URLSessionConfiguration.ephemeral
  config.protocolClasses = [PageStub.self]
  PageStub.icon = try Data(
    contentsOf: Bundle.main.bundleURL.appendingPathComponent(
      "Contents/Resources/Extensions/Firefox/icon.png"))
  for (id, kind) in [
    ("gone", "check"), ("redirect", "check"), ("abc", "snapshot"), ("abc", "icon"),
  ] {
    let out = try a.website(request(a, "page", ["kind": kind, "id": id]), config: config)
    if id == "gone" { try ok((out["status"] as! String).hasPrefix("404"), "missing page") }
    if id == "redirect" {
      try ok(out["location"] as? String == "https://other.invalid/", "redirect")
    }
  }
  try ok(
    PageStub.log.last == "GET https://example.org/favicon.ico" && PageStub.log.count == 4,
    "origin icon")
  let snap = String(decoding: try a.run("inspect"), as: UTF8.self)
  try ok(snap.contains("local needle") && !snap.contains("secretScript"), "snapshot content")
  print("PASS intercepted link checks, redirects, text snapshot and decoded site icon")
  let attachment = root.appendingPathComponent("sample.bin")
  let bytes = Data([0, 1, 0, 255, 127])
  try bytes.write(to: attachment)
  _ = try a.readAction(request(a, "attachFile", ["id": "abc"]), file: attachment)
  let fs =
    try (object(a.run("inspect"))["bookmarks"] as! [Object]).first {
      $0["id"] as? String == "abc"
    }!["files"] as! [Object]
  let file = fs.first { $0["name"] as? String == "sample.bin" }!["id"]!
  try ok(
    try a.writeAction(request(a, "saveAttachment", ["file": file, "id": "abc"])) == bytes,
    "binary file")
  let profile: Object = [
    "name": "Study", "folders": ["unsorted"], "skip": ["second"], "target": "not portable",
  ]
  try act(a, "profiles", ["profiles": [profile]])
  try act(
    a, "saveSearches", ["searches": [["name": "Reference", "query": "tag:news", "scope": "all"]]])
  let portable = try a.writeAction(request(a, "saveProfiles"))
  try ok(
    !String(decoding: portable, as: UTF8.self).contains("not portable"), "device binding omitted")
  let before = try a.run("export")
  _ = try a.enableProtection(pass)
  try ok(!fm.fileExists(atPath: a.database.path), "removed working sqlite")
  let locked = try Library(directory: a.directory)
  try ok(try locked.service(["op": "load"])["locked"] as? Bool == true, "locked on restart")
  try refuse("wrong passphrase") { _ = try locked.unlockLibrary("wrong") }
  _ = try locked.unlockLibrary(pass)
  try ok(try locked.run("export") == before, "equal complete archive")
  let readerReq = try request(a, "saveReader", ["ids": ["abc"], "name": "QA"])
  let basic = try a.readerCopy(readerReq)
  try ok(
    basic.entries.count == 1 && basic.entries[0].tags == nil && basic.entries[0].notes == nil
      && basic.entries[0].page == nil, "defaults and exclusions")
  try refuse("repeated selection") {
    _ = try a.readerCopy(request(a, "saveReader", ["ids": ["abc", "abc"], "name": "QA"]))
  }
  try refuse("unknown link") {
    _ = try a.readerCopy(request(a, "saveReader", ["ids": ["missing"], "name": "QA"]))
  }
  try refuse("short passphrase") { _ = try basic.encrypted(with: "short") }
  let rich = try request(
    a, "saveReader",
    ["ids": ["abc", "second"], "name": "Café demo", "tags": true, "notes": true, "pages": true])
  let readerPass = "Café test password 7"
  let output = root.appendingPathComponent("Reader.omread")
  try ok(try a.saveReader(rich, to: output, password: readerPass) == 2, "reader count")
  try refuse("library password reuse") {
    _ = try a.saveReader(rich, to: output, password: pass)
  }
  let fileData = try Data(contentsOf: output)
  let opened = try ReadingCopy.open(fileData, passphrase: readerPass)
  try ok(
    opened.entries[0].page?.contains("local needle") == true
      && opened.entries[0].notes == "private marker"
      && opened.entries[0].tags == ["news", "shared"], "reader opt in")
  try ok(
    opened.entries[0].matches(["private", "café", "NEEDLE"])
      && !opened.entries[1].matches(["needle"]), "reader search")
  try ok(try opened.encrypted(with: readerPass) != fileData, "unique salt and nonce")
  try refuse("wrong reader password") { _ = try ReadingCopy.open(fileData, passphrase: pass) }
  var altered = fileData
  let pos = altered.count - 5
  altered[pos] = altered[pos] == 65 ? 66 : 65
  try refuse("reader tag") { _ = try ReadingCopy.open(altered, passphrase: readerPass) }
  try ok(try a.run("export") == before, "read-only portable export")
  if let path = ProcessInfo.processInfo.environment["OM_READER_TEST"] {
    try fileData.write(to: URL(fileURLWithPath: path))
  }
  print(
    "PASS Swift mobile format, opt-in fields, excluded links, duplicate URLs, Unicode, search, unchanged library, wrong passphrase and tamper refusal"
  )

  let backup = root.appendingPathComponent("backup.omlock")
  let data = try a.backupBytes()
  if let path = ProcessInfo.processInfo.environment["OM_PORTABLE_FIXTURE"] {
    let folder = URL(fileURLWithPath: path)
    let local = folder.appendingPathComponent("Protected profile")
    try fm.createDirectory(at: local, withIntermediateDirectories: false)
    try fm.copyItem(at:a.sealedFile,to:local.appendingPathComponent("Library.omlock"))
    try fm.copyItem(at:a.settings,to:local.appendingPathComponent("Preferences.json"))
    try data.write(to:folder.appendingPathComponent("Backup.omlock"), options:.withoutOverwriting)
    try before.write(to:folder.appendingPathComponent("Expected-protected.json"), options:.withoutOverwriting)
  }
  try data.write(to: backup)
  if let path = ProcessInfo.processInfo.environment["OM_TEST_BACKUP"] {
    try data.write(to: URL(fileURLWithPath: path))
  }
  var bad = data
  bad[bad.count - 1] ^= 1
  try refuse("changed backup") { _ = try a.protection!.open(bad, "backup") }
  try refuse("wrong key purpose") { _ = try a.protection!.open(data, "sync") }
  let recovered = try b.enableProtection(pass, restoring: backup)
  try ok(
    (recovered["profiles"] as? [Object])?.count == 1
      && (recovered["searches"] as? [Object])?.count == 1, "portable settings")
  try ok(try b.run("export") == before, "complete encrypted recovery")
  let profiles = root.appendingPathComponent("profiles.json")
  try portable.write(to: profiles)
  let imported = try b.readAction(request(b, "importProfiles"), file: profiles)
  try ok((imported["profiles"] as? [Object])?.count == 2, "nonoverwriting profiles")
  print(
    "PASS encryption migration, restart, wrong password, tamper and domain rejection, settings portability and binary recovery"
  )
  let dest = root.appendingPathComponent("sync")
  try fm.createDirectory(at: dest, withIntermediateDirectories: false)
  let peer = FolderPeer(folder: dest, pin: try a.destination(dest.path).pin, encrypted: true)
  func sync(_ s: Library) throws {
    let plan = try s.reviewSync(request(s, "sync"), peer: peer)
    try act(
      s, "finishSync",
      [
        "token": plan["token"]!, "choices": (plan["rows"] as! [Object]).map { $0["preference"]! },
        "auto": true, "confirmed": true, "confirmSwitch": true,
      ])
  }
  try sync(a)
  try sync(b)
  try act(a, "favorite", ["ids": ["abc"]])
  _ = try act(a, "background")
  _ = try act(b, "background")
  try ok(
    (try object(b.run("inspect"))["bookmarks"] as! [Object]).first {
      $0["id"] as? String == "abc"
    }!["favorite"] as? Bool == false, "automatic peer change")
  try act(a, "trash", ["ids": ["gone"]])
  try refuse("automatic trash") { _ = try act(a, "background") }
  try sync(a)
  try sync(b)
  try act(a, "manage", ["action": "purge", "ids": ["gone"]])
  try sync(a)
  try sync(b)
  try ok(
    (try object(b.run("inspect"))["deletedIDs"] as! [String]).contains("gone"), "remote tombstone")
  let transferBytes = Data("hidden file payload".utf8)
  _ = try a.attach(
    request(a, "attachFile", ["id": "abc"]), bytes: transferBytes, name: "privateattachment.txt",
    type: "text/plain")
  for client in [a, b] {
    let plan = try client.reviewSync(request(client, "sync", ["withFiles": true]), peer: peer)
    let offers = plan["offers"] as! [Object]
    let selected = offers.indices.filter {
      offers[$0]["name"] as? String == "privateattachment.txt"
    }
    try ok(selected.count == 1, "encrypted file review")
    try act(
      client, "finishSync",
      [
        "token": plan["token"]!, "selectedFiles": selected,
        "choices": (plan["rows"] as! [Object]).map { $0["preference"]! }, "confirmed": true,
      ])
  }
  let transferred = try object(b.run("inspect"))["bookmarks"] as! [Object]
  let received = transferred.first { $0["id"] as? String == "abc" }!["files"] as! [Object]
  try ok(
    received.contains { $0["sha"] as? String == hashData(transferBytes) }, "decrypted attachment")
  try ok(
    try Data(contentsOf: peer.file).range(of: Data("privateattachment.txt".utf8)) == nil,
    "private metadata")
  print("PASS encrypted attachment transfer and digest across two isolated libraries")
  try refuse("old writer") { _ = try act(locked, "favorite", ["ids": ["abc"]]) }
  try act(a, "safety", ["retention": 3, "fetchIcons": false])
  for _ in 0..<5 {
    try act(a, "favorite", ["ids": ["abc"]])
    try a.checkpoint()
  }
  try ok(
    try fm.contentsOfDirectory(atPath: a.snapshots.path).filter { $0.hasSuffix(".omlock") }.count
      == 3, "retention")
  let autoBackup = root.appendingPathComponent("copies")
  try fm.createDirectory(at: autoBackup, withIntermediateDirectories: false)
  _ = try a.service(request(a, "choose"), chosen: autoBackup.path)
  try act(a, "manage", ["action": "detach", "id": "abc", "file": file])
  let history = try act(a, "history")
  let list = history["copies"] as! [Object]
  try ok(list.count >= 5, "encrypted external copies")
  _ = try act(a, "readHistory", ["key": list[0]["key"]!])
  // Simulate switching a selected recovery destination. Keep the first copy available
  // for rollback and restore the second copy without access to the first directory.
  let replacement = root.appendingPathComponent("second-folder")
  try fm.createDirectory(at: replacement, withIntermediateDirectories: false)
  let previousFiles = try fm.contentsOfDirectory(at: autoBackup, includingPropertiesForKeys: nil)
  let oldContents = try previousFiles.map { try Data(contentsOf: $0) }
  _ = try a.service(request(a, "choose"), chosen: replacement.path)
  try ok(
    try previousFiles.map { try Data(contentsOf: $0) } == oldContents, "previous folder unchanged")
  try fm.moveItem(at: autoBackup, to: root.appendingPathComponent("offline-folder"))
  let currentCopy = try fm.contentsOfDirectory(at: replacement, includingPropertiesForKeys: nil)
    .first!
  let fresh = try Library(directory: root.appendingPathComponent("fresh-install"))
  _ = try fresh.enableProtection(pass, restoring: currentCopy)
  try ok(try fresh.run("export") == a.run("export"), "recovery after switching")
  try act(a, "favorite", ["ids": ["abc"]])
  let moved = try fm.contentsOfDirectory(at: replacement, includingPropertiesForKeys: nil)
  try ok(moved.count == 2, "subsequent save follows new selection")
  try refuse("missing recovery folder") {
    _ = try a.service(request(a, "choose"), chosen: autoBackup.path)
  }
  try ok(
    a.options["folder"] as? String == replacement.path, "failed switch retains verified destination"
  )
  print(
    "PASS encrypted recovery folder switch, original bytes retained, offline first folder, fresh restore and failed switch fallback"
  )
  for case let path as URL in fm.enumerator(at: root, includingPropertiesForKeys: nil)!
  where !path.hasDirectoryPath {
    let data = try Data(contentsOf: path)
    try ok(
      data.range(of: Data("private marker".utf8)) == nil
        && data.range(of: Data("Private report".utf8)) == nil,
      "plaintext in " + path.lastPathComponent)
  }
  // Exercise the transition in the same directory, retaining the older plain file.
  let c = try Library(directory: root.appendingPathComponent("upgrade"))
  _ = try c.service(["op": "load"])
  try act(c, "import", ["items": items])
  try act(c, "safety", ["retention": 3, "fetchIcons": true])
  let preferences = try c.service(["op": "load"])
  try ok(preferences["fetchIcons"] as? Bool == false, "legacy setting must not enable automatic website requests")
  print("PASS automatic icon requests remain disabled after legacy settings")
  for _ in 0..<5 {
    try act(c, "favorite", ["ids": ["abc"]])
    try c.checkpoint()
  }
  try ok(try fm.contentsOfDirectory(atPath: c.snapshots.path).count == 3, "plain retention")
  let folder = root.appendingPathComponent("transition")
  try fm.createDirectory(at: folder, withIntermediateDirectories: false)
  let oldPeer = FolderPeer(folder: folder, pin: try c.destination(folder.path).pin)
  func push(_ peer: any Peer) throws {
    let plan = try c.reviewSync(request(c, "sync"), peer: peer)
    try act(
      c, "finishSync",
      [
        "token": plan["token"]!, "choices": (plan["rows"] as! [Object]).map { $0["preference"]! },
        "confirmed": true, "confirmSwitch": true,
      ])
  }
  try push(oldPeer)
  let originalFile = try Data(contentsOf: oldPeer.file)
  _ = try c.enableProtection(pass)
  try refuse("plain peer after encryption") { try push(oldPeer) }
  let protectedPeer = FolderPeer(folder: folder, pin: oldPeer.pin, encrypted: true)
  try push(protectedPeer)
  try ok(try Data(contentsOf: oldPeer.file) == originalFile, "plain file remains unchanged")
  try ok(
    try Data(contentsOf: protectedPeer.file).prefix(8) == Protection.magic, "encrypted sibling")
  StubDAV.data = nil
  StubDAV.puts = 0
  StubDAV.mode = 0
  let server = try DAVPeer(
    "https://fixture.invalid/OpenMarks.sync.omlock", user: "tester", secret: "example")
  server.config.protocolClasses = [StubDAV.self]
  try push(server)
  try ok(StubDAV.data?.prefix(8) == Protection.magic, "encrypted WebDAV file")
  try push(server)
  try ok(StubDAV.puts == 1, "unchanged WebDAV")
  let previous = try Data(contentsOf: c.sealedFile)
  try act(c, "favorite", ["ids": ["abc"]])
  try previous.write(to: c.sealedFile, options: .atomic)
  try refuse("encrypted rollback") { _ = try Library(directory: c.directory).unlockLibrary(pass) }
  print("PASS plain retention, same-folder upgrade, encrypted WebDAV and restart rollback check")
  print(
    "PASS encrypted sync, automatic updates, deletion pause, tombstones, stale writers, retention, encrypted history, attachment removal and plaintext scan"
  )
}

#if TRANSFERS
func pilotReturn() throws {
  let fm = FileManager.default
  guard let path = ProcessInfo.processInfo.environment["OM_PILOT_RETURN"] else {
    throw Failure("Choose the temporary exchange folder.")
  }
  let folder = URL(fileURLWithPath: path)
  func url(_ name: String) -> URL { folder.appendingPathComponent(name) }
  let pass = "synthetic checkpoint only"
  func assertOK(_ ok: Bool, _ msg: String) throws { if !ok { throw Failure(msg) } }
  func reject(_ block: () throws -> Void) throws {
    do { try block() } catch { return }
    throw Failure("Expected an invalid backup to fail.")
  }
  let store = try Library(directory: url("Mac"))
  _ = try store.service(["op": "load"])
  func check(_ file: String, _ relation: String) throws {
    let request = try object(store.run("identity"))
    let source = url(file + ".omlock")
    let original = try Data(contentsOf: source)
    let before = try store.run("export")
    let result = try store.checkBackup(request, file: source, pass: pass)
    try assertOK(result["relation"] as? String == relation, "Wrong relation for " + file)
    try assertOK(result["files"] as? Int == 3 && result["profiles"] as? Int == 1, "Wrong backup counts")
    try assertOK(try store.run("export") == before, "Backup check changed the open library.")
    try assertOK(try Data(contentsOf: source) == original, "Backup check changed its source.")
  }
  try check("newer","different")
  _ = try store.enableProtection(pass,restoring:url("same.omlock"))
  let prior = try Data(contentsOf: store.sealedFile)
  try check("same","match")
  try check("newer","newer")
  try assertOK(try Data(contentsOf: store.sealedFile)==prior, "Checking changed ciphertext.")
  let fresh = try Library(directory:url("Restored"))
  _ = try fresh.service(["op":"load"])
  _ = try fresh.enableProtection(pass,restoring:url("newer.omlock"))
  let expected = try Data(contentsOf:url("expected.json"))
  try assertOK(try fresh.run("export") == expected, "Mac restore changed a pilot record.")
  try assertOK(!fm.fileExists(atPath:fresh.database.path), "Plaintext database on encrypted restore.")
  let reopened = try Library(directory:url("Restored"))
  _ = try reopened.unlockLibrary(pass)
  try assertOK(try reopened.run("export") == expected, "Mac restart changed a pilot record.")
  func compare(_ store: Library, _ file: String, _ relation: String) throws {
    let request = try object(store.run("identity"))
    let result = try store.checkBackup(request, file:url(file+".omlock"), pass:pass)
    try assertOK(result["relation"] as? String == relation, "Incorrect comparison for " + file)
  }
  try compare(reopened,"same","older")
  try compare(reopened,"diverged","diverged")
  try compare(reopened,"reordered","match")
  let branch = try Library(directory:url("Branch"))
  _ = try branch.service(["op":"load"])
  _ = try branch.enableProtection(pass,restoring:url("diverged.omlock"))
  try compare(branch,"settings","settings")
  let request = try object(reopened.run("identity"))
  try reject { _ = try reopened.checkBackup(request,file:url("newer.omlock"),pass:"wrong") }
  try reject { _ = try reopened.checkBackup(request,file:reopened.sealedFile,pass:pass) }
  var altered = try Data(contentsOf:url("newer.omlock"))
  altered[44] ^= 1
  try altered.write(to:url("changed.omlock"))
  try reject { _ = try reopened.checkBackup(request,file:url("changed.omlock"),pass:pass) }
  try assertOK(try reopened.run("export") == expected, "Rejected input changed records.")
  print("PASS pilot to Mac encrypted restore, restart, six backup comparisons, wrong passphrase, wrong purpose and altered file")
}
#endif

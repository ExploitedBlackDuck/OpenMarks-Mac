import Foundation

// Intercept requests inside a test-only URLSession. No external service.
final class StubDAV: URLProtocol, @unchecked Sendable {
  static var data: Data?
  static var mode = 0
  static var puts = 0
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    if Self.mode == 3 {
      client?.urlProtocol(self, didFailWithError: NSError(domain: NSURLErrorDomain,
        code: NSURLErrorServerCertificateUntrusted, userInfo: [NSLocalizedDescriptionKey: "CANARY_OM_TRANSPORT_1748"]))
      return
    }
    var code = 200
    var body = Data()
    let etag = "\"\(Self.puts)\""
    if request.url?.host != "fixture.invalid"
      || request.value(forHTTPHeaderField: "Authorization") != "Basic "
        + Data("tester:example".utf8).base64EncodedString()
    {
      code = 403
    } else if request.httpMethod == "PUT" {
      let key = Self.data == nil ? "If-None-Match" : "If-Match"
      if request.value(forHTTPHeaderField: key) != (Self.data == nil ? "*" : etag) || Self.mode == 2
      {
        code = 412
      } else {
        Self.puts += 1
        if let stream = request.httpBodyStream {
          stream.open()
          defer { stream.close() }
          var buf = [UInt8](repeating: 0, count: 8192)
          var bytes = Data()
          while true {
            let n = stream.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            bytes.append(contentsOf: buf.prefix(n))
          }
          Self.data = bytes
        } else {
          Self.data = request.httpBody
        }
        code = 201
      }
    } else if let data = Self.data {
      body = data
    } else {
      code = 404
    }
    let response = HTTPURLResponse(
      url: request.url!, statusCode: code, httpVersion: "HTTP/1.1",
      headerFields: Self.mode == 1 ? [:] : ["ETag": etag])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: body)
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
func verifySync() throws {
  let fs = FileManager.default
  let root = fs.temporaryDirectory.appendingPathComponent("openmarks-tests-" + UUID().uuidString)
  defer { try? fs.removeItem(at: root) }
  func check(_ ok: Bool, _ what: String) throws { if !ok { throw Failure("Failed " + what) } }
  func refuse(_ what: String, _ op: () throws -> Void) throws {
    do { try op() } catch { return }
    throw Failure("Should refuse " + what)
  }
  let a = try Library(directory: root.appendingPathComponent("A"))
  let b = try Library(directory: root.appendingPathComponent("B"))
  _ = try a.service(["op": "load"])
  _ = try b.service(["op": "load"])
  func request(_ store: Library, _ op: String, _ extra: Object = [:]) throws -> Object {
    var body = try object(store.run("identity"))
    body["op"] = op
    return body.merging(extra) { _, new in new }
  }
  @discardableResult func action(_ store: Library, _ op: String, _ extra: Object = [:]) throws
    -> Object
  {
    try store.service(request(store, op, extra))
  }
  func rows(_ store: Library) throws -> [Object] {
    try object(store.run("inspect"))["bookmarks"] as! [Object]
  }
  func edit(_ store: Library, _ id: String, _ text: String) throws {
    var item = try rows(store).first { $0["id"] as? String == id }!
    item["notes"] = text
    try action(store, "save", ["item": item])
  }
  let items = ["a", "b"].map { id -> Object in
    [
      "id": id, "url": "https://example.test/?x=1&y=2", "title": "Guide " + id,
      "collection": "Work/Tests", "status": "unread", "tags": ["Test"], "description": "",
      "favorite": true, "notes": "original", "original": "Do not transfer", "source": "private.md",
    ]
  }
  try action(a, "import", ["items": items])
  let export = try a.run("export")
  _ = try b.run("restore", data: export)
  _ = try b.service(["op": "load"])
  try action(
    a, "profiles", ["profiles": [["name": "Study", "folders": ["stable"], "skip": ["b"]]]])
  let again = try Library(directory: a.directory)
  try check(
    (try again.service(["op": "load"])["profiles"] as? [Object])?.count == 1,
    "profile after restart")
  try action(a, "checkpoint")
  try edit(a, "a", "new")
  try edit(a, "b", "keep")
  let copies = try action(a, "history")["copies"] as! [Object]
  try check(copies.count == 1, "local snapshots")
  let key = copies[0]["key"]!
  let before = try a.run("export")
  _ = try action(a, "readHistory", ["key": key])
  try check(try a.run("export") == before, "read-only history")
  try action(a, "recoverRows", ["key": key, "ids": ["a"]])
  let after = try rows(a)
  try check(
    after.first { $0["id"] as? String == "a" }!["notes"] as? String == "original"
      && after.first { $0["id"] as? String == "b" }!["notes"] as? String == "keep",
    "selective history")
  let undo = try action(a, "history")["copies"] as! [Object]
  let prior = undo.first!["key"]!
  _ = try action(a, "readHistory", ["key": prior])
  try action(a, "recoverRows", ["key": prior, "ids": ["a"]])
  try check(try rows(a).first { $0["id"] as? String == "a" }!["notes"] as? String == "new", "undo")
  try edit(a, "a", "original")
  try edit(a, "b", "original")
  print(
    "PASS profile restart, revision browsing, selective recovery, other edits retained and Undo")

  let folder = root.appendingPathComponent("Peer")
  try fs.createDirectory(at: folder, withIntermediateDirectories: true)
  let peer = FolderPeer(folder: folder, pin: try a.destination(folder.path).pin)
  func review(_ store: Library, _ p: any Peer) throws -> Object {
    try store.reviewSync(request(store, "compare"), peer: p)
  }
  func finish(_ store: Library, _ review: Object, _ choice: String? = nil, _ confirm: Bool = true)
    throws
  {
    let rows = review["rows"] as! [Object]
    let choices = rows.map {
      ($0["preference"] as? String == "conflict" ? choice : nil) ?? ($0["preference"] as! String)
    }
    try action(
      store, "finishSync",
      ["choices": choices, "token": review["token"]!, "confirmed": confirm, "confirmSwitch": true])
  }
  try finish(a, review(a, peer))
  try check(
    !String(decoding: Data(contentsOf: peer.file), as: UTF8.self).contains("private.md"),
    "private source excluded")
  try finish(b, review(b, peer))
  try edit(a, "a", "A1")
  try edit(b, "b", "B1")
  try finish(a, review(a, peer))
  let both = try review(b, peer)
  try check(
    Set((both["rows"] as! [Object]).map { $0["preference"] as! String }) == Set(["peer", "local"]),
    "three way choice")
  try finish(b, both)
  try finish(a, review(a, peer))
  try check(
    Set(try rows(a).map { $0["notes"] as! String }) == Set(["A1", "B1"]), "nonoverlapping merge")
  try action(b, "trash", ["ids": ["a"]])
  try edit(a, "a", "conflict")
  try finish(b, review(b, peer))
  let conflict = try review(a, peer)
  try check((conflict["trash"] as? Int) == 1, "trash conflict")
  try refuse("unresolved edit versus trash") { try finish(a, conflict) }
  try refuse("missing approval") { try finish(a, conflict, "local", false) }
  try finish(a, conflict, "local")
  let stale = try review(b, peer)
  try edit(a, "a", "after review")
  try finish(a, review(a, peer))
  let safe = try b.run("export")
  try refuse("remote race") { try finish(b, stale, "local") }
  try check(try b.run("export") == safe, "unchanged stale local")
  let backup = try Data(contentsOf: peer.file)
  try fs.removeItem(at: peer.file)
  try refuse("missing destination") { _ = try review(a, peer) }
  try Data("{}".utf8).write(to: peer.file)
  try refuse("corrupt data") { _ = try review(a, peer) }
  try backup.write(to: peer.file)
  let replacement = try review(a, peer)
  try fs.moveItem(at: folder, to: root.appendingPathComponent("Detached"))
  try fs.createDirectory(at: folder, withIntermediateDirectories: true)
  try refuse("replaced folder") { try finish(a, replacement) }
  print(
    "PASS two libraries, union and reconciliation, edit versus Trash, stale preview, corruption, missing and replaced folders"
  )
  try refuse("insecure address") {
    _ = try DAVPeer("http://fixture.invalid/OpenMarks.sync.json", user: "t", secret: "x")
  }
  let dav = try DAVPeer(
    "https://fixture.invalid/OpenMarks.sync.json", user: "tester", secret: "example")
  dav.config.protocolClasses = [StubDAV.self]
  StubDAV.mode = 3
  do {
    _ = try review(a, dav)
    throw Failure("Unexpected network success")
  } catch {
    try check(error.localizedDescription == "Network request failed. Check the connection and review before retrying."
      && StubDAV.puts == 0, "Transport must fail closed and suppress raw diagnostic details")
  }
  StubDAV.mode = 0
  print("PASS certificate error redaction and no remote write")
  try finish(a, review(a, dav))
  try check(StubDAV.puts == 1, "conditional creation")
  try edit(a, "a", "dav")
  let rejected = try review(a, dav)
  StubDAV.mode = 2
  try refuse("WebDAV 412") { try finish(a, rejected) }
  StubDAV.mode = 1
  try refuse("missing ETag") { _ = try review(a, dav) }
  StubDAV.mode = 0
  try finish(a, review(a, dav))
  try check(StubDAV.puts == 2, "conditional update")
  print(
    "PASS intercepted WebDAV requests, HTTPS requirement, authentication, conditional writes, ETag, HTTP 412 and readback"
  )
  // Run two isolated libraries and a provider change with matching filenames.
  let firstClient = try Library(directory: root.appendingPathComponent("FilesA"))
  let secondClient = try Library(directory: root.appendingPathComponent("FilesB"))
  for client in [firstClient, secondClient] {
    _ = try client.service(["op": "load"])
    _ = try client.run("restore", data: export)
    _ = try client.service(["op": "load"])
  }
  let fileRoot = root.appendingPathComponent("Files-peer")
  try fs.createDirectory(at: fileRoot, withIntermediateDirectories: true)
  let shared = FolderPeer(folder: fileRoot, pin: try firstClient.destination(fileRoot.path).pin)
  func filesReview(_ client: Library, _ target: any Peer) throws -> Object {
    try client.reviewSync(request(client, "compare", ["withFiles": true]), peer: target)
  }
  func filesApply(
    _ client: Library, _ plan: Object, _ indexes: [Int], confirm: Bool = true, auto: Bool = false
  ) throws {
    let decisions = (plan["rows"] as! [Object]).map { $0["preference"] as! String }
    try action(
      client, "finishSync",
      [
        "choices": decisions, "token": plan["token"]!,
        "confirmed": true, "selectedFiles": indexes, "confirmSwitch": confirm, "auto": auto,
      ])
  }
  let doc = Data("version ONE".utf8)
  let snapshot = Data("https://example.test/\n2026-12-13T10:00:00Z\nOffline article".utf8)
  _ = try firstClient.attach(
    request(firstClient, "attachFile", ["id": "a"]), bytes: doc, name: "proof.pdf",
    type: "application/pdf")
  _ = try firstClient.attach(
    request(firstClient, "attachFile", ["id": "a"]), bytes: snapshot, name: "Article.txt",
    type: "text/x-openmarks-snapshot")
  _ = try firstClient.attach(
    request(firstClient, "attachFile", ["id": "b"]), bytes: doc, name: "skip.txt",
    type: "text/plain")
  _ = try secondClient.attach(
    request(secondClient, "attachFile", ["id": "a"]), bytes: Data([0, 1, 2]), name: "proof.pdf",
    type: "application/pdf")
  try finish(firstClient, review(firstClient, shared))
  let basic = try Data(contentsOf: shared.file)
  let firstPlan = try filesReview(firstClient, shared)
  let outbound = firstPlan["offers"] as! [Object]
  let selected = outbound.indices.filter { outbound[$0]["name"] as? String != "skip.txt" }
  try check(outbound.count == 3 && selected.count == 2, "file review")
  try refuse("file review automatic sync") {
    try filesApply(firstClient, firstPlan, selected, auto: true)
  }
  try refuse("out-of-range file") { try filesApply(firstClient, firstPlan, [99]) }
  try filesApply(firstClient, try filesReview(firstClient, shared), [])
  try check(try Data(contentsOf: shared.file) == basic, "no upgrades without consent")
  try filesApply(firstClient, try filesReview(firstClient, shared), selected)
  let newPacket = try Data(contentsOf: shared.file)
  try check(!String(decoding: newPacket, as: UTF8.self).contains("skip.txt"), "omitted attachment")
  try refuse("silent downgrade") { _ = try review(secondClient, shared) }
  let take = try filesReview(secondClient, shared)
  try check((take["offers"] as! [Object]).count == 3, "two directions")
  try filesApply(secondClient, take, [0, 1, 2])
  let reply = try filesReview(firstClient, shared)
  let offers = reply["offers"] as! [Object]
  let inbound = offers.indices.filter { offers[$0]["upload"] as? Bool == false }
  try check(inbound.count == 1, "new file once")
  try filesApply(firstClient, reply, inbound)
  for client in [firstClient, secondClient] {
    let documents = try rows(client).first { $0["id"] as? String == "a" }!["files"] as! [Object]
    try check(
      Set(documents.compactMap { $0["sha"] as? String })
        == Set([doc, snapshot, Data([0, 1, 2])].map(hashData)), "file versions")
    let repeatPlan = try filesReview(client, shared)
    try check(
      !(repeatPlan["offers"] as! [Object]).contains { $0["upload"] as? Bool == false },
      "idempotent files")
  }
  let last = try Data(contentsOf: shared.file)
  let bad = SharedFile(
    owner: "a", name: "paper", type: "application/pdf", sha: hashData(doc), bytes: Data())
  try refuse("invalid attachment checksum") { try bad.validate() }
  let move = root.appendingPathComponent("New-provider")
  try fs.createDirectory(at: move, withIntermediateDirectories: true)
  let next = FolderPeer(folder: move, pin: try firstClient.destination(move.path).pin)
  let otherPlan = try filesReview(firstClient, next)
  try check(otherPlan["previous"] as? String == shared.location, "switch display")
  try refuse("unconfirmed switch") { try filesApply(firstClient, otherPlan, [], confirm: false) }
  try check(!fs.fileExists(atPath: next.file.path), "unapproved file")
  try filesApply(firstClient, otherPlan, [0])
  try check(
    try Data(contentsOf: shared.file) == last && firstClient.lastSyncLocation == next.location,
    "previous provider intact")
  let reopened = try Library(directory: firstClient.directory)
  _ = try reopened.service(["op": "load"])
  let back = try filesReview(reopened, shared)
  try check(back["previous"] as? String == next.location, "remembered switch")
  print(
    "PASS optional attachments, snapshot, exclusions, simultaneous versions, digest verification, repeat and verified provider switch"
  )
  let previousProvider = try Data(contentsOf: next.file)
  StubDAV.data = nil
  StubDAV.mode = 2
  let failedMove = try filesReview(reopened, dav)
  try refuse("failed provider switch") { try filesApply(reopened, failedMove, [0]) }
  try check(reopened.options["lastSyncLocation"] as? String == next.location && StubDAV.data == nil,
    "rejected switch preserves destination")
  StubDAV.mode = 0
  try filesApply(reopened, filesReview(reopened, dav), [0])
  try check(try Data(contentsOf: next.file) == previousProvider && reopened.lastSyncLocation == dav.location,
    "folder to WebDAV")
  let published = try SyncPayload.read(StubDAV.data!, id: try object(reopened.run("identity"))["library"] as! String)
  try check(published.files?.count == 1, "reviewed WebDAV file count")
  print("PASS folder to simulated WebDAV with file, failed switch rollback and prior destination preserved")
  let host = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/openmarks-browser")
  try BrowserExchange.register(root: root, host: host, browser: 0, id: "")
  try BrowserExchange.register(
    root: root, host: host, browser: 1, id: String(repeating: "a", count: 32))
  try refuse("invalid Chrome ID") {
    try BrowserExchange.register(root: root, host: host, browser: 1, id: "test")
  }
  let exchange = BrowserExchange(root: a.directory)
  let msg: Object = [
    "op": "capture", "name": "Study", "session": true,
    "links": [["title": "Test", "url": "https://example.test/"]],
  ]
  _ = try exchange.receive(JSONSerialization.data(withJSONObject: msg))
  let batches = try action(a, "inbox")["batches"] as! [Object]
  try check(batches.count == 1, "inbox")
  try action(a, "discardBatch", ["key": batches[0]["key"]!])
  let first = try object(exchange.receive(Data(#"{"op":"register"}"#.utf8)))["target"] as! String
  let second = try object(exchange.receive(Data(#"{"op":"register"}"#.utf8)))["target"] as! String
  let profile = try JSONSerialization.data(withJSONObject: ["op": "profile", "target": first])
  let other = try JSONSerialization.data(withJSONObject: ["op": "profile", "target": second])
  try action(
    a, "publishLinks",
    [
      "target": first, "name": "Study",
      "links": [
        ["title": "Test", "url": "https://example.test/", "collection": "Study", "notes": "hidden"]
      ],
    ])
  let sent = try exchange.receive(profile)
  try check(!String(decoding: sent, as: UTF8.self).contains("hidden"), "allowlisted snapshot")
  try refuse("other browser") { _ = try exchange.receive(other) }
  try action(a, "clearLinks", ["target": first])
  try refuse("old browser profile") { _ = try exchange.receive(profile) }
  print(
    "PASS isolated browser pairing manifests, capture, inbox, snapshot field allowlist and revocation"
  )
}

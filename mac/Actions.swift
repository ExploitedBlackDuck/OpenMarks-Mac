import Foundation
import CFNetwork
import ImageIO
import UniformTypeIdentifiers

extension Data {
  var hexText: String {
    let digits = Array("0123456789ABCDEF".utf8)
    var bytes = [UInt8]()
    bytes.reserveCapacity(count * 2)
    for b in self {
      bytes.append(digits[Int(b >> 4)])
      bytes.append(digits[Int(b & 15)])
    }
    return String(decoding: bytes, as: UTF8.self)
  }
  init(hexText: String) throws {
    let bytes = Array(hexText.utf8)
    guard bytes.count.isMultiple(of: 2) else { throw Failure("Incomplete attachment.") }
    func digit(_ value: UInt8) throws -> UInt8 {
      if (48...57).contains(value) { return value - 48 }
      if (65...70).contains(value) { return value - 55 }
      throw Failure("Invalid attachment data.")
    }
    self.init(capacity: bytes.count / 2)
    for i in stride(from: 0, to: bytes.count, by: 2) {
      append(try digit(bytes[i]) << 4 | digit(bytes[i + 1]))
    }
  }
}
extension Library {
  // Only prune verified snapshots with the exact known layout in the selected folder.
  func prune(_ folder: URL, id: String) throws {
    guard let keep = options["retention"] as? Int, [3, 5, 10, 25, 50].contains(keep) else { return }
    let names: Set<String> = [
      "library.sqlite", "COMPLETE", "SHA256SUMS", "schema.sql", "recover.sql", "Read-me.txt",
    ]
    let prefix = copyPrefix(id)
    let urls = try files.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: [.creationDateKey, .isSymbolicLinkKey])
    let candidates = urls.filter {
      $0.lastPathComponent.hasPrefix(prefix)
        && ($0.pathExtension == "omlock") == (protection != nil)
    }
    guard candidates.count > keep else { return }
    var valid = [(URL, Date, Int)]()
    for url in candidates {
      do {
        let meta = try url.resourceValues(forKeys: [.creationDateKey, .isSymbolicLinkKey])
        guard meta.isSymbolicLink == false, let created = meta.creationDate else { continue }
        let state: Object
        if let key = protection {
          let (_, archive) = try unpack(Self.read(url, limit: Self.sealedLimit), key, "backup")
          state = try object(memory("identity", archive: archive))
        } else {
          guard Set(try files.contentsOfDirectory(atPath: url.path)) == names else { continue }
          state = try object(run("inspect-copy", at: url))
        }
        guard state["library"] as? String == id, let rev = state["revision"] as? Int else {
          continue
        }
        valid.append((url, created, rev))
      } catch { continue }
    }
    let current = try object(run("identity"))["revision"] as? Int
    guard valid.contains(where: { $0.2 == current }) else { return }
    valid.sort { a, b in
      if (a.2 == current) != (b.2 == current) { return a.2 == current }
      return a.1 > b.1
    }
    for (url, _, _) in valid.dropFirst(keep) {
      if protection == nil {
        guard Set(try files.contentsOfDirectory(atPath: url.path)) == names else { continue }
        for f in names { try files.removeItem(at: url.appendingPathComponent(f)) }
        _ = rmdir(url.path)
      } else {
        try files.removeItem(at: url)
      }
    }
  }
  func readAction(_ body: Object, file: URL) throws -> Object {
    let id = try checked(body)
    if body["op"] as? String == "safariCapture" {
      let bytes = try Self.read(file, limit: BrowserExchange.limit)
      guard try object(bytes)["op"] as? String == "capture" else {
        throw Failure("Choose a Safari capture file.")
      }
      return try object(BrowserExchange(root: directory).receive(bytes))
    }
    if body["op"] as? String == "attachFile" {
      return try attach(
        body, bytes: Self.read(file, limit: 16 * 1024 * 1024), name: file.lastPathComponent,
        type: UTType(filenameExtension: file.pathExtension)?.preferredMIMEType
          ?? "application/octet-stream")
    }
    let data = try Self.read(file, limit: 4 * 1024 * 1024)
    let json = try object(data)
    guard json["format"] as? String == "openmarks-profiles-1", json["library"] as? String == id,
      let incoming = json["profiles"] as? [Object], let searches = json["searches"] as? [Object],
      incoming.allSatisfy({
        $0["name"] is String && $0["folders"] is [String] && $0["skip"] is [String]
      }),
      searches.allSatisfy({ $0["name"] is String && $0["query"] is String && $0["scope"] is String }
      )
    else { throw Failure("Choose profiles exported from the same library.") }
    let state = try object(run("inspect"))
    let byPath = Dictionary(
      uniqueKeysWithValues: (state["folders"] as? [[String: String]] ?? []).map {
        (Data($0["path"]!.utf8), $0["id"]!)
      })
    let paths = json["paths"] as? [String: String] ?? [:]
    let local = Set(byPath.values)
    let mapped = incoming.map { p -> Object in
      let ids = (p["folders"] as! [String]).compactMap { value in
        local.contains(value) ? value : byPath[Data((paths[value] ?? "").utf8)]
      }
      return ["name": p["name"]!, "folders": ids, "skip": p["skip"]!]
    }
    var next = options
    for (key, rows) in [("profiles", mapped), ("searches", searches)] {
      var all = next[key] as? [Object] ?? []
      for var row in rows {
        let base = row["name"] as! String
        var name = base
        var n = 2
        while all.contains(where: { $0["name"] as? String == name }) {
          name = base + " (\(n))"
          n += 1
        }
        row["name"] = name
        all.append(row)
      }
      next[key] = all
    }
    next["profileLibrary"] = id
    try persist(next)
    return ["profiles": options["profiles"] ?? [], "searches": options["searches"] ?? []]
  }
  func writeAction(_ body: Object) throws -> Data {
    let id = try checked(body)
    switch body["op"] as? String {
    case "saveBackup": return try backupBytes()
    case "saveProfiles":
      var doc = portable()
      doc["format"] = "openmarks-profiles-1"
      doc["library"] = id
      let folders = try object(run("inspect"))["folders"] as? [[String: String]] ?? []
      var paths = [String: String]()
      let used = Set(
        (doc["profiles"] as? [Object] ?? []).flatMap { $0["folders"] as? [String] ?? [] })
      for f in folders where used.contains(f["id"]!) { paths[f["id"]!] = f["path"] }
      doc["paths"] = paths
      return try JSONSerialization.data(
        withJSONObject: doc, options: [.prettyPrinted, .sortedKeys])
    default:
      let file = try object(run("file", data: JSONSerialization.data(withJSONObject: body)))
      guard let hex = file["hex"] as? String, let sha = file["sha"] as? String else {
        throw Failure("Missing attachment.")
      }
      let bytes = try Data(hexText: hex)
      guard hashData(bytes) == sha.lowercased() else {
        throw Failure("Attachment checksum failed.")
      }
      return bytes
    }
  }
  func attach(_ body: Object, bytes: Data, name: String, type: String) throws -> Object {
    var request = body
    request["op"] = "manage"
    request["action"] = "attach"
    request["name"] = name
    request["type"] = type
    request["hex"] = bytes.hexText
    return try service(request)
  }
  func extra(_ body: Object, op: String) throws -> Object {
    switch op {
    case "saveSearches", "safety":
      var opts = options
      if op == "saveSearches", let rows = body["searches"] as? [Object] { opts["searches"] = rows }
      if op == "safety", let keep = body["retention"] as? Int, [0, 3, 5, 10, 25, 50].contains(keep)
      {
        opts["retention"] = keep
        opts["fetchIcons"] = false
      }
      try persist(opts)
      return [:]
    case "background":
      do { return try background(body) } catch {
        automaticPeer = nil
        throw error
      }
    case "stopAuto":
      automaticPeer = nil
      return [:]
    case "page": return try website(body)
    default: throw Failure("Unsupported tool.")
    }
  }
  func website(_ body: Object, config: URLSessionConfiguration = .ephemeral) throws -> Object {
    guard let id = body["id"] as? String,
      let items = try object(run("inspect"))["bookmarks"] as? [Object],
      let b = items.first(where: { $0["id"] as? String == id }), b["trashed"] is NSNull,
      let raw = b["url"] as? String, var parts = URLComponents(string: raw),
      let action = body["kind"] as? String, ["icon", "check", "snapshot"].contains(action),
      let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
      ["https", "http"].contains(parts.scheme?.lowercased() ?? "")
    else { throw Failure("Choose a saved website first.") }
    if action == "icon" {
      guard parts.scheme?.lowercased() == "https", parts.port == nil || parts.port == 443 else {
        throw Failure("Icons require a standard HTTPS site.")
      }
      parts.path = "/favicon.ico"
      parts.query = nil
    }
    parts.fragment = nil
    guard let url = parts.url else { throw Failure("Invalid website.") }
    var request = URLRequest(url: url)
    request.httpMethod = action == "check" ? "HEAD" : "GET"
    request.setValue("OpenMarks/0.5.24", forHTTPHeaderField: "User-Agent")
    let limit = action == "icon" ? 512 * 1024 : 2 * 1024 * 1024
    let result: (HTTPURLResponse, Data)
    #if TRANSFERS
      if config.protocolClasses?.contains(where: { $0 == PageStub.self }) == true {
        result = try WebDAVRequest(limit: limit).perform(request, configuration: config)
      } else {
        result = try publicPage(request, limit)
      }
    #else
      result = try publicPage(request, limit)
    #endif
    let (reply, bytes) = result
    if action == "check" {
      let status = reply.statusCode
      let meaning =
        ([404, 410].contains(status)
          ? "Missing"
          : (300...399).contains(status)
            ? "Redirect" : (200...299).contains(status) ? "Available" : "Inconclusive")
      return [
        "status": "\(status) · \(meaning)",
        "location": reply.value(forHTTPHeaderField: "Location") ?? "",
      ]
    }
    guard reply.statusCode == 200 else {
      throw Failure("HTTP \(reply.statusCode). Redirects aren't followed.")
    }
    if action == "icon" {
      guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
        let w = props[kCGImagePropertyPixelWidth] as? Int,
        let h = props[kCGImagePropertyPixelHeight] as? Int,
        (1...2048).contains(w), (1...2048).contains(h),
        let image = CGImageSourceCreateThumbnailAtIndex(
          source, 0,
          [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
          ] as CFDictionary)
      else { throw Failure("No supported site icon.") }
      let buffer = NSMutableData()
      guard
        let output = CGImageDestinationCreateWithData(
          buffer, UTType.png.identifier as CFString, 1, nil)
      else { throw Failure("Icon conversion failed.") }
      CGImageDestinationAddImage(output, image, nil)
      guard CGImageDestinationFinalize(output) else { throw Failure("Couldn't save icon.") }
      return try attach(
        body, bytes: buffer as Data, name: "favicon.png", type: "image/x-openmarks-icon")
    }
    guard ["text/html", "text/plain", "application/xhtml+xml"].contains(reply.mimeType ?? ""),
      var text = String(data: bytes, encoding: .utf8)
    else { throw Failure("Save a UTF-8 HTML or plain text page.") }
    if reply.mimeType != "text/plain" {
      text = try Self.extractText(text)
    }
    let date = ISO8601DateFormatter().string(from: Date())
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw Failure("No readable page text.")
    }
    let content = Data((raw + "\n" + date + "\n\n" + text).utf8)
    return try attach(
      body, bytes: content, name: "Page " + date.replacingOccurrences(of: ":", with: "-") + ".txt",
      type: "text/x-openmarks-snapshot")
  }
  static func extractText(_ html: String) throws -> String {
    // Parse inert input only. Never render fetched markup or load its subresources.
    guard !html.lowercased().contains("<!entity") else { throw Failure("Unsupported markup.") }
    let document = try XMLDocument(
      xmlString: html, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
    for node in try document.nodes(forXPath: "//script|//style|//noscript|//template|//head") {
      node.detach()
    }
    return try document.nodes(forXPath: "//text()").compactMap {
      $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
    }.filter { !$0.isEmpty }.joined(separator: "\n")
  }
}

// A proxy could resolve the hostname independently of the checked socket.
// Decline the fetch when a proxy is required. Never forward proxy credentials.
private func publicPage(_ request: URLRequest, _ limit: Int) throws -> (HTTPURLResponse, Data) {
  guard let url = request.url,
    let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue(),
    let proxies = CFNetworkCopyProxiesForURL(url as CFURL, settings).takeRetainedValue() as? [NSDictionary],
    proxies.count == 1, proxies[0][kCFProxyTypeKey] as? String == kCFProxyTypeNone as String,
    !ProcessInfo.processInfo.environment.contains(where: {
      ["http_proxy","https_proxy","all_proxy"].contains($0.key.lowercased()) && !$0.value.isEmpty
    })
  else { throw Failure("Page checks need a direct connection. Open the link in your browser instead.") }
  var bytes = Data(count: limit)
  var mime = [CChar](repeating: 0, count: 256)
  var location = [CChar](repeating: 0, count: 4096)
  var length = 0
  let status = bytes.withUnsafeMutableBytes { buffer in
    om_page(url.absoluteString, request.httpMethod == "HEAD" ? 1 : 0,
            buffer.bindMemory(to: UInt8.self).baseAddress, limit, &length, &mime, &location)
  }
  let headers = ["Content-Type": String(cString: mime), "Location": String(cString: location)]
  guard status > 0, let reply = HTTPURLResponse(url: url, statusCode: Int(status),
      httpVersion: nil, headerFields: headers)
  else { throw Failure("Public website unavailable or blocked. Private destinations aren’t supported.") }
  bytes.count = length
  return (reply, bytes)
}

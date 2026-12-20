import Foundation

// A file is additive. Name collisions with different contents are separate versions.
// IDs are local to each device, so compare the owner and exact file metadata instead.
struct SharedFile: Codable {
  let owner, name, type, sha: String
  let bytes: Data

  static func identity(_ owner: String, _ name: String, _ type: String, _ sha: String) throws
    -> Data
  {
    try syncBytes([owner, name, type, sha])
  }
  func identity() throws -> Data { try Self.identity(owner, name, type, sha) }
  func validate() throws {
    guard !name.isEmpty, ![".", ".."].contains(name), !name.contains("/"), !name.contains("\\"),
      name.rangeOfCharacter(from: .controlCharacters) == nil,
      !type.isEmpty, type != "image/x-openmarks-icon", type.utf8.count <= 256,
      type.rangeOfCharacter(from: .controlCharacters) == nil,
      bytes.count <= 16 * 1024 * 1024, hashData(bytes) == sha
    else { throw Failure("A sync attachment is invalid or its digest changed.") }
    if type == "text/x-openmarks-snapshot" {
      guard bytes.count <= 2 * 1024 * 1024, !bytes.contains(0),
        String(data: bytes, encoding: .utf8) != nil
      else { throw Failure("Invalid saved page text in the sync file.") }
    }
  }
}

struct FileReview {
  struct Offer {
    let owner, name, type, sha, title: String
    let size: Int
    let localID: String?
    let incoming: SharedFile?
    var preview: Object {
      [
        "upload": localID != nil, "title": title, "name": name, "size": size, "digest": sha,
        "snapshot": type == "text/x-openmarks-snapshot",
      ]
    }
  }
  var existing = [SharedFile]()
  var offers = [Offer]()

  init(_ raw: [Object], remote: SyncPayload?, blocked: Set<String>) throws {
    let peerOwners = Dictionary(
      uniqueKeysWithValues: (remote?.bookmarks ?? []).map {
        (Data($0.id.utf8), $0)
      })
    var remoteKeys = Set<Data>()
    for file in remote?.files ?? [] {
      try file.validate()
      let id = Data(file.owner.utf8)
      guard peerOwners[id] != nil, remoteKeys.insert(try file.identity()).inserted else {
        throw Failure("Missing parent or duplicate attachment in the sync file.")
      }
      if !blocked.contains(id.base64EncodedString()) { existing.append(file) }
    }
    var localKeys = Set<Data>()
    for row in raw {
      guard let owner = row["id"] as? String, let title = row["title"] as? String,
        !blocked.contains(Data(owner.utf8).base64EncodedString())
      else { continue }
      for f in row["files"] as? [Object] ?? [] {
        guard let file = f["id"] as? String, let name = f["name"] as? String,
          let type = f["type"] as? String, let sha = f["sha"] as? String,
          let size = f["size"] as? Int, type != "image/x-openmarks-icon"
        else { continue }
        let key = try SharedFile.identity(owner, name, type, sha.lowercased())
        if localKeys.insert(key).inserted && !remoteKeys.contains(key) && row["trashed"] is NSNull {
          offers.append(
            Offer(
              owner: owner, name: name, type: type, sha: sha.lowercased(),
              title: title, size: size, localID: file, incoming: nil))
        }
      }
    }
    for file in existing where !localKeys.contains(try file.identity()) {
      let peer = peerOwners[Data(file.owner.utf8)]!
      if peer.trashed == nil {
        offers.append(
          Offer(
            owner: file.owner, name: file.name, type: file.type, sha: file.sha,
            title: peer.title, size: file.bytes.count, localID: nil, incoming: file))
      }
    }
  }

  func apply(_ selected: [Int], store: Library, merged: [SyncRow]) throws -> (
    [SharedFile], [Object]
  ) {
    guard Set(selected).count == selected.count,
      selected.allSatisfy({ offers.indices.contains($0) })
    else { throw Failure("Review the file selection again.") }
    let choices = selected.map { offers[$0] }
    let active = Set(merged.filter { $0.trashed == nil }.map { Data($0.id.utf8) })
    guard choices.allSatisfy({ active.contains(Data($0.owner.utf8)) }) else {
      throw Failure("Uncheck files on bookmarks being moved to Trash.")
    }
    let ids = choices.compactMap(\.localID)
    var content = [Data: Data]()
    if !ids.isEmpty {
      let json = try store.run("sync-files", data: syncBytes(ids))
      struct Blob: Decodable { let id, hex: String }
      for blob in try JSONDecoder().decode([Blob].self, from: json) {
        content[Data(blob.id.utf8)] = try Data(hexText: blob.hex)
      }
    }
    var outgoing = existing
    var incoming = [Object]()
    for choice in choices {
      if let input = choice.incoming {
        incoming.append([
          "id": input.owner, "name": input.name, "type": input.type, "hex": input.bytes.hexText,
        ])
      } else {
        guard let id = choice.localID, let bytes = content[Data(id.utf8)],
          bytes.count == choice.size
        else { throw Failure("An attachment changed. Review again.") }
        let file = SharedFile(
          owner: choice.owner, name: choice.name, type: choice.type, sha: choice.sha, bytes: bytes)
        try file.validate()
        outgoing.append(file)
      }
    }
    return (outgoing, incoming)
  }
}

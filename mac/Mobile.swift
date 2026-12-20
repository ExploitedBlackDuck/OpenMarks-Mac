import Foundation

// Only fields editable on both sides cross this boundary. A missing entry
// never implies deletion. The baseline is for comparison, not authorization.
struct MobileItem: Codable {
  let id, title, url, collection, notes, description, status: String
  let tags: [String]
  let favorite, trashed: Bool
  var base: String?

  init(_ row: SyncRow) {
    id = row.id
    title = row.title
    url = row.url
    collection = row.collection
    notes = row.notes
    description = row.description
    status = row.status
    tags = row.tags
    favorite = row.favorite
    trashed = row.trashed != nil
  }
  func fingerprint() throws -> String {
    var item = self
    item.base = nil
    return try hashData(syncBytes(item))
  }
  func row(_ local: SyncRow?, now: String) -> SyncRow {
    SyncRow(
      id: id, title: title, url: url, collection: collection, notes: notes,
      description: description, status: status, created: local?.created ?? now,
      tags: tags, favorite: favorite, trashed: trashed ? local?.trashed ?? now : nil)
  }
}

struct MobileBook: Codable {
  static let media = "application/vnd.openmarks.mobile+json"
  let format, name, library: String
  let entries: [MobileItem]

  static func open(_ bytes: Data, password: String) throws -> Self {
    guard let data = try? ReadingCopy.unseal(bytes, passphrase: password, kind: media),
      let book = try? JSONDecoder().decode(Self.self, from: data),
      book.format == "openmarks-mobile-1", (1...80).contains(book.name.count),
      book.entries.count <= 5000,
      Set(book.entries.map { Data($0.id.utf8) }).count == book.entries.count
    else { throw Failure("Check the mobile passphrase and choose a valid .omedit file.") }
    return book
  }
}

struct MobileReview {
  let library: String
  let revision: Int
  let token = UUID().uuidString
  let expires = Date().addingTimeInterval(600)
  let rows: [SyncRow]
}

extension Library {
  private func mobileState(_ request: Object) throws -> ([Data: SyncRow], Set<Data>) {
    let state = try object(run("inspect"))
    guard let raw = state["bookmarks"] as? [Object],
      state["revision"] as? Int == request["revision"] as? Int,
      state["library"] as? String == request["library"] as? String
    else { throw Failure("Library changed. Try again.") }
    let all = try JSONDecoder().decode(
      [SyncRow].self, from: JSONSerialization.data(withJSONObject: raw))
    let deleted = Set((state["deletedIDs"] as? [String] ?? []).map { Data($0.utf8) })
    return (Dictionary(uniqueKeysWithValues: all.map { (Data($0.id.utf8), $0) }), deleted)
  }

  func saveMobile(_ request: Object, to destination: URL, password: String) throws -> Int {
    let library = try checked(request)
    guard destination.pathExtension.lowercased() == "omedit",
      let name = request["name"] as? String, (1...80).contains(name.count),
      let ids = request["ids"] as? [String], (1...5000).contains(ids.count),
      Set(ids.map { Data($0.utf8) }).count == ids.count
    else { throw Failure("Name the selection, choose 1 to 5,000 links and save as .omedit.") }
    guard password.trimmingCharacters(in: .whitespacesAndNewlines).count >= 12,
      password.utf8.count <= 4096
    else {
      throw Failure("Choose a distinct mobile passphrase of at least 12 characters.")
    }
    if let protected = protection,
      try Protection(password, salt: protected.salt).secret == protected.secret
    {
      throw Failure("Use a different passphrase from your library.")
    }
    let (rows, _) = try mobileState(request)
    let entries = try ids.map { id in
      guard let row = rows[Data(id.utf8)], row.trashed == nil, row.status != "archived"
      else { throw Failure("Review your selection. A link is missing or no longer active.") }
      var item = MobileItem(row)
      item.base = try item.fingerprint()
      return item
    }
    let book = MobileBook(
      format: "openmarks-mobile-1", name: name, library: library, entries: entries)
    let raw = try syncBytes(book)
    guard raw.count <= ReadingCopy.maxPayload else {
      throw Failure("Select fewer links. The mobile limit is 8 MiB.")
    }
    let data = try ReadingCopy.seal(raw, passphrase: password, kind: MobileBook.media)
    guard try syncBytes(MobileBook.open(data, password: password)) == raw else {
      throw Failure("Mobile verification failed.")
    }
    _ = try checked(request)
    try data.write(to: destination, options: .atomic)
    guard try Self.read(destination, limit: ReadingCopy.maxFile) == data else {
      throw Failure("Couldn’t verify the saved copy.")
    }
    return entries.count
  }

  func reviewMobile(_ request: Object, file: URL, password: String) throws -> Object {
    pendingMobile = nil
    let library = try checked(request)
    let book = try MobileBook.open(Self.read(file, limit: ReadingCopy.maxFile), password: password)
    guard book.library.isEmpty || book.library.utf8.elementsEqual(library.utf8),
      let revision = request["revision"] as? Int
    else { throw Failure("This file belongs to another library. Open its original library first.") }
    let (local, deleted) = try mobileState(request)
    let now = ISO8601DateFormatter().string(from: Date())
    var rows = [SyncRow]()
    var preview = [Object]()
    var skipped = 0
    for item in book.entries {
      let key = Data(item.id.utf8)
      let here = local[key]
      if let base = item.base {
        guard !book.library.isEmpty, base.count == 64, base.allSatisfy({ $0.isHexDigit })
        else { throw Failure("Missing or invalid mobile history.") }
      } else {
        guard item.id.hasPrefix("mobile-"), UUID(uuidString: String(item.id.dropFirst(7))) != nil
        else { throw Failure("Invalid new mobile bookmark ID.") }
      }
      // Never resurrect an old export or create a phone-only item already in Trash.
      if deleted.contains(key) || (here == nil && (item.base != nil || item.trashed)) {
        skipped += 1
        continue
      }
      let incoming = try item.fingerprint()
      let current = try here.map { try MobileItem($0).fingerprint() }
      if item.base == incoming || current == incoming { continue }
      let row = item.row(here, now: now)
      var change: Object = [
        "phone": try row.fields(), "conflict": here != nil && current != item.base,
      ]
      if let here { change["local"] = try here.fields() }
      rows.append(row)
      preview.append(change)
    }
    if !rows.isEmpty {
      let trial: Object = ["op": "merge", "items": try rows.map { try $0.fields() }]
      let state = try object(memory("trial", input: JSONSerialization.data(withJSONObject: trial)))
      guard let raw = state["bookmarks"] as? [Object] else {
        throw Failure("Can’t validate changes.")
      }
      let validated = try JSONDecoder().decode(
        [SyncRow].self, from: JSONSerialization.data(withJSONObject: raw))
      let index = Dictionary(uniqueKeysWithValues: validated.map { (Data($0.id.utf8), $0) })
      for row in rows {
        guard try syncBytes(index[Data(row.id.utf8)]) == syncBytes(row) else {
          throw Failure("Review “" + row.title + "” on the phone. A field would change on import.")
        }
      }
    }
    _ = try checked(request)
    let plan = MobileReview(library: library, revision: revision, rows: rows)
    pendingMobile = rows.isEmpty ? nil : plan
    return ["token": plan.token, "rows": preview, "skipped": skipped, "name": book.name]
  }

  func applyMobile(_ message: Object) throws -> Object {
    guard let plan = pendingMobile, plan.token == message["token"] as? String,
      plan.revision == message["revision"] as? Int, plan.library == message["library"] as? String,
      plan.expires > Date(), let picks = message["picks"] as? [Int],
      !picks.isEmpty, Set(picks).count == picks.count, picks.allSatisfy(plan.rows.indices.contains),
      message["confirmed"] as? Bool == true
    else { throw Failure("Reopen the mobile file and confirm your selection.") }
    pendingMobile = nil
    _ = try checked(message)
    try checkpoint()
    return try service([
      "op": "merge", "items": try picks.map { try plan.rows[$0].fields() },
      "revision": plan.revision, "library": plan.library,
    ])
  }
}

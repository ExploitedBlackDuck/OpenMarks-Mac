import Foundation

extension Library {
  func readerCopy(_ request: Object) throws -> ReadingCopy {
    _ = try checked(request)
    guard let name = request["name"] as? String, !name.isEmpty, name.count <= 80,
      let ids = request["ids"] as? [String], (1...5000).contains(ids.count),
      let rows = try object(run("inspect"))["bookmarks"] as? [Object]
    else {
      throw Failure("Name the reader copy and select 1 to 5,000 active links.")
    }
    // Read user data from the checked revision. The UI passes only the requested fields and IDs.
    var links = [Data: Object]()
    for b in rows {
      if let id = b["id"] as? String, b["trashed"] is NSNull, b["status"] as? String != "archived" {
        links[Data(id.utf8)] = b
      }
    }
    let entries = try ids.map { id -> ReadingCopy.Entry in
      guard let b = links.removeValue(forKey: Data(id.utf8)), let url = b["url"] as? String,
        let title = b["title"] as? String, let collection = b["collection"] as? String
      else {
        throw Failure(
          "Review the selected links again. A bookmark is missing, repeated or no longer active.")
      }
      var page: String?
      if request["pages"] as? Bool == true {
        let files = b["files"] as? [Object] ?? []
        // Snapshot headers contain the URL and capture time. Don't attach an older address after an edit.
        let saved = files.compactMap { file -> (String, String)? in
          guard let text = file["text"] as? String else { return nil }
          let parts = text.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
          guard parts.count == 3, parts[0].utf8.elementsEqual(url.utf8),
            ISO8601DateFormatter().date(from: String(parts[1])) != nil
          else { return nil }
          return (String(parts[1]), String(parts[2]).trimmingCharacters(in: .newlines))
        }
        page = saved.max(by: { $0.0 < $1.0 })?.1
      }
      return .init(
        title: title, url: url, collection: collection,
        tags: request["tags"] as? Bool == true ? b["tags"] as? [String] : nil,
        notes: request["notes"] as? Bool == true ? b["notes"] as? String : nil,
        page: page)
    }
    _ = try checked(request)
    return ReadingCopy(
      format: ReadingCopy.formatID, name: name,
      created: ISO8601DateFormatter().string(from: Date()), entries: entries)
  }

  func saveReader(_ request: Object, to destination: URL, password: String) throws -> Int {
    guard destination.pathExtension.lowercased() == "omread" else {
      throw Failure("Use the .omread extension.")
    }
    if let protected = protection,
      try Protection(password, salt: protected.salt).secret == protected.secret
    {
      throw Failure(
        "Choose a different passphrase for the reader file. It must differ from your library passphrase."
      )
    }
    let copy = try readerCopy(request)
    let data = try copy.encrypted(with: password)
    guard try ReadingCopy.open(data, passphrase: password) == copy else {
      throw Failure("Reader verification failed.")
    }
    try data.write(to: destination, options: .atomic)
    guard try Self.read(destination, limit: ReadingCopy.maxFile) == data else {
      throw Failure("Check the saved reader file. Verification failed.")
    }
    return copy.entries.count
  }
}

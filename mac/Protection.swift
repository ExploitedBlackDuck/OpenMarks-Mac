import Cocoa
import CryptoKit

// Fixed v1 parameters prevent untrusted headers from choosing memory or CPU costs.
struct Protection {
  static let magic = Data("OMLOCK01".utf8)
  let salt: Data
  let secret: SymmetricKey
  init(_ pass: String, salt: Data? = nil) throws {
    let seed = salt ?? SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    guard seed.count == 16, !pass.isEmpty else { throw Failure("Enter your library passphrase.") }
    var material = Data(count: 32)
    defer { material.resetBytes(in: 0..<32) }
    let password = Data(pass.utf8)
    let code = password.withUnsafeBytes { p in
      seed.withUnsafeBytes { s in
        material.withUnsafeMutableBytes { out in
          argon2id_hash_raw(
            3, 65536, 4, p.baseAddress, p.count, s.baseAddress, s.count, out.baseAddress, out.count)
        }
      }
    }
    guard code == 0 else { throw Failure("Couldn't derive the library key.") }
    self.secret = SymmetricKey(data: material)
    self.salt = seed
  }
  func key(_ purpose: String) -> SymmetricKey {
    HKDF<SHA256>.deriveKey(
      inputKeyMaterial: secret, salt: salt, info: Data(("OpenMarks/1/" + purpose).utf8),
      outputByteCount: 32)
  }
  func seal(_ data: Data, _ purpose: String) throws -> Data {
    let header = Self.magic + salt
    guard let body = try AES.GCM.seal(data, using: key(purpose), authenticating: header).combined
    else { throw Failure("Encryption failed.") }
    return header + body
  }
  func open(_ data: Data, _ purpose: String) throws -> Data {
    guard data.count >= 52, data.prefix(24) == Self.magic + salt else {
      throw Failure("Different key or invalid encrypted file.")
    }
    do {
      return try AES.GCM.open(
        AES.GCM.SealedBox(combined: data.dropFirst(24)), using: key(purpose),
        authenticating: data.prefix(24))
    } catch {
      throw Failure("Incorrect passphrase or damaged encrypted data. Nothing was replaced.")
    }
  }
  static func unlock(_ data: Data, pass: String) throws -> Protection {
    guard data.count >= 52, data.prefix(8) == magic else {
      throw Failure("Choose an OpenMarks encrypted file.")
    }
    return try Protection(pass, salt: Data(data.dropFirst(8).prefix(16)))
  }
}

extension Library {
  var sealedFile: URL { directory.appendingPathComponent("Library.omlock") }
  var protectedOnDisk: Bool {
    files.fileExists(atPath: sealedFile.path) || options["protected"] as? Bool == true
  }
  static let sealedLimit = 256 * 1024 * 1024
  func memory(_ command: String, archive: Data = Data(), input: Data = Data()) throws -> Data {
    var size = UInt64(archive.count).bigEndian
    let payload = Data(bytes: &size, count: 8) + archive + input
    return try process("memory", data: payload, folder: command)
  }
  func portable(_ opts: Object? = nil) -> Object {
    let values = opts ?? options
    let profiles = (values["profiles"] as? [Object] ?? []).map {
      $0.filter { ["name", "folders", "skip"].contains($0.key) }
    }
    return ["profiles": profiles, "searches": values["searches"] ?? []]
  }
  func packet(_ key: Protection, _ doc: Data, _ prefs: Object, _ purpose: String) throws -> Data {
    let plain =
      try JSONSerialization.data(withJSONObject: prefs, options: .sortedKeys) + Data([10]) + doc
    let sealed = try key.seal(plain, purpose)
    guard sealed.count <= Self.sealedLimit, try key.open(sealed, purpose) == plain else {
      throw Failure("Couldn't verify the encrypted file within 256 MiB.")
    }
    return sealed
  }
  func unpack(_ data: Data, _ key: Protection, _ purpose: String) throws -> (Object, Data) {
    let decoded = try key.open(data, purpose)
    guard let cut = decoded.firstIndex(of: 10) else { throw Failure("Incomplete library.") }
    return (try object(Data(decoded[..<cut])), Data(decoded[(cut + 1)...]))
  }
  func saveSealed(_ key: Protection, doc: Data, prefs: Object) throws {
    guard let seen = prefs["seenLibrary"] as? String, let revision = prefs["seenRevision"] as? Int
    else { throw Failure("Missing library identity.") }
    let blob = try packet(key, doc, prefs, "local")
    let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard fd >= 0 else { throw Failure("Can't open the working directory.") }
    defer { close(fd) }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Failure("Another save is in progress.") }
    if let digest = sealedDigest {
      guard try hashData(Self.read(sealedFile, limit: Self.sealedLimit)) == digest else {
        throw Failure("Encrypted library changed. Reopen before saving.")
      }
    } else if files.fileExists(atPath: sealedFile.path) {
      throw Failure("Reopen your existing encrypted library.")
    }
    try blob.write(to: sealedFile, options: .atomic)
    guard try Self.read(sealedFile, limit: Self.sealedLimit) == blob else {
      throw Failure("Check the encrypted library before continuing.")
    }
    // Only library identity and revision remain readable after conversion.
    let marker: Object = [
      "protected": true, "initialized": true, "seenLibrary": seen, "seenRevision": revision,
    ]
    try JSONSerialization.data(withJSONObject: marker).write(to: settings, options: .atomic)
    protection = key
    secureDocument = doc
    sealedDigest = hashData(blob)
    options = prefs
  }
  func protectedRun(_ command: String, _ input: Data?) throws -> Data {
    guard let key = protection, let doc = secureDocument else {
      throw Failure("Unlock the library.")
    }
    if command == "export" { return doc }
    let result = try memory(command, archive: doc, input: input ?? Data())
    if ["apply", "apply-delta", "restore"].contains(command) {
      guard let cut = result.firstIndex(of: 10) else { throw Failure("Missing updated library.") }
      let state = Data(result[..<cut])
      let fresh = Data(result[(cut + 1)...])
      var next = options
      let info = try object(state)
      next["seenRevision"] = info["revision"]
      next["seenLibrary"] = info["library"]
      try saveSealed(key, doc: fresh, prefs: next)
      return state
    }
    return result
  }
  func enableProtection(_ pass: String, restoring file: URL? = nil) throws -> Object {
    guard protection == nil, !files.fileExists(atPath: sealedFile.path) else {
      throw Failure("An encrypted library already exists.")
    }
    let key: Protection
    let doc: Data
    var next = options
    if let file {
      if files.fileExists(atPath: database.path),
        try object(process("identity"))["revision"] as? Int != 0
      {
        throw Failure("Restore into an empty library.")
      }
      let data = try Self.read(file, limit: Self.sealedLimit)
      key = try Protection.unlock(data, pass: pass)
      let (prefs, archive) = try unpack(data, key, "backup")
      doc = archive
      next = portable(prefs)
    } else {
      guard pass.count >= 12 else {
        throw Failure("Use a unique passphrase with at least 12 characters.")
      }
      key = try Protection(pass)
      doc = try process("export")
    }
    let check = try object(memory("inspect", archive: doc))
    guard let id = check["library"] as? String, let rev = check["revision"] as? Int else {
      throw Failure("Invalid library.")
    }
    try checkHistory(id, rev, working: false)
    next["seenLibrary"] = id
    next["seenRevision"] = rev
    next["profileLibrary"] = id
    next["initialized"] = true
    next["protected"] = true
    for suffix in ["-wal", "-shm", "-journal"]
    where files.fileExists(atPath: database.path + suffix) {
      throw Failure("SQLite support files remain. Close the other writer and retry.")
    }
    if file == nil, try process("export") != doc {
      throw Failure("The library changed during conversion.")
    }
    try saveSealed(key, doc: doc, prefs: next)
    if files.fileExists(atPath: database.path) { try files.removeItem(at: database) }
    pendingMobile = nil
    pendingSync = nil
    automaticPeer = nil
    return try service(["op": "load"])
  }
  func unlockLibrary(_ pass: String) throws -> Object {
    let bytes = try Self.read(sealedFile, limit: Self.sealedLimit)
    let key = try Protection.unlock(bytes, pass: pass)
    let (prefs, doc) = try unpack(bytes, key, "local")
    let info = try object(memory("identity", archive: doc))
    guard let id = info["library"] as? String, let rev = info["revision"] as? Int else {
      throw Failure("Invalid library.")
    }
    try checkHistory(id, rev, working: true)
    options = prefs
    secureDocument = doc
    protection = key
    sealedDigest = hashData(bytes)
    var result = try service(["op": "load"])
    if files.fileExists(atPath: database.path) {
      result["warning"] =
        "A previous unencrypted database also exists. Preserve both copies and check the conversion."
    }
    return result
  }
  // Inspect a separate backup without installing its key, settings or records.
  func checkBackup(_ request: Object, file: URL, pass: String) throws -> Object {
    let current = try checked(request)
    let bytes = try Self.read(file, limit: Self.sealedLimit)
    let key = try Protection.unlock(bytes, pass: pass)
    let (prefs, doc) = try unpack(bytes, key, "backup")
    let info = try object(memory("report", archive: doc))
    guard let library = info["library"] as? String, let revision = info["revision"] as? Int,
      let here = request["revision"] as? Int, let digest = info["digest"] as? String,
      let count = info["count"] as? Int, let trash = info["trash"] as? Int,
      let attachments = info["files"] as? Int,
      let profiles = prefs["profiles"] as? [Object], let searches = prefs["searches"] as? [Object]
    else { throw Failure("Missing archive or settings information.") }
    let relation: String
    if !library.utf8.elementsEqual(current.utf8) {
      relation = "different"
    } else if revision < here {
      relation = "older"
    } else if revision > here {
      relation = "newer"
    } else {
      let live = try object(memory("report", archive: run("export")))
      let settings = try JSONSerialization.data(withJSONObject: portable(), options: .sortedKeys)
      let other = try JSONSerialization.data(withJSONObject: portable(prefs), options: .sortedKeys)
      if live["digest"] as? String != digest {
        relation = "diverged"
      } else {
        relation = settings == other ? "match" : "settings"
      }
    }
    _ = try checked(request)
    guard try Self.read(file, limit: Self.sealedLimit) == bytes else {
      throw Failure("The selected backup changed. Check it again.")
    }
    return [
      "relation": relation, "revision": revision, "current": here, "count": count,
      "trash": trash, "files": attachments, "profiles": profiles.count, "searches": searches.count,
    ]
  }
  func backupBytes() throws -> Data {
    guard let key = protection, let doc = secureDocument else {
      throw Failure("Enable encryption first.")
    }
    return try packet(key, doc, portable(), "backup")
  }
  func protectedCopy(folder: URL, verify: Bool) throws {
    guard let key = protection, let doc = secureDocument else { throw Failure("Unlock first.") }
    let state = try object(memory("identity", archive: doc))
    let prefix = copyPrefix(state["library"] as! String) + String(state["revision"] as! Int) + "-"
    let candidates = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    for file in candidates
    where file.lastPathComponent.hasPrefix(prefix) && file.pathExtension == "omlock" {
      if let (prefs, old) = try? unpack(Self.read(file, limit: Self.sealedLimit), key, "backup"),
        old == doc,
        try JSONSerialization.data(withJSONObject: prefs, options: .sortedKeys)
          == JSONSerialization.data(withJSONObject: portable(), options: .sortedKeys)
      {
        return
      }
    }
    guard !verify else { throw Failure("No matching encrypted copy yet. Choose Retry.") }
    let file = folder.appendingPathComponent(prefix + UUID().uuidString + ".omlock")
    let data = try backupBytes()
    try data.write(to: file, options: .atomic)
    guard try Self.read(file, limit: Self.sealedLimit) == data else {
      throw Failure("Backup verification failed.")
    }
  }
  func copyPrefix(_ id: String) -> String {
    "OpenMarks-" + hashData(Data(id.utf8)).prefix(16) + "-"
  }
}

extension Shell {
  func passwordPrompt(create: Bool, reader: Bool = false, mobile: Bool = false, checking: Bool = false) throws -> String? {
    let panel = NSAlert()
    panel.messageText = create ? "Encrypt this library?" : "Unlock encrypted library"
    panel.informativeText =
      create
      ? "Use at least 12 characters. Losing the passphrase means losing access. After verification, OpenMarks removes the working SQLite file. Earlier snapshots, browser captures, exported files and previous sync files can still contain readable data."
      : "Enter your library passphrase. It isn’t saved."
    if checking {
      panel.messageText = "Check encrypted backup"
      panel.informativeText = "Enter the passphrase for the selected backup. This checks the file without restoring it or changing your library."
    }
    if reader {
      panel.messageText = "Encrypt the selected bookmarks?"
      panel.informativeText =
        "Choose a unique reader passphrase of at least 12 characters. Use a different passphrase from your library. If you forget it, you can export again. Your library stays unchanged."
    }
    if mobile {
      panel.messageText = create ? "Include private notes and tags?" : "Compare mobile edits"
      panel.informativeText = create
        ? "All editable fields and identifiers for the checked links will be included. Attachments and saved pages stay here. Use a unique mobile passphrase of at least 12 characters."
        : "Enter the mobile file passphrase. You’ll choose which changes to keep."
    }
    let password = NSSecureTextField(
      frame: NSRect(x: 0, y: create ? 36 : 0, width: 370, height: 28))
    let again = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 370, height: 28))
    password.placeholderString = "Passphrase"
    again.placeholderString = "Repeat passphrase"
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 370, height: create ? 66 : 30))
    view.addSubview(password)
    if create {
      view.addSubview(again)
      password.nextKeyView = again
    }
    panel.accessoryView = view
    panel.window.initialFirstResponder = password
    panel.addButton(withTitle: (reader || mobile || checking) ? "Continue" : create ? "Encrypt and replace" : "Unlock")
    panel.addButton(withTitle: "Cancel")
    guard panel.runModal() == .alertFirstButtonReturn else { return nil }
    guard !create || password.stringValue.utf8.elementsEqual(again.stringValue.utf8) else {
      throw Failure("Passphrases don't match.")
    }
    return password.stringValue
  }
}

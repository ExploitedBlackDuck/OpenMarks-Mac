import Cocoa
import Quartz
import UniformTypeIdentifiers
import WebKit

typealias Object = [String: Any]
typealias Reply = (Any?, String?) -> Void
struct Failure: LocalizedError {
  let errorDescription: String?
  init(_ reason: String) { errorDescription = reason }
}

// Only the native shell selects paths. The web view gets no filesystem API.
final class Library {
  let directory: URL
  let binary: URL
  let database: URL
  let settings: URL
  var options: Object
  private var preview: (token: String, bytes: Data, missing: Bool)?
  var protection: Protection?
  var secureDocument: Data?
  var sealedDigest: String?
  var automaticPeer: (any Peer)?
  var pendingMobile: MobileReview?
  var pendingSync: SyncReview?
  var lastSyncLocation: String?
  var historyPaths = [String: URL]()
  var historyDigest: (String, String)?
  private var missing = false
  let files = FileManager.default

  init(directory: URL) throws {
    self.directory = directory
    database = directory.appendingPathComponent("Library.sqlite")
    settings = directory.appendingPathComponent("Preferences.json")
    binary = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/openmarks")
    try files.createDirectory(
      at: directory, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    if files.fileExists(atPath: settings.path) {
      guard
        let prefs = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? Object
      else { throw Failure("Couldn't read the preferences file.") }
      options = prefs
    } else {
      options = [:]
    }
  }

  func persist(_ next: Object) throws {
    if let key = protection, let doc = secureDocument {
      try saveSealed(key, doc: doc, prefs: next)
      return
    }
    guard !protectedOnDisk else { throw Failure("Unlock the library first.") }
    try JSONSerialization.data(withJSONObject: next, options: [.prettyPrinted, .sortedKeys])
      .write(to: settings, options: .atomic)
    options = next
  }
  func run(
    _ command: String, data: Data? = nil, folder: String? = nil, pin: String? = nil,
    at path: URL? = nil
  ) throws -> Data {
    if path == nil && protection != nil {
      if let folder, ["publish", "verify"].contains(command) {
        try protectedCopy(folder: URL(fileURLWithPath: folder), verify: command == "verify")
        return Data()
      }
      return try protectedRun(command, data)
    }
    guard path != nil || !protectedOnDisk else { throw Failure("Unlock the library first.") }
    return try process(command, data: data, folder: folder, pin: pin, at: path)
  }
  func process(
    _ command: String, data: Data? = nil, folder: String? = nil, pin: String? = nil,
    at path: URL? = nil
  ) throws
    -> Data
  {
    let process = Process()
    let input = Pipe()
    let output = Pipe()
    process.executableURL = binary
    process.arguments =
      [command, (path ?? database).path] + (folder.map { [$0] } ?? []) + (pin.map { [$0] } ?? [])
    process.standardInput = input
    process.standardOutput = output
    process.standardError = output
    try process.run()
    if let data { try input.fileHandleForWriting.write(contentsOf: data) }
    try input.fileHandleForWriting.close()
    let response = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw Failure(
        String(decoding: response, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
    return response
  }

  static let textLimit = 32 * 1024 * 1024
  static let jsonLimit = 128 * 1024 * 1024

  // Read only the file the user picked. Never send a full exchange file through WebKit.
  static func read(_ file: URL, limit: Int) throws -> Data {
    let info = try file.resourceValues(forKeys: [
      .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
    ])
    guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
      size <= limit
    else {
      throw Failure("Choose a regular file up to \(limit / 1_048_576) MiB.")
    }
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    let data = try handle.read(upToCount: limit + 1) ?? Data()
    guard data.count == size else {
      throw Failure("The file changed or couldn't be read completely. Try again.")
    }
    return data
  }

  private func staged(_ data: Data, install: Bool) throws -> Data {
    if !install && protection != nil { return try memory("stage", input: data) }
    let dir = directory.appendingPathComponent("Restore-" + UUID().uuidString)
    try files.createDirectory(
      at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: dir) }
    let db = dir.appendingPathComponent("Library.sqlite")
    _ = try run("init", at: db)
    let state = try run(install ? "restore" : "stage", data: data, at: db)
    if install {
      // Link a closed, validated database into a missing slot, never over another file.
      for suffix in ["-wal", "-shm", "-journal"] {
        // fileExists follows links and misses a link whose target is offline.
        var info = stat()
        guard lstat(database.path + suffix, &info) == -1, errno == ENOENT else {
          throw Failure(
            "Couldn't confirm a clear restore location. Keep the existing files intact and recover in a fresh profile."
          )
        }
      }
      try files.linkItem(at: db, to: database)
    }
    return state
  }

  // Keep the last known identity and revision even when a working file is
  // replaced outside the app. An unused profile can still import any library.
  func checkHistory(_ id: String, _ revision: Int, working: Bool) throws {
    let oldRevision = (options["seenRevision"] ?? options["last"]) as? Int ?? 0
    guard oldRevision > 0, let oldID = (options["seenLibrary"] ?? options["library"]) as? String
    else { return }
    let source = working ? "The local database" : "This copy"
    let action =
      working ? "Keep the file intact and recover in a separate location." : "Choose a newer copy."
    guard id.utf8.elementsEqual(oldID.utf8) else {
      throw Failure(
        "\(source) belongs to a different library. "
          + (working ? action : "Choose a copy of the original library."))
    }
    guard revision >= oldRevision else {
      throw Failure(
        "\(source) is revision \(revision). The last known revision was \(oldRevision). \(action)")
    }
  }

  func prepare(_ file: URL, generation: Bool) throws -> Object {
    preview = nil
    if !missing {
      let current = try JSONSerialization.jsonObject(with: run("inspect")) as? Object
      guard current?["revision"] as? Int == 0 else {
        throw Failure("Restore requires a new, empty library. Your bookmarks haven't changed.")
      }
    }
    let data: Data
    if generation {
      data = try run("read-copy", at: file)
    } else {
      data = try Self.read(file, limit: Self.jsonLimit)
    }
    // Rust validates the entire exchange and its attachment digests in an isolated database.
    guard
      let state = try JSONSerialization.jsonObject(with: staged(data, install: false)) as? Object,
      let id = state["library"] as? String, let revision = state["revision"] as? Int,
      let count = state["count"] as? Int, let trash = state["trash"] as? Int
    else { throw Failure("Invalid recovery data.") }
    if missing { try checkHistory(id, revision, working: false) }
    let token = UUID().uuidString
    preview = (token, data, missing)
    return [
      "token": token, "source": file.lastPathComponent, "generation": generation, "library": id,
      "revision": revision, "count": count, "trash": trash,
    ]
  }

  func pick(_ urls: [URL], generation: Bool) throws -> Any {
    if generation || urls.contains(where: { $0.pathExtension.lowercased() == "json" }) {
      guard urls.count == 1, let url = urls.first else {
        throw Failure("Select a single recovery folder or JSON file.")
      }
      return try prepare(url, generation: generation)
    }
    guard !missing else { throw Failure("Choose an OpenMarks JSON export or a recovery folder.") }
    return try urls.map { file -> [String: String] in
      let bytes = try Self.read(file, limit: Self.textLimit)
      guard let text = String(data: bytes, encoding: .utf8) else {
        throw Failure("Choose UTF-8 text files.")
      }
      return ["name": file.lastPathComponent, "text": text]
    }
  }

  // The saved path is only a hint. Confirm the volume and directory before
  // publishing. The helper checks the open directory again after changing into it.
  func destination(_ path: String) throws -> (identity: String, pin: String) {
    let url = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
    var info = stat()
    guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else {
      throw Failure("The recovery folder is unavailable. Reconnect it or choose another folder.")
    }
    var relation: FileManager.URLRelationship = .other
    try files.getRelationship(
      &relation, ofDirectoryAt: directory.resolvingSymlinksInPath(), toItemAt: url)
    guard relation == .other else { throw Failure("Choose a separate recovery location.") }
    let device = String(UInt32(bitPattern: info.st_dev))
    let volume = try url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString ?? device
    return (volume + ":" + String(info.st_ino), device + ":" + String(info.st_ino))
  }

  func service(_ message: Object, chosen: String? = nil) throws -> Object {
    guard let op = message["op"] as? String else { throw Failure("Missing action.") }
    if protection == nil && protectedOnDisk {
      if op == "load" {
        return ["locked": true, "missingEncrypted": !files.fileExists(atPath: sealedFile.path)]
      }
      throw Failure("Unlock your library first.")
    }
    var raw: Data
    var delta = false
    var folderAction = false
    switch op {
    case "load":
      if protection == nil && !files.fileExists(atPath: database.path)
        && options["initialized"] != nil
      {
        missing = true
        return [
          "missing": true, "revision": (options["seenRevision"] ?? options["last"]) as? Int ?? 0,
        ]
      }
      raw = try run(
        protection != nil || files.fileExists(atPath: database.path) ? "resume" : "init")
      missing = false
    case "preferences":
      var prefs = message
      prefs.removeValue(forKey: "op")
      try persist(options.merging(["viewSettings": prefs]) { _, v in v })
      return [:]
    case "cancelRestore":
      if preview?.token == message["token"] as? String { preview = nil }
      return [:]
    case "restorePrepared":
      guard let plan = preview, plan.token == message["token"] as? String, plan.missing == missing
      else { throw Failure("Select the copy again before restoring.") }
      raw = try missing ? staged(plan.bytes, install: true) : run("restore", data: plan.bytes)
      preview = nil
      missing = false
    case "choose", "retry", "stop", "checkCopy":
      folderAction = true
      raw = try run("identity")
    case "manage":
      raw = try run("apply", data: JSONSerialization.data(withJSONObject: message))
    case "merge", "save", "import", "favorite", "trash", "restore", "opened":
      delta = true
      raw = try run("apply-delta", data: JSONSerialization.data(withJSONObject: message))
    default: return try tools(message, op: op)
    }
    guard let state = try JSONSerialization.jsonObject(with: raw) as? Object,
      let revision = state["revision"] as? Int, let id = state["library"] as? String
    else { throw Failure("Invalid library response.") }
    try checkHistory(id, revision, working: true)
    if folderAction, let expected = message["library"] as? String {
      guard expected.utf8.elementsEqual(id.utf8), message["revision"] as? Int == revision else {
        throw Failure("The library changed. Reopen OpenMarks to refresh it.")
      }
    }
    let key = folderAction ? "identity" : (delta ? "changes" : "state")
    var response: Object = [
      key: state, "encrypted": protection != nil, "automatic": automaticPeer != nil,
    ]
    response["searches"] = options["searches"] ?? []
    response["retention"] = options["retention"] ?? 0
    response["fetchIcons"] = false
    if op == "load" || op == "restorePrepared" {
      response["preferences"] = options["viewSettings"]
      response["profiles"] =
        options["profileLibrary"] as? String == id ? (options["profiles"] ?? []) : []
    }
    if op != "checkCopy",
      options["seenLibrary"] as? String != id || options["seenRevision"] as? Int != revision
    {
      var next = options
      next["initialized"] = true
      next["seenLibrary"] = id
      next["seenRevision"] = revision
      do { try persist(next) } catch {
        response["warning"] = "Couldn't save the latest revision for future recovery checks."
      }
    }
    if op == "stop" {
      var next = options
      for key in ["folder", "folderID", "last", "library"] { next.removeValue(forKey: key) }
      try persist(next)
    }
    if let folder = chosen ?? options["folder"] as? String {
      var copy: Object = ["folder": folder]
      if chosen == nil && id == options["library"] as? String { copy["last"] = options["last"] }
      do {
        let target = try destination(folder)
        let verifyOnly = op == "load" || op == "restorePrepared" || op == "checkCopy"
        if chosen == nil {
          if let remembered = options["folderID"] as? String {
            guard target.identity == remembered else {
              throw Failure(
                "The folder at this location has changed. Reconnect the original or choose a folder again."
              )
            }
          } else {
            // Older builds stored only a path. Adopt it only after a matching,
            // complete copy has been verified without writing to that location.
            guard verifyOnly else {
              throw Failure("Choose the recovery folder again to confirm where to save copies.")
            }
          }
        }
        _ = try run(verifyOnly ? "verify" : "publish", folder: folder, pin: target.pin)
        guard try destination(folder).pin == target.pin else {
          throw Failure("The recovery folder changed while it was in use. Check it and retry.")
        }
        if !verifyOnly { try prune(URL(fileURLWithPath: folder), id: id) }
        var next = options
        next["folder"] = folder
        next["folderID"] = target.identity
        next["library"] = id
        next["last"] = revision
        if op != "checkCopy" { try persist(next) }
        copy["verified"] = revision
        copy["last"] = revision
      } catch {
        // A failed switch must not detach a previously working location.
        if chosen != nil { throw error }
        copy["error"] = error.localizedDescription
      }
      response["copy"] = copy
    }
    return response
  }
}

final class Shell: NSObject, NSApplicationDelegate, NSWindowDelegate,
  WKScriptMessageHandlerWithReply, WKNavigationDelegate, QLPreviewPanelDataSource
{
  var previewURL: URL?
  func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURL == nil ? 0 : 1 }
  func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
    previewURL as NSURL?
  }
  let library: Library
  let queue = DispatchQueue(label: "org.offbydefault.openmarks.io")
  var window: NSWindow!
  var web: WKWebView!
  var demoWindow: NSWindow?
  var demoWeb: WKWebView?
  var demoStore: DemoLibrary?
  var closing = false
  var pending = 0
  init(_ library: Library) { self.library = library }

  @objc private func showAbout(_ sender: Any?) {
    // The system about panel can keep displaying the previous build's generic icon.
    NSApp.orderFrontStandardAboutPanel(options: [
      .applicationIcon: NSApp.applicationIconImage as Any
    ])
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    // The bundle key supplies Finder. Set the running icon as well when replacing an older build.
    if let icon = bundledIcon() { NSApp.applicationIconImage = icon }
    let menu = NSMenu()
    let main = NSMenuItem()
    menu.addItem(main)
    let appMenu = NSMenu()
    let about = appMenu.addItem(
      withTitle: "About OpenMarks", action: #selector(showAbout(_:)), keyEquivalent: "")
    about.target = self
    let reveal = appMenu.addItem(
      withTitle: "Show OpenMarks in Finder", action: #selector(showInFinder(_:)), keyEquivalent: "")
    reveal.target = self
    appMenu.addItem(.separator())
    appMenu.addItem(
      withTitle: "Quit OpenMarks", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    main.submenu = appMenu
    let file = NSMenuItem()
    menu.addItem(file)
    let fileMenu = NSMenu(title: "File")
    file.submenu = fileMenu
    let demo = fileMenu.addItem(
      withTitle: "Open Demo Library", action: #selector(showDemo(_:)), keyEquivalent: "d")
    demo.keyEquivalentModifierMask = [.command, .shift]
    demo.target = self
    fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)),
                     keyEquivalent: "w")
    let edit = NSMenuItem()
    menu.addItem(edit)
    let editMenu = NSMenu(title: "Edit")
    for (title, action, key) in [
      ("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
      ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a"),
    ] {
      editMenu.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
    }
    edit.submenu = editMenu
    NSApp.mainMenu = menu
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.userContentController.addScriptMessageHandler(
      self, contentWorld: .page, name: "openmarks")
    web = WKWebView(frame: .zero, configuration: config)
    web.navigationDelegate = self
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1250, height: 780),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    window.minSize = NSSize(width: 350, height: 460)
    #if PANELS || MISSING
      window.title = "OpenMarks · Disposable file test"
    #else
      window.title = "OpenMarks · Development"
    #endif
    window.contentView = web
    window.delegate = self
    window.isReleasedWhenClosed = false
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    do {
      guard let asset = Bundle.main.url(forResource: "OpenMarks", withExtension: "html") else {
        throw Failure("UI file missing.")
      }
      web.loadHTMLString(try String(contentsOf: asset, encoding: .utf8), baseURL: nil)
    } catch { NSAlert(error: error).runModal() }
  }
  #if RENDER || PROFILE
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      guard webView === web else { return }
      #if PROFILE
        Task { @MainActor in await profileTransfers(web: webView, store: library) }
      #else
        Task { @MainActor in await renderFixtures(web: webView, window: window, store: library) }
      #endif
    }
  #endif
  func webView(
    _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    decisionHandler(
      navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
  }
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    NSAlert(error: Failure("The interface stopped. Reopen OpenMarks to load saved changes."))
      .runModal()
  }

  func userContentController(
    _ controller: WKUserContentController, didReceive message: WKScriptMessage,
    replyHandler: @escaping Reply
  ) {
    guard message.frameInfo.isMainFrame, let body = message.body as? Object,
      let op = body["op"] as? String
    else {
      replyHandler(nil, "Invalid request.")
      return
    }
    // Route by the originating view. A closed demo can never fall through to disk storage.
    if let demoWeb, message.webView === demoWeb, let demo = demoStore {
      if op == "closeDemo" {
        replyHandler(true, nil)
        demoWindow?.close()
        return
      }
      if !["open", "copy", "discard"].contains(op) {
        queue.async {
          let result = Result { try demo.service(body) }
          DispatchQueue.main.async {
            switch result {
            case .success(let value): replyHandler(value, nil)
            case .failure(let error): replyHandler(nil, error.localizedDescription)
            }
          }
        }
        return
      }
    } else if message.webView !== web {
      replyHandler(nil, "This window has closed.")
      return
    } else if op == "openDemo" {
      do {
        try displayDemo()
        replyHandler(true, nil)
      } catch { replyHandler(nil, error.localizedDescription) }
      return
    }
    var chosen: String?
    var destination: URL?
    var secret: String?
    var remote: DAVPeer?
    var picked: [URL]?
    switch op {
    case "unlock", "protect", "restoreSecure", "checkBackup":
      if op == "restoreSecure" || op == "checkBackup" {
        let panel = NSOpenPanel()
        panel.message = op == "checkBackup"
          ? "Choose an encrypted .omlock backup to check without restoring it."
          : "Choose a verified encrypted OpenMarks backup to restore into an empty library."
        guard panel.runModal() == .OK, let url = panel.url else {
          replyHandler(NSNull(), nil)
          return
        }
        picked = [url]
      }
      do { secret = try passwordPrompt(create: op == "protect", checking: op == "checkBackup") } catch {
        replyHandler(nil, error.localizedDescription)
        return
      }
      if secret == nil {
        replyHandler(NSNull(), nil)
        return
      }
    case "reviewMobile":
      #if RENDER
        secret = "OpenMarks demo 2026"
        picked = [library.directory.appendingPathExtension("sync-fixture")
          .appendingPathComponent("Return.omedit")]
      #else
      let panel = NSOpenPanel()
      panel.message = "Choose an encrypted .omedit file to compare with this library."
      guard panel.runModal() == .OK, let url = panel.url else {
        replyHandler(NSNull(), nil)
        return
      }
      do { secret = try passwordPrompt(create: false, mobile: true) } catch {
        replyHandler(nil, error.localizedDescription)
        return
      }
      guard secret != nil else { replyHandler(NSNull(), nil); return }
      picked = [url]
      #endif
    case "saveReader", "saveMobile":
      let editing = op == "saveMobile"
      #if RENDER
        secret = "OpenMarks demo 2026"
        destination = library.directory.appendingPathExtension("sync-fixture")
          .appendingPathComponent(editing ? "Demo.omedit" : "Demo.omread")
      #else
        do { secret = try passwordPrompt(create: true, reader: !editing, mobile: editing) } catch {
          replyHandler(nil, error.localizedDescription)
          return
        }
        guard secret != nil else {
          replyHandler(NSNull(), nil)
          return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = editing ? "OpenMarks.omedit" : "OpenMarks.omread"
        panel.message = editing ? "Save the editable copy outside the working library." :
          "Save the encrypted copy for OpenMarks Reader. It won’t update automatically."
        guard panel.runModal() == .OK, let url = panel.url else {
          replyHandler(NSNull(), nil)
          return
        }
        destination = url
      #endif
    case "lockAndQuit":
      replyHandler(true, nil)
      DispatchQueue.main.async { NSApp.terminate(nil) }
      return
    case "saveBackup", "saveProfiles", "saveAttachment":
      let panel = NSSavePanel()
      panel.nameFieldStringValue =
        op == "saveBackup"
        ? "OpenMarks.omlock"
        : op == "saveProfiles"
          ? "OpenMarks-profiles.json"
          : ((body["name"] as? String ?? "Attachment") as NSString).lastPathComponent
      guard panel.runModal() == .OK, let url = panel.url else {
        replyHandler(false, nil)
        return
      }
      destination = url
    case "importProfiles", "attachFile", "safariCapture":
      let panel = NSOpenPanel()
      guard panel.runModal() == .OK, let url = panel.url else {
        replyHandler(NSNull(), nil)
        return
      }
      picked = [url]
    case "saveRecoveryKit":
      let panel = NSSavePanel()
      panel.nameFieldStringValue = "OpenMarks-Recovery.zip"
      panel.message = "Save offline recovery tools outside the app. This ZIP contains no personal data."
      guard panel.runModal() == .OK, let url = panel.url else {
        replyHandler(false, nil)
        return
      }
      destination = url
    case "extensions":
      let dir = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Extensions")
      replyHandler(NSWorkspace.shared.open(dir), nil)
      return
    case "pairBrowser":
      do { replyHandler(try pairBrowser(), nil) } catch {
        replyHandler(nil, error.localizedDescription)
      }
      return
    case "syncDAV":
      do { remote = try askDAV() } catch {
        replyHandler(nil, error.localizedDescription)
        return
      }
      if remote == nil {
        replyHandler(NSNull(), nil)
        return
      }
    case "syncFolder":
      #if RENDER
        chosen = library.directory.appendingPathExtension("sync-fixture").path
      #else
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message =
          "Choose a separate private folder for the OpenMarks sync file. Review changes before writing."
        guard panel.runModal() == .OK, let url = panel.url else {
          replyHandler(NSNull(), nil)
          return
        }
        chosen = url.resolvingSymlinksInPath().path
      #endif
    case "open":
      guard let text = body["url"] as? String, let url = URL(string: text),
        ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false,
        url.user == nil, url.password == nil, !text.contains("\\"), NSWorkspace.shared.open(url)
      else {
        replyHandler(nil, "Couldn’t open that website.")
        return
      }
      replyHandler(true, nil)
      return
    case "discard":
      replyHandler(confirmDiscard(), nil)
      return
    case "copy":
      guard let text = body["text"] as? String else {
        replyHandler(nil, "Missing text.")
        return
      }
      NSPasteboard.general.clearContents()
      if NSPasteboard.general.setString(text, forType: .string) {
        replyHandler(true, nil)
      } else {
        replyHandler(nil, "Clipboard unavailable.")
      }
      return
    case "pick", "choose", "pickRecovery":
      let panel = NSOpenPanel()
      #if PANELS || MISSING
        panel.directoryURL = panelDirectory
      #endif
      panel.canChooseDirectories = op != "pick"
      if op == "pickRecovery" {
        panel.message =
          "Choose a complete OpenMarks revision folder containing library.sqlite and COMPLETE."
        panel.prompt = "Review copy"
        panel.resolvesAliases = false
      }
      panel.canChooseFiles = op == "pick"
      panel.canCreateDirectories = op == "choose"
      panel.allowsMultipleSelection = op == "pick"
      if op == "pick" {
        panel.allowedContentTypes =
          (body["jsonOnly"] as? Bool == true)
          ? [.json] : [.html, .json, UTType(filenameExtension: "md") ?? .plainText]
      }
      guard panel.runModal() == .OK, let url = panel.url else {
        replyHandler(NSNull(), nil)
        return
      }
      if op == "choose" {
        chosen = url.resolvingSymlinksInPath().path
      } else {
        picked = panel.urls
      }
    case "saveLinks":
      let panel = NSSavePanel()
      switch body["format"] as? String {
      case "csv":
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Bookmarks.csv"
      case "markdown":
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "Bookmarks.md"
      default:
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue =
          body["list"] as? Bool == true ? "Reading-list.html" : "Bookmarks.html"
      }
      panel.message = "Anyone with this file can read the selected titles, addresses and collection paths."
      guard panel.runModal() == .OK, let url = panel.url else {
        replyHandler(false, nil)
        return
      }
      destination = url
    case "export":
      let warning = NSAlert()
      warning.messageText = "Export the full library?"
      warning.informativeText =
        "The unencrypted JSON file includes original sources, notes, attachments, deletion markers and Trash."
      warning.addButton(withTitle: "Cancel")
      warning.addButton(withTitle: "Choose location")
      guard warning.runModal() == .alertSecondButtonReturn else {
        replyHandler(false, nil)
        return
      }
      let panel = NSSavePanel()
      #if PANELS || MISSING
        panel.directoryURL = panelDirectory
      #endif
      panel.allowedContentTypes = [.json]
      panel.nameFieldStringValue = "OpenMarks.json"
      guard panel.runModal() == .OK, let url = panel.url else {
        replyHandler(false, nil)
        return
      }
      destination = url
    default: break
    }
    pending += 1
    queue.async { [self, chosen, destination, picked, remote, secret] in
      let result: Result<Any, Error> = Result {
        if op == "reviewMobile", let secret, let url = picked?.first {
          let result = try self.library.reviewMobile(body, file: url, password: secret)
          let token = self.library.pendingMobile?.token
          self.queue.asyncAfter(deadline: .now() + 600) { [weak self] in
            if let self, self.library.pendingMobile?.token == token { self.library.pendingMobile = nil }
          }
          return result
        }
        if op == "checkBackup", let secret, let file = picked?.first {
          return try self.library.checkBackup(body, file: file, pass: secret)
        }
        if let secret, op == "unlock" || op == "protect" || op == "restoreSecure" {
          if op == "unlock" { return try self.library.unlockLibrary(secret) }
          if op == "protect" { _ = try self.library.checked(body) }
          return try self.library.enableProtection(secret, restoring: picked?.first)
        }
        if let url = picked?.first, op == "attachFile" || op == "importProfiles" || op == "safariCapture" {
          return try self.library.readAction(body, file: url)
        }
        if let remote {
          let review = try self.library.reviewSync(body, peer: remote)
          let token = self.library.pendingSync?.token
          self.queue.asyncAfter(deadline: .now() + 600) { [weak self] in
            if let self, self.library.pendingSync?.token == token { self.library.pendingSync = nil }
          }
          return review
        }
        if op == "syncFolder", let chosen {
          let pin = try self.library.destination(chosen).pin
          return try self.library.reviewSync(
            body,
            peer: FolderPeer(
              folder: URL(fileURLWithPath: chosen), pin: pin,
              encrypted: self.library.protection != nil))
        }
        if let picked { return try self.library.pick(picked, generation: op == "pickRecovery") }
        if let destination {
          let location = destination.resolvingSymlinksInPath().path
          guard !location.hasPrefix(self.library.directory.resolvingSymlinksInPath().path + "/")
          else {
            throw Failure("Export to a location outside the working library.")
          }
          if op == "saveRecoveryKit" {
            guard destination.pathExtension.lowercased() == "zip",
              let source = Bundle.main.url(forResource: "OpenMarks-Recovery", withExtension: "zip")
            else { throw Failure("Choose a new ZIP file for the recovery tools.") }
            let bytes = try Data(contentsOf: source)
            try bytes.write(to: destination, options: .withoutOverwriting)
            guard try Data(contentsOf: destination) == bytes else {
              throw Failure("The saved recovery tools didn’t verify.")
            }
            return true
          }
          if op == "saveMobile", let secret {
            return try self.library.saveMobile(body, to: destination, password: secret)
          }
          if op == "saveReader" {
            guard let secret else { throw Failure("Choose a reader passphrase.") }
            return try self.library.saveReader(body, to: destination, password: secret)
          }
          if ["saveBackup", "saveProfiles", "saveAttachment"].contains(op) {
            let data = try self.library.writeAction(body)
            try data.write(to: destination, options: .atomic)
            guard try Data(contentsOf: destination) == data else {
              throw Failure("File verification failed.")
            }
            return true
          }
          if op == "saveLinks" {
            _ = try self.library.checked(body)
            guard let html = body["text"] as? String else { throw Failure("No links to save.") }
            let output = Data(html.utf8)
            try output.write(to: destination, options: .atomic)
            guard try Data(contentsOf: destination) == output else {
              throw Failure("Export verification failed.")
            }
            return true
          }
          let data = try self.library.run("export")
          try data.write(to: destination, options: .atomic)
          return data.count > Library.jsonLimit ? "large" : "saved"
        }
        return try self.library.service(body, chosen: chosen)
      }
      DispatchQueue.main.async {
        self.pending -= 1
        switch result {
        case .success(let value):
          if op == "saveAttachment", body["open"] as? Bool == true, let destination,
            let panel = QLPreviewPanel.shared()
          {
            self.previewURL = destination
            panel.dataSource = self
            panel.reloadData()
            panel.makeKeyAndOrderFront(nil)
          }
          replyHandler(value, nil)
        case .failure(let error): replyHandler(nil, error.localizedDescription)
        }
      }
    }
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if sender === demoWindow { return true }
    NSApp.terminate(nil)
    return false
  }
  private func confirmDiscard() -> Bool {
    let alert = NSAlert()
    alert.messageText = "Discard your unsaved draft?"
    alert.addButton(withTitle: "Keep editing")
    alert.addButton(withTitle: "Discard")
    return alert.runModal() == .alertSecondButtonReturn
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if closing { return .terminateLater }
    if pending > 0 { NSSound.beep(); return .terminateCancel }
    guard let origin = web else { return .terminateNow }
    closing = true
    origin.evaluateJavaScript("window.openMarksQuitStatus?.()") { value, error in
      let status = value as? String
      let allow: Bool
      if self.pending > 0 || self.web !== origin || status == "busy" {
        allow = false
        NSSound.beep()
      } else if error == nil && status == "ready" {
        allow = true
      } else {
        allow = self.confirmDiscard()
      }
      self.closing = false
      sender.reply(toApplicationShouldTerminate: allow && self.pending == 0 && self.web === origin)
    }
    return .terminateLater
  }
}

func bundledIcon() -> NSImage? {
  guard let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
    let url = Bundle.main.url(forResource: name, withExtension: nil)
  else { return nil }
  return NSImage(contentsOf: url)
}

#if MISSING
  let panelDirectory = Bundle.main.bundleURL.deletingLastPathComponent()
    .appendingPathComponent("exit-test", isDirectory: true)
#elseif PANELS
  let panelDirectory = Bundle.main.bundleURL.deletingLastPathComponent()
    .appendingPathComponent("panel-fixtures", isDirectory: true)
#endif

umask(0o077)
#if TRANSFERS
  if CommandLine.arguments.contains("--test-pilot-return") {
    do { try pilotReturn() } catch {
      FileHandle.standardError.write(Data((String(describing: error) + "\n").utf8))
      exit(1)
    }
    exit(0)
  }
  if CommandLine.arguments.contains("--test-mobile") {
    do { try mobileTests() } catch {
      FileHandle.standardError.write(Data((String(describing: error) + "\n").utf8))
      exit(1)
    }
    exit(0)
  }
  if CommandLine.arguments.contains("--test-sync") {
    do {
      try verifySync()
      try protectedTests()
    } catch {
      FileHandle.standardError.write(Data((String(describing: error) + "\n").utf8))
      exit(1)
    }
    exit(0)
  }
  if CommandLine.arguments.contains("--test-transfers") {
    do { try verifyTransfers() } catch {
      FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
      exit(1)
    }
    exit(0)
  }
#endif
let files = FileManager.default
if CommandLine.arguments.contains("--self-test") {
  var stage = "icon validation"
  do {
    guard let icon = bundledIcon(),
      icon.representations.map({ $0.pixelsWide }).sorted() == [
        16, 32, 32, 64, 128, 256, 256, 512, 512, 1024,
      ]
    else {
      throw Failure("The packaged OpenMarks icon is missing or unreadable.")
    }
    print("PASS AppKit loaded the declared application icon")
    let dir = files.temporaryDirectory.appendingPathComponent("om-" + UUID().uuidString)
    defer { try? files.removeItem(at: dir) }
    stage = "temporary library"
    let store = try Library(directory: dir)
    stage = "demo validation"
    try checkDemo(worker: store)
    stage = "initial state"
    guard let first = try store.service(["op": "load"])["state"] as? Object,
      let library = first["library"] as? String, !library.isEmpty
    else { throw Failure("Initial library state is missing.") }
    let folder = dir.appendingPathExtension("copies")
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    stage = "copy destination"
    _ = try store.service(["op": "choose"], chosen: folder.path)
    let item: Object = [
      "title": "Offline", "url": "https://example.org/", "description": "", "notes": "Café",
      "collection": "Work", "tags": ["test"], "favorite": true, "status": "unread",
    ]
    let message: Object = ["op": "save", "item": item, "library": library, "revision": 0]
    stage = "initial save"
    let saved = try store.service(message)
    guard (saved["copy"] as? Object)?["verified"] as? Int == 1 else { throw Failure("Check failed for initial copy.") }
    stage = "reopen"
    let reloaded = try Library(directory: dir).service(["op": "load"])
    guard (reloaded["copy"] as? Object)?["verified"] as? Int == 1 else { throw Failure("Check failed for reopened copy.") }
    stage = "disconnect"
    let disconnected = dir.appendingPathExtension("disconnected")
    defer { try? files.removeItem(at: disconnected) }
    try files.moveItem(at: folder, to: disconnected)
    stage = "offline save"
    let next = try store.service([
      "op": "save", "item": item, "library": library, "revision": 1,
    ])
    guard (next["copy"] as? Object)?["last"] as? Int == 1 else { throw Failure("Check failed for disconnected folder.") }
    guard (next["changes"] as? Object)?["revision"] as? Int == 2 else { throw Failure("Check failed for offline revision.") }
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    stage = "replacement check"
    let replacement = try store.service(["op": "retry"])
    guard (replacement["copy"] as? Object)?["verified"] == nil else { throw Failure("Check failed for replacement identity.") }
    let contents = try files.contentsOfDirectory(atPath: folder.path)
    guard contents.isEmpty else { throw Failure("Check failed for replacement contents.") }
    try files.removeItem(at: folder)
    stage = "reconnect"
    try files.moveItem(at: disconnected, to: folder)
    let retry = try store.service(["op": "retry"])
    guard (retry["copy"] as? Object)?["verified"] as? Int == 2 else { throw Failure("Check failed for reconnected folder.") }
    print(
      "PASS native bridge, restart, independent copy, offline save, replacement refused and original reconnected"
    )
  } catch {
    FileHandle.standardError.write(Data(("OpenMarks self-test failed at " + stage + ".\n").utf8))
    exit(1)
  }
} else {
  // A GUI launch without a WindowServer session can abort inside NSApplication.
  if CGSessionCopyCurrentDictionary() == nil && CGMainDisplayID() == kCGNullDirectDisplay {
    FileHandle.standardError.write(Data("OpenMarks requires a graphical macOS session.\n".utf8))
    exit(69)
  }
  let app = NSApplication.shared
  app.setActivationPolicy(.regular)
  do {
    #if RENDER || PROFILE || PANELS || MISSING
      let path = files.temporaryDirectory.appendingPathComponent(
        "OpenMarks-Review-" + UUID().uuidString)
      defer { try? files.removeItem(at: path) }
    #else
      let path = try files.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
      )
      .appendingPathComponent("OffByDefault/OpenMarks-Development")
    #endif
    let library = try Library(directory: path)
    #if MISSING
      // The disposable profile has preferences from an earlier session and no database.
      try library.persist([
        "initialized": true, "seenRevision": 2, "seenLibrary": "synthetic-library",
      ])
    #endif
    let delegate = Shell(library)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  } catch { NSAlert(error: error).runModal() }
}

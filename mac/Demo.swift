import Cocoa
import WebKit

// The demo only has the Rust worker's in-memory entry point. No preferences,
// checked folders, browser messages, attachments or sync endpoints are shared.
final class DemoLibrary {
  private let memory: (String, Data, Data) throws -> Data
  private var archive = Data()
  private var searches: [Object] = []
  private var preferences: Object = ["view": "grid"]

  init(worker: Library) {
    memory = { try worker.memory($0, archive: $1, input: $2) }
  }

  private func apply(_ command: String, _ request: Object) throws -> Object {
    let input = command == "init" ? Data() : try JSONSerialization.data(withJSONObject: request)
    let result = try memory(command, archive, input)
    guard let cut = result.firstIndex(of: 10) else { throw Failure("Missing demo library.") }
    let state = try object(Data(result[..<cut]))
    archive = Data(result[(cut + 1)...])
    return state
  }

  private func seed() throws -> Object {
    guard let file = Bundle.main.url(forResource: "Demo", withExtension: "json"),
      var items = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [Object],
      items.count == 100
    else { throw Failure("The demo bookmarks are unavailable.") }
    let formatter = ISO8601DateFormatter()
    let now = Date()
    for index in items.indices {
      items[index]["created"] = formatter.string(from: now.addingTimeInterval(-86400 * Double(index)))
      items[index]["notes"] = index == 5 ? "Revisit ownership and borrowing." : ""
    }
    let empty = try apply("init", [:])
    do {
      guard let library = empty["library"] as? String, !library.isEmpty else {
        throw Failure("Missing demo library identifier.")
      }
      return try apply("apply", ["op": "import", "items": items,
                                  "library": library, "revision": 0])
    } catch {
      archive = Data()
      throw error
    }
  }

  func service(_ message: Object) throws -> Object {
    guard let op = message["op"] as? String else { throw Failure("Missing demo action.") }
    let state: Object
    switch op {
    case "load":
      if archive.isEmpty { state = try seed() }
      else { state = try object(memory("inspect", archive, Data())) }
    case "preferences":
      preferences = message
      return [:]
    case "saveSearches":
      guard let rows = message["searches"] as? [Object] else { throw Failure("Invalid searches.") }
      searches = rows
      return [:]
    case "save", "manage", "favorite", "trash", "restore", "opened":
      guard !archive.isEmpty else { throw Failure("Open the demo first.") }
      state = try apply("apply", message)
    default:
      throw Failure("Use your main library for files, sync and online tools.")
    }
    var result: Object = ["state": state, "demo": true, "searches": searches]
    if op == "load" { result["preferences"] = preferences }
    return result
  }
}

extension Shell {
  @objc func showInFinder(_ sender: Any?) {
    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
  }

  @objc func showDemo(_ sender: Any?) {
    do { try displayDemo() } catch { NSAlert(error: error).runModal() }
  }

  func displayDemo() throws {
    if let demoWindow {
      if demoWindow.isMiniaturized { demoWindow.deminiaturize(nil) }
      demoWindow.makeKeyAndOrderFront(nil)
      return
    }
    guard let file = Bundle.main.url(forResource: "OpenMarks", withExtension: "html") else {
      throw Failure("UI file missing.")
    }
    let html = try String(contentsOf: file, encoding: .utf8)
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "openmarks")
    let demo = WKWebView(frame: .zero, configuration: config)
    demo.navigationDelegate = self
    let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1250, height: 780),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
    panel.title = "OpenMarks · Demo Library"
    panel.minSize = NSSize(width: 350, height: 460)
    panel.contentView = demo
    panel.delegate = self
    panel.isReleasedWhenClosed = false
    demoWindow = panel
    demoWeb = demo
    demoStore = DemoLibrary(worker: library)
    panel.center()
    panel.makeKeyAndOrderFront(nil)
    demo.loadHTMLString(html, baseURL: nil)
  }

  func windowWillClose(_ notification: Notification) {
    guard let panel = notification.object as? NSWindow, panel === demoWindow else { return }
    demoWeb?.configuration.userContentController.removeScriptMessageHandler(
      forName: "openmarks", contentWorld: .page)
    demoWeb?.navigationDelegate = nil
    demoWeb?.stopLoading()
    demoWeb = nil
    demoWindow = nil
    demoStore = nil
  }
}

func checkDemo(worker: Library) throws {
  let demo = DemoLibrary(worker: worker)
  let loaded = try demo.service(["op": "load"])
  guard let state = loaded["state"] as? Object, let id = state["library"] as? String,
    let rows = state["bookmarks"] as? [Object], rows.count == 100,
    rows.filter({ $0["favorite"] as? Bool == true }).count == 20,
    rows.filter({ $0["status"] as? String == "unread" }).count == 75
  else { throw Failure("Incorrect demo inventory.") }
  let request: Object = [
    "op": "favorite", "ids": ["sample-001"], "library": id, "revision": 1,
  ]
  let edited = try demo.service(request)
  guard (edited["state"] as? Object)?["revision"] as? Int == 2,
    (try? demo.service(request)) == nil
  else { throw Failure("Demo edits need revision checks.") }
  for op in ["export", "choose", "inbox", "saveAttachment", "syncFolder", "protect", "checkLinks"] {
    guard (try? demo.service(["op": op])) == nil else { throw Failure("Unexpected demo action.") }
  }
  _ = try demo.service(["op": "preferences", "view": "compact"])
  _ = try demo.service(["op": "saveSearches", "searches": [["name": "Trial", "q": "python"]]])
  let current = try demo.service(["op": "load"])
  let fresh = try DemoLibrary(worker: worker).service(["op": "load"])
  guard (current["state"] as? Object)?["revision"] as? Int == 2,
    (current["searches"] as? [Object])?.count == 1,
    let next = fresh["state"] as? Object, next["library"] as? String != id,
    next["revision"] as? Int == 1, (fresh["searches"] as? [Object])?.isEmpty == true,
    (fresh["preferences"] as? Object)?["view"] as? String == "grid",
    !worker.files.fileExists(atPath: worker.database.path),
    !worker.files.fileExists(atPath: worker.settings.path)
  else { throw Failure("Demo isolation or reset failed.") }
  print("PASS demo inventory, edits, stale revision, isolation and reset")
}

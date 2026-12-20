import Cocoa

extension Shell {
  func askDAV() throws -> DAVPeer? {
    let alert = NSAlert()
    alert.messageText = "Compare with a private WebDAV file"
    alert.informativeText =
      "Use a trusted HTTPS server. Enter the file address ending in /OpenMarks.sync.omlock for encrypted libraries or /OpenMarks.sync.json for plain libraries. Automatic sync keeps the app password in memory for this session."
    let address = NSTextField()
    let user = NSTextField()
    let password = NSSecureTextField()
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 180))
    for (i, (label, input)) in [
      ("HTTPS file address", address), ("Username", user), ("App password", password),
    ].enumerated() {
      let text = NSTextField(labelWithString: label)
      text.frame = NSRect(x: 0, y: 150 - 60 * i, width: 420, height: 22)
      input.frame = NSRect(x: 0, y: 122 - 60 * i, width: 420, height: 26)
      view.addSubview(text)
      view.addSubview(input)
    }
    alert.accessoryView = view
    alert.addButton(withTitle: "Compare")
    alert.addButton(withTitle: "Cancel")
    alert.window.initialFirstResponder = address
    address.nextKeyView = user
    user.nextKeyView = password
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    return try DAVPeer(
      address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), user: user.stringValue,
      secret: password.stringValue)
  }
  func pairBrowser() throws -> Bool {
    let alert = NSAlert()
    alert.messageText = "Pair Save to OpenMarks"
    alert.informativeText =
      "Install the bundled extension first. Only pair your installation. This writes a browser configuration for this Mac account. The extension can send captures and read the latest profile you send."
    let browsers = NSPopUpButton(frame: NSRect(x: 0, y: 38, width: 370, height: 28))
    browsers.addItems(withTitles: ["Firefox", "Google Chrome", "Chromium"])
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 370, height: 26))
    field.placeholderString = "Extension ID for Chrome or Chromium only"
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 370, height: 70))
    view.addSubview(browsers)
    view.addSubview(field)
    alert.accessoryView = view
    alert.addButton(withTitle: "Pair browser")
    alert.addButton(withTitle: "Cancel")
    guard alert.runModal() == .alertFirstButtonReturn else { return false }
    let root = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let host = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/openmarks-browser")
    try BrowserExchange.register(
      root: root, host: host, browser: browsers.indexOfSelectedItem,
      id: field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
    return true
  }
}
extension BrowserExchange {
  static func register(root: URL, host: URL, browser: Int, id: String) throws {
    let name = "org.offbydefault.openmarks"
    var manifest: Object = [
      "name": name, "path": host.path, "type": "stdio", "description": "OpenMarks browser inbox",
    ]
    let locations = ["Mozilla", "Google/Chrome", "Chromium"]
    guard locations.indices.contains(browser),
      FileManager.default.isExecutableFile(atPath: host.path)
    else { throw Failure("Missing browser helper.") }
    if browser == 0 {
      manifest["allowed_extensions"] = ["openmarks@offbydefault.local"]
    } else {
      guard id.utf8.count == 32, id.utf8.allSatisfy({ (97...112).contains($0) }) else {
        throw Failure("Enter the extension ID shown in your browser.")
      }
      manifest["allowed_origins"] = ["chrome-extension://" + id + "/"]
    }
    let dir = root.appendingPathComponent(
      locations[browser] + "/NativeMessagingHosts", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys).write(
      to: dir.appendingPathComponent(name + ".json"), options: .atomic)
  }
}

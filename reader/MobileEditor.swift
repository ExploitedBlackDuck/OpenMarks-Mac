import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct MobileEditor: UIViewControllerRepresentable {
  func makeUIViewController(context: Context) -> EditorController { EditorController() }
  func updateUIViewController(_ controller: EditorController, context: Context) {}
  static func dismantleUIViewController(_ controller: EditorController, coordinator: ()) {
    controller.disconnect()
  }
}

final class EditorController: UIViewController, WKScriptMessageHandlerWithReply,
  WKNavigationDelegate, WKUIDelegate, UIDocumentPickerDelegate
{
  private var web: WKWebView!
  private let page = Bundle.main.url(forResource: "OpenMarks-Mobile", withExtension: "html")!
  private var reply: ((Any?, String?) -> Void)?
  private var outgoing: URL?
  private let cache = URL.applicationSupportDirectory.appendingPathComponent("Working.omedit")

  override func viewDidLoad() {
    super.viewDidLoad()
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "mobile")
    web = WKWebView(frame: .zero, configuration: config)
    web.navigationDelegate = self
    web.uiDelegate = self
    web.allowsLinkPreview = false
    view = web
    web.loadFileURL(page, allowingReadAccessTo: page)
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(lock), name: UIApplication.didEnterBackgroundNotification,
      object: nil)
    center.addObserver(
      self, selector: #selector(refresh), name: UIApplication.didBecomeActiveNotification,
      object: nil)
  }
  @objc private func lock() { web.evaluateJavaScript("if(typeof lock==='function')lock()") }
  @objc private func refresh() {
    web.evaluateJavaScript("if(typeof refreshShares==='function')refreshShares()")
  }
  func disconnect() {
    NotificationCenter.default.removeObserver(self)
    if let web {
      web.configuration.userContentController.removeScriptMessageHandler(
        forName: "mobile", contentWorld: .page)
    }
    finish(nil, "Editor closed.")
  }
  func webView(
    _ view: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    decisionHandler(
      action.targetFrame?.isMainFrame == true && action.request.url == page ? .allow : .cancel)
  }
  func webView(
    _ view: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
    initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void
  ) {
    guard frame.isMainFrame, presentedViewController == nil else {
      completionHandler(false)
      return
    }
    let prompt = UIAlertController(title: "OpenMarks", message: message, preferredStyle: .alert)
    prompt.addAction(
      UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
    prompt.addAction(
      UIAlertAction(title: "Continue", style: .destructive) { _ in completionHandler(true) })
    present(prompt, animated: true)
  }

  func userContentController(
    _ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
    replyHandler: @escaping (Any?, String?) -> Void
  ) {
    guard message.frameInfo.isMainFrame, message.frameInfo.request.url == page,
      let body = message.body as? [String: String], let op = body["op"], let value = body["value"],
      value.utf8.count <= ReadingCopy.maxFile
    else {
      replyHandler(nil, "Invalid request.")
      return
    }
    let fm = FileManager.default
    do {
      switch op {
      case "visit":
        guard SharedInbox.address(value) == value, let url = URL(string: value) else {
          replyHandler(nil, "Invalid web address.")
          return
        }
        UIApplication.shared.open(url, options: [:]) { opened in
          replyHandler(opened, opened ? nil : "Can’t open the browser.")
        }
      case "inbox": replyHandler(try SharedInbox.list(), nil)
      case "remove":
        try SharedInbox.remove(value)
        replyHandler(true, nil)
      case "resume":
        let data =
          fm.fileExists(atPath: cache.path) ? try ReaderIO.read(cache, suffix: "omedit") : Data()
        replyHandler(String(decoding: data, as: UTF8.self), nil)
      case "forget":
        if fm.fileExists(atPath: cache.path) { try fm.removeItem(at: cache) }
        replyHandler(true, nil)
      case "remember":
        try fm.createDirectory(
          at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(value.utf8).write(to: cache, options: [.atomic, .completeFileProtection])
        replyHandler(true, nil)
      case "open", "export":
        guard reply == nil, presentedViewController == nil else {
          replyHandler(nil, "Close the picker first.")
          return
        }
        let picker: UIDocumentPickerViewController
        if op == "open" {
          picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: false)
        } else {
          let dir = fm.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
          try fm.createDirectory(at: dir, withIntermediateDirectories: true)
          let file = dir.appendingPathComponent("OpenMarks.omedit")
          try Data(value.utf8).write(to: file, options: [.atomic, .completeFileProtection])
          outgoing = file
          picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        }
        reply = replyHandler
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
      default: replyHandler(nil, "Unknown request.")
      }
    } catch { replyHandler(nil, "Can’t access the file or shared inbox.") }
  }

  private func finish(_ result: Any?, _ error: String? = nil) {
    if let outgoing {
      try? FileManager.default.removeItem(at: outgoing.deletingLastPathComponent())
    }
    outgoing = nil
    let done = reply
    reply = nil
    done?(result, error)
  }
  func documentPickerWasCancelled(_ picker: UIDocumentPickerViewController) {
    finish(outgoing == nil ? "" as Any : false as Any)
  }
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL])
  {
    guard let url = urls.first else {
      documentPickerWasCancelled(controller)
      return
    }
    if outgoing != nil {
      finish(true)
      return
    }
    Task {
      do {
        let file = try await Task.detached { try ReaderIO.read(url, suffix: "omedit") }.value
        finish(String(decoding: file, as: UTF8.self))
      } catch { finish(nil, "Choose an accessible .omedit file under 12 MiB.") }
    }
  }
}

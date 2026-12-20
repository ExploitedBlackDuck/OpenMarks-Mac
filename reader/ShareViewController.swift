import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
  private let notice = UILabel()
  private let address = UITextView()
  private let save = UIButton(type: .system)
  private var link: String?

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    notice.text = "Looking for a link…"
    notice.numberOfLines = 0
    notice.font = .preferredFont(forTextStyle: .body)
    address.font = .preferredFont(forTextStyle: .body)
    address.isEditable = false
    address.backgroundColor = .secondarySystemBackground
    save.configuration = .filled()
    save.setTitle("Save to OpenMarks Inbox", for: .normal)
    save.addTarget(self, action: #selector(keep), for: .touchUpInside)
    save.isEnabled = false
    let cancel = UIButton(type: .system)
    cancel.setTitle("Cancel", for: .normal)
    cancel.addTarget(self, action: #selector(close), for: .touchUpInside)
    let stack = UIStackView(arrangedSubviews: [notice, address, save, cancel])
    stack.axis = .vertical
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)
    let safe = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 20),
      stack.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -16),
      stack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -20),
    ])
    let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap {
      $0.attachments ?? []
    }
    for kind in [UTType.url, .plainText] {
      let matches = providers.filter { $0.hasItemConformingToTypeIdentifier(kind.identifier) }
      guard !matches.isEmpty else { continue }
      guard matches.count == 1 else { break }
      matches[0].loadItem(forTypeIdentifier: kind.identifier, options: nil) { [weak self] item, _ in
        let text = (item as? URL)?.absoluteString ?? (item as? String) ?? ""
        DispatchQueue.main.async {
          guard let self else { return }
          guard let url = SharedInbox.address(text) else {
            self.notice.text = "Share one HTTP or HTTPS link without login details."
            return
          }
          self.link = url
          self.address.text = url
          self.notice.text =
            "Check the full address. It stays in the device-protected inbox outside your encrypted bookmarks until you save or dismiss it in the editor."
          self.save.isEnabled = true
        }
      }
      return
    }
    notice.text = "Share one HTTP or HTTPS link."
  }

  @objc private func keep() {
    guard let link else { return }
    do {
      try SharedInbox.add(link)
      save.isEnabled = false
      extensionContext?.completeRequest(returningItems: nil)
    } catch SharedInbox.Problem.full {
      notice.text = "Review the 100 links already in your inbox first."
    } catch { notice.text = "Couldn’t save. Check the device lock and shared app group." }
  }
  @objc private func close() {
    extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
  }
}

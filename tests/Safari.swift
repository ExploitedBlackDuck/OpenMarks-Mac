import WebKit

@main
struct SafariCheck {
  @MainActor
  static func main() async throws {
    let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let bundle = try await WKWebExtension(resourceBaseURL: directory)
    guard bundle.displayName == "Save to OpenMarks", bundle.manifestVersion == 3,
          bundle.errors.isEmpty else {
      for error in bundle.errors { print(error.localizedDescription) }
      exit(1)
    }
    print("PASS packaged Safari extension manifest opened in WebKit")
  }
}

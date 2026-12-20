import SwiftUI
import UniformTypeIdentifiers

// Use the property wrapper in both the command-line build and Xcode.
private typealias ViewState<Value> = SwiftUI.State<Value>

extension UTType {
  static let openMarksReader = UTType(
    exportedAs: "org.offbydefault.openmarks.readerfile", conformingTo: .data)
}

@main
struct OpenMarksReader: App {
  var body: some Scene {
    WindowGroup { ReaderHome() }
  }
}

enum ReaderIO {
  static func read(_ url: URL, suffix: String = "omread") throws -> Data {
    guard url.isFileURL, url.pathExtension.lowercased() == suffix else {
      throw ReadingCopy.Problem.invalid
    }
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    var result: Result<Data, Error> = .failure(ReadingCopy.Problem.invalid)
    var error: NSError?
    NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) {
      source in
      result = Result {
        let info = try source.resourceValues(forKeys: [
          .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
        ])
        guard info.isRegularFile == true, info.isSymbolicLink != true else {
          throw ReadingCopy.Problem.invalid
        }
        guard let size = info.fileSize, size > 0, size <= ReadingCopy.maxFile else {
          throw ReadingCopy.Problem.large
        }
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        var data = Data()
        while let block = try handle.read(upToCount: 65536), !block.isEmpty {
          guard data.count + block.count <= ReadingCopy.maxFile else {
            throw ReadingCopy.Problem.large
          }
          data.append(block)
        }
        guard data.count == size else { throw ReadingCopy.Problem.invalid }
        return data
      }
    }
    if let error { throw error }
    return try result.get()
  }
}

private struct ReaderHome: View {
  @Environment(\.scenePhase) var phase
  @ViewState private var editing = false
  @ViewState private var choosing = false
  @ViewState private var encrypted: Data?
  @ViewState private var name = ""
  @ViewState private var password = ""
  @ViewState private var library: ReadingCopy?
  @ViewState private var problem = ""
  @ViewState private var busy = false
  @ViewState private var generation = UUID()
  @Environment(\.colorScheme) var scheme

  private func lock(clear: Bool = false) {
    generation = UUID()
    password = ""
    library = nil
    problem = ""
    busy = false
    if clear {
      encrypted = nil
      name = ""
    }
  }
  private func choose(_ url: URL) {
    lock(clear: true)
    let current = generation
    busy = true
    Task {
      let result = await Task.detached(priority: .userInitiated) {
        Result { try ReaderIO.read(url) }
      }.value
      guard current == generation else { return }
      busy = false
      switch result {
      case .success(let data):
        encrypted = data
        name = url.lastPathComponent
      case .failure(let error): problem = error.localizedDescription
      }
    }
  }
  private func unlock() {
    guard !busy, let encrypted, !password.isEmpty else { return }
    let secret = password
    let current = generation
    busy = true
    problem = ""
    password = ""
    Task {
      let result = await Task.detached(priority: .userInitiated) {
        Result { try ReadingCopy.open(encrypted, passphrase: secret) }
      }.value
      guard current == generation else { return }
      busy = false
      switch result {
      case .success(let copy): library = copy
      case .failure(let error): problem = error.localizedDescription
      }
    }
  }
  private var accent: Color {
    scheme == .dark
      ? Color(red: 0.37, green: 0.83, blue: 0.76) : Color(red: 0.00, green: 0.42, blue: 0.39)
  }
  var body: some View {
    ZStack {
      if let library {
        ReaderList(copy: library, lock: { lock() })
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            Image(systemName: encrypted == nil ? "bookmark.fill" : "lock.fill")
              .font(.largeTitle).foregroundStyle(.white).frame(width: 68, height: 68)
              .background(
                Color(red: 0, green: 0.42, blue: 0.39), in: RoundedRectangle(cornerRadius: 18))
            Text("OpenMarks").font(.largeTitle.bold())
            if encrypted == nil {
              Button { editing = true } label: {
                Label("Edit bookmarks and shared links", systemImage: "square.and.pencil").frame(maxWidth:.infinity)
              }.buttonStyle(.borderedProminent)
              Text("Use an editable .omedit file or start a new collection.").foregroundStyle(.secondary)
              Divider()
              Text("Read-only copies").font(.title2.bold())
            }
            if encrypted != nil {
              Text(name).font(.headline)
              SecureField("Reader passphrase", text: $password)
                .textFieldStyle(.roundedBorder).textContentType(.password)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.go).onSubmit(unlock)
              Button(action: unlock) {
                Label("Unlock copy", systemImage: "lock.open").frame(maxWidth: .infinity)
              }
              .buttonStyle(.borderedProminent).disabled(password.isEmpty || busy)
            } else {
              Text(
                "Take selected bookmarks and saved page text with you. Search them offline without an account."
              ).foregroundStyle(.secondary)
            }
            if busy { ProgressView("Opening file…") }
            if !problem.isEmpty {
              Text(problem).foregroundStyle(.red).accessibilityLabel("Error. " + problem)
            }
            Button {
              choosing = true
            } label: {
              Label(
                encrypted == nil ? "Choose a reader file" : "Choose another file",
                systemImage: "folder"
              )
              .frame(maxWidth: .infinity)
            }.buttonStyle(.bordered).disabled(busy)
            if encrypted != nil { Button("Close file") { lock(clear: true) } }
            Divider()
            Text("On your Mac").font(.headline)
            Text(
              "In OpenMarks, open Profiles & sync. Select links in Profiles and choose Encrypted copy for phone or tablet. Save the .omread file where Files can open it."
            )
            Text("This copy is read-only. It locks when the app goes into the background.").font(
              .footnote
            ).foregroundStyle(.secondary)
          }.controlSize(.large).frame(maxWidth: 500, alignment: .leading).padding(28)
        }.frame(maxWidth: .infinity)
          .background(scheme == .dark ? Color.black : Color(red: 1, green: 0.99, blue: 0.97))
      }
      if phase != .active {
        Color(uiColor: .systemBackground).ignoresSafeArea().overlay(
          Image(systemName: "lock.fill").font(.largeTitle))
      }
    }
    .tint(accent)
    .fullScreenCover(isPresented: $editing) {
      NavigationStack {
        MobileEditor()
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement:.topBarLeading) { Button("Close editor") { editing = false } }
          }
      }.overlay {
        if phase != .active {
          Color(uiColor:.systemBackground).ignoresSafeArea().overlay(Image(systemName:"lock.fill"))
        }
      }
    }
    .fileImporter(isPresented: $choosing, allowedContentTypes: [.openMarksReader]) { result in
      switch result {
      case .success(let url): choose(url)
      case .failure(let error):
        if (error as NSError).code != NSUserCancelledError { problem = error.localizedDescription }
      }
    }
    .onOpenURL(perform: choose)
    .onChange(of: phase) { _, new in if new == .background { lock() } }
  }
}

private struct ReaderList: View {
  let copy: ReadingCopy
  let lock: () -> Void
  @ViewState private var query = ""
  @ViewState private var folder = ""
  @ViewState private var pagesOnly = false
  @ViewState private var indices = [Int]()
  @ViewState private var filtering = true
  private struct Filter: Equatable {
    let text: String
    let folder: String
    let pagesOnly: Bool
  }
  private var filter: Filter { Filter(text: query, folder: folder, pagesOnly: pagesOnly) }
  var body: some View {
    NavigationStack {
      List {
        Section {
          Picker("Collection", selection: $folder) {
            Text("All collections").tag("")
            ForEach(Set(copy.entries.map(\.collection)).sorted(), id: \.self) { value in
              Text(value).tag(value)
            }
          }
          Toggle("Saved page text only", isOn: $pagesOnly)
        } footer: {
          if let date = ISO8601DateFormatter().date(from: copy.created) {
            Text("Read-only copy · \(date.formatted(date:.abbreviated,time:.shortened))")
          }
        }
        Section(filtering ? "Searching…" : "\(indices.count) of \(copy.entries.count) bookmarks") {
          if !filtering && indices.isEmpty {
            ContentUnavailableView(
              "No matches", systemImage: "magnifyingglass",
              description: Text("Change the search or collection."))
            Button("Clear filters") {
              query = ""
              folder = ""
              pagesOnly = false
            }
          }
          ForEach(indices, id: \.self) { i in
            let entry = copy.entries[i]
            NavigationLink(value: i) {
              VStack(alignment: .leading, spacing: 5) {
                Text(entry.title).font(.headline).lineLimit(3)
                Text(entry.address?.host ?? "").foregroundStyle(.tint).font(.subheadline)
                Text(entry.collection).foregroundStyle(.secondary).font(.caption)
                if entry.page != nil { Label("Saved text", systemImage: "doc.text").font(.caption) }
              }.padding(.vertical, 4)
            }
          }
        }
      }
      .navigationTitle(copy.name)
      .searchable(text: $query, prompt: "Search links, tags and text")
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Lock", systemImage: "lock", action: lock)
        }
      }
      .navigationDestination(for: Int.self) { i in ReaderDetail(entry: copy.entries[i], lock: lock)
      }
      .task(id: filter) {
        filtering = true
        let current = filter
        let entries = copy.entries
        if !query.isEmpty { try? await Task.sleep(for: .milliseconds(180)) }
        guard !Task.isCancelled else { return }
        let matches = await Task.detached(priority: .userInitiated) {
          let terms = current.text.split(whereSeparator: \.isWhitespace).map(String.init)
          return entries.indices.filter { idx in
            let row = entries[idx]
            return (current.folder.isEmpty || row.collection == current.folder)
              && (!current.pagesOnly || row.page != nil) && row.matches(terms)
          }
        }.value
        if !Task.isCancelled {
          indices = matches
          filtering = false
        }
      }
    }
  }
}

private struct ReaderDetail: View {
  let entry: ReadingCopy.Entry
  let lock: () -> Void
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text(entry.collection).font(.subheadline).foregroundStyle(.secondary)
        Text(entry.title).font(.title.bold())
        Text(entry.url).font(.callout).foregroundStyle(.secondary)
        if let url = entry.address {
          Link(destination: url) { Label("Open website", systemImage: "arrow.up.right.square") }
            .buttonStyle(.bordered)
        }
        if let tags = entry.tags, !tags.isEmpty {
          Text(tags.joined(separator: "  ·  ")).font(.subheadline).foregroundStyle(.tint)
        }
        if let notes = entry.notes, !notes.isEmpty {
          Divider()
          Text("Notes").font(.headline)
          Text(notes)
        }
        if let page = entry.page {
          Divider()
          Text("Saved page text").font(.headline)
          Text(page)
        }
      }.frame(maxWidth: 680, alignment: .leading).padding(22).textSelection(.enabled)
    }
    .navigationTitle("Bookmark").navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) { Button("Lock", systemImage: "lock", action: lock) }
    }
  }
}

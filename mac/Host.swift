import Foundation

@main
struct Host {
  static func exact(_ n: Int) throws -> Data {
    var data = Data()
    while data.count < n {
      guard let block = try FileHandle.standardInput.read(upToCount: n - data.count), !block.isEmpty
      else {
        throw CocoaError(.fileReadCorruptFile)
      }
      data.append(block)
    }
    return data
  }
  static func main() throws {
    umask(0o077)
    let result: Data
    do {
      let size = try exact(4).withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self)) }
      guard size > 0 && size <= BrowserExchange.limit else { throw CocoaError(.fileReadTooLarge) }
      let root: URL
      #if HOST_TEST
        root = URL(fileURLWithPath: CommandLine.arguments[1])
      #else
        root = try BrowserExchange.home()
      #endif
      result = try BrowserExchange(root: root).receive(exact(size))
    } catch {
      result = Data(
        "{\"error\":\"Check the selected links or send a profile from OpenMarks first.\"}".utf8)
    }
    var n = UInt32(result.count)
    try FileHandle.standardOutput.write(contentsOf: Data(bytes: &n, count: 4) + result)
  }
}

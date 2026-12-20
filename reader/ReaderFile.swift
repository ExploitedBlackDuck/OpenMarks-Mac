import CommonCrypto
import CryptoKit
import Foundation

// Shared by the Mac exporter and the iPhone/iPad reader. A portable copy
// never contains a library key, history, internal IDs or browser permissions.
struct ReadingCopy: Codable, Equatable, Sendable {
  struct Entry: Codable, Equatable, Sendable {
    let title: String
    let url: String
    let collection: String
    let tags: [String]?
    let notes: String?
    let page: String?

    var address: URL? {
      guard let link = URL(string: url),
        ["https", "http"].contains(link.scheme?.lowercased() ?? ""),
        link.host?.isEmpty == false, link.user == nil, link.password == nil,
        !url.contains("\\"), url.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
        url.rangeOfCharacter(from: .controlCharacters) == nil
      else { return nil }
      return link
    }
    func matches(_ terms: [String]) -> Bool {
      let fields = [title, url, collection, notes ?? "", page ?? ""] + (tags ?? [])
      return terms.allSatisfy { term in
        fields.contains { $0.localizedCaseInsensitiveContains(term) }
      }
    }
  }
  let format: String
  let name: String
  let created: String
  let entries: [Entry]

  static let formatID = "openmarks-reader-1"
  static let maxFile = 12 * 1024 * 1024
  static let maxPayload = 8 * 1024 * 1024

  enum Problem: LocalizedError {
    case invalid, locked, large, weak
    var errorDescription: String? {
      switch self {
      case .invalid: return "Choose a valid OpenMarks Reader file (.omread)."
      case .locked: return "The passphrase is incorrect or the file has changed."
      case .large:
        return
          "Choose fewer links or omit saved page text. The reader supports up to 5,000 links and 8 MiB of content."
      case .weak: return "Choose a distinct reader passphrase with at least 12 characters."
      }
    }
  }

  private func validate() throws {
    guard format == Self.formatID, !name.isEmpty, !entries.isEmpty,
      ISO8601DateFormatter().date(from: created) != nil,
      entries.allSatisfy({ !$0.title.isEmpty && !$0.collection.isEmpty && $0.address != nil })
    else { throw Problem.invalid }
    guard entries.count <= 5000 else { throw Problem.large }
  }

  // JWE compact serialization. Refuse other algorithms and work factors
  // before deriving a key. The header contains no user-supplied metadata.
  private struct Header: Codable {
    let alg: String
    let enc: String
    let p2c: Int
    let p2s: String
    let typ: String
  }
  private static let algorithm = "PBES2-HS512+A256KW"
  private static let mediaType = "application/vnd.openmarks.reader+json"
  private static let rounds = 600000

  private static func encode(_ bytes: Data) -> String {
    bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
  private static func decode(_ segment: Substring, length: Int? = nil) throws -> Data {
    if let length, segment.utf8.count != (length * 8 + 5) / 6 { throw Problem.invalid }
    let value = String(segment).replacingOccurrences(of: "-", with: "+").replacingOccurrences(
      of: "_", with: "/")
    let pad = String(repeating: "=", count: (4 - value.utf8.count % 4) % 4)
    guard let bytes = Data(base64Encoded: value + pad),
      encode(bytes) == segment, length == nil || bytes.count == length
    else { throw Problem.invalid }
    return bytes
  }
  private static func passwordKey(_ password: String, salt: Data) throws -> SymmetricKey {
    let salt = Data(algorithm.utf8) + Data([0]) + salt
    let raw = Array(password.utf8CString)
    guard raw.count > 1, raw.count <= 4097 else { throw Problem.locked }
    var material = Data(count: 32)
    defer { material.resetBytes(in: 0..<32) }
    let result = raw.withUnsafeBufferPointer { pw in
      salt.withUnsafeBytes { input in
        material.withUnsafeMutableBytes { out in
          CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2), pw.baseAddress, raw.count - 1,
            input.bindMemory(to: UInt8.self).baseAddress, salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512), UInt32(rounds),
            out.bindMemory(to: UInt8.self).baseAddress, 32)
        }
      }
    }
    guard result == kCCSuccess else { throw Problem.locked }
    return SymmetricKey(data: material)
  }

  func encrypted(with passphrase: String) throws -> Data {
    try validate()
    return try Self.seal(JSONEncoder().encode(self), passphrase: passphrase, kind: Self.mediaType)
  }

  static func seal(_ payload: Data, passphrase: String, kind: String) throws -> Data {
    guard passphrase.trimmingCharacters(in: .whitespacesAndNewlines).count >= 12 else {
      throw Problem.weak
    }
    guard payload.count <= Self.maxPayload else { throw Problem.large }
    let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    let header = Header(
      alg: Self.algorithm, enc: "A256GCM", p2c: Self.rounds, p2s: Self.encode(salt),
      typ: kind)
    let part = Self.encode(try JSONEncoder().encode(header))
    let key = SymmetricKey(size: .bits256)
    let wrapped = try AES.KeyWrap.wrap(key, using: Self.passwordKey(passphrase, salt: salt))
    let box = try AES.GCM.seal(payload, using: key, authenticating: Data(part.utf8))
    let nonce = box.nonce.withUnsafeBytes { Data($0) }
    return Data(
      ([part] + [wrapped, nonce, box.ciphertext, box.tag].map(Self.encode)).joined(separator: ".")
        .utf8)
  }

  static func open(_ bytes: Data, passphrase: String) throws -> ReadingCopy {
    let plaintext = try unseal(bytes, passphrase: passphrase, kind: mediaType)
    guard let copy = try? JSONDecoder().decode(ReadingCopy.self, from: plaintext) else {
      throw Problem.invalid
    }
    try copy.validate()
    return copy
  }

  static func unseal(_ bytes: Data, passphrase: String, kind: String) throws -> Data {
    guard bytes.count <= maxFile, let token = String(data: bytes, encoding: .ascii) else {
      throw Problem.invalid
    }
    let parts = token.split(separator: ".", maxSplits: 5, omittingEmptySubsequences: false)
    guard parts.count == 5, parts[0].utf8.count <= 512 else { throw Problem.invalid }
    let raw = try decode(parts[0])
    guard let fields = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
      fields.count == 5,
      let header = try? JSONDecoder().decode(Header.self, from: raw),
      header.alg == algorithm, header.enc == "A256GCM", header.typ == kind,
      header.p2c == rounds
    else { throw Problem.invalid }
    let salt = try decode(Substring(header.p2s), length: 16)
    let wrapped = try decode(parts[1], length: 40)
    let nonce = try decode(parts[2], length: 12)
    let ciphertext = try decode(parts[3])
    let tag = try decode(parts[4], length: 16)
    guard !ciphertext.isEmpty, ciphertext.count <= maxPayload else { throw Problem.large }
    let plaintext: Data
    do {
      let key = try AES.KeyWrap.unwrap(wrapped, using: passwordKey(passphrase, salt: salt))
      let box = try AES.GCM.SealedBox(
        nonce: AES.GCM.Nonce(data: nonce), ciphertext: ciphertext, tag: tag)
      plaintext = try AES.GCM.open(box, using: key, authenticating: Data(parts[0].utf8))
    } catch { throw Problem.locked }
    return plaintext
  }
}

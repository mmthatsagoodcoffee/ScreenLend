import Foundation
import CryptoKit
import Security

/// Pairing code: 25 symbols (125 bits) shown on the Mac and typed into the PC once.
/// Both sides derive the same long-term key from it. See docs/PROTOCOL.md.
enum Pairing {
    /// 32 symbols, no 0/O/1/I, so a code can be read aloud or retyped.
    static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    static let codeLength = 25
    static let defaultPath = "\(NSHomeDirectory())/.config/screenlend/pairing.code"

    static func generate() -> String {
        var bytes = [UInt8](repeating: 0, count: codeLength)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        return String(bytes.map { alphabet[Int($0 & 31)] })
    }

    /// Strips separators and case; nil unless it is a well-formed code.
    static func normalize(_ code: String) -> String? {
        var out = ""
        for ch in code.uppercased() {
            if ch == "-" || ch == " " || ch == "\t" || ch == "\n" || ch == "\r" { continue }
            guard alphabet.contains(ch) else { return nil }
            out.append(ch)
        }
        return out.count == codeLength ? out : nil
    }

    /// ABCDE-FGHJK-...
    static func format(_ normalized: String) -> String {
        var groups: [String] = []
        var rest = Substring(normalized)
        while !rest.isEmpty {
            groups.append(String(rest.prefix(5)))
            rest = rest.dropFirst(5)
        }
        return groups.joined(separator: "-")
    }

    static func key(fromCode normalized: String) -> SymmetricKey {
        let digest = SHA256.hash(data: Data("ScreenLend pairing v1\n".utf8) + Data(normalized.utf8))
        return SymmetricKey(data: Data(digest))
    }

    static func load(path: String = defaultPath) -> String? {
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return normalize(raw)
    }

    /// Writes a code readable only by this user (0600).
    static func save(_ normalized: String, path: String = defaultPath) throws {
        let dir = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        FileManager.default.createFile(atPath: path, contents: Data((format(normalized) + "\n").utf8),
                                       attributes: [.posixPermissions: 0o600])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }

    static func loadOrCreate(path: String = defaultPath) throws -> String {
        if let existing = load(path: path) { return existing }
        let code = generate()
        try save(code, path: path)
        return code
    }
}

/// Server side of the handshake and the per-connection record cipher.
enum Wire {
    static let magic = Data("SLP1".utf8)
    static let serverLabel = Data("ScreenLend v1 server".utf8)
    static let clientLabel = Data("ScreenLend v1 client".utf8)
    static let streamLabel = Data("ScreenLend v1 stream".utf8)

    static func randomNonce() -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        return Data(bytes)
    }

    static func serverTag(key: SymmetricKey, clientNonce: Data, serverNonce: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: serverLabel + clientNonce + serverNonce, using: key))
    }

    static func clientTagIsValid(_ tag: Data, key: SymmetricKey, clientNonce: Data, serverNonce: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(tag, authenticating: clientLabel + clientNonce + serverNonce, using: key)
    }

    static func streamKey(key: SymmetricKey, clientNonce: Data, serverNonce: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: key, salt: clientNonce + serverNonce,
                               info: streamLabel, outputByteCount: 32)
    }
}

/// AES-256-GCM records: [len u32 BE][ciphertext][tag 16]; nonce = 4 zero bytes + u64 BE counter;
/// the length prefix is authenticated. Use from one queue only.
final class RecordCipher {
    private let key: SymmetricKey
    private var counter: UInt64 = 0

    init(key: SymmetricKey) { self.key = key }

    func seal(_ plain: Data) -> Data? {
        var lenBE = UInt32(plain.count).bigEndian
        let header = Data(bytes: &lenBE, count: 4)
        var counterBE = counter.bigEndian
        var nonceBytes = Data(count: 4)
        nonceBytes.append(Data(bytes: &counterBE, count: 8))
        counter += 1
        guard let nonce = try? AES.GCM.Nonce(data: nonceBytes),
              let box = try? AES.GCM.seal(plain, using: key, nonce: nonce, authenticating: header) else { return nil }
        var out = Data(capacity: 4 + plain.count + 16)
        out.append(header)
        out.append(box.ciphertext)
        out.append(box.tag)
        return out
    }
}

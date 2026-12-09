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

/// Server side of the handshake and the per-connection record ciphers (protocol v2).
enum Wire {
    static let magic = Data("SLP2".utf8)
    static let serverLabel = Data("ScreenLend v2 server".utf8)
    static let clientLabel = Data("ScreenLend v2 client".utf8)
    static let macToPcLabel = Data("ScreenLend v2 mac to pc".utf8)
    static let pcToMacLabel = Data("ScreenLend v2 pc to mac".utf8)

    /// Record types: the first plaintext byte of every record.
    static let typeVideo: UInt8 = 0x01
    static let typeShow: UInt8 = 0x02
    static let typeMonitors: UInt8 = 0x10

    static let maxPcRecord = 4096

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

    /// One key per direction, so the two record counters can never collide under a key.
    static func directionKey(_ label: Data, key: SymmetricKey, clientNonce: Data, serverNonce: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: key, salt: clientNonce + serverNonce,
                               info: label, outputByteCount: 32)
    }
}

/// One monitor of the PC, as reported in a MONITORS record.
struct PCMonitor: Equatable {
    var width: Int
    var height: Int
    var primary: Bool
    var name: String
}

struct PCMonitorList: Equatable {
    var current: Int?          // index showing the Mac now
    var monitors: [PCMonitor]

    /// Parses a MONITORS payload (without the type byte); nil if malformed.
    static func parse(_ d: Data) -> PCMonitorList? {
        let b = [UInt8](d)
        guard b.count >= 2 else { return nil }
        let count = Int(b[1])
        guard count >= 1, count <= 16 else { return nil }
        var list: [PCMonitor] = []
        var i = 2
        for _ in 0..<count {
            guard i + 6 <= b.count else { return nil }
            let w = Int(b[i]) << 8 | Int(b[i + 1]), h = Int(b[i + 2]) << 8 | Int(b[i + 3])
            let flags = b[i + 4], nameLen = Int(b[i + 5])
            i += 6
            guard nameLen <= 64, i + nameLen <= b.count else { return nil }
            let name = String(decoding: b[i..<(i + nameLen)], as: UTF8.self)
            i += nameLen
            list.append(PCMonitor(width: w, height: h, primary: flags & 1 != 0, name: name))
        }
        guard i == b.count else { return nil }
        let cur = Int(b[0])
        return PCMonitorList(current: cur < count ? cur : nil, monitors: list)
    }
}

/// AES-256-GCM records: [len u32 BE][ciphertext][tag 16]; nonce = 4 zero bytes + u64 BE counter;
/// the length prefix is authenticated; plaintext = type byte + payload.
/// One instance per direction. Use each from one queue or thread only.
final class RecordCipher {
    private let key: SymmetricKey
    private var counter: UInt64 = 0

    init(key: SymmetricKey) { self.key = key }

    private func nextNonce() -> AES.GCM.Nonce? {
        var counterBE = counter.bigEndian
        var nonceBytes = Data(count: 4)
        nonceBytes.append(Data(bytes: &counterBE, count: 8))
        counter += 1
        return try? AES.GCM.Nonce(data: nonceBytes)
    }

    func seal(type: UInt8, _ payload: Data) -> Data? {
        var plain = Data(capacity: 1 + payload.count)
        plain.append(type)
        plain.append(payload)
        var lenBE = UInt32(plain.count).bigEndian
        let header = Data(bytes: &lenBE, count: 4)
        guard let nonce = nextNonce(),
              let box = try? AES.GCM.seal(plain, using: key, nonce: nonce, authenticating: header) else { return nil }
        var out = Data(capacity: 4 + plain.count + 16)
        out.append(header)
        out.append(box.ciphertext)
        out.append(box.tag)
        return out
    }

    /// Opens one record given its 4 length bytes and the ciphertext + tag that followed. nil = forged or corrupt.
    func open(header: Data, body: Data) -> (type: UInt8, payload: Data)? {
        guard body.count >= 17, let nonce = nextNonce() else { return nil }
        let ct = body.prefix(body.count - 16), tag = body.suffix(16)
        guard let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: ct, tag: tag),
              let plain = try? AES.GCM.open(box, using: key, authenticating: header), let t = plain.first else { return nil }
        return (t, Data(plain.dropFirst()))
    }
}

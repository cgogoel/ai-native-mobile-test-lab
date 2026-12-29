import CryptoKit
import Foundation
import Security

/// The session and this phone's own signing key, in the keychain.
enum Vault {
    private static func query(_ name: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "marlpost", kSecAttrAccount: name] }
    static func read(_ name: String) -> Data? {
        var q = query(name), out: CFTypeRef?
        q[kSecReturnData] = true
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    static func save(_ name: String, _ d: Data) {
        SecItemDelete(query(name) as CFDictionary)
        var q = query(name)
        q[kSecValueData] = d; q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
    static var token: String? { read("token").map { String(decoding: $0, as: UTF8.self) } }

    static func key() throws -> P256.Signing.PrivateKey {
        if let d = read("sign"), let k = try? P256.Signing.PrivateKey(rawRepresentation: d) { return k }
        let k = P256.Signing.PrivateKey()
        save("sign", k.rawRepresentation)
        return k
    }
    static func proof(_ d: Data) throws -> String { try key().signature(for: d).derRepresentation.base64EncodedString() }
}

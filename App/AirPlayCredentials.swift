import Foundation
import CryptoKit
import Security

/// Persist passwords in Keychain when available. Self-signed / ad-hoc builds without a
/// Keychain entitlement fall back to a protected file in Application Support so saved
/// presets still survive app relaunches.
enum WiFiCredentials {
    // Some sideloading signatures cannot access Keychain; only use memory if the file
    // fallback cannot be written either.
    private static let temporaryLock = NSLock()
    private static var temporaryPasswords: [String: String] = [:]
    private static let fallbackLock = NSLock()
    private static let fallbackFileName = "wifi-passwords.json"

    static func isTemporary(for ssid: String) -> Bool {
        temporaryLock.lock(); defer { temporaryLock.unlock() }
        return temporaryPasswords[ssid] != nil
    }

    static let temporaryNotice = CWL("当前签名无法保存 Wi-Fi 密码，密码仅在本次 App 运行期间保留。")

    static func savedMessage(for ssid: String) -> String {
        isTemporary(for: ssid) ? temporaryNotice : CWL("Wi-Fi 密码已保存")
    }

    private static func query(_ ssid: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.tds.carkit.wifi",
         kSecAttrAccount as String: ssid]
    }

    private static var fallbackURL: URL? {
        let manager = FileManager.default
        guard let base = try? manager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
        let directory = base.appendingPathComponent("WiFiCredentials", isDirectory: true)
        if !manager.fileExists(atPath: directory.path) {
            try? manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                         attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        }
        return directory.appendingPathComponent(fallbackFileName)
    }

    private static func readFallback() -> [String: String] {
        guard let url = fallbackURL, let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return values
    }

    private static func writeFallback(_ values: [String: String]) -> Bool {
        guard let url = fallbackURL else { return false }
        if values.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return true
        }
        guard let data = try? JSONEncoder().encode(values) else { return false }
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch { return false }
    }

    private static func fallbackPassword(for ssid: String) -> String? {
        fallbackLock.lock(); defer { fallbackLock.unlock() }
        return readFallback()[ssid]
    }

    private static func setFallbackPassword(_ password: String?, for ssid: String) -> Bool {
        fallbackLock.lock(); defer { fallbackLock.unlock() }
        var values = readFallback()
        if let password { values[ssid] = password } else { values.removeValue(forKey: ssid) }
        return writeFallback(values)
    }

    static func password(for ssid: String) throws -> String? {
        guard !ssid.isEmpty else { return nil }
        temporaryLock.lock()
        let temporary = temporaryPasswords[ssid]
        temporaryLock.unlock()
        if let temporary { return temporary }
        var lookup = query(ssid); lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, let password = String(data: data, encoding: .utf8) {
            return password
        }
        if status == errSecItemNotFound || status == errSecMissingEntitlement || status == errSecNotAvailable {
            return fallbackPassword(for: ssid)
        }
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }

    static func save(_ password: String, for ssid: String) throws {
        let attributes: [String: Any] = [kSecValueData as String: Data(password.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query(ssid) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(ssid).merging(attributes) { _, value in value } as CFDictionary, nil)
        }
        if status == errSecSuccess {
            _ = setFallbackPassword(nil, for: ssid)
            temporaryLock.lock(); temporaryPasswords.removeValue(forKey: ssid); temporaryLock.unlock()
            return
        }
        if status == errSecMissingEntitlement || status == errSecNotAvailable {
            // Self-signed builds have no Keychain entitlement; keep the password in a protected file.
            if setFallbackPassword(password, for: ssid) {
                temporaryLock.lock(); temporaryPasswords.removeValue(forKey: ssid); temporaryLock.unlock()
                return
            }
            temporaryLock.lock(); temporaryPasswords[ssid] = password; temporaryLock.unlock()
            return
        }
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }

    static func forget(_ ssid: String) throws {
        let status = SecItemDelete(query(ssid) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound || status == errSecMissingEntitlement || status == errSecNotAvailable else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        temporaryLock.lock(); temporaryPasswords.removeValue(forKey: ssid); temporaryLock.unlock()
        _ = setFallbackPassword(nil, for: ssid)
    }
}

/// Persistent receiver key, independent of the accessory certificate identity.
final class AirPlayCredentials {
    let signingKey: Curve25519.Signing.PrivateKey
    let identifier: String
    private func pairingQuery(_ identifier: String) -> [String: Any] {
        let account = SHA256.hash(data: Data(identifier.utf8)).map { String(format: "%02x", $0) }.joined()
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "local.tds.carkit.controllers", kSecAttrAccount as String: account]
    }
    func controller(_ identifier: String) throws -> Curve25519.Signing.PublicKey? {
        var query = pairingQuery(identifier); query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return try Curve25519.Signing.PublicKey(rawRepresentation: data)
    }
    func saveController(_ identifier: String, key: Data) throws {
        if let existing = try controller(identifier) {
            guard existing.rawRepresentation == key else { throw ProtocolError.malformed(CWL("已配对控制端的密钥发生变化")) }
            return
        }
        var item = pairingQuery(identifier); item[kSecValueData as String] = key
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
    init() throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.tds.carkit.airplay", kSecAttrAccount as String: "identity"]
        var lookup = query; lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            guard let key = values?["key"] as? Data, let id = values?["id"] as? String else { throw ProtocolError.malformed(CWL("已存储的 AirPlay 身份无效")) }
            signingKey = try Curve25519.Signing.PrivateKey(rawRepresentation: key); identifier = id
        } else if status == errSecItemNotFound {
            signingKey = Curve25519.Signing.PrivateKey(); identifier = UUID().uuidString
            let data = try PropertyListSerialization.data(fromPropertyList: ["key": signingKey.rawRepresentation, "id": identifier], format: .binary, options: 0)
            var item = query; item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let stored = SecItemAdd(item as CFDictionary, nil)
            guard stored == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(stored)) }
        } else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

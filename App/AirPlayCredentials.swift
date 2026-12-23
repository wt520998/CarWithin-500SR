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

/// Keychain helper that never blocks startup on self-signed / TrollStore installs.
/// When the signing profile has no Keychain entitlement (`-34018` / `-25291`),
/// values are kept in a protected file under Application Support instead.
enum DeviceKeychain {
    private static let lock = NSLock()
    private static let airPlayService = "local.tds.carkit.airplay"
    private static let controllerService = "local.tds.carkit.controllers"
    private static let unavailable: Set<OSStatus> = [errSecMissingEntitlement, errSecNotAvailable]

    private static func fallbackDirectory() -> URL? {
        let manager = FileManager.default
        guard let base = try? manager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
        let directory = base.appendingPathComponent("DeviceKeychain", isDirectory: true)
        if !manager.fileExists(atPath: directory.path) {
            try? manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                         attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        }
        return directory
    }
    private static func fallbackURL(_ service: String, _ account: String) -> URL? {
        guard let directory = fallbackDirectory() else { return nil }
        let name = SHA256.hash(data: Data((service + "\n" + account).utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name + ".bin")
    }
    private static func readFallback(_ service: String, _ account: String) -> Data? {
        guard let url = fallbackURL(service, account) else { return nil }
        return try? Data(contentsOf: url)
    }
    @discardableResult
    private static func writeFallback(_ data: Data?, service: String, account: String) -> Bool {
        guard let url = fallbackURL(service, account) else { return false }
        do {
            if let data {
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
            return true
        } catch { return false }
    }
    private static func query(service: String, account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func data(service: String, account: String) throws -> Data? {
        var lookup = query(service: service, account: account)
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data { return data }
        if status == errSecItemNotFound || unavailable.contains(status) {
            lock.lock(); defer { lock.unlock() }
            return readFallback(service, account)
        }
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
    static func set(_ data: Data, service: String, account: String) throws {
        let attributes: [String: Any] = [kSecValueData as String: data,
                                          kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query(service: service, account: account) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(service: service, account: account)
            item.merge(attributes) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        if status == errSecSuccess {
            lock.lock(); writeFallback(nil, service: service, account: account); lock.unlock()
            return
        }
        if unavailable.contains(status) {
            lock.lock(); let saved = writeFallback(data, service: service, account: account); lock.unlock()
            if saved { return }
        }
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
    static func remove(service: String, account: String) throws {
        let status = SecItemDelete(query(service: service, account: account) as CFDictionary)
        lock.lock(); writeFallback(nil, service: service, account: account); lock.unlock()
        guard status == errSecSuccess || status == errSecItemNotFound || unavailable.contains(status) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
    static func controllerAccount(_ identifier: String) -> String {
        SHA256.hash(data: Data(identifier.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Persistent receiver key, independent of the accessory certificate identity.
final class AirPlayCredentials {
    let signingKey: Curve25519.Signing.PrivateKey
    let identifier: String
    func controller(_ identifier: String) throws -> Curve25519.Signing.PublicKey? {
        guard let data = try DeviceKeychain.data(service: DeviceKeychain.controllerService,
            account: DeviceKeychain.controllerAccount(identifier)) else { return nil }
        return try Curve25519.Signing.PublicKey(rawRepresentation: data)
    }
    func saveController(_ identifier: String, key: Data) throws {
        if let existing = try controller(identifier) {
            guard existing.rawRepresentation == key else { throw ProtocolError.malformed(CWL("已配对控制端的密钥发生变化")) }
            return
        }
        try DeviceKeychain.set(key, service: DeviceKeychain.controllerService,
                               account: DeviceKeychain.controllerAccount(identifier))
    }
    init() throws {
        if let data = try DeviceKeychain.data(service: DeviceKeychain.airPlayService, account: "identity") {
            let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            guard let key = values?["key"] as? Data, let id = values?["id"] as? String else { throw ProtocolError.malformed(CWL("已存储的 AirPlay 身份无效")) }
            signingKey = try Curve25519.Signing.PrivateKey(rawRepresentation: key); identifier = id
        } else {
            signingKey = Curve25519.Signing.PrivateKey(); identifier = UUID().uuidString
            let data = try PropertyListSerialization.data(fromPropertyList: ["key": signingKey.rawRepresentation, "id": identifier], format: .binary, options: 0)
            try DeviceKeychain.set(data, service: DeviceKeychain.airPlayService, account: "identity")
        }
    }
}

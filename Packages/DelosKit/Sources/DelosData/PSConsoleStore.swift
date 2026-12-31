import Foundation
import Observation
import Security
import DelosPlayStation

/// Public console metadata only. Registration credentials never enter preferences or files.
public struct PSConsoleRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var address: String
    public let mac: [UInt8]
    public let targetRawValue: String
    public let nickname: String?
    public let hostID: String?

    public init(id: String, name: String, address: String, mac: [UInt8], targetRawValue: String, nickname: String?, hostID: String? = nil) {
        self.id = id; self.name = name; self.address = address; self.mac = mac
        self.targetRawValue = targetRawValue; self.nickname = nickname; self.hostID = hostID
    }

    /// By its saved target; a PS4 otherwise (#180).
    public var isPS5: Bool { PSTarget(rawValue: targetRawValue)?.isPS5 ?? true }

    static let key = "ps_consoles.list"

    static func stored(in defaults: UserDefaults) -> [PSConsoleRecord] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([PSConsoleRecord].self, from: $0) } ?? []
    }
}

@MainActor @Observable
public final class PSConsoleStore {
    public private(set) var consoles: [PSConsoleRecord]
    private let defaults: UserDefaults
    private static let service = "io.github.meitoncz.delos.playstation"
    public var accountID: String? {
        get { defaults.string(forKey: "ps_consoles.account") }
        set { defaults.set(newValue, forKey: "ps_consoles.account") }
    }
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        consoles = PSConsoleRecord.stored(in: defaults)
    }
    public func add(name: String, address: String, console: PSRegisteredConsole, hostID: String? = nil) throws {
        let id = console.mac.map { String(format: "%02x", $0) }.joined()
        let secret = try JSONEncoder().encode(Credentials(registKey: console.registKey, morning: console.morning, keyType: console.keyType))
        try writeSecret(secret, id: id)
        let record = PSConsoleRecord(id: id, name: name, address: address, mac: console.mac,
                                     targetRawValue: console.target.rawValue, nickname: console.nickname, hostID: hostID)
        try save(consoles.filter { $0.id != id } + [record])
    }
    public func registration(for record: PSConsoleRecord) throws -> PSRegisteredConsole {
        guard let data = try readSecret(id: record.id) else { throw StoreError.keychain(errSecItemNotFound) }
        let secret = try JSONDecoder().decode(Credentials.self, from: data)
        guard let target = PSTarget(rawValue: record.targetRawValue) else { throw StoreError.invalidTarget }
        return PSRegisteredConsole(target: target, registKey: secret.registKey, morning: secret.morning,
                                   mac: record.mac, nickname: record.nickname, keyType: secret.keyType)
    }
    /// Removes the record and Keychain item immediately. Only the visible toast retains the undo action and its credentials.
    @discardableResult
    public func remove(id: String) throws -> (@MainActor () throws -> Void)? {
        guard let index = consoles.firstIndex(where: { $0.id == id }) else { return nil }
        let record = consoles[index]
        let secret = try readSecret(id: id)
        let status = SecItemDelete(Self.query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StoreError.keychain(status) }
        var remaining = consoles
        remaining.remove(at: index)
        try save(remaining)
        return { [self] in
            // A fresh pairing owns this id and its Keychain entry now.
            guard !consoles.contains(where: { $0.id == id }) else { return }
            if let secret { try writeSecret(secret, id: id) }
            var restored = consoles
            restored.insert(record, at: min(index, restored.count))
            try save(restored)
        }
    }
    public func rename(id: String, name: String) throws {
        try save(consoles.map { record in
            guard record.id == id else { return record }
            var next = record
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            next.name = trimmed.isEmpty ? record.nickname ?? record.name : trimmed
            return next
        })
    }
    public func moved(id: String, address: String) throws {
        try save(consoles.map { record in var next = record; if next.id == id { next.address = address }; return next })
    }
    private func save(_ records: [PSConsoleRecord]) throws {
        // Preferences are the primary store on every platform, including purgeable-storage tvOS.
        defaults.set(try JSONEncoder().encode(records), forKey: PSConsoleRecord.key)
        consoles = records
    }

    private func readSecret(id: String) throws -> Data? {
        var query = Self.query(id)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw StoreError.keychain(status) }
        return data
    }

    private func writeSecret(_ secret: Data, id: String) throws {
        let query = Self.query(id)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData: secret] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData] = secret
            item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw StoreError.keychain(added) }
        } else if status != errSecSuccess { throw StoreError.keychain(status) }
    }
    private static func query(_ id: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id, kSecAttrSynchronizable: false]
    }
    private struct Credentials: Codable { let registKey: [UInt8]; let morning: [UInt8]; let keyType: Int? }
    public enum StoreError: Error { case keychain(OSStatus), invalidTarget }
}

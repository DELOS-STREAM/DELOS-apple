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
        consoles = defaults.data(forKey: "ps_consoles.list").flatMap { try? JSONDecoder().decode([PSConsoleRecord].self, from: $0) } ?? []
    }
    public func add(name: String, address: String, console: PSRegisteredConsole, hostID: String? = nil) throws {
        let id = console.mac.map { String(format: "%02x", $0) }.joined()
        let secret = try JSONEncoder().encode(Credentials(registKey: console.registKey, morning: console.morning))
        let query = Self.query(id)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData: secret] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData] = secret
            item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw StoreError.keychain(added) }
        } else if status != errSecSuccess { throw StoreError.keychain(status) }
        let record = PSConsoleRecord(id: id, name: name, address: address, mac: console.mac,
                                     targetRawValue: console.target.rawValue, nickname: console.nickname, hostID: hostID)
        try save(consoles.filter { $0.id != id } + [record])
    }
    public func registration(for record: PSConsoleRecord) throws -> PSRegisteredConsole {
        var query = Self.query(record.id)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { throw StoreError.keychain(status) }
        let secret = try JSONDecoder().decode(Credentials.self, from: data)
        guard let target = PSTarget(rawValue: record.targetRawValue) else { throw StoreError.invalidTarget }
        return PSRegisteredConsole(target: target, registKey: secret.registKey, morning: secret.morning, mac: record.mac, nickname: record.nickname)
    }
    public func remove(id: String) throws {
        let status = SecItemDelete(Self.query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StoreError.keychain(status) }
        try save(consoles.filter { $0.id != id })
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
        defaults.set(try JSONEncoder().encode(records), forKey: "ps_consoles.list")
        consoles = records
    }
    private static func query(_ id: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id, kSecAttrSynchronizable: false]
    }
    private struct Credentials: Codable { let registKey: [UInt8]; let morning: [UInt8] }
    public enum StoreError: Error { case keychain(OSStatus), invalidTarget }
}

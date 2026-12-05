import Foundation
import Testing
import DelosPlayStation
@testable import DelosData

@MainActor @Suite struct PSConsoleStoreTests {
    @Test func accountIDIsIndependentOfPCProfilesAndSurvivesReopening() {
        let name = "delos.tests.ps.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PSConsoleStore(defaults: defaults)
        store.accountID = "AQIDBAUGBwg="
        #expect(PSConsoleStore(defaults: defaults).accountID == "AQIDBAUGBwg=")
        store.accountID = nil
        #expect(PSConsoleStore(defaults: defaults).accountID == nil)
    }
    @Test func metadataRestoresWithoutAnyRegistrationSecretAndCanBeRenamedMovedAndRemoved() throws {
        let name = "delos.tests.ps.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let record = PSConsoleRecord(id: "test-metadata-only-\(UUID().uuidString)", name: "Living room", address: "192.0.2.8",
                                     mac: [1, 2, 3, 4, 5, 6], targetRawValue: "1.0", nickname: "PS5")
        defaults.set(try JSONEncoder().encode([record]), forKey: "ps_consoles.list")
        let store = PSConsoleStore(defaults: defaults)
        #expect(store.consoles == [record])
        try store.rename(id: record.id, name: "  Desk  ")
        #expect(store.consoles.first?.name == "Desk")
        try store.rename(id: record.id, name: " ")
        #expect(store.consoles.first?.name == "PS5")
        try store.moved(id: record.id, address: "192.0.2.9")
        #expect(PSConsoleStore(defaults: defaults).consoles.first?.address == "192.0.2.9")
        let saved = String(decoding: defaults.data(forKey: "ps_consoles.list")!, as: UTF8.self)
        #expect(!saved.contains("registKey")); #expect(!saved.contains("morning"))
        try store.remove(id: record.id)
        #expect(PSConsoleStore(defaults: defaults).consoles.isEmpty)
    }
    @Test func undoRestoresTheOriginalPositionAndRegistrationWithoutReplacingANewerPairing() throws {
        let suite = "delos.tests.ps.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let store = PSConsoleStore(defaults: defaults)
        defer {
            for record in store.consoles { _ = try? store.remove(id: record.id) }
            defaults.removePersistentDomain(forName: suite)
        }
        func registration(key: UInt8) -> PSRegisteredConsole {
            PSRegisteredConsole(target: .ps5v1, registKey: [key], morning: Array(repeating: key, count: 16),
                                mac: withUnsafeBytes(of: UUID().uuid) { Array($0.prefix(6)) }, keyType: 2)
        }
        let original = registration(key: 2)
        try store.add(name: "First", address: "192.0.2.1", console: registration(key: 1))
        try store.add(name: "Den", address: "192.0.2.2", console: original, hostID: "test-host")
        try store.add(name: "Last", address: "192.0.2.3", console: registration(key: 3))
        let before = store.consoles
        let record = before[1]
        let undo = try #require(try store.remove(id: record.id))
        #expect(PSConsoleStore(defaults: defaults).consoles == [before[0], before[2]])
        #expect(throws: PSConsoleStore.StoreError.self) { try store.registration(for: record) }
        try undo()
        let reopened = PSConsoleStore(defaults: defaults)
        #expect(reopened.consoles == before)
        #expect(try reopened.registration(for: record) == original)

        let staleUndo = try #require(try store.remove(id: record.id))
        let newer = PSRegisteredConsole(target: .ps5v1, registKey: [9], morning: original.morning, mac: original.mac)
        try store.add(name: "New pairing", address: "192.0.2.4", console: newer)
        try staleUndo()
        let saved = try #require(store.consoles.last)
        #expect(saved.name == "New pairing")
        #expect(try store.registration(for: saved) == newer)
    }

    @Test func invalidMetadataDoesNotInventConsoles() {
        let name = "delos.tests.ps.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Data("not JSON".utf8), forKey: "ps_consoles.list")
        #expect(PSConsoleStore(defaults: defaults).consoles.isEmpty)
    }
}

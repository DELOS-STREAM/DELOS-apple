import Foundation
import Testing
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
    @Test func invalidMetadataDoesNotInventConsoles() {
        let name = "delos.tests.ps.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Data("not JSON".utf8), forKey: "ps_consoles.list")
        #expect(PSConsoleStore(defaults: defaults).consoles.isEmpty)
    }
}

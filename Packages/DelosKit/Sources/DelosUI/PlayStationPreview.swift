#if DEBUG
import DelosData
import DelosPlayStation
import Foundation

/// Screenshot fixtures only with the existing isolated demo harness; never contact or register a real console.
@MainActor enum PlayStationPreview {
    static var page: String? { DemoHarness.on ? UserDefaults.standard.string(forKey: "DelosPSPreview") : nil }
    static func store() -> PSConsoleStore {
        guard DemoHarness.on else { return PSConsoleStore() }
        let defaults = UserDefaults(suiteName: DemoHarness.suite + ".playstation")!
        defaults.removePersistentDomain(forName: DemoHarness.suite + ".playstation")
        if page == "home" {
            let record = PSConsoleRecord(id: "preview-console", name: "PS5", address: "192.0.2.5",
                                         mac: [2, 0, 0, 0, 0, 5], targetRawValue: "1.0", nickname: "PS5", hostID: "preview-console")
            defaults.set(try? JSONEncoder().encode([record]), forKey: "ps_consoles.list")
        }
        defaults.set("AQIDBAUGBwg=", forKey: "ps_consoles.account")
        return PSConsoleStore(defaults: defaults)
    }
    static func pairing() -> PlayStationPairing? {
        guard let page, ["find", "account", "pin"].contains(page) else { return nil }
        let model = PlayStationPairing()
        let host = PSDiscovery.parse(address: "192.0.2.5", data: Array("HTTP/1.1 200 Ok\nhost-name:PS5\nhost-id:preview-console\ndevice-discovery-protocol-version:00030010\n\0".utf8))!
        model.hosts = [host]; model.selected = host
        model.step = page == "pin" ? .pin : page == "account" ? .account : .find
        return model
    }
}
#endif

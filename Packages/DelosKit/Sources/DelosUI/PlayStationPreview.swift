#if DEBUG
import DelosData
import DelosPlayStation
import Foundation

/// Screenshot fixtures only with the existing isolated demo harness; never contact or register a real console.
@MainActor enum PlayStationPreview {
    static var page: String? { DemoHarness.on ? UserDefaults.standard.string(forKey: "DelosPSPreview") : nil }
    /// The side a preview opens on: a console's settings open from the PlayStation tab alone, so the demo's shortcut to them shows its side too.
    static func side() -> ShellSide {
        #if DELOS_XBOX
        // -DelosXboxPreview <state>: the XBOX side with an invented account (``XboxFakes/states``)
        if UserDefaults.standard.string(forKey: "DelosXboxPreview") != nil, UserDefaults.standard.string(forKey: "DelosScreen") != "pssettings" { return ShellSide(.xbox) }
        #endif
        let side = ShellSide(page != nil || UserDefaults.standard.string(forKey: "DelosScreen") == "pssettings" ? .playStation : .pc)
        // Screenshots of a swipe held part way: -DelosWorldSwipe 0.4
        if UserDefaults.standard.object(forKey: "DelosWorldSwipe") != nil { side.swipe = UserDefaults.standard.double(forKey: "DelosWorldSwipe") }
        return side
    }
    static func store() -> PSConsoleStore {
        guard DemoHarness.on else { return PSConsoleStore() }
        let defaults = UserDefaults(suiteName: DemoHarness.suite + ".playstation")!
        defaults.removePersistentDomain(forName: DemoHarness.suite + ".playstation")
        if page == "home" || DemoFilm.on {
            let record = PSConsoleRecord(id: "preview-console", name: "PS5", address: "192.0.2.5",
                                         mac: [2, 0, 0, 0, 0, 5], targetRawValue: "1.0", nickname: "PS5", hostID: "preview-console")
            // -DelosPSHosts 6: more paired consoles
            let more = (1..<max(UserDefaults.standard.integer(forKey: "DelosPSHosts"), 1)).map {
                PSConsoleRecord(id: "preview-console-\($0)", name: "PS5 \($0 + 1)", address: "192.0.2.\(5 + $0)", mac: [2, 0, 0, 0, 0, UInt8(5 + $0)],
                                targetRawValue: "1.0", nickname: nil, hostID: nil)
            }
            defaults.set(try? JSONEncoder().encode([record] + more), forKey: "ps_consoles.list")
        }
        defaults.set("AQIDBAUGBwg=", forKey: "ps_consoles.account")
        return PSConsoleStore(defaults: defaults)
    }
    static func pairing() -> PlayStationPairing? {
        guard let page, ["find", "account", "pin"].contains(page) else { return nil }
        let model = PlayStationPairing()
        let host = PSDiscovery.parse(address: "192.0.2.5", data: Array("HTTP/1.1 200 Ok\nhost-name:PS5\nhost-id:preview-console\ndevice-discovery-protocol-version:00030010\n\0".utf8))!
        model.hosts = [host]; model.selected = host
        // -DelosPSHosts 4: more found consoles, every second one in rest mode
        for index in 1..<max(UserDefaults.standard.integer(forKey: "DelosPSHosts"), 1) {
            let state = index % 2 == 1 ? "620 Server Standby" : "200 Ok", name = ["PS4 Pro", "PlayStation 5 Digital", "PS5 studio"][(index - 1) % 3]
            let protocolVersion = name.hasPrefix("PS4") ? "00020020" : "00030010"
            if let more = PSDiscovery.parse(address: "192.0.2.\(5 + index)", data: Array("HTTP/1.1 \(state)\nhost-name:\(name)\ndevice-discovery-protocol-version:\(protocolVersion)\n\0".utf8)) { model.hosts.append(more) }
        }
        model.step = page == "pin" ? .pin : page == "account" ? .account : .find
        return model
    }
}
#endif

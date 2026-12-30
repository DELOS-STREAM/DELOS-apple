import DelosData
@testable import DelosUI

extension ShellFixture {
    /// The rows of a PlayStation's settings on [device], tab by tab.
    func playStationRows(ps5: Bool = true, on device: StreamDevice, supportsHDR: Bool = true) -> [SettingsTab: [SettingRow]] {
        let console = ConsoleSettings.playStation(ps5: ps5, settings: playStationSettings, actions: actions, supportsHDR: supportsHDR)
        let rows = console.rows(console.form(device: device), status: StatusInks())
        return Dictionary(uniqueKeysWithValues: SettingsTab.on(.playStation).map { ($0, rows.rows($0)) })
    }
}

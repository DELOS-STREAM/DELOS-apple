import DelosData
import DelosHost
import class DelosMedia.AudioOutputRouteMonitor
import Foundation
import Observation

/// The rows of the App settings screen and what editing them does (`GameSettingsLogic.kt` and the screen's state of DELOS
/// for Android, docs/PER_APP_SETTINGS.md): the rows of Settings' Stream, Display, Audio and Controls tabs but the app-wide
/// ones, over the profile's settings with the app's overrides laid on them. Everything a row shows and does is here; the
/// view only draws it.
@MainActor
@Observable
final class GameSettingsModel {
    let hostID: String
    let app: HostApp
    let profileID: String
    /// The display the rows describe; the screen sets it again when the window changes (iPhone Duo folded or unfolded).
    var device: StreamDevice
    /// What the app overrides now; every edit is stored at once.
    private(set) var overrides: GameSettingsOverride
    /// The profile's own settings (never written here).
    private(set) var profile: StreamSettings
    @ObservationIgnored private let store: GameSettingsStore
    /// The PC of [hostID] as the app knows it now, for the link guidance.
    @ObservationIgnored private let host: @MainActor (String) -> HostRecord?

    /// The tabs an app can override (`GameSettingsStore.TABS`), in the order of Settings; Appearance, Covers, Devices and
    /// About stay app-wide.
    static let tabs: [SettingsTab] = [.stream, .display, .audio, .controls]

    /// Rows of those tabs that stay app-wide (`GameSettingsStore.APP_WIDE`, GameSettingsStore.kt:119-125; owner,
    /// 2026-11-29): interface sounds and haptics, how the stream menu opens, the actions and links, and "Use external
    /// display" (`checkbox_enable_fullexdisplay`), which describes the device, not a game (Android reads it where no game
    /// is known). Android's second-screen rows and Claim all USB devices do not exist here; "Preview on-screen controls"
    /// (`osc_preview`) is an action of DELOS for Apple's Controls tab. The catalog hides the phone-only key-layout settings
    /// already.
    static let appWide: Set<String> = [
        "ui_sounds", "ui_haptics", StreamSettingsForm.menuButtons, StreamSettingsForm.menuSwipe,
        SettingKey.externalDisplayFullscreen.rawValue, SettingKey.systemTextKeyboard.rawValue,
        LinkGuidanceRows.testID, LinkGuidanceRows.useID, "import_special_button_file", "option_help_custom_keys",
        StreamSettingsForm.oscPreview,
    ]

    /// A tab's per-game keys (`GameSettingsStore.rowKeys`).
    static func keys(_ tab: SettingsTab) -> [GameSettingsOverride.Key] {
        switch tab {
        case .stream: GameSettingsOverride.Key.stream
        case .display: GameSettingsOverride.Key.display
        case .audio: GameSettingsOverride.Key.audio
        case .controls: GameSettingsOverride.Key.controls
        case .appearance, .covers, .devices, .about: []
        }
    }

    init(hostID: String, app: HostApp, profileID: String, device: StreamDevice, store: GameSettingsStore = GameSettingsStore(),
         streams: StreamSettingsStore = StreamSettingsStore(), host: @escaping @MainActor (String) -> HostRecord? = { _ in nil }) {
        self.hostID = hostID
        self.app = app
        self.profileID = profileID
        self.device = device
        self.store = store
        self.host = host
        overrides = store.load(profile: profileID, hostID: hostID, appID: app.id)
        profile = streams.load(profile: profileID)
    }

    /// The bitrate row's `Recommended` line: the same recommendation as Settings, for this app's PC; testing the link
    /// is done in Settings (GameSettingsScreen.kt:108-110).
    var bitrateHint: String? {
        let form = form
        return LinkGuidanceRows.bitrateHint(LinkGuidance.forSettings(host: host(hostID), form: form), form: form)
    }

    /// The rows over what a stream of the app uses; a codec change keeps the bitrate for the codec left only when the app
    /// owns its bitrate.
    var form: StreamSettingsForm {
        // The route is observed: Surround's Auto choice follows the output while the screen is open
        var form = StreamSettingsForm(settings: overrides.merged(onto: profile), device: device,
                                      audioRoute: AudioOutputRouteMonitor.shared.route)
        form.ownsBitrate = overrides.bitrateKbps != nil
        form.listsPyroWaveChroma = true
        form.gpuTesting = GpuFitRunner.shared.testing(form.gpuSize)
        return form
    }
    private var profileForm: StreamSettingsForm {
        var form = StreamSettingsForm(settings: profile, device: device, audioRoute: AudioOutputRouteMonitor.shared.route)
        form.listsPyroWaveChroma = true
        return form
    }

    /// The rows of [tab] of [form] as Settings shows them (`gameSettingRows`, GameSettingsLogic.kt:39-53): its shell and
    /// catalog rows in their sections and order, with the hardware rules and dependencies of Settings, less the app-wide ones.
    private static func tabRows(_ form: StreamSettingsForm, _ tab: SettingsTab) -> [SettingRow] {
        (form.nativeRows(tab) + form.catalogRows(tab)).filter { !appWide.contains($0.id) }.groupedBySection()
    }

    /// The rows of [tab]: each says where its value comes from, the bitrate row with its recommendation. [compact]: the help
    /// dock under the list says where the focused value comes from, so a row the profile sets keeps only the recommendation
    /// (GameSettingsScreen.kt:336).
    func rows(_ tab: SettingsTab, compact: Bool = false) -> [SettingRow] {
        let profileRows = Dictionary(Self.tabRows(profileForm, tab).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let custom = overrides.keys
        let hint = tab == .stream ? bitrateHint : nil
        return Self.tabRows(form, tab).map { row in
            var row = row
            let rowHint = row.id == StreamSettingsForm.bitrate ? hint : nil
            func joined(_ line: String) -> String { rowHint.map { L("settings_screen_dot_join", line, $0) } ?? line }
            if let key = GameSettingsOverride.Key(rawValue: GeranosPrefs.setting(row.id)), custom.contains(key) {
                row.customLine = joined(L("settings_game_profile_line", (profileRows[row.id] ?? profileRows[GeranosPrefs.setting(row.id)]).map(Self.valueLabel) ?? ""))
            } else {
                row.note = compact ? rowHint : joined(L("settings_game_from_profile"))
            }
            return row
        }
    }

    /// Every row, the tabs in turn.
    var rows: [SettingRow] { Self.tabs.flatMap { rows($0) } }

    func isCustom(_ id: String) -> Bool {
        GameSettingsOverride.Key(rawValue: GeranosPrefs.setting(id)).map(overrides.isCustom) ?? false
    }

    /// How many settings of [tab] the app overrides (`customCount` over `rowKeys`).
    func customCount(_ tab: SettingsTab) -> Int { Self.keys(tab).filter(overrides.isCustom).count }

    /// How many of the settings behind the rows [ids] the app overrides.
    func customCount(_ ids: [String]) -> Int { Set(ids.compactMap { GameSettingsOverride.Key(rawValue: $0) }).filter(overrides.isCustom).count }

    /// The custom counts of ``tabs``, in that order (`customCounts`, GameSettingsLogic.kt:27).
    var customCounts: [Int] { Self.tabs.map(customCount) }

    /// The tab [direction] steps away among ``tabs`` (L1 / R1), wrapping around.
    static func step(_ tab: SettingsTab, by direction: Int) -> SettingsTab {
        guard let index = tabs.firstIndex(of: tab) else { return tabs[0] }
        return tabs[((index + direction) % tabs.count + tabs.count) % tabs.count]
    }

    /// The profile's value of row [id] and the app's current one, as the rows show them.
    func profileLabel(_ id: String) -> String {
        Self.tabs.lazy.flatMap { Self.tabRows(self.profileForm, $0) }.first { $0.id == id }.map(Self.valueLabel) ?? ""
    }

    func currentLabel(_ id: String) -> String { rows.first { $0.id == id }.map(Self.valueLabel) ?? "" }

    /// [row]'s value as a short label (`profileValueLabel`): "On", "1920 × 1080", "225 Mbps".
    static func valueLabel(_ row: SettingRow) -> String {
        switch row.value {
        case .choice(let label, _, _): label
        case .toggle(let on): L(on ? "settings_game_value_on" : "settings_game_value_off")
        case let .slider(value, _, _, divisor, unit):
            (value % divisor == 0 ? String(value / divisor) : String(format: "%.1f", Double(value) / Double(divisor))) + unit
        case .action(let label): label ?? ""
        case .text(let value): StreamSettingsForm.textValueLabel(row.id, value)
        case .appSettings(let language): language
        case .info(let text), .list(let text, _): text
        }
    }

    // MARK: Changes

    /// Left / right (A: +1) on row [id]; false when nothing changed.
    @discardableResult
    func step(_ id: String, by direction: Int) -> Bool { edit { $0.step(id, by: direction) } }

    /// Turns off a DELOS Pearl or DELOS Tide the app's settings have on but that [gpu] finds too slow
    /// (``StreamSettingsForm/turnOffWhatDoesNotFit(_:)``), kept for the app like its other changes.
    func turnOffWhatDoesNotFit(_ gpu: GpuVerdict) { edit { $0.turnOffWhatDoesNotFit(gpu) } }

    /// A value picked from a choice row's list.
    func pick(_ id: String, option index: Int) { edit { $0.pick(id, option: index) } }

    /// A slider's value set on its track (the bitrate, the gyro smoothing, the upscaler's sharpness, the scale factor).
    func slide(_ id: String = StreamSettingsForm.bitrate, to value: Int) { edit { $0.slide(id, to: value) } }

    /// Text typed into a text row's dialog (custom resolution, custom refresh rate, manual bitrate), kept for the app as in
    /// Settings (`StreamSettingsStore.writeText`); the error to show, or nil once it is stored.
    func setText(_ id: String, _ input: String) -> String? {
        var error: String?
        edit { error = $0.setText(id, input) }
        return error
    }

    @discardableResult
    private func edit(_ change: (inout StreamSettingsForm) -> Void) -> Bool {
        var next = form
        let before = next.settings
        change(&next)
        guard next.settings != before else { return false }
        overrides.record(from: before, to: next.settings)
        save()
        return true
    }

    /// The row follows the profile again; returns what was there, for the Undo.
    func reset(_ id: String) -> GameSettingsOverride {
        let backup = overrides
        if let key = GameSettingsOverride.Key(rawValue: GeranosPrefs.setting(id)) { overrides.reset(key) }
        save()
        return backup
    }

    /// Every setting follows the profile again; returns what was there, for the Undo.
    func resetAll() -> GameSettingsOverride {
        let backup = overrides
        overrides = GameSettingsOverride()
        save()
        return backup
    }

    /// The Undo of a reset: puts back what it removed and keeps anything changed since.
    func restore(_ backup: GameSettingsOverride) {
        overrides.restoreMissing(from: backup)
        save()
    }

    private func save() { store.save(overrides, profile: profileID, hostID: hostID, appID: app.id) }
}

/// The banner chip and the panel's summary (`customSettingsLabel`, `customSummary`).
enum GameSettingsText {
    /// How many settings are custom for the app, or that it follows the profile.
    static func customLabel(_ count: Int) -> String {
        count <= 0 ? L("settings_game_follows_profile") : LPlural("settings_game_custom_count", count)
    }

    /// The panel's text while no row is focused: what makes a setting custom, or where the custom ones are ([counts] per
    /// tab: Stream, Display, Audio, Controls; GameSettingsLogic.kt:30-32).
    static func summary(_ counts: [Int]) -> String {
        counts.reduce(0, +) == 0 ? L("settings_game_summary_none") : L("settings_game_summary", counts[0], counts[1], counts[2], counts[3])
    }
}

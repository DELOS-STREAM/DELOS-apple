import DelosData
import DelosInput
import DelosMedia
import enum DelosMedia.UpscalerMode
import DelosPlayStation
import SwiftUI

/// What the rows of a console's settings differ in (`ConsoleSettingsKind` of ConsoleSettingsRows.kt); everything else is the same for a PlayStation and
/// an XBOX (``ConsoleRows``).
@MainActor
struct ConsoleSettingsKind {
    /// Where a console's bitrate slider and its zones end, in kbit/s: [most] with the lock open or not, [sure] and [reported] by the picture's lines.
    struct Bitrate: Sendable {
        let most: @Sendable (_ unlocked: Bool) -> Int
        let sure: @Sendable (Int) -> Int
        let reported: @Sendable (Int) -> Int
        /// What the help says besides the zones.
        var note: String?
    }

    let side: PlatformSide
    /// Rows of its side this model has no use for.
    var hidden: Set<String> = []
    /// Its own wording of a row's help, by the row's id.
    var help: [String: String] = [:]
    let bitrate: Bitrate
    /// "While L2": how the gyro's middle choice is named.
    let gyroAimHeld: String
    /// The help with nothing focused.
    let note: String
    /// The name of the row that adds a console, and the screen it opens.
    let add: (label: String, open: @MainActor (ShellActions) -> Void)
    /// The rows only this console has, by their ids.
    var own: [String: SettingRow] = [:]
    /// The list such a row opens (``SettingValue/list(label:reading:)``).
    var list: (_ row: SettingRow) -> RowList? = { _ in nil }
    /// Changes such a row by [step], or to the option [pick]; false: a shared row.
    var change: (_ row: SettingRow, _ step: Int, _ pick: Int?) -> Bool = { _, _, _ in false }

    static func playStation(ps5: Bool) -> ConsoleSettingsKind {
        var hidden = ps5 ? [] : PlayStationSettings.ps5Only.union(ConsoleSettings.internetRows)
        #if os(tvOS)
        // It has no web view for Sony's sign-in (a technical limit; docs/ARCHITECTURE.md)
        hidden.formUnion(ConsoleSettings.internetRows)
        #endif
        return ConsoleSettingsKind(
            side: .playStation, hidden: hidden,
            bitrate: Bitrate(most: { $0 ? PlayStationSettings.unlockedMaxBitrateKbps : 50000 }, sure: { PlayStationSettings.idealBitrateKbps(height: $0) },
                             reported: { PlayStationSettings.autoCeilingKbps(height: $0) }),
            gyroAimHeld: L("ps_settings_gyro_aim_l2"), note: L("ps_settings_note"), add: (L("ps_pair_new"), { $0.navigator.push(.playStationPair) }))
    }
}

/// The settings of one console model behind ``SettingsScreen``: what its rows are made from (``rows(device:status:)``) and what they do.
@MainActor @Observable
final class ConsoleSettings {
    @ObservationIgnored private let makeKind: (StreamSettingsForm) -> ConsoleSettingsKind
    let settings: PlayStationSettings
    let ps5: Bool?
    @ObservationIgnored let actions: ShellActions
    /// The device shows and decodes HDR (``PlayStationStreamTarget/supportsHDR``).
    @ObservationIgnored private let supportsHDR: Bool
    /// Internet play is on: switched on with a PSN sign-in kept (``PSNTokenStore``); follows its changes.
    private var internetPlay = PSNTokenStore.shared.isOn
    /// A PSN sign-in is kept, also while internet play is off: the switch reuses it, Sign out of PSN deletes it.
    private var psnSignedIn = PSNTokenStore.shared.isSignedIn
    /// One switch at a time: turning on may wait for PSN's refresh.
    @ObservationIgnored private var switching = false
    @ObservationIgnored private let microphone: MicrophonePermission
    /// Whether the system lets DELOS record: without it the Microphone row is off, whatever was chosen.
    private var microphonePermitted: Bool

    /// The row a PlayStation's settings open with.
    nonisolated static let firstRow = "list_resolution"
    /// The internet play switch's row id: not a stored setting (``PSNTokenStore``).
    nonisolated static let internetPlay = "ps_internet_play"
    /// Sign out of PSN's row id: an action, shown while a PSN sign-in is kept.
    nonisolated static let psnSignOut = "ps_psn_sign_out"
    /// Internet play's rows: a PS5's only (a PS4 keeps the LAN path).
    nonisolated static let internetRows: Set<String> = [internetPlay, "ps_internet_handover", psnSignOut]

    var kind: ConsoleSettingsKind { makeKind(form(device: StreamDevice.last ?? .current)) }
    let side: PlatformSide

    /// [ps5]: a PlayStation's model. [kind]: made anew for every drawing, since an XBOX's rows follow its account; it gets ``form(device:)``.
    init(_ side: PlatformSide, settings: PlayStationSettings, ps5: Bool? = nil, actions: ShellActions, supportsHDR: Bool = PlayStationStreamTarget.supportsHDR,
         microphone: MicrophonePermission = .system, kind: @escaping (StreamSettingsForm) -> ConsoleSettingsKind) {
        self.side = side
        self.settings = settings
        self.ps5 = ps5
        self.actions = actions
        self.supportsHDR = supportsHDR
        self.microphone = microphone
        microphonePermitted = microphone.isGranted()
        makeKind = kind
    }

    static func playStation(ps5: Bool, settings: PlayStationSettings? = nil, actions: ShellActions, supportsHDR: Bool = PlayStationStreamTarget.supportsHDR,
                            microphone: MicrophonePermission = .system) -> ConsoleSettings {
        ConsoleSettings(.playStation, settings: settings ?? PlayStationSettings(ps5: ps5), ps5: ps5, actions: actions, supportsHDR: supportsHDR,
                        microphone: microphone) { _ in .playStation(ps5: ps5) }
    }

    /// Reads the permission again: it is given and taken back outside the app (`rememberMicrophonePermitted` of PsPlatform.android.kt).
    func microphoneChanged() {
        let permitted = microphone.isGranted()
        if permitted != microphonePermitted { microphonePermitted = permitted }
    }

    /// The PSN sign-in changed elsewhere.
    func psnChanged() {
        internetPlay = PSNTokenStore.shared.isOn
        psnSignedIn = PSNTokenStore.shared.isSignedIn
    }

    /// The console's settings as a PC's rows see them, on [device].
    func form(device: StreamDevice) -> StreamSettingsForm { StreamSettingsForm(settings: settings.streamSettings, device: device) }

    /// Everything its rows are made from now. [form]: ``form(device:)`` with what the rows show beside it.
    func rows(_ form: StreamSettingsForm, status: StatusInks) -> ConsoleRows {
        let kind = makeKind(form), lines = settings.height, unlocked = settings.unlockBitrate
        var values = Dictionary(uniqueKeysWithValues: ConsoleRows.keys.compactMap { key in settings.stored(key).map { (key, $0) } })
        values["ps_microphone"] = .bool(settings.microphoneOn(permitted: microphonePermitted))
        return ConsoleRows(
            side: kind.side, hidden: kind.hidden, help: kind.help, gyroAimHeld: kind.gyroAimHeld, addLabel: kind.add.label, own: kind.own, form: form,
            values: values,
            most: kind.bitrate.most(unlocked), locked: kind.bitrate.most(false),
            zones: [SliderZone(limit: kind.bitrate.sure(lines), color: status.online), SliderZone(limit: kind.bitrate.reported(lines), color: status.high),
                    SliderZone(limit: kind.bitrate.most(true), color: status.over)],
            bitrateNote: kind.bitrate.note, showsHDR: supportsHDR || settings.hdr, sensa: RazerHaptics.sensaConnected, internetPlay: internetPlay, psnSignedIn: psnSignedIn)
    }

    // MARK: Changes

    /// Whether the row [id] is changed here: the console's own, or a stream setting every platform shares.
    func holds(_ id: String) -> Bool { SettingScopes.of(id, side) == .own || ConsoleStorage.shared.contains { $0.rawValue == id } }

    /// A, or a step of an arrow: a switch flips, a choice or a slider steps, an action runs. True when a value changed and its sound is due.
    func step(_ row: SettingRow, by direction: Int, _ form: StreamSettingsForm) -> Bool {
        if kind.change(row, direction, nil) {
            if case .action = row.value { return false }
            return true
        }
        switch row.value {
        case .action:
            switch row.id {
            case Self.psnSignOut: confirmSignOut()
            case DevicesSetting.addConsoleID:
                let open = kind.add.open
                go { [actions] in open(actions) }
            default: break
            }
            return false
        case .toggle(let on):
            switch row.id {
            case "ps_microphone" where !on: askMicrophone(); return false
            case Self.internetPlay: switchInternetPlay(on: !on); return false
            case _ where ConsoleRows.keys.contains(row.id): settings.set(row.id, !on); return true
            default: break
            }
        case .choice(_, _, let selected):
            let values = ConsoleRows.choices(row.id)
            guard !values.isEmpty else { break }
            settings.choose(row.id, values[((selected ?? 0) + direction + values.count) % values.count])
            return true
        case let .slider(value, range, step, _, _) where ConsoleRows.keys.contains(row.id):
            let next = min(max(value + direction * step, range.lowerBound), range.upperBound)
            guard next != value else { return false }
            settings.set(row.id, next)
            return true
        default: break
        }
        return change(form) { $0.step(row.id, by: direction) }
    }

    func pick(_ row: SettingRow, _ index: Int, _ form: StreamSettingsForm) {
        if kind.change(row, 0, index) { return }
        let values = ConsoleRows.choices(row.id)
        if values.indices.contains(index) { return settings.choose(row.id, values[index]) }
        change(form) { $0.pick(row.id, option: index); return true }
    }

    func slide(_ id: String, to value: Int, _ form: StreamSettingsForm) {
        switch id {
        case StreamSettingsForm.bitrate: settings.bitrateKbps = value
        case "ps_metered_bitrate": settings.meteredBitrateKbps = value
        case _ where ConsoleRows.keys.contains(id): settings.set(id, value)
        default: change(form) { $0.slide(id, to: value); return true }
        }
    }

    /// What [change] does to a PC's rows over this console's settings, kept in them.
    @discardableResult
    func change(_ form: StreamSettingsForm, _ change: (inout StreamSettingsForm) -> Bool) -> Bool {
        var next = form
        guard change(&next) else { return false }
        settings.write(next.settings, over: form.settings)
        return true
    }

    /// The microphone goes on once the system allows it.
    private func askMicrophone() {
        Task { @MainActor in
            #if !os(tvOS)
            let granted = await microphone.request()
            microphonePermitted = granted
            if granted {
                settings.microphone = true
                actions.feedback?.play(.toggle)
            } else { actions.toasts.show(L("ps_microphone_denied"), icon: Symbols.warning, kind: .warning) }
            #endif
        }
    }

    /// The internet play switch (PsSettingsScreen.kt internetPlayRows, PsSettingsLogic.switchInternetPlay; owner, 2026-12-12:
    /// sign in once): off keeps the PSN sign-in; on reuses the kept one, refreshed silently when needed, and only without one,
    /// or when PSN refuses it, opens pairing's sign-in screen.
    private func switchInternetPlay(on want: Bool) {
        guard !switching else { return }
        switching = true
        let signedIn = psnSignedIn
        Task { @MainActor in
            let done = await Task.detached {
                PlayStationSettingsHelp.switchInternetPlay(want: want, signedIn: signedIn,
                    turnOn: { PSNTokenStore.shared.turnOn() }, turnOff: { PSNTokenStore.shared.turnOff() })
            }.value
            switching = false
            psnChanged()
            switch done {
            case .off:
                actions.feedback?.play(.toggle)
                actions.toasts.show(L("ps_internet_play_off"), icon: Symbols.public)
            case .on:
                actions.feedback?.play(.toggle)
                actions.toasts.show(L("ps_internet_play_on"), icon: Symbols.public, kind: .success)
            case .signIn:
                actions.feedback?.play(.select)
                actions.navigator.push(.playStationInternetSignIn)
            }
        }
    }

    /// Sign out of PSN, after a confirmation: the kept sign-in and every console's PSN id go, internet play turns off.
    private func confirmSignOut() {
        actions.layers.openDialog(DialogSpec(title: L("ps_psn_sign_out_confirm_title"), note: L("ps_psn_sign_out_confirm_note"), fields: [],
                                             confirm: L("ps_psn_sign_out_confirm_action")) { [actions] _ in
            PSNTokenStore.shared.signOut()
            actions.toasts.show(L("ps_psn_signed_out"), icon: Symbols.logout)
            return true
        })
    }
}

/// Everything a console's rows are made from, as plain values (as ``SettingsRowSource``): the rows of its own suite, and the stream settings every platform
/// shares, whose value it may still keep (``ConsoleStorage``).
struct ConsoleRows: Equatable, Sendable {
    let side: PlatformSide
    let hidden: Set<String>
    let help: [String: String]
    let gyroAimHeld: String
    let addLabel: String
    /// The rows only this console has.
    let own: [String: SettingRow]
    /// The rows a PC has too, over the console's settings.
    let form: StreamSettingsForm
    /// What counts of the console's own values, under their keys (``keys``).
    let values: [String: StoredSetting]
    /// The bitrate slider's end now and with its lock closed, its zones and what the help says besides them.
    let most: Int, locked: Int
    let zones: [SliderZone]
    let bitrateNote: String?
    let showsHDR: Bool
    /// A Kishi V3 Pro XL plays the DualSense haptics as Sensa HD frames, which the Rumble feel presets do not shape: that row is left out.
    let sensa: Bool
    let internetPlay: Bool, psnSignedIn: Bool

    /// The keys whose rows are made here: those a PC has not, and those a console streams differently.
    static let keys: Set<String> = [
        "list_resolution", "list_fps", "seekbar_bitrate_kbps", "video_format", "checkbox_enable_hdr", "frame_pacing",
        "ps_auto_bitrate", "ps_unlock_bitrate", "ps_metered_bitrate", "ps_metered_auto_bitrate", "ps_keyframe_on_loss", "ps_visible_loss", "ps_internet_handover",
        "ps_sound_on_device", "ps_audio_buffer", "ps_swap_channels", "ps_microphone", "ps_gyro_aim", "ps_gyro_aim_h", "ps_gyro_aim_v", "ps_touchscreen_touchpad",
    ]

    /// The values of a choice made here, in their order.
    static func choices(_ key: String) -> [String] {
        switch key {
        case "list_resolution": PlayStationSettingsHelp.resolutions
        case "list_fps": ["30", "60"]
        case "video_format": ["neverh265", "forceh265"]
        case "ps_audio_buffer": ["low", "normal", "high"]
        case "ps_gyro_aim": ["off", "aim", "always"]
        case "frame_pacing": PlayStationSettings.framePacingChoices
        default: []
        }
    }

    /// The names of ``choices(_:)``.
    func names(_ key: String) -> [String] {
        switch key {
        case "list_resolution": PlayStationSettingsHelp.sizes.map { form.nativeName($0) ?? AspectRatios.name($0) }
        case "list_fps": Self.choices(key).map { Int($0).map(form.rateName) ?? $0 }
        case "video_format": Self.choices(key).map { StreamSettingsForm.codecLabel(VideoCodec(rawValue: $0) ?? .automatic) }
        case "frame_pacing": [L("pacing_fast_vsync"), L("pacing_latency"), L("pacing_balanced"), L("pacing_smoothness")]
        case "ps_audio_buffer": [L("ps_settings_audio_buffer_low"), L("ps_settings_audio_buffer_normal"), L("ps_settings_audio_buffer_high")]
        case "ps_gyro_aim": [L("ps_settings_gyro_aim_off"), gyroAimHeld, L("ps_settings_gyro_aim_always")]
        default: Self.choices(key)
        }
    }

    /// The rows of [tab], in no order.
    func rows(_ tab: SettingsTab) -> [SettingRow] {
        var pc: [String: SettingRow]?
        return SettingsSections.sections.filter { $0.tab == tab }.flatMap(\.keys).compactMap { key in
            let scope = SettingScopes.of(key, side)
            guard scope == .own || ConsoleStorage.shared.contains(where: { $0.rawValue == key }), !hidden.contains(key), !(sensa && key == StreamSettingsForm.rumbleFeel) else { return nil }
            if var row = own[key] ?? made(key) {
                row.tab = tab
                return row
            }
            guard !Self.keys.contains(key) else { return nil }
            if pc == nil { pc = Dictionary((form.catalogRows(tab) + form.nativeRows(tab)).map { ($0.id, $0) }) { first, _ in first } }
            guard var row = pc?[key] else { return nil }
            // The catalog's help speaks of the PC; the console's own wording replaces it where it matters
            if let about = SettingsCatalog.spec(key)?.help, let mine = PlayStationSettingsHelp.key(for: key) { row.help = row.help.replacingOccurrences(of: about, with: L(mine)) }
            return row
        }
    }

    private func on(_ key: String) -> Bool { values[key]?.bool ?? false }
    private func number(_ key: String) -> Int { values[key]?.int ?? 0 }

    /// A row whose value stands under its own key here; nil: a PC's, or one this console does not have now.
    private func made(_ key: String) -> SettingRow? {
        switch key {
        case "list_resolution", "list_fps", "seekbar_bitrate_kbps", "video_format", "frame_pacing": return stream(key)
        case "checkbox_enable_hdr": return showsHDR ? stream(key) : nil
        case "ps_auto_bitrate": return toggle(key, Symbols.networkCheck, "ps_settings_auto_bitrate_title", "ps_settings_auto_bitrate_description")
        case "ps_unlock_bitrate": return toggle(key, Symbols.manualBitrate, "ps_settings_unlock_bitrate_title", "ps_settings_unlock_bitrate_description", enabled: !on("ps_auto_bitrate"))
        case "ps_metered_bitrate":
            return SettingRow(id: key, tab: .stream, section: "", icon: Symbols.meteredNetwork, label: L("title_seekbar_metered_bitrate"),
                              value: .slider(value: min(PlayStationSettings.meteredBitrate(values[key]?.int), locked), range: 2000...locked,
                                             step: PlayStationSettings.meteredBitrateStepKbps, divisor: 1000, unit: " Mbit/s"),
                              help: help[key] ?? L("ps_settings_metered_bitrate_description"))
        case "ps_metered_auto_bitrate": return toggle(key, Symbols.meteredNetwork, "ps_settings_metered_auto_bitrate_title", "ps_settings_metered_auto_bitrate_description")
        case "ps_keyframe_on_loss": return toggle(key, Symbols.refresh, "ps_settings_keyframe_title", "ps_settings_keyframe_description")
        case "ps_visible_loss": return toggle(key, Symbols.highQuality, "ps_settings_visible_loss_title", "ps_settings_visible_loss_description")
        case ConsoleSettings.internetPlay:
            return SettingRow(id: key, tab: .stream, section: "", icon: Symbols.public, label: L("ps_settings_internet_play_title"), value: .toggle(internetPlay),
                              help: L("ps_settings_internet_play_description"))
        case "ps_internet_handover": return toggle(key, Symbols.wifiOff, "ps_settings_internet_handover_title", "ps_settings_internet_handover_description", enabled: internetPlay)
        case ConsoleSettings.psnSignOut:
            return !psnSignedIn ? nil : SettingRow(id: key, tab: .stream, section: "", icon: Symbols.logout, label: L("ps_settings_psn_sign_out_title"),
                                                   value: .action(label: nil), help: L("ps_settings_psn_sign_out_description"))
        case "ps_touchscreen_touchpad": return toggle(key, Symbols.padDualsenseTouchpad, "ps_settings_touchscreen_touchpad_title", "ps_settings_touchscreen_touchpad_description")
        case "ps_gyro_aim": return choice(key, Symbols.sportsEsports, "ps_settings_gyro_aim_title", "ps_settings_gyro_aim_description")
        case "ps_gyro_aim_h", "ps_gyro_aim_v":
            return SettingRow(id: key, tab: .controls, section: "", icon: Symbols.sportsEsports, label: L("ps_settings_gyro_aim_\(key.suffix(1))_title"),
                              value: .slider(value: number(key), range: 25...300, step: 5, divisor: 1, unit: " %"), help: L("ps_settings_gyro_aim_\(key.suffix(1))_description"))
        case "ps_audio_buffer": return choice(key, Symbols.sportsEsports, "ps_settings_audio_buffer_title", "ps_settings_audio_buffer_description")
        case "ps_swap_channels": return toggle(key, Symbols.swapHoriz, "ps_settings_swap_channels_title", "ps_settings_swap_channels_description")
        case "ps_sound_on_device":
            guard form.device.dualSenseAudio else { return nil }
            return SettingRow(id: key, tab: .audio, section: "", icon: Symbols.playerVolumeLow, label: L("title_checkbox_sound_on_device"), value: .toggle(on(key)),
                              help: L("summary_checkbox_sound_on_device"))
        case "ps_microphone":
            #if os(tvOS)
            return nil
            #else
            return toggle(key, Symbols.graphicEq, "ps_settings_microphone_title", "ps_settings_microphone_description")
            #endif
        case DevicesSetting.addConsoleID:
            return SettingRow(id: key, tab: .devices, section: "", icon: Symbols.addDevice, label: addLabel, value: .action(label: nil), help: L("settings_console_add_description"))
        default: return nil
        }
    }

    private func toggle(_ key: String, _ icon: String, _ name: String, _ about: String, enabled: Bool = true) -> SettingRow {
        SettingRow(id: key, tab: .stream, section: "", icon: icon, label: L(name), value: .toggle(on(key)), help: L(about), enabled: enabled)
    }

    private func chosen(_ key: String) -> (SettingValue, name: String) {
        let names = names(key), at = Self.choices(key).firstIndex(of: values[key]?.text ?? "") ?? 0
        return (.choice(label: names[at], options: names, selected: at), names[at])
    }

    private func choice(_ key: String, _ icon: String, _ name: String, _ about: String) -> SettingRow {
        let (value, now) = chosen(key)
        return SettingRow(id: key, tab: .stream, section: "", icon: icon, label: L(name), value: value, help: "\(now)\n\n\(help[key] ?? L(about))")
    }

    /// A stream setting under a PC's key with what a console streams of it.
    private func stream(_ key: String) -> SettingRow? {
        guard let spec = SettingsCatalog.spec(key) else { return nil }
        var help = PlayStationSettingsHelp.key(for: key).map { L($0) } ?? spec.help ?? "", value: SettingValue, name: String?
        switch key {
        case "seekbar_bitrate_kbps":
            value = .slider(value: min(max(number(key), 2000), most), range: 2000...most, step: 1000, divisor: 1000, unit: " Mbit/s")
            help = [L("ps_settings_bitrate_zones"), bitrateNote].compactMap(\.self).joined(separator: "\n\n")
        case "checkbox_enable_hdr": value = .toggle(on(key))
        default: (value, name) = chosen(key)
        }
        if key == "frame_pacing", let mode = values[key]?.text.flatMap(PlayStationSettingsHelp.pacing) { help = "\(mode)\n\n\(help)" }
        if ["list_resolution", "list_fps", "video_format"].contains(key), let value = values[key]?.text { help = "\(L("ps_help_\(key)_\(value)"))\n\n\(help)" }
        if let name { help = "\(name)\n\n\(help)" }
        var row = SettingRow(id: key, tab: spec.tab, section: "", icon: spec.icon, label: spec.label, value: value, help: help)
        if key == "seekbar_bitrate_kbps" {
            row.enabled = !on("ps_auto_bitrate")
            row.sliderZones = zones
        }
        row.impact = form.catalogRow(key)?.impact
        return row
    }
}

/// The settings of a PlayStation model (`playStationSettings` of ConsoleSettingsRows.kt) on the one settings screen.
struct PlayStationSettingsScreen: View {
    let focus: FocusModel
    let actions: ShellActions
    let profileID: String
    @Binding var appearance: Appearance
    /// Where the tab shown last is remembered; nil: with the app's.
    let session: SettingsSession?
    @State private var model: Model
    @Environment(\.scenePhase) private var scenePhase

    init(ps5: Bool, focus: FocusModel, actions: ShellActions, profileID: String, appearance: Binding<Appearance>, settings: PlayStationSettings? = nil,
         supportsHDR: Bool = PlayStationStreamTarget.supportsHDR, session: SettingsSession? = nil) {
        self.session = session
        self.focus = focus
        self.actions = actions
        self.profileID = profileID
        _appearance = appearance
        _model = State(wrappedValue: Model { .playStation(ps5: ps5, settings: settings, actions: actions, supportsHDR: supportsHDR) })
    }

    /// Made on the first read: the root makes this view value again with every focus step, and opening a console's settings each time took about 50 ms.
    @MainActor final class Model {
        private let make: () -> ConsoleSettings
        private(set) lazy var console = make()
        init(_ make: @escaping () -> ConsoleSettings) { self.make = make }
    }

    var body: some View {
        SettingsScreen(profileID: profileID, appearance: $appearance, focus: focus, navigator: actions.navigator, feedback: actions.feedback, actions: actions, session: session,
                       console: model.console)
            .onReceive(NotificationCenter.default.publisher(for: PSNTokenStore.changed).receive(on: DispatchQueue.main)) { _ in model.console.psnChanged() }
            .onChange(of: scenePhase) { _, now in if now == .active { model.console.microphoneChanged() } }
    }
}

/// Console-specific descriptions from Android's PsSettingsScreen.
enum PlayStationSettingsHelp {
    static let sizes = [StreamResolution(width: 640, height: 360), StreamResolution(width: 1280, height: 720), StreamResolution(width: 1920, height: 1080)]
    static let resolutions = sizes.map(\.text)
    static func key(for setting: String) -> String? {
        switch setting {
        case "list_resolution": "ps_help_list_resolution"
        case "list_fps": "ps_help_list_fps"
        case "video_format": "ps_help_video_format"
        case "checkbox_enable_hdr": "ps_help_checkbox_enable_hdr"
        case "frame_pacing": "ps_help_frame_pacing"
        // The PC's texts say that the stream menu keeps a change for that app: a console's go to its settings, for every game
        case "checkbox_sgsr": "ps_help_checkbox_sgsr"
        case "list_sgsr_supersampling_level": "ps_help_list_sgsr_supersampling_level"
        case "checkbox_gamepad_motion_sensors": "ps_help_checkbox_gamepad_motion_sensors_plain"
        case "checkbox_gamepad_motion_other_pads": "ps_help_checkbox_gamepad_motion_other_pads"
        default: nil
        }
    }

    /// What the chosen frame pacing does on a console: the PC's text where that is true of both.
    static func pacing(_ mode: String) -> String? {
        switch FramePacing(rawValue: mode) {
        case .fastVSync: L("ps_help_frame_pacing_fast_vsync")
        case .lowestLatency: L("help_frame_pacing_latency")
        case .balanced: L("help_frame_pacing_balanced")
        case .smoothness: L("help_frame_pacing_smoothness")
        default: nil
        }
    }

    /// What setting the internet play switch did (`PsSettingsLogic.InternetSwitch`): off, on with the kept sign-in, or a
    /// sign-in is needed first.
    enum InternetSwitch: Sendable { case off, on, signIn }

    /// The internet play switch set to [want] (`PsSettingsLogic.switchInternetPlay`; owner, 2026-12-12: sign in once): off
    /// keeps the PSN sign-in ([turnOff]); on reuses the kept one ([signedIn]; [turnOn] refreshes it when needed), and only
    /// without one, or when PSN refuses it, the sign-in opens. Blocking ([turnOn] may ask PSN).
    static func switchInternetPlay(want: Bool, signedIn: Bool, turnOn: () -> Bool, turnOff: () -> Void) -> InternetSwitch {
        if !want { turnOff(); return .off }
        return signedIn && turnOn() ? .on : .signIn
    }
}

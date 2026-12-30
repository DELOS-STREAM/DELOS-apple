#if DELOS_XBOX
import DelosData
import DelosXbox
import SwiftUI

/// What the settings of an XBOX have besides the rows every console has (`XboxSettingsRows.kt`): its picture's size and format, the cloud's server and the
/// account. The values are the console's own (``XboxPrefs``).
@MainActor enum XboxSettings {
    /// The row the settings open with.
    nonisolated static let firstRow = XboxPrefs.size
    nonisolated static let format = "xbox_format", who = "xbox_who", signIn = "xbox_sign_in", signOut = "xbox_sign_out"
    nonisolated static let plan = "xbox_plan", hours = "xbox_hours", pictures = "xbox_pictures"
    /// Not a setting of the file: the choice is kept for each account (``DelosXbox/XboxPrefs``).
    nonisolated static let server = "xbox_server"

    /// What the rows of an XBOX differ in (`xboxKind`), its own rows with them.
    static func kind(_ xbox: XboxWorld, _ settings: PlayStationSettings, _ prefs: UserDefaults, _ actions: ShellActions, _ form: StreamSettingsForm) -> ConsoleSettingsKind {
        #if DELOS_XBOX_CLOUD
        // With what the plan gives in the cloud, or a sentence for every plan
        let best = XboxPlanPicture.of(xbox.source.player?.plan)
        let bitrateNote: String? = best.map { L("xbox_settings_bitrate_plan", $0.megabits) } ?? L("xbox_settings_bitrate_note")
        #else
        let bitrateNote: String? = nil
        #endif
        return ConsoleSettingsKind(
            side: .xbox,
            // The microphone waits for the second offer the service wants for it
            hidden: ["ps_microphone"],
            help: ["ps_metered_bitrate": L("xbox_settings_metered_bitrate_help"), "ps_gyro_aim": L("xbox_settings_gyro_aim_help")],
            bitrate: .init(most: { _ in XboxPrefs.maxBitrateKbps }, sure: { XboxPrefs.sureKbps($0) }, reported: { XboxPrefs.reportedKbps($0) }, note: bitrateNote),
            gyroAimHeld: L("xbox_settings_gyro_aim_lt"), note: L("xbox_settings_note"), add: (L("xbox_add_console"), { $0.navigator.push(.xbox(.notice(.console)), focus: XboxPages.first) }),
            own: Dictionary(uniqueKeysWithValues: ids.compactMap { id in row(id, xbox, settings, form).map { (id, $0) } }), list: { list($0, xbox) },
            change: { row, step, pick in change(row, step, pick, xbox, settings, prefs, actions) })
    }

    private static let ids = [XboxPrefs.size, format, server, plan, hours, pictures, who, signIn, signOut]

    /// Its settings as a place a value of another platform can go to.
    static func place(_ settings: PlayStationSettings, _ prefs: UserDefaults, _ device: StreamDevice) -> ScopeCopy.Place {
        let kind = ConsoleSettingsKind(
            side: .xbox, hidden: ["ps_microphone"], bitrate: .init(most: { _ in XboxPrefs.maxBitrateKbps }, sure: { XboxPrefs.sureKbps($0) }, reported: { XboxPrefs.reportedKbps($0) }),
            gyroAimHeld: L("xbox_settings_gyro_aim_lt"), note: "", add: ("", { _ in }))
        return ScopeCopy.console(kind, name: PlatformSide.xbox.label, ps5: nil, settings, device,
                                 offers: { key, value in key == XboxPrefs.size ? XboxPrefs.sizes.contains(value.text ?? "") : nil },
                                 write: { key, value in
                                     guard key == XboxPrefs.size, let size = value.text else { return false }
                                     choose(size, prefs, settings)
                                     return true
                                 })
    }

    private static func choose(_ size: String, _ prefs: UserDefaults, _ settings: PlayStationSettings) {
        XboxPrefs.setSize(prefs, size)
        // The screen follows its store
        settings.set(XboxPrefs.size, size)
    }

    private static func list(_ row: SettingRow, _ xbox: XboxWorld) -> RowList? {
        #if DELOS_XBOX_CLOUD
        if row.id == server, let servers = servers(xbox) { return XboxServerRow.list(servers) }
        #endif
        return nil
    }

    #if DELOS_XBOX_CLOUD
    /// Nil where there is no cloud or nobody is signed in.
    static func servers(_ xbox: XboxWorld) -> (any XboxServers)? { xbox.offersCloud && xbox.source.account.signedIn == true ? xbox.servers : nil }
    #endif

    /// The sizes an XBOX is asked for; the one that is this screen's own says so, as in a PC's list.
    static func sizeName(_ size: String, _ form: StreamSettingsForm) -> String {
        guard let lines = Int(size) else { return L("xbox_settings_resolution_auto") }
        return form.nativeName(StreamResolution(width: lines * 16 / 9, height: lines)) ?? "\(size)p"
    }

    #if DELOS_XBOX_CLOUD
    /// What the resolution's help says of the cloud.
    static func planHelp(_ best: XboxPlanPicture?) -> String {
        guard let best else { return L("xbox_settings_resolution_any_plan") }
        return L(best.lines < XboxPlanPicture.mostLines ? "xbox_settings_resolution_plan" : "xbox_settings_resolution_best_plan", best.lines)
    }
    #endif

    private static func row(_ key: String, _ xbox: XboxWorld, _ settings: PlayStationSettings, _ form: StreamSettingsForm) -> SettingRow? {
        func row(_ icon: String, _ label: String, _ help: String, _ value: SettingValue, progress: Double? = nil) -> SettingRow {
            var row = SettingRow(id: key, tab: .stream, section: "", icon: icon, label: L(label), value: value, help: help)
            row.progress = progress
            return row
        }
        let signedIn = xbox.source.account.signedIn == true
        switch key {
        case XboxPrefs.size:
            let names = XboxPrefs.sizes.map { sizeName($0, form) }, at = XboxPrefs.sizes.firstIndex(of: settings.string(key)) ?? 0
            var help = L("xbox_settings_resolution_help")
            #if DELOS_XBOX_CLOUD
            if xbox.offersCloud { help += "\n\n\(planHelp(.of(xbox.source.player?.plan)))" }
            #endif
            return row(Symbols.resolution, "title_resolution_list", "\(names[at])\n\n\(help)", .choice(label: names[at], options: names, selected: at))
        case format: return row(Symbols.monitor, "xbox_settings_format", L("xbox_settings_format_help"), .info("H.264 · SDR"))
        case who:
            return signedIn ? row(Symbols.accountCircle, "xbox_settings_who", L("xbox_settings_who_help"), .info(xbox.source.player?.gamertag ?? L("xbox_account"))) : nil
        case signIn: return signedIn ? nil : row(Symbols.accountCircle, "xbox_step_sign_in", L("xbox_start_setup_note"), .action(label: nil))
        case signOut: return signedIn ? row(Symbols.logout, "xbox_sign_out", L("xbox_settings_sign_out_help"), .action(label: nil)) : nil
        #if DELOS_XBOX_CLOUD
        case server: return servers(xbox).map { XboxServerRow.row($0.state) }
        case plan, hours:
            guard signedIn else { return nil }
            let facts = XboxAccountFacts(xbox.source.player, cloud: xbox.offersCloud)
            if key == plan {
                return (facts.withoutPlan ? L("xbox_plan_none") : facts.plan).map { row(Symbols.themeFantasy, "xbox_settings_plan", L("xbox_settings_plan_help"), .info($0)) }
            }
            return facts.playtime.map {
                row(Symbols.timer, "xbox_settings_hours", L("xbox_settings_hours_help"), .info(L("xbox_settings_hours_value", xboxTime($0.left), $0.total / 60)), progress: $0.share)
            }
        case pictures:
            guard signedIn, xbox.offersCloud, xbox.picturesSize > 0 else { return nil }
            let megabytes = max(1, (xbox.picturesSize + 500_000) / 1_000_000)
            return row(Symbols.image, "xbox_settings_covers", L("xbox_settings_covers_help", "\(megabytes) MB"), .action(label: nil))
        #endif
        default: return nil
        }
    }

    private static func change(_ row: SettingRow, _ step: Int, _ pick: Int?, _ xbox: XboxWorld, _ settings: PlayStationSettings, _ prefs: UserDefaults,
                               _ actions: ShellActions) -> Bool {
        switch row.id {
        case XboxPrefs.size:
            let sizes = XboxPrefs.sizes, at = sizes.firstIndex(of: settings.string(row.id)) ?? 0
            choose(sizes[pick ?? (at + step + sizes.count) % sizes.count], prefs, settings)
        case signIn: go { actions.navigator.push(.xbox(.notice(.console)), focus: XboxPages.first) }
        case signOut:
            xbox.signOut(actions.toasts, actions.startFocusMemory)
            go { actions.navigator.toStart() }
        #if DELOS_XBOX_CLOUD
        case pictures:
            Task {
                await xbox.library.deletePictures()
                XboxCloudPictures.forget()
                await xbox.measurePictures()
                actions.toasts.show(L("xbox_settings_covers_deleted"), icon: Symbols.checkCircle, kind: .success)
            }
        #endif
        case format, who, plan, hours: break
        default: return false
        }
        return true
    }
}

struct XboxSettingsScreen: View {
    let focus: FocusModel
    let xbox: XboxWorld
    let actions: ShellActions
    let profileID: String
    @Binding var appearance: Appearance
    @Environment(ShellSide.self) private var side: ShellSide?
    @Environment(\.scenePhase) private var scene
    @State private var store: Store

    init(focus: FocusModel, xbox: XboxWorld, actions: ShellActions, profileID: String, appearance: Binding<Appearance>) {
        self.focus = focus
        self.xbox = xbox
        self.actions = actions
        self.profileID = profileID
        _appearance = appearance
        _store = State(wrappedValue: Store(xbox, actions))
    }

    @MainActor final class Store {
        private let xbox: XboxWorld, actions: ShellActions
        private(set) lazy var console: ConsoleSettings = {
            let prefs = XboxPrefs.prefs(), settings = PlayStationSettings(defaults: prefs)
            return ConsoleSettings(.xbox, settings: settings, actions: actions, supportsHDR: false) { [xbox, actions] in XboxSettings.kind(xbox, settings, prefs, actions, $0) }
        }()
        init(_ xbox: XboxWorld, _ actions: ShellActions) { (self.xbox, self.actions) = (xbox, actions) }
    }

    var body: some View {
        SettingsScreen(profileID: profileID, appearance: $appearance, focus: focus, navigator: actions.navigator, feedback: actions.feedback, actions: actions, console: store.console)
            .onAppear { side?.active = .xbox }
            #if DELOS_XBOX_CLOUD
            .task { await xbox.measurePictures() }
            // Whatever the tab: the list then mostly opens with its numbers. Not while the screen comes in; a stream's start takes the screen away
            .task(id: scene != .background && XboxSettings.servers(xbox) != nil) {
                guard scene != .background, let servers = XboxSettings.servers(xbox), (try? await Task.sleep(for: .milliseconds(700))) != nil else { return }
                await servers.attend()
            }
            .onAppear { if xbox.offersCloud { xbox.servers.enter() } }
            .onDisappear { if xbox.offersCloud { xbox.servers.leave() } }
            #endif
    }
}
#endif

#if DELOS_XBOX
import DelosData
import DelosXbox
import SwiftUI

/// The XBOX settings on the console settings' screen (`XboxSettingsScreen.kt`), nearly the PlayStation's (owner, 2026-12-28): the same rows without what
/// an XBOX cannot do and with the console's own `xbox_` rows, and the account. The values are the console's own (``XboxPrefs``).
@MainActor enum XboxSettings {
    static let format = "xbox_format", who = "xbox_who", signIn = "xbox_sign_in", signOut = "xbox_sign_out"
    static let plan = "xbox_plan", hours = "xbox_hours", pictures = "xbox_pictures"
    /// Not a setting of the file: the choice is kept for each account (``DelosXbox/XboxPrefs``).
    static let server = "xbox_server"

    /// The PlayStation's rows an XBOX does not have: its picture has one format (the `format` row says which), its size row is its own, the bitrate has
    /// no lock (nothing comes above the slider's end), a DualSense's touchpad has nothing to play on it, and internet play is PSN's. The microphone
    /// waits for the second offer the service wants for it.
    static let leftOut: Set<String> = ["list_resolution", "video_format", "checkbox_enable_hdr", "ps_unlock_bitrate", "ps_touchscreen_touchpad", "ps_microphone",
                                       PlayStationSettingsScreen.internetPlayKey, "ps_internet_handover", PlayStationSettingsScreen.psnSignOutKey]

    static var stream: [PlayStationSettingsScreen.Section] {
        [.init(titleKey: "settings_section_video", keys: [XboxPrefs.size, XboxPrefs.fps, XboxPrefs.bitrate, "ps_auto_bitrate", format, "ps_metered_bitrate",
                                                          "ps_metered_auto_bitrate"]),
         .init(titleKey: "settings_section_timing", keys: [XboxPrefs.framePacing])]
    }

    static var account: [PlayStationSettingsScreen.Section] {
        #if DELOS_XBOX_CLOUD
        [.init(titleKey: "xbox_game_pass", keys: [plan, hours, pictures]), .init(titleKey: "xbox_account", keys: [who, signIn, signOut])]
        #else
        [.init(titleKey: "xbox_account", keys: [who, signIn, signOut])]
        #endif
    }

    /// The shared tabs without the rows an XBOX has not, and the account after them.
    static func kind(_ xbox: XboxWorld, _ settings: PlayStationSettings, _ prefs: UserDefaults, _ actions: ShellActions) -> ConsoleSettingsKind {
        let shared = ConsoleSettingsKind.playStation.tabs.enumerated().map { index, tab in
            var sections = index == 0 ? stream : tab.sections.compactMap { section -> PlayStationSettingsScreen.Section? in
                let keys = section.keys.filter { !leftOut.contains($0) }
                return keys.isEmpty ? nil : .init(titleKey: section.titleKey, keys: keys)
            }
            #if DELOS_XBOX_CLOUD
            if tab.icon == Symbols.networkCheck, servers(xbox) != nil { sections.insert(.init(titleKey: "xbox_side_cloud", keys: [server]), at: 0) }
            #endif
            return ConsoleSettingsKind.Tab(label: tab.label, icon: tab.icon, sections: sections, pages: tab.pages.compactMap { $0.without(leftOut) })
        }
        #if DELOS_XBOX_CLOUD
        // With what the plan gives in the cloud, or a sentence for every plan
        let best = XboxPlanPicture.of(xbox.source.player?.plan)
        let bitrateNote: String? = best.map { L("xbox_settings_bitrate_plan", $0.megabits) } ?? L("xbox_settings_bitrate_note")
        #else
        let bitrateNote: String? = nil
        #endif
        return ConsoleSettingsKind(
            tabs: shared + [.init(label: L("xbox_settings_tab_account"), icon: Symbols.accountCircle, sections: account, saves: false)],
            help: ["ps_metered_bitrate": L("xbox_settings_metered_bitrate_help"), "ps_gyro_aim": L("xbox_settings_gyro_aim_help")],
            bitrate: .init(most: { _ in XboxPrefs.maxBitrateKbps }, sure: XboxPrefs.sureKbps, reported: XboxPrefs.reportedKbps, note: bitrateNote),
            gyroAimHeld: L("xbox_settings_gyro_aim_lt"), note: L("xbox_settings_note"),
            own: { row($0, xbox, settings) }, list: { list($0, xbox) },
            change: { row, step, pick in change(row, step, pick, xbox, settings, prefs, actions) })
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

    static func sizeName(_ size: String) -> String { size == XboxPrefs.auto ? L("xbox_settings_resolution_auto") : "\(size)p" }

    #if DELOS_XBOX_CLOUD
    /// What the resolution's help says of the cloud.
    static func planHelp(_ best: XboxPlanPicture?) -> String {
        guard let best else { return L("xbox_settings_resolution_any_plan") }
        return L(best.lines < XboxPlanPicture.mostLines ? "xbox_settings_resolution_plan" : "xbox_settings_resolution_best_plan", best.lines)
    }
    #endif

    private static func row(_ key: String, _ xbox: XboxWorld, _ settings: PlayStationSettings) -> SettingRow? {
        func row(_ icon: String, _ label: String, _ help: String, _ value: SettingValue, progress: Double? = nil) -> SettingRow {
            var row = SettingRow(id: key, tab: .stream, section: "", icon: icon, label: L(label), value: value, help: help)
            row.progress = progress
            return row
        }
        let signedIn = xbox.source.account.signedIn == true
        switch key {
        case XboxPrefs.size:
            let names = XboxPrefs.sizes.map(sizeName), at = XboxPrefs.sizes.firstIndex(of: settings.string(key)) ?? 0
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
            let size = sizes[pick ?? (at + step + sizes.count) % sizes.count]
            XboxPrefs.setSize(prefs, size)
            // The screen follows its store
            settings.set(row.id, size)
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
    @State private var store = Store()

    @MainActor final class Store {
        let prefs = XboxPrefs.prefs()
        private(set) lazy var settings = PlayStationSettings(defaults: prefs)
    }

    var body: some View {
        PlayStationSettingsScreen(focus: focus, navigator: actions.navigator, kind: XboxSettings.kind(xbox, store.settings, store.prefs, actions), settings: store.settings,
                                  supportsHDR: false, profileID: profileID, appearance: $appearance)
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

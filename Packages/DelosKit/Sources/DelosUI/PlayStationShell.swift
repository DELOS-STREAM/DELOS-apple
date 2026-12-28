import DelosData
import DelosPlayStation
import Observation
import SwiftUI

@MainActor public protocol PlayStationLauncher {
    func start(console: PSConsoleRecord)
}

@MainActor struct PendingPlayStationLauncher: PlayStationLauncher {
    let toasts: Toasts
    func start(console: PSConsoleRecord) { toasts.show(L("ps_stream_not_ready"), icon: Symbols.info) }
}

@MainActor @Observable final class PlayStationWorld {
    /// Whether internet play is on (Android `PsInternetPlay.on`; a sign-in kept while it is off reads off), shown under the start screen's heading; nil where there is
    /// no internet play (tvOS), which shows nothing.
    var internetPlay: Bool?
    @ObservationIgnored private var signIn: (any NSObjectProtocol)?
    let store: PSConsoleStore
    init() {
        #if DEBUG
        store = PlayStationPreview.store()
        // Screenshots of the internet play line: -DelosInternetPlay on|off
        if let play = UserDefaults.standard.string(forKey: "DelosInternetPlay") { internetPlay = play == "on" }
        #else
        store = PSConsoleStore()
        #endif
        #if !os(tvOS)
        // Internet play follows its switch live (Android PsInternetPlay.on); Apple TV has none
        guard internetPlay == nil else { return }
        internetPlay = PSNTokenStore.shared.isOn
        signIn = NotificationCenter.default.addObserver(forName: PSNTokenStore.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.internetPlay = PSNTokenStore.shared.isOn }
        }
        #endif
    }
}

private struct PlayStationSettingsActionKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable () -> Void)? = nil
}

extension EnvironmentValues {
    /// The application installs its PlayStation settings route here.
    public var openPlayStationSettings: (@MainActor @Sendable () -> Void)? {
        get { self[PlayStationSettingsActionKey.self] }
        set { self[PlayStationSettingsActionKey.self] = newValue }
    }
    @Entry public var playStationLauncher: (any PlayStationLauncher)? = nil
}

struct PlayStationStartContent: View {
    let focus: FocusModel
    let profileName: String?
    /// The current profile's default PC (the PC side's texts are measured too).
    var defaultPC: String?
    let actions: ShellActions
    let onPair: @MainActor @Sendable () -> Void
    @Environment(PlayStationWorld.self) private var world
    @Environment(HostStore.self) private var hosts
    @Environment(\.playStationLauncher) private var launcher
    @Environment(\.openPlayStationSettings) private var settings
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    /// The PlayStation side's texts (Android `psStartSide`): the paired consoles and "Add console", with internet play's line
    /// while a PS5 is paired.
    static func side(_ world: PlayStationWorld) -> StartSide {
        let consoles = world.store.consoles
        return StartSide(
            sub: L(consoles.isEmpty ? "ps_start_pair_note" : "ps_start_choose_note"),
            items: consoles.map { console in
                StartItem(label: console.name, meta: L("ps_console_meta", PlayStationConsoleIcon.isPS5(console) ? "PS5" : "PS4"))
            } + [StartItem(label: L("ps_pair_new"), meta: L("ps_pair_new_meta"))],
            pill: L("ps_settings_title"), notice: PlatformSide.playStation.notice,
            internetPlay: PlayStationInternetIndicator.shown(consoles) ? world.internetPlay : nil)
    }

    var body: some View {
        let consoles = world.store.consoles
        let side = Self.side(world)
        let title = StartScreen.title(profileName)
        // Both sides' texts, measured together so both take the same layout and stand level (#179)
        return StartColumn(title: title, sides: [StartScreen.pcSide(hosts.startOrder, defaultPC: defaultPC, online: colors.status.online), side]) { plan in
            StartHeading(title: title, sub: side.sub, statusRoom: plan.fit.statusRoom) {
                // Internet play's state at a glance under the heading (owner, 2026-12-12), while a PS5 is paired
                if let on = side.internetPlay { PlayStationInternetLine(on: on).duoTravel("internet-play", wraps: true, anchor: .top).staggerEntrance(index: 1) }
            }
        } circles: { plan in
            CircleRow(beside: plan.beside, duoGap: plan.duoGap, side: plan.fit.side, item: plan.item(in: side.items.count)) {
                ForEach(Array(consoles.enumerated()), id: \.element.id) { index, console in
                    FocusItem(id: "ps-\(console.id)", model: focus, moves: StartFocus.moves(duo, to: StartFocus.psSettings), menu: { menu(console) }, action: {
                        (launcher ?? PendingPlayStationLauncher(toasts: actions.toasts)).start(console: console)
                    }) { focused in
                        // The model comes from the console's target, never a fixed one (#180)
                        CircleItem(icon: PlayStationConsoleIcon.glyph(console), label: side.items[index].label, element: "\(console.id)", meta: side.items[index].meta,
                                   selected: false, width: plan.item(in: side.items.count), labelGap: CircleRowLayout.labelGap(plan.fit.side),
                                   beside: plan.fit.beside, scale: plan.scale, focused: focused)
                    }
                    .staggerEntrance(index: min(index + 1, Motion.staggerCap))
                }
                FocusItem(id: "ps-pair", model: focus, moves: StartFocus.moves(duo, to: StartFocus.psSettings), action: onPair) { focused in
                    CircleItem(icon: Symbols.addDevice, label: side.items.last!.label, meta: side.items.last!.meta,
                               width: plan.item(in: side.items.count), labelGap: CircleRowLayout.labelGap(plan.fit.side), beside: plan.fit.beside, scale: plan.scale,
                               focused: focused)
                }
                .staggerEntrance(index: min(consoles.count + 1, Motion.staggerCap))
            }
        } pill: { plan in
            // The trademark and non-affiliation notice under the pill (StartPill), so both sides stay level (#179)
            StartPill(notice: side.notice, place: min(consoles.count + 2, Motion.staggerCap), plan: plan) {
                FocusItem(id: StartFocus.psSettings, model: focus, action: { settings?() }) { focused in
                    PillButton(label: side.pill, icon: Symbols.settings, focused: focused)
                }
            }
        } card: { _ in
            if duo?.pose == .tall { StartConsoleCard(focus: focus, consoles: consoles) }
        }
    }

    private func menu(_ console: PSConsoleRecord) -> ContextMenu {
        ContextMenu(title: console.name, items: [
            MenuItem(icon: Symbols.edit, label: L("devices_menu_rename")) {
                actions.layers.openDialog(DialogSpec(title: L("ps_rename_title"), note: L("ps_rename_note", console.nickname ?? console.name),
                    fields: [DialogField(icon: Symbols.edit, initial: console.name)], confirm: L("devices_rename_action")) { values in
                    do { try world.store.rename(id: console.id, name: values[0]); return true }
                    catch { actions.toasts.show(error.localizedDescription); return false }
                })
            },
            MenuItem(icon: Symbols.close, label: L("ps_console_remove")) {
                do {
                    guard let restore = try world.store.remove(id: console.id) else { return }
                    // Internet play forgets the console's PSN id, and its sign-in with the last PlayStation
                    PSNTokenStore.shared.consoleRemoved(console.id, anyLeft: !world.store.consoles.isEmpty)
                    let undo = ToastAction(label: L("profile_undo")) {
                        do { try restore() }
                        catch { actions.toasts.show(error.localizedDescription) }
                    }
                    actions.toasts.show(L("ps_console_removed", console.name), icon: Symbols.checkCircle, action: undo)
                }
                catch { actions.toasts.show(error.localizedDescription) }
            }
        ], below: true)
    }
}

/// The console glyph: PS5 consoles keep theirs, PS4 consoles get their own (Android PsScreens.kt:143 and :236).
enum PlayStationConsoleIcon {
    static func glyph(ps5: Bool) -> String { ps5 ? Symbols.consolePs5 : Symbols.consolePs4 }

    /// A saved console, by its saved target (Android `c.console.target.ps5`).
    static func glyph(_ console: PSConsoleRecord) -> String { glyph(ps5: isPS5(console)) }

    /// Whether a saved console is a PS5, by its saved target; a PS4 otherwise (#180).
    static func isPS5(_ console: PSConsoleRecord) -> Bool { PSTarget(rawValue: console.targetRawValue)?.isPS5 ?? true }
}

/// The internet play indicator of the PlayStation start screen (Android `ps/PsInternetIndicator.kt`, owner 2026-12-12, prototype A).
enum PlayStationInternetIndicator {
    /// Shown (where there is internet play) while a PS5 is paired: a PS4 keeps the LAN path (Android `PsInternetIndicator.shown`).
    static func shown(_ consoles: [PSConsoleRecord]) -> Bool { consoles.contains(where: PlayStationConsoleIcon.isPS5) }
}

/// The indicator's line (Android `PsInternetLine`): on, the green dot with its glow and "Internet play on"; off, the dim dot and
/// "Internet play off" with the note that it is optional and where to turn it on. A status line only: not focusable, no action.
struct PlayStationInternetLine: View {
    let on: Bool

    var body: some View {
        StatusLine(on: on, label: L(on ? "ps_internet_indicator_on" : "ps_internet_indicator_off"),
                   note: on ? nil : L("ps_internet_indicator_note"))
    }
}

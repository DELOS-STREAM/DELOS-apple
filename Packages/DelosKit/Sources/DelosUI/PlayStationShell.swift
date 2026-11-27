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
    var active = false
    let store: PSConsoleStore
    init() {
        #if DEBUG
        store = PlayStationPreview.store()
        active = PlayStationPreview.page != nil
        #else
        store = PSConsoleStore()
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
    let actions: ShellActions
    let onPair: @MainActor @Sendable () -> Void
    @Environment(PlayStationWorld.self) private var world
    @Environment(\.playStationLauncher) private var launcher
    @Environment(\.openPlayStationSettings) private var settings
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        VStack(spacing: stage.px(48)) {
            Heading(title: profileName.map { L("devices_start_greeting", $0) } ?? L("devices_start_welcome"),
                    sub: L(world.store.consoles.isEmpty ? "ps_start_pair_note" : "ps_start_choose_note"))
            CircleRow {
                ForEach(world.store.consoles) { console in
                    FocusItem(id: "ps-\(console.id)", model: focus, menu: { menu(console) }, action: {
                        (launcher ?? PendingPlayStationLauncher(toasts: actions.toasts)).start(console: console)
                    }) { focused in
                        CircleItem(icon: Symbols.consolePs5, label: console.name, meta: L("ps_console_meta"),
                                   selected: console.id == world.store.consoles.first?.id, focused: focused)
                    }
                }
                FocusItem(id: "ps-pair", model: focus, action: onPair) { focused in
                    CircleItem(icon: Symbols.addDevice, label: L("ps_pair_new"), meta: L("ps_pair_new_meta"), focused: focused)
                }
            }
            FocusItem(id: "ps-settings", model: focus, action: { settings?() }) { focused in
                PillButton(label: L("ps_settings_title"), icon: Symbols.settings, focused: focused)
            }
            Text(L("ps_notice"))
                .font(DelosFonts.figtree(stage.tpx(18)))
                .foregroundStyle(colors.text3.color).multilineTextAlignment(.center)
                .frame(maxWidth: stage.px(1200))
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
                do { try world.store.remove(id: console.id); actions.toasts.show(L("ps_console_removed", console.name), icon: Symbols.checkCircle) }
                catch { actions.toasts.show(error.localizedDescription) }
            }
        ], below: true)
    }
}

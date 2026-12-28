import DelosData
import DelosHost
import SwiftUI

/// What the Devices screen decides without drawing (`DevicesScreen`, `deviceMenu` of DELOS for Android's
/// DeviceScreens.kt): which PCs it lists, the line under each and the rows of its menu.
enum DevicesLogic {
    /// One row of a PC's menu.
    enum Action: Equatable {
        /// Connect (opens the PC's apps), or "Open its apps" when its library is the one open.
        case connect(openApps: Bool)
        case wake, rename, unpair, remove
    }

    /// The paired PCs by name (the Devices screen lists no found-but-unpaired PC).
    static func paired(_ hosts: [HostRecord]) -> [HostRecord] {
        hosts.filter { $0.pin != nil }.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    /// The line under a PC: Connected (online, and its library is open), Online, Asleep (it can be woken: its MAC address is
    /// known) or Offline. Like Android's Devices screen it does not mention the default PC (the start screen does).
    nonisolated static func status(_ host: HostRecord, active: Bool) -> String {
        let online = host.reachability == .online
        return online ? L(active ? "devices_status_connected" : "devices_status_online")
            : host.macAddress != nil ? L("devices_status_asleep") : L("devices_status_offline")
    }

    /// The rows of a PC's menu, in Android's order: Connect, Rename, Wake (only an offline PC that can be woken), Unpair (only
    /// an online one), Remove.
    static func actions(_ host: HostRecord, active: Bool) -> [Action] {
        let online = host.reachability == .online
        var rows: [Action] = [.connect(openApps: active), .rename]
        if !online, host.macAddress != nil { rows.append(.wake) }
        if online { rows.append(.unpair) }
        rows.append(.remove)
        return rows
    }

    /// The first focus: the first PC, else "Pair a new PC".
    static func firstFocus(_ paired: [HostRecord]) -> String {
        paired.first.map { StartScreen.pcID($0.id) } ?? "pair"
    }

    /// The sentence a failed or successful unpairing says (`UnpairResult.text`).
    nonisolated static func unpairText(_ result: HostStore.UnpairResult, name: String) -> String {
        switch result {
        case .unpaired: L("devices_unpaired", name)
        case .offline: L("devices_unpair_offline", name)
        case .notPaired: L("devices_unpair_not_paired", name)
        case .failed: L("devices_unpair_failed", name)
        case .unreachable: L("devices_unreachable", name)
        }
    }
}

/// `#scr-devices` (`DevicesScreen` in DELOS for Android): the paired PCs in circles with their status, the one whose library
/// is open marked; A or a tap opens a PC's menu (connect, rename, wake, unpair, remove), and the last circle pairs
/// a new PC (the pairing screen lists the PCs found and takes an address). Showing it looks for PCs and asks the paired
/// ones again, as the start screen does.
struct DevicesScreen: View {
    let focus: FocusModel
    /// The PC whose library is open below this screen.
    let activeID: String?
    let actions: ShellActions
    let onPair: @MainActor () -> Void
    @Environment(HostStore.self) private var hosts
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo

    var body: some View {
        let paired = DevicesLogic.paired(hosts.hosts), circles = duo?.circles(paired.count + 1)
        // Android DeviceScreens.kt `CenterColumn(gap = 48f)` (L2)
        CircleColumn(count: paired.count) { factor in
            let scale = duo?.lowCircles.map { $0 * factor } ?? (factor < 1 ? factor : nil)
            Heading(title: L("devices_title"), sub: duo?.pose == .tent ? nil : L("devices_note"))
                .duoLines()
                // The places run top-down and left to right, as Android composes them: the headline, the PCs, then the pair circle
                .staggerEntrance(index: 0)
            CircleRow(duoGap: circles?.gap ?? CircleRowLayout.duoGap, side: scale.map { $0 * CircleRowLayout.bigCircle }, item: circles?.item) {
                ForEach(Array(paired.enumerated()), id: \.element.id) { index, host in
                    let active = host.id == activeID
                    FocusItem(
                        id: StartScreen.pcID(host.id), model: focus, menu: { actions.devicesMenu(host.id) },
                        action: { actions.layers.openContextMenu(of: focus) }
                    ) { focused in
                        CircleItem(
                            icon: Symbols.desktopWindows, label: host.name, element: host.id,
                            meta: DevicesLogic.status(host, active: active),
                            metaDot: host.reachability == .online ? colors.status.online : nil,
                            selected: active, width: circles?.item, scale: scale, wholeLabel: true, focused: focused)
                    }
                    .staggerEntrance(index: min(index + 1, Motion.staggerCap))
                }
                FocusItem(id: "pair", model: focus, action: onPair) { focused in
                    CircleItem(icon: Symbols.addDevice, label: L("devices_pair_new"), meta: L("devices_pair_new_meta"), width: circles?.item, scale: scale, wholeLabel: true, focused: focused)
                }
                .staggerEntrance(index: min(paired.count + 1, Motion.staggerCap))
            }
        }
        .duoTravels(.shell)
        .onAppear { hosts.startDiscovery() }
        .onDisappear { hosts.stopDiscovery() }
        .task { await hosts.refreshPaired() }
    }
}

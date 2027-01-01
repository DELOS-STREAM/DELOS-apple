import SwiftUI

/// The other half of the unfolded iPhone Duo (``Duo/side``): more of the shown screen's content beside its ``Duo/column`` (docs/ARCHITECTURE.md,
/// "iPhone Duo"). Each screen has its panel in a file of its own. It never repeats what the column shows.
struct DuoSide: View {
    let entry: Navigator.Entry
    let actions: ShellActions
    @Environment(\.duo) private var duo

    var body: some View {
        if let duo, let side = duo.side {
            panel
                .environment(\.stage, duo.stage(in: side))
                .duoPlaced(side, in: duo)
                // The panel's parts and its screen's travel between iPhone Duo's layouts (``DuoTravelScene/shell``)
                .duoTravels(.shell, part: "side")
                .transition(.duoEnters(DuoMotion.side))
        }
    }

    @ViewBuilder private var panel: some View {
        switch entry.screen {
        case .start: StartDuoSide(focus: entry.focus, actions: actions)
        // The library has the whole display and places its boxes itself
        case .home: Color.clear
        case .settings, .appSettings, .playStationSettings, .debugInfo, .hapticsTrial: SettingsDuoSide(focus: entry.focus, actions: actions)
        #if DELOS_XBOX_CLOUD
        case .xboxCloud: Color.clear
        #endif
        // Its own content draws the board on this half (ArtworkDuoSide)
        case .artwork: Color.clear
        case .profile: ProfileDuoSide(actions: actions)
        case .devices: DevicesDuoSide(focus: entry.focus, actions: actions)
        case .pair: PairDuoSide()
        case .pin(let hostID), .pairCode(let hostID, _): DevicesDuoSide(hostID: hostID, focus: entry.focus, actions: actions)
        case .createProfile: CreateProfileDuoSide(focus: entry.focus)
        case .phoneKey: PhoneKeyDuoSide(key: true)
        case .reportCode: PhoneKeyDuoSide(key: false)
        case .deviceDetails, .deviceBenchmark: DeviceDuoSide()
        case .tutorial: TutorialDuoSide()
        // They have the whole window
        case .boot, .oscPreview, .streamMenuPreview: Color.clear
        default: DuoSideRest()
        }
    }
}

/// The panel of a screen that has nothing more to show: DELOS's mark, resting on the background.
struct DuoSideRest: View {
    var body: some View { LogoMark().duoTravel("mark").frame(maxWidth: .infinity, maxHeight: .infinity) }
}

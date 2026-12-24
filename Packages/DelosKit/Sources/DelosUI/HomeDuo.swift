import SwiftUI

/// Home on the left half of the opened iPhone Duo: the focused game's facts and pictures.
struct HomeDuoSide: View {
    let hostID: String
    let focus: FocusModel
    let actions: ShellActions

    var body: some View { DuoSideRest() }
}

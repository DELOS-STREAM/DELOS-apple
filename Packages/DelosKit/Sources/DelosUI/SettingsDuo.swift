import SwiftUI

/// Settings on the left half of the opened iPhone Duo: the focused row's help.
struct SettingsDuoSide: View {
    let focus: FocusModel
    let actions: ShellActions

    var body: some View { DuoSideRest() }
}

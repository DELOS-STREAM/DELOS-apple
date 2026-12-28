#if DELOS_XBOX
import DelosXbox
import SwiftUI

/// The side menu on the XBOX side of the start screen (`XboxSideMenu.kt`): the player in place of the profile's card, and a new list, the settings and
/// signing in or out in place of the quick settings.
@MainActor enum XboxSideMenu {
    static func content(_ xbox: XboxWorld, _ actions: ShellActions) -> SideMenu.Own {
        let signedIn = xbox.source.account.signedIn == true
        func row(_ id: String, _ icon: String, _ label: String) -> SettingRow {
            SettingRow(id: id, tab: .stream, section: "", icon: icon, label: label, value: .action(label: nil), help: "")
        }
        let settings = row("xbox-side-settings", Symbols.settings, L("xbox_settings_title"))
        let rows = signedIn
            ? [row("xbox-side-refresh", Symbols.refresh, L("xbox_side_refresh")), settings, row("xbox-side-sign-out", Symbols.logout, L("xbox_sign_out"))]
            : [row("xbox-side-sign-in", Symbols.accountCircle, L("xbox_step_sign_in")), settings]
        return SideMenu.Own(header: AnyView(XboxSideHeader(xbox: xbox)), rows: rows) { id in
            switch id {
            case "xbox-side-refresh": xbox.refresh()
            case "xbox-side-sign-out": xbox.signOut(actions.toasts, actions.startFocusMemory)
            case "xbox-side-sign-in": go { actions.navigator.push(.xbox(.notice(.console)), focus: XboxPages.first) }
            default: go { actions.navigator.push(.xboxSettings) }
            }
        }
    }
}

/// The player, what he is signed in with, and the cloud's hours of this month.
private struct XboxSideHeader: View {
    let xbox: XboxWorld
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let signedIn = xbox.source.account.signedIn == true, player = signedIn ? xbox.source.player : nil
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: stage.px(20)) {
                XboxPlayerPicture(player: player, side: 72)
                VStack(alignment: .leading, spacing: stage.px(6)) {
                    Text(player?.gamertag ?? L(signedIn ? "xbox_account" : "xbox_name"))
                        .font(DelosFonts.unbounded(stage.tpx(28))).foregroundStyle(colors.text.color).lineLimit(1)
                    Text(line(signedIn, player)).font(DelosFonts.figtree(stage.tpx(22))).foregroundStyle(colors.text2.color).lineLimit(1)
                }
            }
            .padding(.horizontal, stage.px(12))
            .padding(.bottom, stage.px(22))
            #if DELOS_XBOX_CLOUD
            if let time = XboxAccountFacts(player, cloud: xbox.offersCloud).playtime {
                let shape = RoundedRectangle(cornerRadius: stage.px(24))
                VStack(spacing: stage.px(8)) {
                    HStack(alignment: .firstTextBaseline, spacing: stage.px(16)) {
                        Text(L("xbox_side_left")).font(DelosFonts.figtree(stage.tpx(22))).foregroundStyle(colors.text2.color).frame(maxWidth: .infinity, alignment: .leading)
                        Text(xboxTime(time.left)).font(DelosFonts.figtree(stage.tpx(22), .bold).monospacedDigit()).foregroundStyle(colors.text.color).fixedSize()
                    }
                    XboxPlaytimeBar(share: time.share)
                }
                .padding(.horizontal, stage.px(24)).padding(.vertical, stage.px(18))
                .background { GlassShape(shape, tint: colors.surface).overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1))) }
                .padding(.horizontal, stage.px(12)).padding(.bottom, stage.px(24))
            }
            #endif
        }
    }

    private func line(_ signedIn: Bool, _ player: XboxPlayer?) -> String {
        guard signedIn else { return L("xbox_account_none") }
        #if DELOS_XBOX_CLOUD
        return [L("xbox_account"), XboxAccountFacts(player, cloud: xbox.offersCloud).plan].compactMap(\.self).joined(separator: " · ")
        #else
        return L("xbox_account")
        #endif
    }
}
#endif

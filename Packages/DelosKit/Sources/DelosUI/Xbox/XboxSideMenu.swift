#if DELOS_XBOX
import DelosXbox
import SwiftUI

/// The side menu on the XBOX side of the start screen (`XboxSideMenu.kt`): the header and the first rows every side has, the player in the place of the
/// profile, and rows of its own under them.
@MainActor enum XboxSideMenu {
    /// The player, what he is signed in with, and what the service gave of the cloud's time left this month and the Gamerscore.
    static func header(_ xbox: XboxWorld) -> SideHeader {
        let signedIn = xbox.source.account.signedIn == true, player = signedIn ? xbox.source.player : nil
        var plan: String?, lead: SideLead?
        #if DELOS_XBOX_CLOUD
        let facts = XboxAccountFacts(player, cloud: xbox.offersCloud)
        plan = facts.plan
        lead = facts.playtime.map { SideLead(eyebrow: L("xbox_side_left").uppercased(with: .current), amount: amounts(xboxTime($0.left))) }
        #endif
        let score = player?.gamerscore.map {
            SideAside(eyebrow: "GAMERSCORE", text: groupedNumber($0), mark: AnyView(XboxScoreMark(size: SideStats.mark)))
        }
        return SideHeader(
            avatar: AnyView(XboxPlayerPicture(player: player, side: 72)), name: player?.gamertag ?? L(signedIn ? "xbox_account" : "xbox_name"),
            line: signedIn ? SideLine(text: plan ?? L("xbox_account"), state: .online) : SideLine(text: L("xbox_account_none")),
            stats: SideStats(lead: lead, aside: score))
    }

    /// "11 h 20 min" as its numbers, each with its unit.
    static func amounts(_ time: String) -> [PlaytimeTexts.Parts] {
        time.matches(of: /(\d+)(\D+)/).map { .init(number: String($0.1), unit: $0.2.trimmingCharacters(in: .whitespaces)) }
    }

    /// The side's own rows for the account as it is: signing in or out is the last one.
    static func content(_ xbox: XboxWorld, _ actions: ShellActions) -> SideMenu.Own {
        func row(_ id: String, _ icon: String, _ label: String) -> SettingRow {
            SettingRow(id: id, tab: .stream, section: "", icon: icon, label: label, value: .action(label: nil), help: "")
        }
        let settings = row("xbox-side-settings", Symbols.settings, L("xbox_settings_title"))
        let rows = xbox.source.account.signedIn == true
            ? [row("xbox-side-refresh", Symbols.refresh, L("xbox_side_refresh")), settings, row("xbox-side-sign-out", Symbols.logout, L("xbox_sign_out"))]
            : [settings, row("xbox-side-sign-in", Symbols.accountCircle, L("xbox_step_sign_in"))]
        return SideMenu.Own(rows: rows) { id in
            switch id {
            case "xbox-side-refresh": xbox.refresh()
            case "xbox-side-sign-out": xbox.signOut(actions.toasts, actions.startFocusMemory)
            case "xbox-side-sign-in": go { actions.navigator.push(.xbox(.notice(.console)), focus: XboxPages.first) }
            default: go { actions.navigator.push(.xboxSettings, focus: XboxSettings.firstRow) }
            }
        }
    }
}
#endif

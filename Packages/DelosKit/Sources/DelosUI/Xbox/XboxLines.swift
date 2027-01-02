#if DELOS_XBOX
import DelosXbox
import Foundation

/// The line under a console (`XboxLines.kt · XboxLine`): its text and glyph; [warns]: in the warning colour, [online]: with the green dot in place of a
/// glyph.
enum XboxLine: CaseIterable {
    case away, wireless, on, asleep, off, unreachable, signedOut, checking, unknown

    var text: String {
        switch self {
        case .away: L("xbox_warning_away")
        case .wireless: L("xbox_warning_wifi")
        case .on: L("xbox_status_on")
        case .asleep: L("xbox_status_asleep")
        case .off: L("xbox_status_off")
        case .unreachable: L("xbox_status_unreachable")
        case .signedOut: L("xbox_status_signed_out")
        case .checking: L("xbox_status_checking")
        case .unknown: L("xbox_status_unknown")
        }
    }

    var icon: String? {
        switch self {
        case .away: Symbols.home
        case .wireless: Symbols.wifi
        case .asleep: Symbols.darkMode
        case .off: Symbols.powerSettingsNew
        case .unreachable: Symbols.wifiOff
        case .signedOut: Symbols.warning
        case .on, .checking, .unknown: nil
        }
    }

    var warns: Bool { self == .away || self == .wireless || self == .signedOut }
    var online: Bool { self == .on }

    /// What the service warns about first (it changes how a stream will be), else the console's state.
    static func of(_ console: XboxEntry, _ account: XboxAccountState) -> XboxLine {
        let playable = console.status == .on || console.status == .asleep
        if playable, console.warnings.contains(.away) { return .away }
        if playable, console.warnings.contains(.wireless) { return .wireless }
        return switch console.status {
        case .on: .on
        case .asleep: .asleep
        case .off: .off
        case .unreachable: .unreachable
        case .unknown: account.failure == .signedOut ? .signedOut : account.loading || account.failure == nil ? .checking : .unknown
        }
    }

    /// The line as a circle shows it.
    func status(_ colors: DelosColors) -> CircleStatus {
        CircleStatus(text: text, icon: icon, filled: self == .asleep, dot: online ? colors.status.online : nil, color: warns ? StatusColors.warnText(colors.dark) : nil)
    }
}

/// What the page with the account's consoles shows.
enum XboxListPage: Equatable {
    case searching, none, consoles([XboxConsole]), failed(XboxProblemPage)

    /// A list that is there stays while a new one is asked for; an empty one is only believed once the answer is in.
    static func of(_ account: XboxAccountState) -> XboxListPage {
        if let listed = account.listed, !listed.isEmpty { return .consoles(listed) }
        if account.listed != nil, !account.loading { return .none }
        if let failure = account.failure { return .failed(failure == .signedOut ? .signIn : .service) }
        return .searching
    }
}

#if DELOS_XBOX_CLOUD
/// What the account's settings and the side menu say of the player: only what the service gave and the app offers.
struct XboxAccountFacts {
    /// Whether the row of the subscription says that there is none.
    let withoutPlan: Bool
    let plan: String?
    let playtime: XboxPlaytime?

    init(_ player: XboxPlayer?, cloud: Bool) {
        withoutPlan = cloud && player?.subscribed == false
        plan = cloud && !withoutPlan ? player?.plan : nil
        playtime = cloud && !withoutPlan ? player?.playtime : nil
    }
}

extension XboxPass {
    /// What is known of the player's Game Pass, and how a side without readings says it.
    var title: String {
        switch self {
        case .active: L("xbox_game_pass")
        case .none: L("xbox_plan_none")
        case .unknown: L("xbox_plan_unknown")
        }
    }

    var note: String {
        switch self {
        case .active: L("xbox_game_pass")
        case .none: L("xbox_plan_none_note")
        case .unknown: L("xbox_plan_unknown_note")
        }
    }
}
#endif

/// The sign-in code in two halves, as the player types it: without its dash, the first half longer when they differ.
func codeHalves(_ code: String) -> [String] {
    let letters = Array(code.filter { $0.isLetter || $0.isNumber })
    guard !letters.isEmpty else { return [] }
    let half = (letters.count + 1) / 2
    return letters.count > half ? [String(letters[..<half]), String(letters[half...])] : [String(letters)]
}

/// The page that already holds [code], for the browser of this device; nil when Microsoft's answer names no https address.
func signInPage(_ code: XboxDeviceCode) -> URL? {
    URL(string: code.qr).flatMap { $0.scheme == "https" ? $0 : nil }
}

/// The time a code is still good for: "14:05".
func codeTime(_ seconds: Int) -> String { String(format: "%d:%02d", locale: Locale(identifier: "en_US_POSIX"), seconds / 60, seconds % 60) }

/// The picture of a `consoleType`: the Series S, or the tall console for every other one.
func xboxIcon(_ type: String) -> String { type == "XboxSeriesS" ? Symbols.consoleXboxS : Symbols.consoleXbox }

/// How strong a console's glyph is: one that sleeps or is off differs from one that is on.
func glyphAlpha(_ status: XboxStatus) -> Double {
    switch status {
    case .asleep: 0.78
    case .off, .unreachable: 0.5
    case .on, .unknown: 1
    }
}
#endif

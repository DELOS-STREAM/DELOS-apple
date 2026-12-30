#if DELOS_XBOX && DEBUG
import CoreGraphics
import Foundation
import Observation

/// Debug builds only: the XBOX side with invented people, consoles, codes and games, one fixed `state` per preview (XboxFakes.kt); nothing asks the
/// network and nothing is kept. Adding, removing and signing out work on the fixtures, so the flow can be walked through; with `walk` a new sign-in
/// shows a code and is approved by itself after a few seconds.
@MainActor @Observable
package final class XboxFakes: XboxSource {
    package private(set) var account: XboxAccountState
    package private(set) var kept: [XboxKept]
    package private(set) var player: XboxPlayer?

    @ObservationIgnored private let state: String?
    @ObservationIgnored private let walk: Bool
    @ObservationIgnored private var approve: Task<Void, Never>?

    /// Every state that looks different; "ready" stands for the usual one.
    package static let states = ["ready", "setup", "code", "asking", "finishing", "expired", "refused", "no_network", "loading", "searching", "found", "none", "no_console", "one", "four",
                                 "six", "many", "trouble", "expired_account", "no_picture", "no_hours", "no_plan", "plan_unknown", "no_score", "bare", "late_profile", "renamed"]

    package init(_ state: String?, walk: Bool = false) {
        (self.state, self.walk) = (state, walk)
        account = Self.accountOf(state)
        kept = switch state {
        case "setup", "sign_in", "code", "asking", "finishing", "expired", "refused", "no_network", "searching", "found", "none", "no_console", "loading": []
        case "many": (Self.consoles + Self.more).map(Self.keep)
        case "six": (Self.consoles + Self.more.prefix(3)).map(Self.keep)
        case "one": Self.consoles.prefix(1).map(Self.keep)
        case "four": (Self.consoles + Self.more.prefix(1)).map(Self.keep)
        // The player's own names, as long as one can be
        case "renamed": zip(Self.consoles, ["Velká televize v obýváku", "Herna", "WWWWWWWWWWWWWWWWWWWWWWWW"]).map { XboxKept(id: $0.id, given: $0.name, type: $0.type, own: $1) }
        default: Self.consoles.map(Self.keep)
        }
        player = state == "loading" ? nil : Self.playerOf(state)
    }

    private func later(_ seconds: Int, _ action: @escaping @MainActor () -> Void) {
        approve = Task {
            guard (try? await Task.sleep(for: .seconds(seconds))) != nil else { return }
            action()
        }
    }

    package func signIn() {
        guard walk else { return }
        cancelSignIn()
        account = Self.accountOf("code")
        later(6) { [self] in
            account = Self.accountOf("found")
            player = Self.playerOf("ready")
        }
    }

    package func cancelSignIn() {
        guard walk else { return }
        approve?.cancel()
        if account.signedIn == false { account = Self.accountOf("setup") }
    }

    package func refresh(all: Bool) {}

    /// "late_profile": the name stands alone first, picture and Gamerscore come after a while.
    package func shown() { if state == "late_profile" { later(5) { [self] in player = Self.playerOf("plan_unknown") } } }

    package func signOut() -> @MainActor () -> Void {
        let before = (account, kept, player)
        account = XboxAccountState(signedIn: false)
        kept = []
        return { [self] in (account, kept, player) = before }
    }

    package func add(_ console: XboxConsole) { if !kept.contains(where: { $0.id == console.id }) { kept.append(Self.keep(console)) } }

    package func rename(_ id: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        kept = kept.map { $0.id == id ? XboxKept(id: id, given: $0.given, type: $0.type, own: name.isEmpty || name == $0.given ? nil : name) : $0 }
    }
    package func remove(_ id: String) -> @MainActor () -> Void {
        let before = kept
        kept = before.filter { $0.id != id }
        return { [self] in kept = before }
    }

    package func startFailed(_ id: String, _ failure: XboxFailure) {}

    private static func console(_ id: String, _ name: String, _ type: String, _ power: String, away: Bool = false, wireless: Bool = false) -> XboxConsole {
        XboxConsole(id: "demo-\(id)", name: name, type: type, power: power, awayWarning: away, wirelessWarning: wireless)
    }

    private static let consoles = [
        console("living", "Obývák", "XboxSeriesX", "On"), console("den", "Herna", "XboxSeriesS", "ConnectedStandby"), console("bed", "Ložnice", "XboxOneX", "Off"),
    ]
    private static let more = ["Pracovna", "Chalupa", "Dílna", "Konzole po bratrovi ve sklepě"].enumerated().map { console("more-\($0)", $1, "XboxSeriesX", "On") }
    private static let trouble = [console("living", "Obývák", "XboxSeriesX", "On", wireless: true), console("den", "Herna", "XboxSeriesS", "On", away: true)]

    /// A code as Microsoft gives one, but none of theirs.
    private static var code: XboxDeviceCode {
        XboxDeviceCode(deviceCode: "demo", userCode: "UKAZKA24", page: "https://microsoft.com/link", qr: "https://example.com/demo?otc=UKAZKA24",
                       expiresAt: SystemXboxClock().now() + 872_000, intervalMs: 5_000)
    }

    private static func keep(_ c: XboxConsole) -> XboxKept { XboxKept(id: c.id, given: c.name, type: c.type) }

    package static func accountOf(_ state: String?) -> XboxAccountState {
        switch state {
        case "setup", "sign_in": XboxAccountState(signedIn: false)
        case "code": XboxAccountState(signedIn: false, signIn: .waiting(code))
        case "asking": XboxAccountState(signedIn: false, signIn: .asking)
        case "finishing": XboxAccountState(signedIn: true, signIn: .finishing, loading: true)
        case "expired": XboxAccountState(signedIn: false, signIn: .expired)
        case "refused": XboxAccountState(signedIn: false, signIn: .refused(code: nil))
        case "no_network": XboxAccountState(signedIn: false, signIn: .failed(.noNetwork))
        case "loading", "searching": XboxAccountState(signedIn: true, loading: true)
        case "none": XboxAccountState(signedIn: true, listed: [])
        case "trouble": XboxAccountState(signedIn: true, listed: trouble)
        case "found": XboxAccountState(signedIn: true, listed: consoles)
        case "expired_account": XboxAccountState(signedIn: false, failure: .signedOut)
        default: XboxAccountState(signedIn: true, listed: consoles + more)
        }
    }

    private static func playerOf(_ state: String?) -> XboxPlayer {
        if state == "bare" || state == "late_profile" { return XboxPlayer(gamertag: "NocniMeiton") }
        var player = XboxPlayer(gamertag: "NocniMeiton", picture: state == "no_picture" ? nil : sunset, gamerscore: state == "no_score" ? nil : 48_250,
                                name: state == "no_name" ? nil : state == "long_name" ? "Maximiliana Konstantinopolská z Horního Podluží a Dolních Lhotic" : "Klára Dvořáková")
        #if DELOS_XBOX_CLOUD
        switch state {
        case "no_plan": player.subscribed = false
        case "plan_unknown": break
        default:
            player.plan = "Game Pass Starter Edition"
            player.subscribed = true
            if state != "no_hours" { player.playtime = XboxPlaytime(left: 680, total: 900) }
        }
        #endif
        return player
    }

    /// A drawn sunset in the place of the profile's picture.
    private static let sunset: CGImage? = {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: 208, height: 208, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        func color(_ rgb: UInt32) -> CGColor {
            CGColor(srgbRed: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        }
        // From the top down, as the numbers are
        c.translateBy(x: 0, y: 208)
        c.scaleBy(x: 1, y: -1)
        let sky = CGGradient(colorsSpace: space, colors: [color(0xFF9A5A), color(0xD8407A), color(0x4B1F8F)] as CFArray, locations: [0, 0.55, 1])!
        c.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 208, y: 208), options: [])
        c.setFillColor(color(0xFFE9B8))
        c.fillEllipse(in: CGRect(x: 124, y: 42, width: 48, height: 48))
        func hill(_ rgb: UInt32, _ points: [(Int, Int)]) {
            c.setFillColor(color(rgb))
            c.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
            c.fillPath()
        }
        hill(0x2A1152, [(0, 160), (52, 98), (86, 134), (120, 86), (208, 178), (208, 208), (0, 208)])
        hill(0x180A33, [(0, 182), (70, 138), (118, 176), (160, 150), (208, 190), (208, 208), (0, 208)])
        return c.makeImage()
    }()
}
#endif

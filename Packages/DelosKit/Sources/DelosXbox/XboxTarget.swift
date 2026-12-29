#if DELOS_XBOX
/// A login of the streaming service (2.4), each with its own token, regions and sessions.
package enum XboxOffering: Hashable, Sendable, CaseIterable {
    case home
    #if DELOS_XBOX_CLOUD
    /// The games of Game Pass and the player's own.
    case cloud
    /// Free games with advertisements, a catalogue of its own.
    case cloudFree
    #endif

    package var id: String {
        switch self {
        case .home: "xhome"
        #if DELOS_XBOX_CLOUD
        case .cloud: "xgpuweb"
        case .cloudFree: "xgpuwebf2p"
        #endif
        }
    }

    var loginStep: String {
        switch self {
        case .home: "streaming login"
        #if DELOS_XBOX_CLOUD
        case .cloud: "cloud login"
        case .cloudFree: "free cloud login"
        #endif
        }
    }

    var sessions: String { isCloud ? "cloud" : "home" }
    var loginURL: String { "https://\(id).gssv-play-prod.xboxlive.com/v2/login/user" }
    package var isCloud: Bool { self != .home }

    package static func of(_ id: String) -> XboxOffering? { allCases.first { $0.id == id } }
}

/// What a session plays: a console of the account (`id`: its id) or a title of the cloud (`id`: its title id). Personal: never logged.
package struct XboxTarget: Hashable, Sendable, CustomStringConvertible {
    package let offering: XboxOffering
    package let id: String
    /// The product the console is to open once the stream stands.
    package let open: String?

    package init(_ offering: XboxOffering, _ id: String, open: String? = nil) { (self.offering, self.id, self.open) = (offering, id, open) }

    /// Without the id: it is personal.
    package var description: String { offering.id }

    package var isCloud: Bool { offering.isCloud }

    /// As a stream's route carries it: a console is its id alone, or with the game it is to open before it.
    package var text: String { isCloud ? "\(offering.id) \(id)" : open.map { "\(Self.opens) \($0) \(id)" } ?? id }

    package static func console(_ id: String, open: String? = nil) -> XboxTarget { XboxTarget(.home, id, open: open) }

    private static let opens = "open"

    package static func read(_ text: String) -> XboxTarget {
        let game = text.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        if game.count == 3, game[0] == opens { return console(game[2], open: game[1]) }
        let parts = text.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 2, let offering = XboxOffering.of(String(parts[0])) { return XboxTarget(offering, String(parts[1])) }
        return console(text)
    }
}
#endif

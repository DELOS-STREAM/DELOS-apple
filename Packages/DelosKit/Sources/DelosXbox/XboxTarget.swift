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

    package init(_ offering: XboxOffering, _ id: String) { (self.offering, self.id) = (offering, id) }

    /// Without the id: it is personal.
    package var description: String { offering.id }

    package var isCloud: Bool { offering.isCloud }

    /// As a stream's route carries it: a console is its id alone.
    package var text: String { isCloud ? "\(offering.id) \(id)" : id }

    package static func console(_ id: String) -> XboxTarget { XboxTarget(.home, id) }

    package static func read(_ text: String) -> XboxTarget {
        let parts = text.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 2, let offering = XboxOffering.of(String(parts[0])) { return XboxTarget(offering, String(parts[1])) }
        return console(text)
    }
}
#endif

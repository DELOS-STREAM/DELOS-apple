/// A key of a TV remote that a hint can name (DELOS for Android `shell/ui/RemoteGlyphs.kt · RemoteKey`).
public enum RemoteKey: Sendable, Hashable, CaseIterable {
    case ok, back, red, green, yellow, blue, menu, playPause, channelUp, channelDown
}

/// The keys of the TV remote in use (Android `RemoteKeys`), so a hint names only a key the remote really has. OK and Back
/// every remote has.
public struct RemoteKeys: Sendable, Hashable {
    public let keys: Set<RemoteKey>

    public init(_ keys: Set<RemoteKey>) {
        self.keys = keys.union([.ok, .back])
    }

    /// The Siri Remote (and the TV remotes tvOS turns into its commands): Select, Back (Menu on the first models) and
    /// Play/Pause. It has no colour keys, no Channel and no Menu key of Android's kind, so the hints for X, Y, the left menu
    /// button and L1 / R1 are left out (a gap recorded in docs/ARCHITECTURE.md, "TV remote hints").
    public static let siriRemote = RemoteKeys([.ok, .back, .playPause])

    /// The remote key for the pad button at [role], as the remote's keys stand for pad buttons; nil: the remote has no key
    /// for it and the hint is left out. X is the blue key, else Menu; the right menu button the green key, else Play/Pause;
    /// the left one the red key; Y the yellow key; L1 / R1 Channel down / up. The D-pad cue stays the pad's: a remote has
    /// the arrows.
    public func forRole(_ role: GlyphRole) -> RemoteKey? {
        switch role {
        case .south: .ok
        case .east: .back
        case .west: first(.blue, .menu)
        case .north: first(.yellow)
        case .menuLeft: first(.red)
        case .menuRight: first(.green, .playPause)
        case .leftShoulder: first(.channelDown)
        case .rightShoulder: first(.channelUp)
        default: nil
        }
    }

    /// Whether a hint for [role] stays: the remote has a key for it, or it is the D-pad cue.
    public func shows(_ role: GlyphRole) -> Bool { forRole(role) != nil || role == .dpad }

    private func first(_ wanted: RemoteKey...) -> RemoteKey? { wanted.first(where: keys.contains) }
}

/// Whether a TV's hints show a gamepad rather than the remote (Android `ControllerGlyphs.kt · TvGlyphChoice`): a gamepad
/// connecting is the choice, a press of the remote turns it back, a press of the gamepad again; with no gamepad the remote.
public struct TvGlyphChoice: Sendable {
    public private(set) var padChosen = false
    private var hadPad = false

    public init() {}

    /// The gamepads connected changed: [pad] whether one is connected now.
    public mutating func devicesChanged(pad: Bool) {
        if pad && !hadPad { padChosen = true }
        if !pad { padChosen = false }
        hadPad = pad
    }

    public mutating func padUsed() { padChosen = true }

    public mutating func remoteUsed() { padChosen = false }
}

#if DELOS_XBOX
import DelosXbox

/// What the XBOX side of the start screen has to focus, by focus id, and where the focus goes (`XboxStartFocus.kt`). [halves]: the side has the switch
/// between the consoles and the cloud, whose half is on show ([cloud]); on Apple TV ([tv]) the switch takes the focus.
struct XboxStartFocus {
    static let add = "xbox-add", settings = "xbox-settings", card = "xbox-card", entry = "xbox-entry", entryCloud = "xbox-entry-cloud"
    static let halfConsoles = "xbox-half-consoles", halfCloud = "xbox-half-cloud"
    static func console(_ id: String) -> String { "xbox-console-\(id)" }

    /// The circles of the consoles' half, in order: the consoles and "Add console", or without an account the ways to sign in.
    let circles: [String]
    let switches: [String]
    let cloud: Bool
    private let halves: Bool
    private let loading: Bool

    init(_ content: XboxStartContent, halves: Bool, cloud: Bool, tv: Bool) {
        circles = switch content.phase {
        case .loading: []
        case .setup: [Self.entry] + (content.cloud ? [Self.entryCloud] : [])
        case .ready: content.consoles.map { Self.console($0.id) } + [Self.add]
        }
        switches = halves && tv ? [Self.halfConsoles, Self.halfCloud] : []
        self.halves = halves
        self.cloud = cloud
        loading = content.phase == .loading
    }

    /// What the half on show has to focus, in the line's order.
    var line: [String] { cloud ? [Self.card] : circles }
    /// There in either half.
    var always: [String] { switches + [Self.settings] }
    /// While the list loads the focus waits on the settings, which is no choice of the player's.
    var waiting: Bool { loading && !cloud }

    /// Where the focus goes in the line of a half: the account, or the console left last ([console]).
    func landing(cloud: Bool, _ console: String?) -> String {
        cloud ? Self.card : console.flatMap { circles.contains($0) ? $0 : nil } ?? circles.first ?? Self.settings
    }

    /// Where the focus begins: back where the player was ([last]), or in the line.
    func first(_ last: String?, _ console: String?) -> String {
        last.flatMap { line.contains($0) || always.contains($0) ? $0 : nil } ?? landing(cloud: cloud, console)
    }

    /// [focused] when it is in neither half any more, so that the focus needs a new place; nil while it is fine, and for what is not this side's
    /// (the profile's chip, a tab): the start screen has one focus for all of it.
    func gone(_ focused: String?) -> String? {
        focused.flatMap { StartFocus.owner($0) != .xbox || circles.contains($0) || always.contains($0) || $0 == Self.card && halves ? nil : $0 }
    }

    /// The neighbour of [id] in the line, [step] places on; nil at its ends.
    func beside(_ id: String, _ step: Int) -> String? {
        guard let at = line.firstIndex(of: id), line.indices.contains(at + step) else { return nil }
        return line[at + step]
    }

    /// Up from the line: the switch's half on show, where it takes the focus.
    var over: String? { switches.isEmpty ? nil : switches[cloud ? 1 : 0] }

    /// Up from the settings: the element of the line left last, else where the line begins; nil while the line is empty.
    func fromSettings(_ lastInLine: String?, _ console: String?) -> String? {
        let to = lastInLine.flatMap { line.contains($0) ? $0 : nil } ?? landing(cloud: cloud, console)
        return to == Self.settings ? nil : to
    }

    /// The line's order is said outright: a circle that is scrolled out lies where the geometry would not find it.
    func moves(_ id: String) -> [FocusDirection: AnyHashable] {
        var moves: [FocusDirection: AnyHashable] = [.down: AnyHashable(Self.settings)]
        if let left = beside(id, -1) { moves[.left] = AnyHashable(left) }
        if let right = beside(id, 1) { moves[.right] = AnyHashable(right) }
        if let over { moves[.up] = AnyHashable(over) }
        return moves
    }

    /// What A does on [id], as the hint bar's label key.
    static func southLabel(_ id: String) -> String {
        switch id {
        case add: "xbox_hint_add"
        case entry, entryCloud, halfConsoles, halfCloud: "shell_hint_select"
        // The account opens the cloud's games
        case card, settings: "shell_hint_open"
        default: "shell_hint_connect"
        }
    }
}
#endif

/// Whether DELOS Geranos is over the running stream (`GeranosPresence` of DELOS for Android): [on] in the settings and, [onlyWithout] a gamepad, none there;
/// the stream menu's switch goes before that until a gamepad comes or goes. [gamepads]: how many are there now.
struct GeranosPresence: Equatable {
    /// The switch as it is stored.
    private(set) var on: Bool
    /// A change of the rule itself counts at once, whatever the menu's switch said.
    var onlyWithout: Bool { didSet { (raised, turnedOn) = (false, false) } }

    /// The gamepads that count: one that comes counts at once, one that goes until ``settled()``.
    private var counted: Int
    private var present: Int
    /// The menu's switch shows the controls beside a gamepad; [turnedOn]: it also turned them on in the settings.
    private var raised = false
    private var turnedOn = false

    /// How long a gamepad may be away before the controls come: Bluetooth drops for a moment.
    static let settle = Duration.seconds(2)

    init(on: Bool, onlyWithout: Bool, gamepads: Int) {
        self.on = on
        self.onlyWithout = onlyWithout
        (counted, present) = (gamepads, gamepads)
    }

    var shown: Bool { raised || on && (!onlyWithout || counted == 0) }

    /// This many gamepads are there now. True: fewer than counted, ask again with ``settled()`` after ``settle`` without another change.
    mutating func seen(_ gamepads: Int) -> Bool {
        present = gamepads
        if gamepads > counted { count() }
        return gamepads < counted
    }

    /// What went has not come back.
    mutating func settled() { if present != counted { count() } }

    private mutating func count() {
        counted = present
        (raised, turnedOn) = (false, false)
    }

    /// The menu's switch. Where only a gamepad keeps the controls away it shows them for now; hiding them again then leaves the settings as they were, so
    /// they still come once the gamepad has gone.
    mutating func choose(_ show: Bool) {
        guard show != shown else { return }
        if show {
            turnedOn = !on
            on = true
            raised = true
        } else {
            if !raised || turnedOn { on = false }
            (raised, turnedOn) = (false, false)
        }
    }
}

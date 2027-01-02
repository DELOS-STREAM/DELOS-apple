import Foundation
import Observation

/// How fast a held direction steps (owner, 2026-12-24, on every device; `ui/HoldPace.kt:17` of DELOS for Android): the key repeat comes
/// every 50 ms, twenty covers a second, faster than anybody reads them. A repeat that comes sooner than ``step`` after the last step is
/// dropped, so a hold moves at one steady pace, still faster than pressing. A press of its own is never dropped, nor a repeat that moves
/// a slider (``SliderHold``): that one is a number, and its steps grow with the repeats.
@MainActor
@Observable
public final class HoldPace {
    /// The pace of the app's own input, which the interface asks for ``holding``.
    public static let shared = HoldPace()

    /// The shortest time between two steps of a held direction (`STEP_MS`).
    public nonisolated static let stepMs = 150
    public nonisolated static let step = Duration.milliseconds(stepMs)

    /// A direction is held and the focus runs: what follows the focus (Home's info block and game background) waits for the release
    /// instead of being looked up and laid out at every step it passes (`HoldPace.holding`).
    public private(set) var holding = false {
        didSet { follower?(holding) }
    }
    @ObservationIgnored private weak var owner: AnyObject?
    @ObservationIgnored private var follower: (@MainActor (Bool) -> Void)?

    /// The direction that is down repeats (a press of its own: false). It stays so where ``holding`` has ended (``end()``).
    @ObservationIgnored public private(set) var repeats = false
    /// The held direction has come to the end of its row: the button is still down, but nothing moves any more.
    @ObservationIgnored private var ended = false
    @ObservationIgnored private var lastStep: ContinuousClock.Instant?
    /// The focused sliders: a held Left or Right moves their value. Weak: a slider whose view is gone counts no more.
    @ObservationIgnored private let sliders = NSHashTable<SliderHold>.weakObjects()

    public init() {}

    /// The screen [owner] hears of ``holding`` with the very command that changes it, and now; one that only reads it would be drawn for it under
    /// another screen too. Until ``unfollow(_:)``, or until another screen follows.
    public func follow(_ owner: AnyObject, _ follower: @escaping @MainActor (Bool) -> Void) {
        self.owner = owner
        self.follower = follower
        follower(holding)
    }

    public func unfollow(_ owner: AnyObject) {
        if self.owner === owner { (self.owner, follower) = (nil, nil) }
    }

    /// Whether the interface leaves out this step of a direction that is down ([repeatCount]: 0 for the press itself), which happened at
    /// [time] (`HoldPace.drops`). Every other command passes.
    public func drops(_ command: MenuCommand, repeatCount: Int, at time: ContinuousClock.Instant = .now) -> Bool {
        let horizontal = command == .left || command == .right
        guard horizontal || command == .up || command == .down else { return false }
        set(repeats: repeatCount > 0)
        if horizontal, sliders.allObjects.contains(where: \.active) { return false }
        if repeatCount > 0, let lastStep, time - lastStep < Self.step { return true }
        lastStep = time
        return false
    }

    /// tvOS: a direction is held (``HoldWatch``). The focus engine steps then, at its own pace.
    func hold() { set(repeats: true) }

    /// The run stops at the end of its row while the button stays down: what follows the focus catches up now, not at the release
    /// (`HoldPace.end`).
    public func end() {
        ended = true
        set(repeats: repeats)
    }

    /// The direction came up, or the hold is over without its key coming up here: the app lost the keyboard (`HoldPace.release`).
    public func release() { set(repeats: false) }

    private func set(repeats: Bool) {
        self.repeats = repeats
        if !repeats { ended = false }
        let now = repeats && !ended
        if holding != now { holding = now }
    }

    fileprivate func add(_ slider: SliderHold) { sliders.add(slider) }
}

/// A slider that may have the focus: while it is ``active`` a held Left or Right moves its value and keeps the key repeat's pace
/// (`HoldPace.kt:51 · SliderHold`).
@MainActor
public final class SliderHold {
    public var active = false {
        didSet { if active { pace.add(self) } }
    }
    private let pace: HoldPace

    public init(pace: HoldPace = .shared) { self.pace = pace }
}

/// tvOS: whether a direction is held, for ``HoldPace/holding``. The system's focus engine moves the focus there, and repeats a held
/// direction by itself: the first time 0.5 s after the press, then every 110 to 220 ms, 125 on average (measured in the Apple TV
/// simulator, 2026-12-24). No public API sets that pace. Refusing a step that comes too soon (`shouldUpdateFocus(in:)`) makes the engine
/// try again when it likes: steps 150 to 400 ms apart, 260 on average, so its own pace stays.
///
/// What presses a direction tells it: the window's arrow presses (the Siri Remote's ring, a controller's D-pad) and a controller's stick.
@MainActor
public final class HoldWatch {
    public static let shared = HoldWatch(pace: .shared)

    /// How long a direction is down before it counts as held: just before the engine's first repeat, so the first game it passes is not
    /// looked up either.
    nonisolated static let after = Duration.milliseconds(400)

    private let pace: HoldPace
    private let after: Duration
    private var down: Set<AnyHashable> = []
    private var waiting: Task<Void, Never>?

    init(pace: HoldPace, after: Duration = HoldWatch.after) {
        self.pace = pace
        self.after = after
    }

    /// A direction went down at [source]. Another one is a new press: nothing is held until it lasts too.
    public func began(_ source: AnyHashable) {
        down.insert(source)
        pace.release()
        waiting?.cancel()
        waiting = Task { [weak self] in
            guard let after = self?.after else { return }
            try? await Task.sleep(for: after)
            guard let self, !Task.isCancelled, !down.isEmpty else { return }
            pace.hold()
        }
    }

    public func ended(_ source: AnyHashable) {
        guard down.remove(source) != nil, down.isEmpty else { return }
        forget()
    }

    /// Nothing is down any more: the app left the screen, so an "up" may never come.
    public func forget() {
        down.removeAll()
        waiting?.cancel()
        waiting = nil
        pace.release()
    }
}

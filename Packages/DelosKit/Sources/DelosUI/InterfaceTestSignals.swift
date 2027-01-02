import Foundation
import QuartzCore
import Synchronization

/// What the app tells the interface test while it runs: cheap marks in code that is there anyway, so a long frame can be named
/// (images were decoding, a list was built) and an animation's end is the app's own. Without a test every call is one relaxed read of
/// a flag. Callable from any thread.
enum InterfaceTestSignals {
    enum Kind: String, Sendable {
        /// Game info's cover has landed; Game info is gone from the screen.
        case overviewOpened = "overview_opened", overviewClosed = "overview_closed"
        /// An image was decoded, a game background rendered; [Event/value]: how long it took, ms.
        case decode, render
        /// A settings tab is shown now, its list built before or not; ``Event/value``: its rows, ``Event/extra``: the tab's place.
        case list
        /// The animated background drew a frame; ``Event/value``: its GPU time, ms, ``Event/extra``: its share of the resolution.
        case background
    }

    struct Event: Equatable, Sendable {
        let kind: Kind
        /// When it ended (`CACurrentMediaTime`).
        let time: Double
        var value = 0.0
        var extra = 0.0
    }

    private static let on = Atomic<Bool>(false)
    private static let events = Mutex<[Event]>([])

    static var isOn: Bool { on.load(ordering: .relaxed) }

    static func start() {
        events.withLock { $0.removeAll(keepingCapacity: true) }
        on.store(true, ordering: .relaxed)
    }

    static func stop() {
        on.store(false, ordering: .relaxed)
        events.withLock { $0 = [] }
    }

    static func note(_ kind: Kind, value: Double = 0, extra: Double = 0) {
        guard isOn else { return }
        let event = Event(kind: kind, time: CACurrentMediaTime(), value: value, extra: extra)
        events.withLock { $0.append(event) }
    }

    /// Runs [work] and notes how long it took.
    static func timed<Value>(_ kind: Kind, _ work: () throws -> Value) rethrows -> Value {
        guard isOn else { return try work() }
        let start = CACurrentMediaTime()
        defer { note(kind, value: (CACurrentMediaTime() - start) * 1000) }
        return try work()
    }

    /// Everything noted since the last call.
    static func take() -> [Event] {
        events.withLock { events in
            defer { events.removeAll(keepingCapacity: true) }
            return events
        }
    }
}

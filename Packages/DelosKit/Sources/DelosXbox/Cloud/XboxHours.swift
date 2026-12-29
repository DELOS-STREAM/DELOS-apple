#if DELOS_XBOX && DELOS_XBOX_CLOUD
import Foundation

extension CloudTime {
    /// Whether this answer is the one `counted` was worked out from (`of`): Microsoft has not counted what was played since.
    func knowsNoMoreThan(_ counted: CloudTime?, of: CloudTime?) -> Bool {
        guard let counted, let of else { return false }
        return !unlimited && countedAt == of.countedAt && leftSeconds >= counted.leftSeconds
    }

    func knowsNoMoreThan(_ counted: CloudTime?) -> Bool { knowsNoMoreThan(counted, of: counted) }
}

/// The plan's hours while a game of the cloud is played (XboxHours.kt): what Microsoft said last, less what was played since. An answer says when
/// Microsoft last counted (``CloudTime/countedAt``), so one that does not know this stream yet never sets the time back.
@MainActor
package final class XboxHours {
    private var base: CloudTime?
    /// How much had been played when ``base`` was right.
    private var from: Int64 = 0
    private var askedAt: Int64?
    private var over = false
    private let played: @MainActor () -> Int64
    private let clock: @MainActor () -> Int64
    private let wall: @MainActor () -> Int64
    private let ask: @MainActor (XboxHours) -> Void
    private let ended: @MainActor (CloudTime?) -> Void

    /// `known`: the library's hours as the stream begins. `played`: for how long this stream has shown its picture, in ms. `ask` fetches Microsoft's
    /// answer for ``take(_:)``; `ended` gets what is left once the stream is over.
    package init(_ known: CloudTime?, played: @escaping @MainActor () -> Int64, clock: @escaping @MainActor () -> Int64, wall: @escaping @MainActor () -> Int64,
                 ask: @escaping @MainActor (XboxHours) -> Void, ended: @escaping @MainActor (CloudTime?) -> Void) {
        (base, self.played, self.clock, self.wall, self.ask, self.ended) = (known, played, clock, wall, ask, ended)
    }

    private var leftMs: Int64? {
        guard let base, !base.unlimited else { return nil }
        return max(Int64(base.leftSeconds) * 1000 - (played() - from), 0)
    }

    /// What is left now; nil when it is not known or the plan has no limit.
    package var time: CloudTime? { leftMs.flatMap { base?.leaving(Int($0 / 1000)) } }

    /// In how many ms ``time`` shows another minute; nil when it never will by itself.
    package var untilNextMinute: Int64? { leftMs.flatMap { $0 > 0 ? $0 % 60_000 + 1 : nil } }

    /// The player looks at it: Microsoft is asked, unless it was within ``askMs``.
    package func look() {
        let now = clock()
        if over || askedAt.map({ now - $0 < Self.askMs }) == true { return }
        askedAt = now
        ask(self)
    }

    /// Microsoft's `answer`; nil: it names no hours for this account. A call without an answer brings nothing here, and the count goes on. False:
    /// DELOS's own count stays.
    @discardableResult
    func take(_ answer: CloudTime?) -> Bool {
        if over || answer?.knowsNoMoreThan(time, of: base) == true { return false }
        let now = played()
        base = answer
        // Counted before this stream, all of it is still to come off; the device's own clock may be wrong by any amount
        from = answer?.countedAt.map { now - min(max(wall() - $0 * 1000, 0), now) } ?? now
        return true
    }

    /// The stream is over; only the first call counts.
    package func end() {
        if over { return }
        over = true
        ended(time)
    }

    static let askMs: Int64 = 3 * 60_000
}
#endif

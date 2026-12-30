/// Guide by a tap and Task View by a hold, for Home and for Select as Back (`checkbox_back_game_bar`) on a PC stream, with a caller-owned monotonic clock in milliseconds.
struct WindowsBackGesture {
    enum Action: Equatable { case none, guideTap, taskView }
    static let holdMilliseconds: Int64 = 300
    private var downAt: Int64?
    private var decided = false

    /// Down, and neither held long enough nor let go.
    var undecided: Bool { downAt != nil && !decided }

    mutating func press(at now: Int64) -> Bool {
        guard downAt == nil else { return false }
        downAt = now
        decided = false
        return true
    }

    mutating func timeout(at now: Int64) -> Action {
        guard let downAt, !decided, now - downAt >= Self.holdMilliseconds else { return .none }
        decided = true
        return .taskView
    }

    mutating func release(at now: Int64) -> Action {
        guard let downAt else { return .none }
        self.downAt = nil
        guard !decided else { return .none }
        return now - downAt >= Self.holdMilliseconds ? .taskView : .guideTap
    }

    mutating func reset() { downAt = nil; decided = false }
}

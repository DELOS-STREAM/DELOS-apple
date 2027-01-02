/// The length of the display's refresh, from the times at which a display link's pictures appear.
///
/// A missing callback makes one interval a multiple of the refresh and changes nothing. Low Power Mode and heat cut ProMotion to
/// 60 Hz under a link that asked for 120: once ``agreeing`` intervals in a row are as long as each other, that is the refresh. The
/// first interval near the nominal one brings the display's full rate back.
struct RefreshMeasure {
    /// Intervals in a row that make a longer refresh. Missing callbacks come in short bursts.
    static let agreeing = 8
    /// How far an interval may be from the one before it to agree with it, as a share of it.
    static let tolerance = 0.1

    let nominal: Double
    private(set) var refresh: Double
    private var last: Double?
    private var longer = (interval: 0.0, count: 0)

    init(nominal: Double) {
        self.nominal = nominal
        refresh = nominal
    }

    /// The refresh's length as known at the picture that appears at `presentation` (seconds).
    mutating func next(_ presentation: Double) -> Double {
        defer { last = presentation }
        guard let last else { return refresh }
        let interval = presentation - last
        if interval < 1.5 * nominal {
            longer.count = 0
            if interval > 0.5 * nominal { refresh = interval }
            return refresh
        }
        longer.count = abs(interval - longer.interval) <= Self.tolerance * interval ? longer.count + 1 : 1
        longer.interval = interval
        if longer.count >= Self.agreeing { refresh = interval }
        return refresh
    }
}

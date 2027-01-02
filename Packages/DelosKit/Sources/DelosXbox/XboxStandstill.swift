#if DELOS_XBOX
/// Tells a picture that stands still although pictures come (XboxStandstill.kt). The decoder gets them and gives none back: its fault. Or the
/// transport holds them back, because after a loss no keyframe arrives whole: the connection's. A game that shows the same picture for long
/// sends nothing and is neither.
struct XboxStandstill {
    private var stuck = 0
    private var waiting = 0
    private var givenBefore = 0
    private var decodedBefore = 0

    /// After every second: `frames` whole pictures came in it; `given` came to the decoder and `decoded` out of it so far; `busy`: it still
    /// takes one. Returns why the stream cannot go on, nil while it can.
    mutating func second(frames: Int, given: Int, busy: Bool, decoded: Int) -> XboxFailure? {
        let got = given > givenBefore || busy
        if decoded > decodedBefore { (stuck, waiting) = (0, 0) } else if frames > 0 { if got { stuck += 1 } else { waiting += 1 } }
        (givenBefore, decodedBefore) = (given, decoded)
        return stuck >= Self.stuckSeconds ? .decoder : waiting >= Self.keyframeSeconds ? .connectionLost : nil
    }

    static let stuckSeconds = 10
    /// Longer than any keyframe was waited for on a connection that still plays.
    static let keyframeSeconds = 15
}
#endif

/// The sound to hold back while the network pauses again and again. An iPhone or iPad that looks for AirDrop or Handoff devices leaves the
/// Wi-Fi channel about once a second for 90 to 130 ms; the sound of the pause then comes at once. The output's usual room is shorter, so the
/// end of that burst was thrown away and the next pause was heard as a gap, every second. Once pauses repeat, as much sound as the longest
/// one lasts is kept waiting, which covers the ones that follow; when they stop, the room goes back and ``AudioCatchUp`` takes the sound
/// out. A single pause changes nothing.
///
/// Belongs to the thread that decodes the packets.
struct AudioStalls {
    /// Shorter pauses fit the output's usual room; a longer one is an outage no reserve would cover.
    static let pausesMs = 40...200
    static let repeats = 3
    /// So many within ``withinMs`` are no chance: the player is told what to do about it.
    static let regular = 6
    static let withinMs = 10_000
    static let quietMs = 30_000
    static let mostMs = 150

    private var last: Int?
    private var pauses: [(at: Int, ms: Int)] = []
    /// The sound to keep waiting, in milliseconds; 0 while the network is steady.
    private(set) var reserveMs = 0
    private(set) var isRegular = false

    /// A packet came at `nowMs`. True when ``reserveMs`` changed.
    mutating func packet(nowMs: Int) -> Bool {
        defer { last = nowMs }
        guard let last else { return false }
        let before = reserveMs
        if Self.pausesMs.contains(nowMs - last) {
            pauses.removeAll { nowMs - $0.at > Self.withinMs }
            pauses.append((nowMs, nowMs - last))
            if pauses.count >= Self.regular { isRegular = true }
            if pauses.count >= Self.repeats, let longest = pauses.map(\.ms).max() {
                reserveMs = max(reserveMs, min(Self.mostMs, longest + 10))
            }
        } else if reserveMs > 0, let pause = pauses.last, nowMs - pause.at > Self.quietMs {
            reserveMs = 0
            pauses.removeAll()
        }
        return reserveMs != before
    }
}

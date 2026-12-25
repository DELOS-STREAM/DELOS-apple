/// Sends the newest button packet again 20, 50 and 100 ms after it went out (`PsHistoryRepeats.kt` of DELOS for Android): the
/// console does not acknowledge it, and without a repeat a lost press waits for the 200 ms timer. Every repeat is the same
/// packet with the same sequence number, so the console applies its events once; a newer event ends the series, because its
/// packet carries the earlier events too.
///
/// `later` runs a task after a delay in milliseconds, on the queue that calls ``sent()``; `send` sends the button history as it is.
final class PSHistoryRepeats {
    private static let afterMs = [20, 50, 100]
    private let later: (Int, @escaping () -> Void) -> Void
    private let send: () -> Void
    private var newest = 0

    init(later: @escaping (Int, @escaping () -> Void) -> Void, send: @escaping () -> Void) {
        self.later = later
        self.send = send
    }

    /// A packet with a new event has just gone out.
    func sent() {
        newest &+= 1
        repeatPacket(newest, step: 0)
    }

    private func repeatPacket(_ packet: Int, step: Int) {
        later(Self.afterMs[step] - (step == 0 ? 0 : Self.afterMs[step - 1])) { [weak self] in
            guard let self, packet == newest else { return }
            send()
            if step + 1 < Self.afterMs.count { repeatPacket(packet, step: step + 1) }
        }
    }
}

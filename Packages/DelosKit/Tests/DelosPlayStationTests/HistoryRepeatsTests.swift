import Testing
@testable import DelosPlayStation

/// The repeats of a button packet on a clock that only the test moves (`PsHistoryRepeatsTest.kt` of DELOS for Android).
struct HistoryRepeatsTests {
    private final class Console {
        struct Packet: Equatable { let at: Int, number: Int }
        var now = 0, number = 0
        var sent: [Packet] = []
        var tasks: [(at: Int, run: () -> Void)] = []
        lazy var repeats = PSHistoryRepeats(
            later: { [unowned self] ms, task in tasks.append((now + ms, task)) },
            send: { [unowned self] in sent.append(Packet(at: now, number: number)) })

        func press() {
            number += 1
            sent.append(Packet(at: now, number: number))
            repeats.sent()
        }

        func run(until end: Int) {
            while let due = tasks.indices.filter({ tasks[$0].at <= end }).min(by: { tasks[$0].at < tasks[$1].at }) {
                let task = tasks.remove(at: due)
                now = task.at
                task.run()
            }
            now = end
        }
    }

    private func packets(_ list: [(Int, Int)]) -> [Console.Packet] { list.map { Console.Packet(at: $0.0, number: $0.1) } }

    @Test func onePressGoesOutAgainAfter20And50And100MsWithItsOwnNumber() {
        let console = Console()
        console.press()
        console.run(until: 1000)
        #expect(console.sent == packets([(0, 1), (20, 1), (50, 1), (100, 1)]))
        #expect(console.tasks.isEmpty)
    }

    @Test func aNewerEventEndsTheOlderSeries() {
        let console = Console()
        console.press()
        console.run(until: 30)
        console.press()
        console.run(until: 1000)
        #expect(console.sent == packets([(0, 1), (20, 1), (30, 2), (50, 2), (80, 2), (130, 2)]))
    }

    @Test func aTriggerPulledSmoothlyRepeatsOnlyItsLastValue() {
        let console = Console()
        for _ in 0..<50 {
            console.press()
            console.run(until: console.now + 4)
        }
        console.run(until: 1000)
        #expect(console.sent.count == 53)
        #expect(Array(console.sent.suffix(3)) == packets([(216, 50), (246, 50), (296, 50)]))
    }
}

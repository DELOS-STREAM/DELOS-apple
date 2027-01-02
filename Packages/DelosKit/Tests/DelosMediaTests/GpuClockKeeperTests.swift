import Testing
@testable import DelosMedia

@Suite struct GpuClockKeeperTests {
    private func judge(_ judge: inout GpuClockKeeper.Judge, late: Int, of count: Int, mayHold: Bool = true) {
        for n in 0..<count { judge.drawn(late: n < late) { mayHold } }
    }

    @Test func lateDrawingsStartItAndOnTimeOnesKeepIt() {
        var tide = GpuClockKeeper.Judge()
        judge(&tide, late: 6, of: 60)
        #expect(!tide.holds)
        judge(&tide, late: 7, of: 60)
        #expect(tide.holds)
        // The drawings are on time because of it: ending it would lower the clock again
        judge(&tide, late: 0, of: 600)
        #expect(tide.holds)
    }

    @Test func aHotDeviceAndLowPowerModeEndIt() {
        var tide = GpuClockKeeper.Judge()
        judge(&tide, late: 60, of: 60, mayHold: false)
        #expect(!tide.holds)
        judge(&tide, late: 60, of: 60)
        #expect(tide.holds)
        judge(&tide, late: 0, of: 60, mayHold: false)
        #expect(!tide.holds)
    }

    /// The background allows no GPU work: without another drawing the filling ends by itself.
    @Test func theFillingEndsWithTheDrawings() async throws {
        guard let drawer = MetalFrameDrawer(), let keeper = GpuClockKeeper(device: drawer.device, cache: drawer.cache) else { return }
        for _ in 0..<60 {
            keeper.committing(heavy: true)
            keeper.completed(late: true)
        }
        guard keeper.holds else { return }
        #expect(keeper.filled > 0 || keeper.filling)
        try await Task.sleep(for: .seconds(1))
        let after = keeper.filled
        #expect(!keeper.filling && after > 0)
        try await Task.sleep(for: .milliseconds(200))
        #expect(keeper.filled == after)
    }
}

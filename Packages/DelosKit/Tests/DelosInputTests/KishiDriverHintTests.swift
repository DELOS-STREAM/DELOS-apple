import Foundation
import Testing
@testable import DelosInput

/// The driver's state and the notices a hint asked for.
@MainActor
private final class FakeDriver {
    var running = false
    var shown = 0
}

/// When the iPad tells that a Razer Kishi vibrates only with DELOS's driver turned on.
@MainActor
@Suite struct KishiDriverHintTests {
    private func hint(_ driver: FakeDriver, settle: Duration = .zero, embedded: Bool = true) -> KishiDriverHint {
        KishiDriverHint(settle: settle, embedded: embedded, isRunning: { driver.running }) { driver.shown += 1 }
    }

    @Test func aKishiWithoutItsDriverShowsTheNoticeOncePerLaunch() async {
        let driver = FakeDriver()
        let hint = hint(driver)
        await hint.kishiConnected()
        #expect(driver.shown == 1)
        // Replugging the pad, still without the driver, does not repeat it
        await hint.kishiConnected()
        #expect(driver.shown == 1)
        #expect(hint.shownThisLaunch)
    }

    @Test func aRunningDriverNeedsNoNotice() async {
        let driver = FakeDriver()
        driver.running = true
        let hint = hint(driver)
        await hint.kishiConnected()
        #expect(driver.shown == 0)
        // The user turned the driver off later: the next plug-in tells
        driver.running = false
        await hint.kishiConnected()
        #expect(driver.shown == 1)
    }

    /// A store build without the driver never sends the player to a switch that is not there.
    @Test func aBuildWithoutTheDriverShowsNoNotice() async {
        let driver = FakeDriver()
        let hint = hint(driver, embedded: false)
        await hint.kishiConnected()
        #expect(driver.shown == 0 && !hint.shownThisLaunch)
    }

    @Test func onlyADriverInTheAppCounts() throws {
        let app = FileManager.default.temporaryDirectory.appending(path: "kishi-\(UUID().uuidString).app", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: app) }
        let drivers = app.appending(path: "SystemExtensions", directoryHint: .isDirectory)
        #expect(!KishiDriverHint.isEmbedded(in: app))
        try FileManager.default.createDirectory(at: drivers, withIntermediateDirectories: true)
        #expect(!KishiDriverHint.isEmbedded(in: app))
        try FileManager.default.createDirectory(at: drivers.appending(path: "delos.kishidriver.dext"), withIntermediateDirectories: true)
        #expect(KishiDriverHint.isEmbedded(in: app))
    }

    @Test func theDriverIsCheckedAfterTheSettleTime() async {
        // The driver starts with the plug, which can come after GameController announces the pad
        let driver = FakeDriver()
        let hint = hint(driver, settle: .milliseconds(50))
        let connected = Task { await hint.kishiConnected() }
        driver.running = true
        await connected.value
        #expect(driver.shown == 0)
    }
}

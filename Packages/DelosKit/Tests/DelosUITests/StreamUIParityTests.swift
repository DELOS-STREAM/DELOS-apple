@testable import DelosMedia
import Testing
@testable import DelosUI

@Suite struct StatisticsHealthTests {
    @Test func networkBoundaries() {
        #expect(StatisticsHealth.network(nil) == .good)
        #expect(StatisticsHealth.network(59.99) == .good)
        #expect(StatisticsHealth.network(60) == .warning)
        #expect(StatisticsHealth.network(99.99) == .warning)
        #expect(StatisticsHealth.network(100) == .error)
    }

    @Test func lossBoundaries() {
        #expect(StatisticsHealth.loss(nil) == .good)
        #expect(StatisticsHealth.loss(1.49) == .good)
        #expect(StatisticsHealth.loss(1.5) == .warning)
        #expect(StatisticsHealth.loss(4.99) == .warning)
        #expect(StatisticsHealth.loss(5) == .error)
    }

    @Test func frameRateBoundaries() {
        #expect(StatisticsHealth.fps(nil, sent: 100) == .good)
        #expect(StatisticsHealth.fps(-1, sent: 100) == .good)
        #expect(StatisticsHealth.fps(0, sent: 0) == .good)
        #expect(StatisticsHealth.fps(0, sent: -1) == .good)
        #expect(StatisticsHealth.fps(85, sent: 100) == .good)
        #expect(StatisticsHealth.fps(84.99, sent: 100) == .warning)
        #expect(StatisticsHealth.fps(60, sent: 100) == .warning)
        #expect(StatisticsHealth.fps(59.99, sent: 100) == .error)
    }

    @Test func onePercentLowNeedsAPositiveSentRate() {
        #expect(StatisticsHealth.low(nil, sent: 100) == .good)
        #expect(StatisticsHealth.low(-1, sent: 100) == .good)
        #expect(StatisticsHealth.low(0, sent: 0) == .good)
        #expect(StatisticsHealth.low(0, sent: -1) == .good)
        #expect(StatisticsHealth.low(60, sent: 100) == .good)
        #expect(StatisticsHealth.low(59.99, sent: 100) == .warning)
    }

    @Test func onlyTheTranslatedPlaceholdersAreTinted() {
        let statistics = StreamStatistics(
            width: 1920, height: 1080, codec: "HEVC", hdr: false, incomingFPS: 60, renderingFPS: 48,
            bandwidthKiBPerSecond: 2400, lostFramesPercent: 5, networkMilliseconds: 60, networkVarianceMilliseconds: 2,
            hostMinimumMilliseconds: nil, hostMaximumMilliseconds: nil, hostAverageMilliseconds: nil,
            presentationDelayMilliseconds: nil, videoPackets: 0, fecPackets: 0, onePercentLowFPS: 32)
        let runs = StatisticsLine.runs(statistics,
            tail: "Lost %4$@ %%  ·  Network %1$d ms", low: "1%% low %1$d")
        #expect(runs.filter { $0.metric != nil }.map(\.text) == ["48", "32", "5.0", "60"])
        #expect(runs.filter { $0.metric != nil }.map(\.metric) == [.fps, .low, .loss, .network])
        #expect(runs.map(\.text).joined().contains("1% low 32"))
        #expect(runs.map(\.text).joined().hasSuffix("Lost 5.0 %  ·  Network 60 ms"))
    }

    @Test func hostClosedUsesTheNameOrTheLocalizedFallback() {
        #expect(StreamEndMessage.name("Gaming PC", fallback: "the PC") == "Gaming PC")
        #expect(StreamEndMessage.name("PS5", fallback: "the PC") == "PS5")
        #expect(StreamEndMessage.name(nil, fallback: "the PC") == "the PC")
        #expect(StreamEndMessage.name(" \n", fallback: "the PC") == "the PC")
        #expect(L("stream_result_host_closed", "PS5").contains("PS5"))
        #expect(SettingsReadingMotion.helpTouchPause == 2.5)
    }
}

@MainActor @Suite struct SettingsBackTests {
    @Test func dashboardReturnsToStartEvenAfterPairing() {
        let navigator = Navigator(root: .start)
        navigator.push(.pair)
        navigator.openHome(hostID: "test-pc")
        #expect(navigator.back())
        #expect(navigator.current == .start)
        #expect(!navigator.canGoBack)
    }

    @Test(arguments: [false, true]) func settingsFromStartKeepsTheSelectedSide(playStation: Bool) {
        let world = PlayStationWorld()
        world.active = playStation
        let navigator = Navigator(root: .start)
        navigator.openFromNavigation(.settings)
        navigator.push(.debugInfo)
        #expect(navigator.back())
        #expect(navigator.current == .settings)
        navigator.push(.oscPreview)
        #expect(navigator.back())
        #expect(navigator.current == .settings)
        #expect(navigator.back())
        #expect(navigator.current == .start)
        #expect(world.active == playStation)
    }

    @Test func settingsFromDashboardKeepsItsBackTargetThroughItsPagesAndSideMenu() {
        let navigator = Navigator(root: .start)
        navigator.openHome(hostID: "test-pc")
        let dashboardFocus = navigator.focus
        navigator.openFromNavigation(.settings)
        navigator.push(.debugInfo)
        #expect(navigator.back())
        navigator.openFromNavigation(.profile)
        navigator.openFromNavigation(.settings)
        #expect(navigator.back())
        #expect(navigator.current == .home(hostID: "test-pc"))
        #expect(navigator.focus === dashboardFocus)
        #expect(navigator.back())
        #expect(navigator.current == .start)
    }

    @Test func playStationSettingsReturnsToStart() {
        let navigator = Navigator(root: .start)
        navigator.push(.playStationSettings)
        #expect(navigator.back())
        #expect(navigator.current == .start)
    }
}

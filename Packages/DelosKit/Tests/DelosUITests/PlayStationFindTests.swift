#if os(macOS)
import DelosPlayStation
import SwiftUI
import Testing
@testable import DelosUI

/// Pairing's found consoles, as they are laid out.
@MainActor @Suite struct PlayStationFindTests {
    /// Android's three layouts come first; then the labels go beside the circles where the row fits, or the circles alone get smaller.
    @Test func theCirclesGetSmallerBeforeAnythingScrolls() {
        for fits in [true, false] {
            let all = PlayStationPairingLayout.findVariants(scale: 0.75) { _ in fits }
            #expect(all.prefix(3).map(\.side) == [165, 132, 132] && all.prefix(3).map(\.steps) == [.apart, .close, .none])
            #expect(all.prefix(3).allSatisfy { !$0.beside } && all.dropFirst(3).allSatisfy { $0.beside == fits })
            #expect(zip(all, all.dropFirst()).allSatisfy { $0.side >= $1.side } && all.last?.side == StartFit.minCircle)
            #expect(Set(all).count == all.count && all.last?.tight == true)
        }
    }

    /// Five places share the width of a small phone's row, so every state keeps to two lines and a long name is whole; none is ever
    /// narrower than a circle's own place.
    @Test func aLongRowsPlacesTakeTheWidthThereIs() throws {
        let stage = Stage(size: CGSize(width: 844, height: 390), safeArea: EdgeInsets(top: 0, leading: 47, bottom: 21, trailing: 47), sizing: TestDevice.all[2].sizing)
        let variants = PlayStationPairingLayout.findVariants(scale: stage.compactScale) { _ in false }
        let variant = try #require(variants.last)
        let five = try #require(PlayStationPairingLayout.item(variant, count: 5, stage))
        #expect(five > CircleRowLayout.itemWidth && five <= CircleRowLayout.besideText)
        #expect(5 * five + 4 * PlayStationPairingLayout.wideGap <= stage.width - 2 * stage.safe.leading)
        #expect(PlayStationPairingLayout.item(variant, count: 20, stage) == CircleRowLayout.itemWidth)
    }

    private func searched(_ address: String = "", found: Result<[PSHost], any Error>, network: Result<[PSHost], any Error>) async throws -> PlayStationPairing {
        let model = PlayStationPairing(searchAddress: { _ in try found.get() }, searchNetwork: { try network.get() })
        model.address = address
        model.search()
        for _ in 0..<400 where model.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!model.busy)
        return model
    }

    /// Whatever keeps the network from being searched, the player reads one sentence of the app's, never the system's words for the error.
    @Test func aNetworkThatCannotBeSearchedSaysSoInThePlayersWords() async throws {
        for error in [PSDiscoveryError.broadcastDenied, .socket(operation: "send search", code: ENETDOWN)] {
            let model = try await searched(found: .success([]), network: .failure(error))
            #expect(model.searchFailed && model.error == nil && model.hosts.isEmpty, "\(error)")
        }
        #expect(!(try await searched(found: .success([]), network: .success([]))).searchFailed)
    }

    /// A typed address that cannot be reached is one that does not answer; the network's consoles are still listed.
    @Test func aTypedAddressThatFailsKeepsWhatTheNetworkFound() async throws {
        let host = try #require(PSDiscovery.parse(address: "192.0.2.1", data: Array("HTTP/1.1 620 Server Standby\nhost-name:PS5\n\0".utf8)))
        let model = try await searched("no such place", found: .failure(PSDiscoveryError.invalidAddress), network: .success([host]))
        #expect(model.hosts == [host] && model.error == nil && !model.searchFailed)
    }

    /// The found consoles stand whole on a phone: the heading over them clear of the status bar, the address pill clear of the hints.
    @Test(arguments: [CGSize(width: 956, height: 440), CGSize(width: 844, height: 390)], [1, 2, 4])
    func theFoundConsolesStandWholeOnAPhone(size: CGSize, count: Int) async throws {
        let fx = ShellFixture(), focus = FocusModel(), model = PlayStationPairing()
        model.hosts = try (0..<count).map { index in
            try #require(PSDiscovery.parse(address: "192.0.2.\(index)", data: Array("HTTP/1.1 620 Server Standby\nhost-name:PS5\n\0".utf8)))
        }
        let safe = EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62), sizing = TestDevice.all[2].sizing
        let host = ScreenHost(size: size, safeArea: safe, sizing: sizing) {
            fx.environment(PlayStationPairingScreen(model: model, focus: focus, actions: fx.actions) {}).environment(PlayStationWorld()).environment(ShellSide())
        }
        var heading = 0.0
        let title = ScreenHost(size: size, safeArea: safe, sizing: sizing) {
            fx.environment(Heading(title: L("ps_find_title"), sub: L("ps_find_found")).fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: Double.self) { $0.size.height } action: { heading = $0 })
        }
        await title.until { heading > 0 }
        let frames = await host.settle(focus, atLeast: count + 2)
        #expect(host.stage.compact)
        let area = host.stage.contentArea(), top = host.stage.px(area.top), bottom = size.height - host.stage.px(area.bottom)
        let circles = frames.filter { ($0.key as? String)?.hasPrefix("ps-found-") == true }.values
        let pill = try #require(frames["ps-address"])
        #expect(circles.count == count)
        #expect(circles.allSatisfy { $0.minY - heading >= top - 0.5 }, "\(circles.map(\.minY)), the heading is \(heading), the area starts at \(top)")
        #expect(pill.maxY <= bottom + 0.5, "\(pill) ends under \(bottom)")
        #expect(circles.allSatisfy { $0.maxY <= pill.minY })
    }
}
#endif

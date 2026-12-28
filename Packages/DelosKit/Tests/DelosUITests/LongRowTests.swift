#if os(macOS)
import DelosPlayStation
import SwiftUI
import Testing
@testable import DelosUI

/// Rows with more circles than fit: whichever has the focus, its look stays on the screen, and no circle reaches the settings pill under them.
@MainActor @Suite struct LongRowTests {
    struct Place: Sendable, CustomTestStringConvertible {
        let name: String
        let size: CGSize
        var safe = EdgeInsets()
        var sizing = StageSizing()
        var duo: Duo?
        var testDescription: String { name }

        init(_ device: TestDevice) { (name, size, safe, sizing) = (device.name, device.size, device.safe, device.sizing) }
        init(_ window: DuoWindow) {
            let duo = Duo(window)
            (name, size, self.duo) = ("iPhone Duo \(duo.pose)", duo.column.size, duo)
        }

        @MainActor var stage: Stage { duo.map { $0.stage(in: $0.column) } ?? Stage(size: size, safeArea: safe, sizing: sizing) }
    }

    /// The lowest iPhone.
    nonisolated static let small = TestDevice(name: "iPhone 17e landscape", size: CGSize(width: 844, height: 390),
                                              safe: EdgeInsets(top: 0, leading: 47, bottom: 21, trailing: 47), sizing: TestDevice.all[2].sizing)
    nonisolated static let places = (TestDevice.all.filter { !$0.name.contains("portrait") } + [small]).map(Place.init)
        + (DuoTests.all + [DuoWindow(size: CGSize(width: 678, height: 466))]).map(Place.init)

    private func host(_ place: Place, @ViewBuilder _ content: () -> some View) -> ScreenHost {
        ScreenHost(size: place.size, safeArea: place.safe, sizing: place.sizing) {
            content().environment(\.duo, place.duo).environment(\.stage, place.stage).environment(PlayStationWorld()).environment(ShellSide())
        }
    }

    private func pcs(_ count: Int) -> [(id: String, name: String, online: Bool)] { (0..<count).map { ("pc\($0)", "PC \($0 + 1)", $0 % 2 == 0) } }

    /// The horizontal look of a focused circle [side] stage px across in the place [frame]: the circle over its label, or at the start beside it.
    private func look(_ frame: CGRect, side: Double, beside: Bool, _ stage: Stage) -> ClosedRange<Double> {
        let half = stage.px(side / 2), middle = beside ? frame.minX + half : frame.midX, reach = stage.px(CircleRowLayout.reach(side))
        return Double(middle - half - reach)...Double(middle + half + reach)
    }

    @Test(arguments: places, [1, 2, 4, 6, 8]) func theStartScreensRowStaysWhole(place: Place, count: Int) async throws {
        let fx = ShellFixture(pcs: pcs(count)), focus = FocusModel(), stage = place.stage
        let ids = fx.hosts.startOrder.map { StartScreen.pcID($0.id) } + ["pair"]
        let host = host(place) {
            fx.environment(StartScreen(focus: focus, profile: fx.profiles.current, defaultPC: nil, actions: fx.actions, onPC: { _ in }, onPair: {}))
        }
        for id in [ids[0], ids[ids.count / 2], ids[ids.count - 1]] {
            focus.focus(id)
            let frames = await host.settle(focus, atLeast: ids.count + 1)
            let frame = try #require(frames[id]), pill = try #require(frames[StartFocus.pcSettings])
            // Beside its label the circle is as high as its place at most, over it as wide
            let beside = frame.width > frame.height * 1.3
            let look = look(frame, side: (beside ? frame.height : frame.width) / stage.scale, beside: beside, stage)
            #expect(look.lowerBound >= -0.5 && look.upperBound <= place.size.width + 0.5, "\(id) of \(count): \(look) of \(place.size.width)")
            for other in ids {
                let frame = try #require(frames[other])
                #expect(frame.maxY <= pill.minY + 0.5, "\(other) of \(count) at \(frame), the pill at \(pill)")
            }
            #expect(pill.maxY <= place.size.height)
        }
    }

    @Test(arguments: places, [1, 2, 4, 6, 8]) func devicesRowStaysWhole(place: Place, count: Int) async throws {
        let fx = ShellFixture(pcs: pcs(count)), focus = FocusModel(), stage = place.stage
        let host = host(place) { fx.environment(DevicesScreen(focus: focus, activeID: nil, actions: fx.actions, onPair: {})) }
        let ids = DevicesLogic.paired(fx.hosts.hosts).map { StartScreen.pcID($0.id) } + ["pair"]
        for id in [ids[0], ids[ids.count / 2], ids[ids.count - 1]] {
            focus.focus(id)
            let frame = try #require(await host.settle(focus, atLeast: ids.count)[id])
            let look = look(frame, side: frame.width / stage.scale, beside: false, stage)
            #expect(look.lowerBound >= -0.5 && look.upperBound <= place.size.width + 0.5, "\(id) of \(count): \(look) of \(place.size.width)")
            #expect(frame.minY >= 0 && frame.maxY <= place.size.height, "\(id) of \(count): \(frame)")
            // The column stands whole in the middle of the content area: its last line over the area's end, so its title under the area's start
            if place.duo == nil {
                let end = place.size.height - stage.px(stage.contentArea().bottom)
                #expect(frame.maxY <= end + 0.5, "\(id) of \(count) at \(frame), the area ends at \(end)")
            }
        }
    }

    /// The labels DELOS itself puts under the circles of Devices and pairing are whole on a phone.
    @Test(arguments: places.filter { $0.duo == nil }) func aPhonesLabelsAreWhole(place: Place) throws {
        for language in DockLabelsTests.languages {
            for key in ["devices_pair_new", "pairing_pc_address", "pairing_pc_search_again"] {
                let label = try #require(DockLabelsTests.catalog[key]?[language])
                #expect(!CircleItemText.cuts([label], width: CircleRowLayout.itemWidth, place.stage), "\(label) on \(place.name)")
            }
        }
    }

    /// The lowest iPhone holds Devices with a label on two lines too: its circles get smaller, nothing scrolls.
    @Test func aLabelOnTwoLinesStaysOnTheLowestPhone() async throws {
        let place = Place(Self.small), label = try #require(DockLabelsTests.catalog["devices_pair_new"]?["de"])
        let fx = ShellFixture(pcs: [("a", label, true), ("b", "PC", true)]), focus = FocusModel(), stage = place.stage
        let host = host(place) { fx.environment(DevicesScreen(focus: focus, activeID: nil, actions: fx.actions, onPair: {})) }
        focus.focus("pair")
        let frames = await host.settle(focus, atLeast: 3), end = place.size.height - stage.px(stage.contentArea().bottom)
        let two = try #require(frames[StartScreen.pcID("a")]), one = try #require(frames["pair"])
        #expect(two.height > one.height + stage.px(20), "\(two) and \(one)")
        #expect(two.maxY <= end + 0.5, "\(two), the area ends at \(end)")
    }

    /// The first and the last place of a scrolling row line up with the status bar: a focused circle's ring at the DELOS logo and at the clock.
    @Test func aScrollingRowEndsAtTheStatusBar() {
        let stage = Stage(size: CGSize(width: 1376, height: 1032), sizing: TestDevice.all[0].sizing)
        let ends = CircleRowLayout.ends(stage, duo: false, side: 220, item: 220, reach: RowReach()), edge = StatusBarLayout.edge(safe: 0)
        #expect(abs(ends.start - CircleRowLayout.reach(220) - edge) < 0.01 && abs(ends.end - CircleRowLayout.reach(220) - edge) < 0.01)
        // A place wider than its circle holds a part of the ring, or all of it
        #expect(CircleRowLayout.overhang(220, item: 240) == CircleRowLayout.reach(220) - 10 && CircleRowLayout.overhang(150, item: 236) == 0)
    }

    /// The circle at the cut edge shows and is clearly cut, so the row tells that it goes on (CircleRowFitTest.kt).
    @Test func aCutCircleTellsThatTheRowGoesOn() {
        for (item, side, limit, tight) in [(190.0, 164.0, 622.0, 13.0), (236, 184, 779, 48), (236, 150, 761, 48), (215, 150, 1100, 48), (290, 264, 1100, 40)] {
            let gap = CircleRowLayout.peekGap(item: item, side: side, limit: limit, tight: tight)
            let shown = CircleRowLayout.cutPeek(item: item, gap: gap, limit: limit)
            #expect(gap >= tight && gap <= CircleRowLayout.maxGap, "\(item): \(gap)")
            #expect(shown >= CircleRowLayout.peek + (item - side) / 2 && shown <= item - CircleRowLayout.cut, "\(item): \(shown) with \(gap)")
        }
    }

    /// iPhone Duo has the found consoles in rows while they fit, then in one row, large again.
    @Test func foundConsolesEndInOneRowOnIPhoneDuo() {
        let all = PlayStationPairingLayout.findVariants(scale: 0.75, wraps: true) { _ in false }
        let other = PlayStationPairingLayout.findVariants(scale: 0.75) { _ in false }
        #expect(all.map(\.oneRow) == other.map { _ in false } + [true, true, true] && all[all.count - 3].side == all[0].side)
        #expect(other.map(\.oneRow) == other.map { _ in false })
    }
}
#endif

#if os(macOS)
import AppKit
import DelosData
import DelosInput
import Foundation
import SwiftUI
import Testing
@testable import DelosUI

/// The tabs of Settings that stay beside the one shown (``SettingsKeptTabs``).
extension CountedDrawing {
@MainActor @Suite(.serialized) struct SettingsKeptTabsTests {
    private typealias Spot = SettingsKeptTabs.Spot
    private let tabs = SettingsTab.on(.pc)

    private func turns(_ shell: ShellHarness, _ count: Int = 40) async {
        var n = 0
        await shell.host.until { n += 1; return n > count }
    }

    private func settings() async -> ShellHarness {
        let shell = ShellHarness(root: .settings)
        await shell.host.until { shell.focused == SettingsScreen.firstRow(.stream) }
        shell.letGatesPass()
        return shell
    }

    /// The tab has views, seen or not.
    private func isMade(_ tab: SettingsTab, _ shell: ShellHarness) -> Bool {
        shell.navigator.focus.registeredFrames[AnyHashable(SettingsScreen.firstRow(tab))] != nil
    }

    /// Rests until every tab is made to its last row.
    private func rest(_ shell: ShellHarness, _ focus: FocusModel? = nil) async {
        let focus = focus ?? shell.navigator.focus
        shell.navigator.playerRest.disturbed()
        try? await Task.sleep(for: PlayerRest.needed)
        var count = -1
        for _ in 0..<80 {
            try? await Task.sleep(for: .milliseconds(500))
            let now = focus.registeredFrames.count
            if now == count, tabs.allSatisfy({ focus.registeredFrames[AnyHashable(SettingsScreen.firstRow($0))] != nil }) { break }
            count = now
        }
    }

    private func change(_ shell: ShellHarness, _ command: MenuCommand) async -> [String: Int] {
        shell.letGatesPass()
        BodyCount.start(of: shell.navigator.focus)
        shell.press(command)
        try? await Task.sleep(for: .milliseconds(Int(Motion.infoOut) * 3))
        await turns(shell)
        defer { BodyCount.stop() }
        return BodyCount.take()
    }

    @Test func allTabsAreKeptTheNearestFirst() {
        let first = tabs[0], last = tabs[tabs.count - 1]
        let wanted = SettingsKeptTabs.wanted(Spot(first), on: .pc)
        #expect(Array(wanted.prefix(3)) == [Spot(first), Spot(tabs[1]), Spot(last)] && Set(wanted) == Set(tabs.map { Spot($0) }) && wanted.count == tabs.count)
        var sub = Spot(first)
        sub.page = "page"
        #expect(Array(SettingsKeptTabs.wanted(sub, on: .pc).prefix(2)) == [sub, Spot(first)], "B from a subpage leads to its tab")
    }

    @Test func aFrameMakesAsManyRowsAsItHasTimeFor() {
        #expect(PacedRows.batch(cost: nil) == 1)
        #expect(PacedRows.batch(cost: 9) == 1)
        #expect(PacedRows.batch(cost: 1) == 4)
        #expect(PacedRows.batch(cost: 0) == 8)
    }

    @Test func aTabChangeAfterARestIsTheTurnAlone() async {
        let shell = await settings()
        #expect(!isMade(tabs[1], shell), "nothing ahead while the player has just pressed something")
        await rest(shell)
        #expect(tabs.allSatisfy { isMade($0, shell) })
        #expect(shell.focused == SettingsScreen.firstRow(.stream))
        BodyCount.start(of: shell.navigator.focus)
        await turns(shell)
        #expect(BodyCount.take().isEmpty, "at rest nothing is drawn")
        BodyCount.stop()
        for command in [MenuCommand.nextTab, .previousTab] {
            let counts = await change(shell, command)
            let rows = counts.filter { $0.key.hasPrefix("row ") }
            #expect(rows.count <= 2, "\(command): the row that loses the focus and the one that gains it, \(counts)")
            #expect(counts["help"] == nil && counts["page"] == nil, "\(command): \(counts)")
        }
        #expect(shell.focused == SettingsScreen.firstRow(.stream))
    }

    /// A tab opened while it is still being made ahead: the rest follows at once, not at the player's next rest.
    @Test func aTabOpenedHalfMadeIsFinishedAtOnce() async {
        let shell = await settings()
        shell.navigator.playerRest.disturbed()
        try? await Task.sleep(for: PlayerRest.needed)
        for _ in 0..<1000 where !isMade(tabs[1], shell) { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(isMade(tabs[1], shell))
        _ = await change(shell, .nextTab)
        #expect(shell.focused == SettingsScreen.firstRow(tabs[1]))
        shell.press(.down)
        #expect(shell.focused != SettingsScreen.firstRow(tabs[1]))
    }

    /// The tabs kept are never the target of a move, and the tab before is back on its first row.
    @Test func onlyTheTabShownIsReached() async {
        let shell = await settings()
        await rest(shell)
        shell.letGatesPass()
        shell.pressAll(.down, .down)
        await turns(shell)
        #expect(shell.focused != SettingsScreen.firstRow(.stream))
        _ = await change(shell, .nextTab)
        #expect(shell.focused == SettingsScreen.firstRow(tabs[1]))
        shell.press(.down)
        await turns(shell, 8)
        let second = shell.focused
        _ = await change(shell, .previousTab)
        #expect(shell.focused == SettingsScreen.firstRow(.stream))
        shell.press(.down)
        await turns(shell, 8)
        #expect(shell.focused != second && shell.focused != SettingsScreen.firstRow(.stream))
    }

    /// Without a rest each tab is made as it is opened, and it stays.
    @Test func aTabThatIsNotMadeYetIsMadeAsItIsOpened() async {
        let shell = await settings()
        for tab in tabs.dropFirst() {
            _ = await change(shell, .nextTab)
            #expect(shell.focused == SettingsScreen.firstRow(tab) && isMade(tab, shell))
            shell.press(.down)
            await turns(shell, 8)
            #expect(shell.focused != SettingsScreen.firstRow(tab), "\(tab): its rows take the moves")
        }
        #expect(tabs.allSatisfy { isMade($0, shell) })
    }

    /// Made while Settings rest under the library, all tabs are there for the first opening, and stay as Settings close.
    @Test func theTabsAreMadeUnderTheLibraryAndStay() async throws {
        let shell = ShellHarness()
        await shell.host.until { shell.navigator.commandCapture != nil }
        shell.navigator.openHome(hostID: ShellFixture.hostID)
        await shell.host.until { shell.navigator.focus.registeredFrames.count > 4 }
        shell.navigator.restSettings()
        let focus = try #require(shell.navigator.resting?.focus)
        await rest(shell, focus)
        func made() -> Int { tabs.count { focus.registeredFrames[AnyHashable(SettingsScreen.firstRow($0))] != nil } }
        #expect(made() == tabs.count)
        shell.navigator.playerRest.disturbed()
        shell.navigator.openFromNavigation(.settings, focus: SettingsScreen.initialFocus)
        #expect(await shell.host.until { shell.navigator.focus === focus && shell.focused == SettingsScreen.firstRow(.stream) })
        let counts = await change(shell, .nextTab)
        #expect(counts.keys.count { $0.hasPrefix("row ") } <= 2 && counts["page"] == nil && counts["help"] == nil, "\(counts)")
        #expect(shell.focused == SettingsScreen.firstRow(tabs[1]))
        shell.press(.down)
        await turns(shell, 8)
        #expect(shell.focused != SettingsScreen.firstRow(tabs[1]), "its rows take the moves, though they were made under the library")
        shell.letGatesPass()
        shell.press(.back)
        await turns(shell)
        #expect(shell.navigator.resting?.focus === focus && made() == tabs.count)
    }

    /// A popover draws its row and itself, not the screen, its page or a kept one.
    @Test func aPopoverDrawsNoPage() async throws {
        let shell = await settings()
        await rest(shell)
        let counts = await change(shell, .options)
        #expect(shell.navigator.screenHints.rowPopup != nil, "it is open")
        #expect(counts["screen"] == nil && counts["page"] == nil && counts["help"] == nil, "\(counts)")
        #expect(counts.keys.count { $0.hasPrefix("row ") } <= 1, "\(counts)")
        let closed = await change(shell, .back)
        #expect(shell.navigator.screenHints.rowPopup == nil)
        #expect(closed["screen"] == nil && closed["page"] == nil, "\(closed)")
    }

    private struct Probe: View {
        @Environment(\.covered) private var covered
        var body: some View {
            let _ = BodyCount.note("asleep \(covered)")
            Color.red
        }
    }

    @Observable final class World { var covered = false }

    private struct Root: View {
        let world: World
        let asleep: Bool
        var body: some View { OwnGraph(fills: true, asleep: { asleep }) { Probe() }.environment(\.covered, world.covered) }
    }

    /// What changes around a page that nobody sees does not reach it: Settings open and close without a cost for each tab.
    @Test(arguments: [false, true]) func whatNobodySeesIsLeftAlone(asleep: Bool) async {
        let world = World()
        let host = ScreenHost(size: CGSize(width: 100, height: 100)) { Root(world: world, asleep: asleep) }
        func settle() async { var n = 0; await host.until { n += 1; return n > 20 } }
        await settle()
        BodyCount.start()
        defer { BodyCount.stop() }
        world.covered = true
        await settle()
        #expect((BodyCount.take()["asleep true"] != nil) == !asleep)
    }

    /// The Mac: the wheel and a click over the rows are the shown tab's, and no hidden list lies under the pointer, where AppKit would tell its rows of
    /// the pointer too.
    @Test func thePointerOverTheRowsFindsTheTabShownAlone() async throws {
        let shell = await settings()
        await rest(shell)
        let content = shell.host.content
        func lists(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(lists) }
        var scrolled = 0
        for tab in tabs.prefix(3) {
            if tab != .stream { _ = await change(shell, .nextTab) }
            try? await Task.sleep(for: .milliseconds(Int(Motion.titleIn) + 300))
            let focus = shell.navigator.focus, row = AnyHashable(SettingsScreen.firstRow(tab))
            let frame = try #require(focus.frameNow(row)), point = content.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
            let under = lists(content).filter { $0.convert($0.bounds, to: nil).contains(point) }
            #expect(under.count == 1, "\(tab): \(under.map { $0.convert($0.bounds, to: nil) })")
            let list = try #require(under.first)
            // A short tab has nothing to scroll
            guard (list.documentView?.frame.height ?? 0) > list.contentView.bounds.height + 1 else { continue }
            scrolled += 1
            let found = try #require(WheelScrollView.target(at: point, in: content, sideways: false))
            found.scroll.contentView.scroll(to: CGPoint(x: 0, y: 40))
            found.scroll.reflectScrolledClipView(found.scroll.contentView)
            await turns(shell)
            #expect(abs((focus.frameNow(row)?.minY ?? 0) - (frame.minY - 40)) < 1, "\(tab): the wheel moves the list that is seen")
            var view = content.hitTest(content.superview?.convert(point, from: nil) ?? point), own = false
            while let current = view { own = own || current === found.scroll; view = current.superview }
            #expect(own, "\(tab): a click is the seen list's")
        }
        #expect(scrolled >= 2)
    }

    /// A row of a tab that is not shown does not take the focus from the pointer, wherever its view lies.
    @Test func thePointerNeverFocusesARowOutOfReach() {
        let model = FocusModel(initial: AnyHashable("seen"))
        model.setUnreachable { $0 == AnyHashable("hidden") }
        #expect(model.takesPointer(AnyHashable("seen")) && !model.takesPointer(AnyHashable("hidden")))
    }

    @Test func aMemoryWarningLeavesTheTabShown() async {
        let shell = await settings()
        await rest(shell)
        NotificationCenter.default.post(name: MemoryWarning.name, object: nil)
        await turns(shell)
        #expect(tabs.filter { isMade($0, shell) } == [.stream])
        _ = await change(shell, .nextTab)
        #expect(shell.focused == SettingsScreen.firstRow(tabs[1]))
        shell.press(.down)
        #expect(shell.focused != SettingsScreen.firstRow(tabs[1]))
    }
}
}
#endif

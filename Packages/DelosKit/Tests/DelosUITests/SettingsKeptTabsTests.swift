#if os(macOS)
import DelosData
import DelosInput
import Foundation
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

    /// Rests until the tabs beside [tab] are made to the last row.
    private func rest(_ shell: ShellHarness, beside tab: SettingsTab) async {
        shell.navigator.playerRest.disturbed()
        try? await Task.sleep(for: PlayerRest.needed)
        var count = -1
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(400))
            let now = shell.navigator.focus.registeredFrames.count
            if now == count, isMade(tab.step(1), shell), isMade(tab.step(-1), shell) { break }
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

    @Test func theTabsWorthKeeping() {
        let first = tabs[0], second = tabs[1], last = tabs[tabs.count - 1], far = tabs[3]
        #expect(SettingsKeptTabs.wanted(Spot(first), before: nil, on: .pc) == [Spot(first), Spot(second), Spot(last)])
        #expect(SettingsKeptTabs.wanted(Spot(first), before: Spot(far), on: .pc) == [Spot(first), Spot(second), Spot(last), Spot(far)])
        #expect(SettingsKeptTabs.wanted(Spot(first), before: Spot(second), on: .pc) == [Spot(first), Spot(second), Spot(last)])
        var sub = Spot(first)
        sub.page = "page"
        let page = SettingsKeptTabs.wanted(sub, before: Spot(far), on: .pc)
        #expect(page == [sub, Spot(first), Spot(second), Spot(last)], "B from a subpage leads to its tab")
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
        await rest(shell, beside: .stream)
        #expect(isMade(tabs[1], shell) && isMade(tabs[tabs.count - 1], shell))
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
        await rest(shell, beside: .stream)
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

    @Test func aFarTabIsMadeAsItIsOpenedAndFourStayAtMost() async {
        let shell = await settings()
        await rest(shell, beside: .stream)
        for tab in tabs.dropFirst() {
            _ = await change(shell, .nextTab)
            #expect(shell.focused == SettingsScreen.firstRow(tab) && isMade(tab, shell))
            // The turn's last appearance, then what is too much goes
            try? await Task.sleep(for: .milliseconds(Int(Motion.titleIn) + 300))
            await turns(shell)
            #expect(tabs.filter { isMade($0, shell) }.count <= SettingsKeptTabs.most, "\(tab)")
        }
    }

    /// A popover draws its row and itself, not the screen, its page or a kept one.
    @Test func aPopoverDrawsNoPage() async throws {
        let shell = await settings()
        await rest(shell, beside: .stream)
        let counts = await change(shell, .options)
        #expect(shell.navigator.screenHints.rowPopup != nil, "it is open")
        #expect(counts["screen"] == nil && counts["page"] == nil && counts["help"] == nil, "\(counts)")
        #expect(counts.keys.count { $0.hasPrefix("row ") } <= 1, "\(counts)")
        let closed = await change(shell, .back)
        #expect(shell.navigator.screenHints.rowPopup == nil)
        #expect(closed["screen"] == nil && closed["page"] == nil, "\(closed)")
    }

    /// Under another screen the painted lists are only memory: the tabs beside the one shown go, and are back at a later rest.
    @Test func theTabsGoWhileSettingsAreCovered() async {
        let shell = await settings(), focus = shell.navigator.focus
        func made(_ tab: SettingsTab) -> Bool { focus.registeredFrames[AnyHashable(SettingsScreen.firstRow(tab))] != nil }
        await rest(shell, beside: .stream)
        #expect(made(tabs[1]))
        shell.navigator.push(.profile)
        shell.navigator.playerRest.disturbed()
        try? await Task.sleep(for: PlayerRest.needed)
        for _ in 0..<1000 where tabs.contains(where: { $0 != .stream && made($0) }) { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(tabs.filter(made) == [.stream])
        shell.letGatesPass()
        shell.press(.back)
        await shell.host.until { shell.navigator.focus === focus }
        await rest(shell, beside: .stream)
        #expect(made(tabs[1]))
    }

    /// What moves by itself stands still in a page that nobody sees.
    @Test func nothingMovesInAPageThatIsNotShown() {
        let page = SettingsPageState(ahead: true)
        #expect(!page.sight.seen && page.fresh && !page.complete)
        #expect(SettingsPageState(ahead: false).sight.seen)
    }

    @Test func aMemoryWarningLeavesTheTabShown() async {
        let shell = await settings()
        await rest(shell, beside: .stream)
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

#if os(macOS)
import Testing
@testable import DelosUI

/// A swipe between the start screen's sides is there only while a finger moves it or it settles (owner, 2026-12-30: after a stream L1 / R1 moved the
/// focus and changed the hints, and the tabs, the page and the background stood still).
@MainActor @Suite struct SideSwipeEndTests {
    /// Whatever a swipe left behind, every press shows the side it goes to, once round all of them.
    @Test(arguments: [0.02, 0.6, -0.1, 1.4]) func everyPressShowsTheActiveSide(leftover: Double) async {
        let shell = ShellHarness()
        await shell.waitFor("pair")
        let sides = PlatformSide.shown
        #expect(sides.count == (XboxShown.on ? 3 : 2))
        for step in 1...sides.count {
            shell.side.swipe = leftover
            shell.press(.nextTab)
            // Two sides end at the second one, three go round
            #expect(shell.side.active == (sides.count == 2 ? sides[1] : sides[step % sides.count]))
            #expect(shell.side.preview == shell.side.active && shell.side.swipe == nil, "press \(step)")
        }
    }

    /// The start screen leaves under the finger: the side stands where it was when the player comes back.
    @Test func theScreenThatLeavesTakesTheSwipeWithIt() async {
        let shell = ShellHarness()
        await shell.waitFor("pair")
        shell.side.swipe = 0.02
        shell.navigator.push(.devices)
        #expect(await shell.host.until { shell.side.swipe == nil })
        #expect(shell.side.preview == .pc)
    }

    /// A press while a finger holds the pages or while they settle wins, and what the swipe was about to do does not come after it.
    @Test func aPressWinsOverASwipe() async throws {
        let shell = ShellHarness()
        await shell.waitFor("pair")
        let side = shell.side, held = try #require(side.beginSwipe())
        side.moveSwipe(held, to: 0.4)
        shell.press(.nextTab)
        side.moveSwipe(held, to: 0.9)
        #expect(side.active == .playStation && side.swipe == nil)
        let released = try #require(side.beginSwipe())
        var landed: [PlatformSide] = [], done: (@MainActor () -> Void)?
        side.glide = { _, change, rest in
            change()
            done = rest
        }
        side.settleSwipe(released, on: 2, .default) { landed.append($0) }
        #expect(side.swipe == 2 && side.beginSwipe() == nil, "it still settles")
        shell.press(.previousTab)
        done?()
        side.landSwipe()
        #expect(landed.isEmpty && side.active == .pc && side.preview == .pc && side.swipe == nil)
    }

    /// A let-go swipe lands on its page: when the glide is over, at once when the app leaves, and where SwiftUI is done before the change was made.
    @Test(arguments: ["over", "left", "done first"]) func aLetGoSwipeLands(how: String) throws {
        let side = ShellSide(), own = try #require(side.beginSwipe())
        side.moveSwipe(own, to: 0.6)
        var landed: [PlatformSide] = []
        side.glide = { _, change, done in
            if how == "done first" { done() }
            change()
            if how == "over" { done() }
        }
        side.settleSwipe(own, on: 1, .default) { landed.append($0); side.active = $0 }
        if how == "left" { side.landSwipe() }
        #expect(landed == [.playStation] && side.swipe == nil && side.preview == .playStation && side.beginSwipe() != nil)
    }
}

private enum XboxShown {
    #if DELOS_XBOX
    static let on = true
    #else
    static let on = false
    #endif
}
#endif

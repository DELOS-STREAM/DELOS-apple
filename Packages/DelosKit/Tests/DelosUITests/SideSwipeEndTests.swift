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
            #expect(shell.side.active == sides[step % sides.count] || sides.count == 2)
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
        var landed: [PlatformSide] = []
        side.settleSwipe(released, on: 2, .easeOut(duration: 0.1)) { landed.append($0) }
        #expect(side.beginSwipe() == nil, "it still settles")
        shell.press(.previousTab)
        try await Task.sleep(for: .milliseconds(300))
        side.landSwipe()
        #expect(landed.isEmpty && side.active == .pc && side.preview == .pc && side.swipe == nil)
    }

    /// A let-go swipe lands on its page by itself, and at once when the app leaves.
    @Test(arguments: [true, false]) func aLetGoSwipeLands(atOnce: Bool) async throws {
        let shell = ShellHarness()
        await shell.waitFor("pair")
        let side = shell.side, own = try #require(side.beginSwipe())
        side.moveSwipe(own, to: 0.6)
        var landed: [PlatformSide] = []
        side.settleSwipe(own, on: 1, .easeOut(duration: atOnce ? 60 : 0.1)) { landed.append($0); side.active = $0 }
        if atOnce { side.landSwipe() }
        #expect(await shell.host.until { side.swipe == nil })
        #expect(landed == [.playStation] && side.preview == .playStation && side.beginSwipe() != nil)
    }

    @Test func aDragThatWasCutOffCountsNoMoreUntilTheNextFinger() {
        let life = DragLife()
        #expect(!life.cutOff(lifted: true), "there was none")
        #expect(life.moves() && life.ends() && !life.cutOff(lifted: true), "let go, then the gesture's own reset")
        // The app left the front while the finger stayed
        #expect(life.moves() && life.cutOff(lifted: false) && !life.moves() && !life.cutOff(lifted: false) && !life.ends())
        #expect(life.moves() && life.cutOff(lifted: true) && life.moves(), "taken away, and a new one")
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

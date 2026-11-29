import Testing
import SwiftUI
@testable import DelosUI

@MainActor @Suite struct EntranceWindowTests {
    /// A clock the test moves.
    final class Clock {
        var now = 1000.0
    }

    @Test func anElementThatAppearsLateIsNotPartOfTheEntrance() {
        let clock = Clock()
        let window = EntranceWindow(lateAfterMs: 700) { clock.now }
        #expect(window.isOpen)
        clock.now += 700
        #expect(window.isOpen)
        clock.now += 1
        #expect(!window.isOpen)
    }

    @Test func theDefaultsAreTheSharedContract() {
        #expect(Motion.rowDelay == 120 && Motion.staggerRow == 46 && Motion.rowIn == 420 && Motion.rise == 18)
        #expect(Motion.staggerCap == 8 && Motion.staggerWindow == 700)
        // The first element waits 120 ms, each one after it 46 ms more; a menu starts sooner
        #expect(Motion.staggerDelay(0) == 120)
        #expect(Motion.staggerDelay(3) == 120 + 3 * 46)
        #expect(Motion.staggerDelay(8, base: Motion.menuDelay) == 60 + 8 * 46)
        #expect(Motion.staggerDelay(-1) == 120)
    }
}

@Suite struct EntranceLookTests {
    @Test func anElementRisesWhileItFadesIn() {
        let start = EntranceLook(progress: 0, distance: 18, reduced: false)
        #expect(start.opacity == 0 && start.offset == 18)
        let middle = EntranceLook(progress: 0.5, distance: 18, reduced: false)
        #expect(middle.opacity == 0.5 && middle.offset == 9)
        let end = EntranceLook(progress: 1, distance: 18, reduced: false)
        #expect(end.opacity == 1 && end.offset == 0)
    }

    @Test func reducedMotionOnlyFades() {
        let look = EntranceLook(progress: 0.25, distance: 18, reduced: true)
        #expect(look.opacity == 0.25 && look.offset == 0)
    }

    @Test func anOvershootingProgressDoesNotMakeItMoreThanOpaque() {
        #expect(EntranceLook(progress: 1.2, distance: 18, reduced: false).opacity == 1)
        #expect(EntranceLook(progress: -0.2, distance: 18, reduced: false).opacity == 0)
    }
}

@MainActor @Suite struct FocusRingEntranceTests {
    @Test func theHostStaysHiddenUntilTheItemsOwnAnimationCompletes() {
        let entrance = EntrancePresentation()
        let ring = GlideRing()
        let frame = CGRect(x: 20, y: 30, width: 176, height: 176)
        ring.focus("pc", frame, entrance: entrance)

        // Waiting and fading have the same owner: the local ring is composited by the item's very same render effect.
        // A separate 120 ms host fade is never allowed to reveal a ring during any part of that effect.
        #expect(entrance.active)
        #expect(ring.alpha == 1)
        #expect(ring.hostedAlpha == 0)
        for progress in [0.0, 0.01, 0.25, 0.75, 0.999] {
            let itemAndLocalRing = EntranceLook(progress: progress, distance: 18, reduced: false)
            #expect(itemAndLocalRing.opacity == progress)
            #expect(ring.hostedAlpha == 0)
        }

        // The completion callback, not another timer, hands off at full strength without a second fade.
        entrance.finish()
        #expect(!entrance.active)
        #expect(ring.hostedAlpha == 1)
        #expect(ring.shown == frame)
    }

    @Test func focusingAnotherEnteringItemUsesThatItemsLifetime() {
        let first = EntrancePresentation()
        let second = EntrancePresentation()
        let ring = GlideRing()
        let firstFrame = CGRect(x: 0, y: 0, width: 176, height: 176)
        let secondFrame = CGRect(x: 240, y: 0, width: 176, height: 176)
        ring.focus("first", firstFrame, entrance: first)
        ring.focus("second", secondFrame, entrance: second)
        first.finish()
        #expect(ring.hostedAlpha == 0)
        #expect(ring.shown == secondFrame)
        second.finish()
        #expect(ring.hostedAlpha == 1)
    }

    @Test func firstLayoutAndReducedMotionKeepTheSameEntranceOwner() {
        let entrance = EntrancePresentation()
        let ring = GlideRing()
        ring.reduced = true
        ring.focus("pc", .zero, entrance: entrance)
        ring.moved("pc", CGRect(x: 20, y: 30, width: 176, height: 176))
        #expect(ring.hostedAlpha == 0)
        #expect(ring.entrance === entrance)
        let itemAndRing = EntranceLook(progress: 0.5, distance: 18, reduced: true)
        #expect(itemAndRing.opacity == 0.5 && itemAndRing.offset == 0)
        entrance.finish()
        #expect(ring.hostedAlpha == 1)
    }

    @Test func anEnteringItemThatLeavesCannotRevealItsOldHostRingOnCompletion() {
        let entrance = EntrancePresentation()
        let ring = GlideRing()
        ring.focus("pc", CGRect(x: 0, y: 0, width: 176, height: 176), entrance: entrance)
        ring.blur("pc")
        entrance.finish()
        #expect(ring.hostedAlpha == 0)
    }

    @Test func lateAndRetainedItemsDoNotStartAnotherEntrance() {
        let completed = EntrancePresentation()
        completed.finish()
        let ring = GlideRing()
        let frame = CGRect(x: 0, y: 0, width: 176, height: 176)
        ring.focus("retained", frame, entrance: completed)
        #expect(ring.hostedAlpha == 1)
        ring.focus("late", frame)
        #expect(ring.hostedAlpha == 1)
    }
}

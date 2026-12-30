import Foundation
import SwiftUI
import Testing
@testable import DelosUI

/// The numbers of the layers, the top navigation's pill and the glide ring that DELOS for Android has (`Scrim`,
/// `SelectionPillMotion`, `GlideRing`).
@MainActor @Suite struct VisualHomeTests {
    @Test func aDialogBlursTheScreenButAContextMenuOnlyDimsIt() {
        let layers = Layers()
        #expect(!layers.blursScreen)
        layers.openDialog(DialogSpec(title: "t", note: "n", fields: [], confirm: "ok", onConfirm: { _ in true }))
        #expect(layers.blursScreen)
        layers.close()
        layers.openContextMenu(ContextMenu(title: "m", items: [MenuItem(icon: "x", label: "a")]), anchor: nil)
        #expect(!layers.blursScreen)
    }

    @Test func theEdgeInTheDirectionOfTravelIsTheStifferSpring() {
        // Different animations: 190 * 1.5 and 190 * 0.75, damping ratio 0.8
        #expect(NavPill.edge(leading: true) != NavPill.edge(leading: false))
    }

    @Test func theGlideRingFollowsTheFocusAndFadesOutAfterItLeaves() async throws {
        let ring = GlideRing()
        let a = CGRect(x: 0, y: 0, width: 100, height: 100), b = CGRect(x: 200, y: 0, width: 100, height: 100)
        ring.focus("a", a)
        #expect(ring.shown == a)
        // The first appearance is a jump (nothing to glide from); the next focus moves the ring
        ring.focus("b", b)
        #expect(ring.shown == b)
        ring.blur("a")
        // "a" no longer holds the ring: its blur changes nothing
        #expect(ring.alpha == 1)
        ring.blur("b")
        for _ in 0..<300 where ring.alpha != 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(ring.alpha == 0)
    }

    @Test func aFocusThatArrivesBeforeTheFirstLayoutShowsTheRingWhenTheBoundsAreKnown() {
        let ring = GlideRing()
        ring.focus("a", .zero)
        #expect(ring.shown == nil)
        ring.moved("a", CGRect(x: 10, y: 10, width: 50, height: 50))
        #expect(ring.shown == CGRect(x: 10, y: 10, width: 50, height: 50))
    }
}

/// Where the side menu sits and how it arrives (`SideMenuLayer` and `sideEnter` / `sideExit` of DELOS for Android).
@MainActor @Suite struct SideMenuStyleTests {
    private func stage(_ w: Double, _ h: Double, safe: EdgeInsets = EdgeInsets()) -> Stage {
        Stage(size: CGSize(width: w, height: h), safeArea: safe)
    }

    /// The iPad's box is where it was before there was only one side menu: 48 beyond the deeper of the bars, the same on three sides.
    @Test func theIPadsBoxKeepsItsPlace() {
        let safe = EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)
        for size in [(2752.0, 2064.0), (2064, 2752), (1920, 1080)] {
            let s = stage(size.0, size.1, safe: safe), bar = max(s.safe.top, s.safe.bottom)
            let box = SideMenuStyle.frame(s)
            #expect(box.origin == CGPoint(x: 48 + bar, y: 48 + bar) && box.width == 680 && abs(s.height - box.maxY - 48 - bar) < 1e-9)
        }
    }

    /// An iPhone's camera cutout moves the box aside and costs no height; the hint bar lies free under it.
    @Test func onAPhoneTheBoxStandsBesideTheIslandAndAboveTheHints() {
        for size in [(956.0, 440.0), (932, 430), (844, 390), (667, 375), (678, 466)] {
            for leading in [0.0, 59] {
                let s = stage(size.0, size.1, safe: EdgeInsets(top: 0, leading: leading, bottom: 21, trailing: leading)), box = SideMenuStyle.frame(s)
                #expect(abs(box.minY - 48 - s.safe.bottom) < 1e-9 && abs(box.minX - 48 - max(s.safe.leading, s.safe.bottom)) < 1e-9)
                // A wide stage has the hints at the right, away from the box
                let foot = s.compact ? ScreenInsets.footerContent(.hintBar, safeBottom: s.safe.bottom) : s.safe.bottom
                #expect(abs(s.height - box.maxY - foot - 48) < 1e-9)
                #expect(box.height > 400, "\(size)")
            }
        }
    }

    @Test func aNarrowWindowNarrowsTheBox() {
        for size in [(320.0, 700.0), (375, 1000), (507, 1000)] {
            let s = stage(size.0, size.1, safe: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)), box = SideMenuStyle.frame(s, need: 900)
            #expect(box.maxX <= s.width - 48 + 1e-9 && box.width >= 0.6 * s.width, "\(size)")
        }
    }

    @Test func aTVStageKeepsTheBoxInsideItsTitleSafeArea() {
        let s = TestPanels.appleTV(), frame = SideMenuStyle.frame(s, tv: true), gap = 48 + max(s.safe.leading, s.safe.top, s.safe.bottom)
        #expect(frame.minX == gap && frame.minY == gap && abs(s.height - frame.maxY - gap) < 1e-9, "the same on three sides")
    }

    @Test func thePanelSlidesInFromATenthOfItsWidthToTheLeft() {
        let s = stage(1920, 1080)
        #expect(SideMenu.slideShift(s) == -68)
        #expect(abs(SideMenu.slideShift(stage(2560, 1440)) - -68 * stage(2560, 1440).scale) < 1e-9)
        // `AnyTransition` is opaque: every motion must at least build
        for reduced in [false, true] { _ = SideMenu.transition(reducedMotion: reduced, stage: s) }
    }

    @Test func aDraggedPanelLeavesTheScreenAtZeroAndIsPulledAtMostTheRubberBandPastOpen() {
        let s = stage(1920, 1080, safe: EdgeInsets(top: 0, leading: 40, bottom: 0, trailing: 0))
        let frame = SideMenuStyle.frame(s)
        #expect(SideMenu.dragOffset(nil, frame: frame, stage: s) == 0)
        #expect(SideMenu.dragOffset(1, frame: frame, stage: s) == 0)
        #expect(abs(SideMenu.dragOffset(0, frame: frame, stage: s) + frame.maxX) < 1e-9, "fully off the left edge")
        #expect(abs(SideMenu.dragOffset(2, frame: frame, stage: s) - frame.maxX * SideMenuSwipe.rubber) < 1e-9)
    }
}

/// The look of a focused circle against the Android screenshot of the Devices screen (AYN Odin, 1920 x 1080).
@MainActor @Suite struct CircleLookTests {
    @Test func theRingSitsAroundTheGrownCircleAndIsNotScaledWithIt() {
        // 220 px circle, 1.16 growth, 5 px gap and 5 px ring: 255.2 + 20, the 275 px of the screenshot
        #expect(abs(RingGeometry.outerDiameter(layout: 220, focusScale: 1.16, ring: 5, gap: 5) - 275.2) < 0.001)
    }

    @Test func theGlowKeepsAThirdOfItsAlphaHalfwayThroughTheBlur() {
        // `FocusGlow(26, 70, -16)` of a 220 px circle: from 94 px (full) to 164 px (nothing)
        let (inner, outer) = (94.0, 164.0)
        #expect(GlowDisc.share(at: 90, inner: inner, outer: outer) == 1)
        #expect(abs(GlowDisc.share(at: outer * (94.0 / 164.0 + 1) / 2, inner: inner, outer: outer) - 0.32) < 1e-9)
        #expect(GlowDisc.share(at: outer, inner: inner, outer: outer) == 0)
        // 140 px from the center of the grown circle is 120.7 px in the circle's own units: a glow alpha of .45 * .48
        let share = GlowDisc.share(at: 140 / 1.16, inner: inner, outer: outer)
        #expect(abs(share * 0.45 - 0.217) < 0.003)
    }
}

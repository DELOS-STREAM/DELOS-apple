import Foundation
import Testing
@testable import DelosUI

/// The plates of the light look (``GlassDetail``): a text on one reads.
@Suite struct GlassDetailTests {
    /// The worst place: a white picture behind a large plate, nothing blurring it; WCAG AA for text (4.5:1).
    @Test(arguments: Palette.allCases, [true, false]) func aTextReadsOnALargePlateOverAnyPicture(palette: Palette, dark: Bool) {
        let c = DelosColors(palette: palette, dark: dark)
        let worst = dark ? RGBA(red: 1, green: 1, blue: 1) : RGBA(red: 0, green: 0, blue: 0)
        for tint in [c.surface, c.surface2, c.surface3] {
            let card = over(GlassDetail.plate(tint, role: .panel, scrim: nil), worst)
            #expect(contrast(c.text, card) >= 4.5, "\(palette) \(dark) \(contrast(c.text, card))")
        }
        if dark {
            // The stream menu's page: always the dark palette's white text over the video
            let card = over(GlassDetail.plate(c.surface3, role: .panel, scrim: c.scrim), worst)
            #expect(contrast(c.text, card) >= 4.5)
        }
        // The portal into a PC over a screen that does not blur
        #expect(contrast(c.text, over(c.bg.opacity(PortalLook.lightScrim), worst)) >= 4.5)
        #expect(contrast(c.text2, over(c.bg.opacity(PortalLook.lightScrim), worst)) >= 4.5)
        // The compact statistics over the video
        #expect(contrast(c.text, over(c.bg.opacity(GlassDetail.readable), worst)) >= 4.5)
    }

    @Test func aSmallPlateKeepsItsTokenAndLetsTheVideoThrough() {
        let c = DelosColors(palette: .delos, dark: true)
        #expect(GlassDetail.plate(c.surface, role: .control, scrim: nil) == c.surface)
        #expect(GlassDetail.plate(c.surface2, role: .control, scrim: c.scrim).alpha < c.surface2.alpha)
    }

    /// A shadow's texture ends where the shadow does, on a whole point, so the element in it stays on the pixels.
    @Test func aStillShadowHasRoomInWholePoints() {
        let room = StillShadowRoom.points(radius: 5.3, y: -1.7)
        #expect(room == room.rounded() && room >= 2 * 5.3 + 1.7)
    }

    private func over(_ top: RGBA, _ under: RGBA) -> RGBA {
        func mix(_ a: Double, _ b: Double) -> Double { a * top.alpha + b * (1 - top.alpha) }
        return RGBA(red: mix(top.red, under.red), green: mix(top.green, under.green), blue: mix(top.blue, under.blue))
    }

    private func contrast(_ a: RGBA, _ b: RGBA) -> Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func light(_ c: RGBA) -> Double { 0.2126 * linear(c.red) + 0.7152 * linear(c.green) + 0.0722 * linear(c.blue) }
        let (x, y) = (light(a), light(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// Regular glass over regular glass shows the panel's colour past white (the side menu's yellow row in the light theme): on a panel a
    /// large surface is its tint alone, small glass stays, and off a panel both are glass.
    @Test func largeGlassIsNotDrawnOnLargeGlass() {
        for role in [GlassRole.panel, .bar] {
            #expect(GlassDetail.stacked(role, onPanel: true))
            #expect(!GlassDetail.stacked(role, onPanel: false))
        }
        for role in [GlassRole.control, .badge] { #expect(!GlassDetail.stacked(role, onPanel: true)) }
    }
}

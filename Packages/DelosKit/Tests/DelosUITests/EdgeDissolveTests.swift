#if os(macOS)
import AppKit
#endif
import DelosData
import SwiftUI
import Testing
@testable import DelosUI

/// The edge dissolve's strips (EdgeDissolveTest.kt: `dissolveStrip`, `dissolveZones`): blurred where the fade is and only there,
/// sharp where it starts; and when the interface draws it at all.
@Suite struct EdgeDissolveTests {
    /// The home row's end fade at the Odin's scale: opaque until 260 px from the edge, clear from 20, a 1920 px row, σ 6 (reach 18).
    @Test func theEndStripCoversTheFadeZoneAndGrowsFromItsOpaqueEnd() throws {
        let s = try #require(EdgeDissolve.strip(start: false, rampFrom: 260, rampTo: 20, clear: 20, length: 1920, reach: 18))
        // Drawn over the fade zone only: the sharp row ends exactly where the blurred strip begins
        #expect(s.drawFrom == 1660)
        #expect(s.drawTo == 1900)
        // The strip holds the kernel's reach of sharp content before the zone, so the first blurred pixels are not darkened
        #expect(s.layerFrom == 1660 - 18)
        #expect(s.layerTo == 1920)
        // From the strip's start: σ is 0 where the zone starts and whole where it is clear
        #expect(s.inner == 18)
        #expect(s.outer == 258)
    }

    @Test func theStartStripIsTheMirror() throws {
        let s = try #require(EdgeDissolve.strip(start: true, rampFrom: 120, rampTo: 0, clear: 0, length: 1920, reach: 18))
        #expect(s.drawFrom == 0)
        #expect(s.drawTo == 120)
        #expect(s.layerFrom == 0)
        #expect(s.layerTo == 138)
        #expect(s.inner == 120)
        #expect(s.outer == 0)
    }

    /// A 14 px list fade on a short element: the reach runs past the element, the strip stops at its end.
    @Test func theLayerNeverReachesOutsideTheElement() throws {
        let s = try #require(EdgeDissolve.strip(start: false, rampFrom: 14, rampTo: 0, clear: 0, length: 20, reach: 18))
        #expect(s.layerFrom == 0)
        #expect(s.layerTo == 20)
        #expect(s.inner == 6)
        #expect(s.outer == 20)
    }

    @Test func lessThanAPixelOfFadeHasNoStrip() {
        #expect(EdgeDissolve.strip(start: true, rampFrom: 0.5, rampTo: 0, clear: 0, length: 400, reach: 18) == nil)
        // A fade that has not grown yet (nothing behind the edge) either
        #expect(EdgeDissolve.strip(start: false, rampFrom: 20, rampTo: 20, clear: 20, length: 400, reach: 18) == nil)
    }

    /// A help box shorter than its two fades: each edge dissolves at most half of it, so the two strips never draw over each other.
    @Test func twoFadesLongerThanTheElementShareIt() throws {
        let z = EdgeDissolve.zones(FadeZones(startClear: 0, startSolid: 90, endSolid: 90, endClear: 0), length: 120)
        #expect(z.startSolid == 60)
        #expect(z.endSolid == 60)
        let start = try #require(EdgeDissolve.strip(start: true, rampFrom: z.startSolid, rampTo: z.startClear, clear: z.startClear, length: 120, reach: 18))
        let end = try #require(EdgeDissolve.strip(start: false, rampFrom: z.endSolid, rampTo: z.endClear, clear: z.endClear, length: 120, reach: 18))
        #expect(start.drawTo <= end.drawFrom)
    }

    /// A row with a bleed (ScrollRow): clear 30 px, opaque from 54; the clear part stays out of the blurred strip's output.
    @Test func theClearPartIsNotBlurred() throws {
        let z = EdgeDissolve.zones(FadeZones(startClear: 30, startSolid: 54, endSolid: 54, endClear: 30), length: 800)
        let s = try #require(EdgeDissolve.strip(start: true, rampFrom: z.startSolid, rampTo: z.startClear, clear: z.startClear, length: 800, reach: 18))
        #expect(s.drawFrom == 30)
        #expect(s.drawTo == 54)
        #expect(s.outer == 30)
    }

    /// The radius curve: a list's fade that has grown halfway (half its length hidden behind the edge) dissolves over half its
    /// length, σ 0 where the fade starts and whole at the edge; nothing hidden, no strip.
    @Test func aGrowingFadeDissolvesWhatHasGrown() throws {
        var fade = FadeDissolve(axis: .vertical, start: FadeEdge(solid: 90), end: FadeEdge(solid: 90), strengthStart: 0.5, strengthEnd: 0, sigma: 8)
        let strips = EdgeDissolve.strips(fade.zones, length: 688, sigma: fade.sigma)
        let start = try #require(strips.start)
        #expect(start.drawFrom == 0 && start.drawTo == 45)
        #expect(Double(start.layerFrom) + start.inner == 45 && Double(start.layerFrom) + start.outer == 0)
        #expect(strips.end == nil)
        fade.strengthStart = 0
        #expect(EdgeDissolve.strips(fade.zones, length: 688, sigma: 8).start == nil)
    }

    /// Off, Low Power Mode and reduced motion draw the plain fade (`EdgeFadeNode.sigma`, `dissolveDeviceBlock`; Android's TV
    /// block is not ported, owner 2026-12-16); Soft and Strong are 8 and 16 stage px.
    @Test func theDissolveIsOffWhereAndroidsIs() {
        #expect(EdgeDissolve.sigma(.soft, lowPower: false, reducedMotion: false) == 8)
        #expect(EdgeDissolve.sigma(.strong, lowPower: false, reducedMotion: false) == 16)
        #expect(EdgeDissolve.sigma(.off, lowPower: false, reducedMotion: false) == 0)
        #expect(EdgeDissolve.sigma(.strong, lowPower: true, reducedMotion: false) == 0)
        #expect(EdgeDissolve.sigma(.strong, lowPower: false, reducedMotion: true) == 0)
    }

    /// A row's blur strips on iOS (``EdgeBlurStrips``) lie over its faded ends, from where each fade starts to where it is clear,
    /// at the home row's fades (start 120, end 260 clear from 20) in a 1000 point row, σ 8.
    @Test func aRowsBlurStripsLieOverItsFadedEnds() {
        let fade = FadeDissolve(axis: .horizontal, start: FadeEdge(solid: 120), end: FadeEdge(solid: 260, clear: 20), strengthStart: 1,
                                strengthEnd: 1, sigma: 8)
        let strips = EdgeDissolve.blurStrips(fade, length: 1000)
        #expect(strips.start == BlurStrip(from: 0, length: 120, sigma: 8))
        #expect(strips.end == BlurStrip(from: 740, length: 240, sigma: 8))
    }

    /// Near the row's end its edge thins out (``FadeGrowth/row``): the strip shrinks towards the edge and its blur with it; at the
    /// end, nothing is left to draw.
    @Test func aBlurStripThinsOutWithItsEdge() {
        var fade = FadeDissolve(axis: .horizontal, start: FadeEdge(solid: 120), end: FadeEdge(solid: 260, clear: 20), strengthStart: 0,
                                strengthEnd: 0.5, sigma: 8)
        var strips = EdgeDissolve.blurStrips(fade, length: 1000)
        #expect(strips.end == BlurStrip(from: 870, length: 120, sigma: 4))
        #expect(strips.start.sigma == 0 && strips.start.length == 0)
        fade.strengthEnd = 0
        strips = EdgeDissolve.blurStrips(fade, length: 1000)
        #expect(strips.end.sigma == 0)
    }

    /// In a row shorter than its two fades each strip keeps to its half, so the two never overlap.
    @Test func aShortRowsBlurStripsKeepToTheirHalves() {
        let fade = FadeDissolve(axis: .horizontal, start: FadeEdge(solid: 120), end: FadeEdge(solid: 260, clear: 20), strengthStart: 1,
                                strengthEnd: 1, sigma: 8)
        let strips = EdgeDissolve.blurStrips(fade, length: 200)
        #expect(strips.start == BlurStrip(from: 0, length: 100, sigma: 8))
        #expect(strips.end == BlurStrip(from: 100, length: 80, sigma: 8))
    }
}

#if os(macOS)
/// The edge dissolve drawn by Metal (EdgeDissolveSceneTest.kt): a 400 × 40 row of 2 px black and white stripes whose end fades over its
/// last 100 px, at an Edge blur strength. Inside the row the stripes stay sharp; across the fade they blur more and more, in both
/// directions; Off keeps the plain fade; every strength keeps the alpha fade.
@MainActor @Suite struct EdgeDissolveSceneTests {
    private struct Row: View {
        let columns: Bool
        var body: some View {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                let count = Int((columns ? size.width : size.height) / 2)
                for i in stride(from: 0, to: count, by: 2) {
                    let rect = columns ? CGRect(x: Double(i) * 2, y: 0, width: 2, height: size.height)
                        : CGRect(x: 0, y: Double(i) * 2, width: size.width, height: 2)
                    context.fill(Path(rect), with: .color(.white))
                }
            }
            .modifier(EdgeFadeMask(hiddenStart: 0, hiddenEnd: 100, axis: .horizontal, start: .none, end: FadeEdge(solid: 100)))
            .frame(width: 400, height: 40)
        }
    }

    /// The row drawn at [blur] (stage px; the stage's scale is 1), RGBA bytes, unpremultiplied.
    private func render(_ blur: EdgeBlur, columns: Bool) throws -> (pixels: [UInt8], width: Int) {
        let stage = Stage(size: CGSize(width: Stage.designWidth, height: Stage.designHeight))
        #expect(stage.px(1) == 1)
        let renderer = ImageRenderer(content: Row(columns: columns).environment(\.stage, stage).environment(\.edgeBlur, blur.sigma))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let context = try #require(CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (data, w)
    }

    private func alpha(_ image: (pixels: [UInt8], width: Int), _ x: Int, _ y: Int = 20) -> Double {
        Double(image.pixels[(y * image.width + x) * 4 + 3]) / 255
    }

    /// The difference between the brightest and the darkest of four neighbouring pixels at [x] (0: one flat grey), unpremultiplied.
    private func contrast(_ blur: EdgeBlur, at x: Int, columns: Bool) throws -> Double {
        let image = try render(blur, columns: columns)
        let values = (0..<4).map { i -> Double in
            let (px, py) = columns ? (x + i, 20) : (x, 18 + i)
            let a = alpha(image, px, py)
            return a > 0 ? Double(image.pixels[(py * image.width + px) * 4]) / 255 / a : 0
        }
        return values.max()! - values.min()!
    }

    /// Every strength, Off too, keeps the alpha fade: opaque inside the row, half way through the fade about half, at the edge gone.
    @Test func everyStrengthFadesTheAlphaToTheEdge() throws {
        for strength in EdgeBlur.allCases {
            let image = try render(strength, columns: true)
            #expect(alpha(image, 150) > 0.99, "\(strength) inside")
            #expect((0.35...0.65).contains(alpha(image, 350)), "\(strength) middle of the fade: \(alpha(image, 350))")
            #expect(alpha(image, 398) < 0.05, "\(strength) edge")
        }
    }

    @Test func softKeepsTheRowSharpAndBlursItsFadeMoreAndMoreTowardsTheEdge() throws {
        for columns in [true, false] {
            #expect(try contrast(.soft, at: 150, columns: columns) > 0.95, "sharp row (\(columns))")
            #expect(try contrast(.soft, at: 306, columns: columns) > 0.6, "fade start (\(columns))")
            #expect(try contrast(.soft, at: 380, columns: columns) < 0.1, "fade end (\(columns))")
        }
    }

    /// Strong (σ 16) still blurs smoothly: one tap per pixel, so no stripe survives between taps anywhere in the outer fade.
    @Test func strongHasNoBanding() throws {
        #expect(try contrast(.strong, at: 150, columns: true) > 0.95)
        for columns in [true, false] {
            for x in stride(from: 340, through: 375, by: 5) {
                #expect(try contrast(.strong, at: x, columns: columns) < 0.05, "x \(x) (\(columns))")
            }
        }
    }

    @Test func offKeepsThePlainFade() throws {
        #expect(try contrast(.off, at: 380, columns: true) > 0.9)
    }
}
#endif

import CoreGraphics
import DelosData
import SwiftUI
import Testing
@testable import DelosUI

/// The welcome's shockwave is a layer effect over the backdrop. A layer effect, like the picture made here, cannot draw a platform
/// view and shows SwiftUI's yellow placeholder in its place (1.7.2, DELOS-apple#102's Metal background).
@MainActor
struct WelcomeBackdropTests {
    @Test func everyBackgroundUnderTheWelcomesWaveIsDrawnBySwiftUI() throws {
        for kind in BackgroundKind.allCases {
            #expect(try placeholderShare(kind, inEffect: true) == 0, "\(kind)")
        }
        // The check itself: the background with a layer of its own does leave the placeholder
        #expect(try placeholderShare(.contour, inEffect: false) > 0.1)
    }

    /// The share of the picture's pixels in the placeholder's yellow.
    private func placeholderShare(_ kind: BackgroundKind, inEffect: Bool) throws -> Double {
        var appearance = Appearance()
        appearance.background = kind
        let renderer = ImageRenderer(content: ShellBackdrop(appearance: appearance, showsLibrary: false, inEffect: inEffect)
            .frame(width: 320, height: 180)
            .environment(ShellFixture().homeArt))
        let image = try #require(renderer.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let marked = stride(from: 0, to: pixels.count, by: 4).count { pixels[$0] > 235 && pixels[$0 + 1] > 180 && pixels[$0 + 2] < 60 }
        return Double(marked) / Double(width * height)
    }
}

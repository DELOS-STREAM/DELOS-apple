import CoreGraphics
import Foundation
import Testing
@testable import DelosUI

@MainActor struct AnimatedFramesOwnershipTests {
    @Test func aFrameSurvivesUntilItsLastPlayingLayerReleasesIt() throws {
        let key = UUID().uuidString
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        AnimatedFrames.retain(key)
        AnimatedFrames.retain(key)
        AnimatedFrames.shown(key, image)
        AnimatedFrames.forget(key)
        #expect(AnimatedFrames.last(key) === image)
        AnimatedFrames.forget(key)
        #expect(AnimatedFrames.last(key) == nil)
        AnimatedFrames.shown(key, image)
        #expect(AnimatedFrames.last(key) == nil)
    }
}

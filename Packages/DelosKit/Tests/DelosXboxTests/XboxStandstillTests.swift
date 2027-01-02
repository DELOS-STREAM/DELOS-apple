#if DELOS_XBOX
import Testing
@testable import DelosXbox

/// Why a picture stands still: the player reads the right cause, and a game that shows one picture for long is left alone
/// (XboxStandstillTest.kt).
struct XboxStandstillTests {
    private struct Stream {
        var still = XboxStandstill()
        var given = 0
        var decoded = 0

        mutating func seconds(_ n: Int, frames: Int = 60, toDecoder: Int? = nil, out: Int = 0, busy: Bool = false) -> XboxFailure? {
            var end: XboxFailure?
            for _ in 0..<n {
                given += toDecoder ?? frames
                decoded += out
                end = still.second(frames: frames, given: given, busy: busy, decoded: decoded)
            }
            return end
        }
    }

    @Test func aDecoderThatGivesNothingBackIsToBlame() {
        var stream = Stream()
        #expect(stream.seconds(100, out: 60) == nil)
        #expect(stream.seconds(9) == nil)
        #expect(stream.seconds(1) == .decoder)
    }

    @Test func aDecoderThatHangsOnOnePictureToo() {
        var stream = Stream()
        #expect(stream.seconds(1, out: 60) == nil)
        #expect(stream.seconds(10, toDecoder: 0, busy: true) == .decoder, "nothing new reaches it")
    }

    @Test func picturesHeldBackForAKeyframeAreTheConnections() {
        var stream = Stream()
        #expect(stream.seconds(1, out: 60) == nil)
        #expect(stream.seconds(14, toDecoder: 0) == nil)
        #expect(stream.seconds(1, toDecoder: 0) == .connectionLost)
    }

    @Test func aStillPictureIsNoFailureAndOneThatMovesEndsTheCount() {
        var stream = Stream()
        #expect(stream.seconds(600, frames: 0) == nil)
        #expect(stream.seconds(9) == nil)
        #expect(stream.seconds(1, out: 1) == nil)
        #expect(stream.seconds(9) == nil)
    }
}
#endif

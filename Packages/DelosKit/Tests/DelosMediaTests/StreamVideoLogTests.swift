import Foundation
import Testing
@testable import DelosMedia

@MainActor
struct StreamVideoLogTests {
    @Test func countersReportOnlyTheWindowAndRebaseAfterReset() {
        var lines: [String] = []
        let log = StreamVideoLog { lines.append($0) }
        log.counters(.init(totalFrames: 100, droppedFrames: 10, accumulatedDelaySeconds: 1,
                           decodedFrames: 95, accumulatedDecodeSeconds: 2, repeatedRefreshes: 15))
        #expect(lines.isEmpty)
        log.counters(.init(totalFrames: 126, droppedFrames: 12, accumulatedDelaySeconds: 1.125,
                           decodedFrames: 120, accumulatedDecodeSeconds: 2.5, repeatedRefreshes: 18))
        #expect(lines == ["video: counters shown=24 dropped=2 decoded=25 decodeSeconds=0.500 delaySeconds=0.125 repeated=3"])
        log.counters(.init(totalFrames: 1, droppedFrames: 0, accumulatedDelaySeconds: 0))
        #expect(lines.count == 1)
        log.counters(.init(totalFrames: 4, droppedFrames: 1, accumulatedDelaySeconds: 0))
        #expect(lines.last == "video: counters shown=2 dropped=1 delaySeconds=0.000")
    }

    @Test func planAndLayerRepeatOnlyOnChangeOrNewStream() {
        var lines: [String] = []
        let log = StreamVideoLog { lines.append($0) }
        for _ in 0..<2 {
            log.plan("display 60", nativeSize: CGSize(width: 3840, height: 2160), nativeScale: 2, maximumFramesPerSecond: 60)
            log.layer(renderer: "Metal", pixelFormat: "bgra8Unorm", drawableSize: CGSize(width: 3840, height: 2160), colorSpace: nil)
        }
        #expect(lines.count == 2)
        log.layer(renderer: "Metal", pixelFormat: "rgba16Float", drawableSize: CGSize(width: 3840, height: 2160), colorSpace: "PQ")
        #expect(lines.last?.contains("rgba16Float drawable=3840x2160 colorSpace=PQ") == true)
        log.stop()
        log.plan("display 60", nativeSize: CGSize(width: 3840, height: 2160), nativeScale: 2, maximumFramesPerSecond: 60)
        #expect(lines.count == 4)
    }
}

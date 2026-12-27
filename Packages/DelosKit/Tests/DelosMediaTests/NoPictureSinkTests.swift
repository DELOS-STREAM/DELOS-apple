import CDelosCommon
import Testing
@testable import DelosCore
@testable import DelosMedia

/// The video side of a stream that takes input only.
@Suite struct NoPictureSinkTests {
    @Test func theOnePictureOfTheHostIsDroppedWithoutAskingForAKeyFrame() {
        let sink = NoPictureSink()
        #expect(sink.setup(format: .hevc, width: 1920, height: 1080, frameRate: 60))
        #expect(sink.capabilities == .directSubmit, "no reference frame invalidation either")
        var bytes: [CChar] = [0, 0, 0, 1]
        let result = bytes.withUnsafeMutableBufferPointer { data in
            var entry = LENTRY(next: nil, data: data.baseAddress, length: 4, bufferType: BUFFER_TYPE_PICDATA)
            return withUnsafeMutablePointer(to: &entry) { entry in
                var unit = DECODE_UNIT()
                unit.frameNumber = 1
                unit.frameType = FRAME_TYPE_IDR
                unit.fullLength = 4
                unit.bufferList = entry
                return withUnsafePointer(to: &unit) { sink.submit(DecodeUnit($0)) }
            }
        }
        #expect(result == .ok)
    }
}

import Testing
@testable import DelosPlayStation

struct SenkushaTests {
    // PsSenkushaTest.kt's Android fixtures; no canned console replies exist there.
    @Test func pingLayoutMatchesReference() {
        let bytes = PSSenkusha.ping(unit: 3, tag: 0x12345678, size: 0x224)
        #expect(bytes.count == 0x224)
        #expect(Array(bytes.prefix(10)) == [3, 0, 0, 0, 0, 0, 0x7F, 0xFC, 0, 0xFF])
        #expect(Array(bytes[0x16..<0x1A]) == [0x12, 0x34, 0x56, 0x78])
        #expect(PSSenkusha.isPong(bytes, unit: 3, tag: 0x12345678))
        #expect(!PSSenkusha.isPong(bytes, unit: 4, tag: 0x12345678))
        #expect(!PSSenkusha.isPong(bytes, unit: 3, tag: 0x12345679))
    }

    @Test func mtuProbeSizeAndFiller() {
        let bytes = PSSenkusha.ping(unit: 11, tag: 7, size: 1400 - 28, filler: Array("CHIAKI".utf8))
        #expect(bytes.count == 1372)
        #expect(Array(bytes[0x1A..<0x26]) == Array("CHIAKICHIAKI".utf8))
        #expect(PSSenkusha.ping(unit: 0, tag: 0, size: 0).count == 0x1A)
    }

    @Test func malformedPongsAreRejected() {
        let bytes = PSSenkusha.ping(unit: 3, tag: .max, size: 0x224)
        for length in 0..<0x1A { #expect(!PSSenkusha.isPong(Array(bytes.prefix(length)), unit: 3, tag: .max)) }
        var changed = bytes
        changed[3] = 1
        #expect(!PSSenkusha.isPong(changed, unit: 3, tag: .max))
        changed = bytes; changed[0] = 2
        #expect(!PSSenkusha.isPong(changed, unit: 3, tag: .max))
        #expect(PSSenkusha.frameIndex([]) == -1)
    }

    @Test func bisectionFindsEveryBoundary() {
        for boundary in 576...1454 {
            var probes = 0
            let result = PSSenkusha.bisect { candidate in
                probes += 1
                #expect((577...1454).contains(candidate))
                return candidate <= boundary
            }
            #expect(result == boundary)
            #expect(probes <= 10)
        }
        #expect(PSSenkusha.bisect { _ in false } == 576)
        #expect(PSSenkusha.bisect { _ in true } == 1454)
    }

    @Test func bisectionPropagatesFailure() {
        enum Failure: Error { case failed }
        #expect(throws: Failure.self) { try PSSenkusha.bisect { _ in throw Failure.failed } }
    }

    @Test func senkushaMessagesAndConsoleAnswer() throws {
        let echo = PSMsg.senkusha(command: 0, field: 2, payload: PSProtoWriter().bool(1, true))
        #expect(echo == [0x08, 0x0C, 0x72, 0x06, 0x08, 0, 0x12, 2, 0x08, 1])
        let answer = try PSProtoMessage([0x08, 0x0C, 0x72, 0x06, 0x08, 4, 0x2A, 2, 0x08, 1])
        #expect(PSSenkusha.isClientMTUAnswer(answer))
        let wrongID = try PSProtoMessage([0x08, 0x0C, 0x72, 0x06, 0x08, 4, 0x2A, 2, 0x08, 2])
        #expect(!PSSenkusha.isClientMTUAnswer(wrongID))
        #expect(!PSSenkusha.isClientMTUAnswer(try PSProtoMessage(echo)))
        #expect(!PSSenkusha.isClientMTUAnswer(try PSProtoMessage([0x08, 0x0C, 0x72, 1, 0x08])))
        let mtu = PSMsg.senkusha(command: 1, field: 3, payload: PSProtoWriter().uint(1, 17).uint(2, 1454).uint(4, 1))
        let decoded = try PSProtoMessage(mtu).message(14)?.message(3)
        let payload = try #require(decoded)
        #expect(payload.uint(1) == 17)
        #expect(payload.uint(2) == 1454)
        #expect(payload.uint(4) == 1)
    }

    @Test func fallbackFillsOnlyNetworkFields() {
        let request = PSStreamRequest(width: 1280, height: 720, fps: 30, bitrateKbps: 8000, codec: .h264,
                                      mtuIn: 576, mtuOut: 600, rttMs: 42, dontFragment: true)
        let result = PSNetworkMeasurement.fallback.applying(to: request)
        #expect(result == PSStreamRequest(width: 1280, height: 720, fps: 30, bitrateKbps: 8000, codec: .h264))
        #expect(!PSNetworkMeasurement.fallback.measured)
    }

    @Test func invalidAddressFallsBack() async {
        #expect(await PSSenkusha.measure(address: "not-an-ip-address") == .fallback)
    }

    @Test func cancelledMeasurementFallsBack() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await PSSenkusha.measure(address: "127.0.0.1")
        }
        #expect(await task.value == .fallback)
    }
}

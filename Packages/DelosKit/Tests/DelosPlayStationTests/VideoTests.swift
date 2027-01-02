import Testing
@testable import DelosPlayStation

struct VideoTests {
    @Test func streamInfoParameterSetsPrecedeEveryKeyframeAndSwitchProfiles() {
        for hevc in [false, true] {
            var assembler = PSVideoAssembler(hevc: hevc, fecDecoder: { _, _, _ in false })
            let sets: [UInt8] = hevc
                ? [0, 0, 1, 64, 1, 0, 0, 1, 66, 1, 0, 0, 1, 68, 1, 0xC0]
                : [0, 0, 1, 0x67, 0x01, 0, 0, 1, 0x68, 0x02]
            let key: [UInt8] = hevc ? [0, 0, 1, 38, 1, 0xAC] : [0, 0, 1, 0x65, 0x88]
            let nonParameter: [UInt8] = hevc ? [0, 0, 1, 78, 1] : [0, 0, 1, 0x06, 0x01]
            assembler.setParameterSets(sets + nonParameter)
            for index in 1...2 {
                let result = assembler.add(.init(frameIndex: index, unitIndex: 0, unitsInFrame: 1, fecUnits: 0,
                                                 payload: [0, 0] + key))
                guard case .frame(let frame) = result.first else { Issue.record("Missing keyframe"); return }
                #expect(frame.data == sets + key)
            }
            let replacement: [UInt8] = hevc ? [0, 0, 1, 66, 1, 0x01] : [0, 0, 1, 0x67, 0x03]
            assembler.setParameterSets(replacement)
            let result = assembler.add(.init(frameIndex: 3, unitIndex: 0, unitsInFrame: 1, fecUnits: 0, payload: [0, 0] + key))
            guard case .frame(let frame) = result.first else { Issue.record("Missing profile keyframe"); return }
            #expect(frame.data == replacement + key)
        }
    }
    @Test func h264NonIDRSliceTypes() {
        #expect(PSNAL.sliceType([0, 0, 1, 0x41, 0x88], hevc: false) == 2)
        #expect(PSNAL.sliceType([0, 0, 1, 0x41, 0x98], hevc: false) == 0)
    }
    private func bits(_ fields: [(Int, Int)]) -> [UInt8] {
        var result: [UInt8] = []
        var position = 0
        for (value, count) in fields {
            for shift in (0..<count).reversed() {
                if position % 8 == 0 { result.append(0) }
                result[position / 8] |= UInt8((value >> shift) & 1) << (7 - position % 8)
                position += 1
            }
        }
        return result
    }
    @Test func hevcExplicitReferenceRewrite() {
        // SPS: single temporal layer, 1x1 picture, four POC bits, no SPS RPS.
        let sps = bits([(0, 4), (0, 3), (1, 1), (0, 32), (0, 32), (0, 32),
                        (1, 1), (1, 1), (2, 3), (2, 3), (0, 1), (1, 1), (1, 1),
                        (1, 1), (0, 1), (1, 1), (1, 1), (1, 1),
                        (1, 1), (1, 1), (1, 1), (1, 1), (1, 1), (1, 1),
                        (0, 1), (0, 1), (0, 1), (0, 1), (1, 1), (0, 1)])
        var refs = PSHEVCReferences()
        refs.parameterSet([0, 0, 1, 66, 1] + PSHEVCReferences.escape(sps), type: 33)
        refs.parameterSet([0, 0, 1, 68, 1, 0xC0], type: 34)
        #expect(refs.usable)
        var intra: [[UInt8]] = [[0, 0, 1, 38, 1] + bits([(1, 1), (0, 1), (1, 1), (3, 3)])]
        #expect(refs.process(&intra, number: 1))
        // P picture 3 references missing picture 2, with picture 1 listed as an older candidate.
        var picture: [[UInt8]] = [[0, 0, 1, 2, 1] + bits([(1, 1), (1, 1), (2, 3), (3, 4),
                                                                        (0, 1), (3, 3), (1, 1),
                                                                        (1, 1), (1, 1), (1, 1), (0, 1)])]
        let original = picture
        #expect(refs.process(&picture, number: 3))
        #expect(refs.rewritten == 1)
        #expect(picture != original)
        #expect(!refs.process(&picture, number: 4))
        #expect(refs.dropped == 1)
    }
    @Test func hevcFirstSliceTypes() {
        #expect(PSNAL.sliceType([0, 0, 0, 1, 2, 1, 0xD8], hevc: true) == 2)
        #expect(PSNAL.sliceType([0, 0, 0, 1, 2, 1, 0xD0], hevc: true) == 1)
        #expect(PSNAL.sliceType([0, 0, 0, 1, 2, 1, 0x58], hevc: true) == nil)
        #expect(PSNAL.sliceType([0, 0, 0, 1, 2, 1, 0xC6], hevc: true, extraBits: 2) == 2)
        #expect(PSNAL.sliceType([], hevc: true) == nil)
    }
    @Test func emulationPrevention() {
        #expect(PSNAL.rbsp([0x41, 0, 0, 3, 1, 0, 0, 3, 2], from: 1) == [0, 0, 1, 0, 0, 2])
        let data: [UInt8] = [0, 0, 0, 0, 1, 0, 0, 2, 0, 0, 3, 4]
        let escaped = PSHEVCReferences.escape(data)
        #expect(PSHEVCReferences.unescape(escaped, from: 0, to: escaped.count) == data)
    }
    /// The header read of every frame unescapes only the start of the picture, and still yields its first 64 bytes when every
    /// third byte is an emulation-prevention byte.
    @Test func rbspOfALongPictureWithDenseEscapes() {
        let nal: [UInt8] = [0, 0, 1, 0x26, 1] + (0..<200).flatMap { _ in [0, 0, 3] as [UInt8] }
        let rbsp = PSNAL.rbsp(nal, from: 5)
        #expect(rbsp.count == 64)
        #expect(rbsp == Array(PSHEVCReferences.unescape(nal, from: 5, to: nal.count).prefix(64)))
    }
    @Test func splitAtStartCodes() {
        // A 4-byte start code is kept whole; a unit too short to hold its header is dropped
        #expect(PSNAL.split([0, 0, 0, 1, 0x40, 1, 0, 0, 1, 0x42, 0, 0, 1]) == [[0, 0, 0, 1, 0x40, 1], [0, 0, 1, 0x42]])
        #expect(PSNAL.split([0, 0, 1, 0, 0, 1, 0x26]) == [[0, 0, 1, 0x26]])
        #expect(PSNAL.split([0, 0, 1, 0, 0, 0, 1, 0x26]) == [[0, 0, 0, 1, 0x26]])
        #expect(PSNAL.split([7, 1, 0, 1, 0, 0]) == [[7, 1, 0, 1, 0, 0]])
        #expect(PSNAL.split([0, 1]) == [[0, 1]])
        #expect(PSNAL.split([]) == [])
    }
    /// The start codes found are those of a byte-by-byte scan, in data full of zeros and ones where codes touch and overlap.
    @Test func splitMatchesAByteScan() {
        func byteScan(_ data: [UInt8]) -> [[UInt8]] {
            var starts: [Int] = []; var i = 0
            while i + 3 <= data.count {
                if data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 1 { starts.append(i > 0 && data[i - 1] == 0 ? i - 1 : i); i += 3 } else { i += 1 }
            }
            if starts.isEmpty { return data.isEmpty ? [] : [data] }
            return starts.enumerated().compactMap { n, start in
                let nal = Array(data[start..<(n + 1 < starts.count ? starts[n + 1] : data.count)])
                return nal.count > PSNAL.payloadOffset(nal) ? nal : nil
            }
        }
        var seed: UInt32 = 0x2026_1205
        for length in 0..<400 {
            let data = (0..<length).map { _ -> UInt8 in
                seed = seed &* 1_664_525 &+ 1_013_904_223
                return [0, 0, 0, 1, 2][Int(seed >> 24) % 5]
            }
            #expect(PSNAL.split(data) == byteScan(data))
        }
    }
    private func unit(_ data: [UInt8], size: Int) -> [UInt8] {
        let padding = size - data.count - 2
        return [UInt8(padding >> 8), UInt8(padding & 255)] + data + Array(repeating: 0, count: padding)
    }
    @Test func frameAndLoss() {
        var a = PSVideoAssembler(hevc: false, fecDecoder: { _, _, _ in false })
        let bytes: [UInt8] = [0, 0, 1, 0x65, 0x88]
        let output = a.add(.init(frameIndex: 7, unitIndex: 0, unitsInFrame: 1, fecUnits: 0, payload: Array(unit(bytes, size: 12).prefix(7))), receiveTimeUs: 123)
        guard case let .frame(frame) = output.first else { Issue.record("Missing frame"); return }
        #expect(frame.data == bytes); #expect(frame.isIDRFrame); #expect(frame.receiveTimeUs == 123)
        #expect(!a.needsKeyframe)
        _ = a.add(.init(frameIndex: 10, unitIndex: 0, unitsInFrame: 1, fecUnits: 0, payload: unit([5], size: 4)))
        let loss = a.takeLoss(); #expect(loss?.0 == 8); #expect(loss?.1 == 9); #expect(a.takeLoss() == nil)
        #expect(a.needsKeyframe)
    }
    /// Late by more than a frame, as on a mesh Wi-Fi: not a loss of 65,534 frames, and not a picture shown a second time.
    @Test(arguments: [10, 65534]) func aUnitOfAnOlderFrameIsDroppedWithoutALoss(first: Int) {
        var a = PSVideoAssembler(hevc: false, fecDecoder: { _, _, _ in false })
        func part(_ n: Int, _ unit: Int = 0, of total: Int = 1, fec: Int = 0, payload: [UInt8]) -> PSVideoAssembler.Unit {
            .init(frameIndex: (first + n) & 0xFFFF, unitIndex: unit, unitsInFrame: total, fecUnits: fec, payload: payload)
        }
        for n in 0...2 { _ = a.add(part(n, payload: [0, 0, 42])) }
        #expect(a.add(part(1, payload: [0, 0, 42])).isEmpty)
        #expect(a.add(part(3, 0, of: 3, fec: 1, payload: [0, 0, 11, 12])).isEmpty)
        #expect(a.add(part(1, 1, of: 3, fec: 1, payload: [0, 0, 21, 22])).isEmpty)
        guard case .frame(let frame)? = a.add(part(3, 1, of: 3, fec: 1, payload: [0, 0, 21, 22])).first else { Issue.record("Missing frame"); return }
        #expect(frame.frameNumber == (first + 3) & 0xFFFF)
        #expect(frame.data == [11, 12, 21, 22])
        #expect(a.takeLoss() == nil)
        #expect(a.takeStatistics().visible == 0)
    }
    @Test func aFrameThatCameInPartIsCountedAsLostOnce() {
        var a = PSVideoAssembler(hevc: false, fecDecoder: { _, _, _ in false })
        _ = a.add(.init(frameIndex: 1, unitIndex: 0, unitsInFrame: 1, fecUnits: 0, payload: [0, 0, 42]))
        // Three of its four never come, and a whole frame after it
        _ = a.add(.init(frameIndex: 2, unitIndex: 0, unitsInFrame: 4, fecUnits: 1, payload: [0, 0, 42]))
        let results = a.add(.init(frameIndex: 4, unitIndex: 0, unitsInFrame: 1, fecUnits: 0, payload: [0, 0, 42]))
        #expect(results.first == .lost(from: 2, to: 2))
        #expect(results.count == 2)
        let loss = a.takeLoss()
        #expect(loss?.0 == 2 && loss?.1 == 3, "all since the last whole frame")
        #expect(a.neverCame == 1, "only the third one never came at all")
        #expect(a.takeStatistics().visible == 3 + 1, "the console lowers its bitrate by this figure")
    }
    @Test func fecRecoveryHook() {
        let contents: [[UInt8]] = [[0, 0, 0, 1, 0x40], [1, 2, 3, 4, 5, 6, 7], [9]]
        let source = contents.map { unit($0, size: 12) }
        var a = PSVideoAssembler(hevc: true, fecDecoder: { units, sources, parity in
            #expect(sources == 3); #expect(parity == 2)
            units[1] = source[1]; return true
        })
        _ = a.add(.init(frameIndex: 7, unitIndex: 0, unitsInFrame: 5, fecUnits: 2, payload: Array(source[0].prefix(7))))
        _ = a.add(.init(frameIndex: 7, unitIndex: 2, unitsInFrame: 5, fecUnits: 2, payload: Array(source[2].prefix(3))))
        let output = a.add(.init(frameIndex: 7, unitIndex: 3, unitsInFrame: 5, fecUnits: 2, payload: Array(repeating: 0, count: 12)))
        guard case let .frame(frame) = output.first else { Issue.record("Missing recovered frame"); return }
        #expect(frame.recovered); #expect(frame.data == contents.flatMap { $0 })
    }
    @Test func lostFrameAndMalformedHeaders() {
        var a = PSVideoAssembler(hevc: false, fecDecoder: { _, _, _ in false })
        _ = a.add(.init(frameIndex: 1, unitIndex: 0, unitsInFrame: 2, fecUnits: 0, payload: unit([1], size: 4)))
        let output = a.add(.init(frameIndex: 2, unitIndex: 0, unitsInFrame: 1, fecUnits: 0, payload: [0]))
        #expect(output == [.lost(from: 1, to: 1), .lost(from: 2, to: 2)])
        var refs = PSHEVCReferences()
        refs.parameterSet([], type: 33); #expect(!refs.usable)
        var slices: [[UInt8]] = [[0, 0, 1, 2, 1]]
        #expect(refs.process(&slices, number: 1))
    }
}

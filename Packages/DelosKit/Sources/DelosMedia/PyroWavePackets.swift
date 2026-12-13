/// The CPU side of PyroWave's decoder (`Decoder::Impl` of `pyrowave_decoder.cpp` in DELOS for Android, MIT, Hans-Kristian
/// Arntzen): takes runs of records, keeps each block's payload words in one array and its offset in a table indexed by
/// block index, and says when a frame has enough of its blocks to be decoded. ``PyroWaveDecoder`` uploads both arrays.
struct PyroWavePackets: Sendable {
    /// The sequence counter wraps at 8 frames.
    static let sequenceCountMask: UInt32 = 0x7
    static let missing = UInt32.max

    let layout: PyroWaveLayout
    /// The payload's word offset of every block, ``missing`` for a block that did not come (`dequant_offset_buffer_cpu`).
    private(set) var offsets: [UInt32]
    /// The received blocks' records, whole and in arrival order (`payload_data_cpu`).
    private(set) var payload: [UInt32] = []
    private(set) var decodedBlocks = 0
    private var totalBlocksInSequence = 0
    private var lastSequence = UInt32.max
    private var decodedFrameForCurrentSequence = false

    init(layout: PyroWaveLayout) {
        self.layout = layout
        offsets = Array(repeating: Self.missing, count: layout.blockCount)
        payload.reserveCapacity(1024 * 1024)
        clear()
    }

    mutating func clear() {
        for i in offsets.indices { offsets[i] = Self.missing }
        decodedBlocks = 0
        lastSequence = .max
        decodedFrameForCurrentSequence = false
        totalBlocksInSequence = layout.blockCount
        payload.removeAll(keepingCapacity: true)
    }

    /// One run of whole records (`push_packet`); false for a malformed one.
    mutating func push(_ data: UnsafeRawBufferPointer) -> Bool {
        var position = 0
        var size = data.count
        while size >= 8 {
            let word0 = PyroWaveFraming.readU32(data, position)
            let word1 = PyroWaveFraming.readU32(data, position + 4)
            let sequence = (word0 >> 28) & Self.sequenceCountMask
            if word0 & 0x8000_0000 != 0 {
                // BitstreamSequenceHeader
                let chroma444 = (word1 >> 26) & 1 != 0
                guard chroma444 == layout.chroma444 else { return false }
                let diff = (sequence &- lastSequence) & Self.sequenceCountMask
                if lastSequence != .max, diff > Self.sequenceCountMask / 2 { return true }
                if lastSequence == .max || diff != 0 {
                    clear()
                    lastSequence = sequence
                }
                guard (word1 >> 24) & 0x3 == 0 else { return false }  // BITSTREAM_EXTENDED_CODE_START_OF_FRAME only
                guard Int(word0 & 0x3FFF) + 1 == layout.width, Int((word0 >> 14) & 0x3FFF) + 1 == layout.height else { return false }
                totalBlocksInSequence = Int(word1 & 0xFF_FFFF)
                position += 8
                size -= 8
                continue
            }

            // BitstreamHeader. A block is at least its own header: a duplicate block with zero payload words would
            // otherwise never advance (found by Punktfunk's security review).
            let payloadWords = Int((word0 >> 16) & 0xFFF)
            guard payloadWords >= 2 else { return false }
            let packetSize = payloadWords * 4
            guard packetSize <= size else { return false }

            let restart: Bool
            if lastSequence == .max {
                restart = true
            } else {
                let diff = (sequence &- lastSequence) & Self.sequenceCountMask
                if diff > Self.sequenceCountMask / 2 { return true }
                restart = diff != 0
            }
            if restart {
                clear()
                lastSequence = sequence
            }

            let blockIndex = Int(word1 >> 8)
            guard blockIndex < layout.blockCount else { return false }
            // decode_packet: the first copy of a block counts; a duplicate is skipped
            if offsets[blockIndex] == Self.missing {
                decodedBlocks += 1
                offsets[blockIndex] = UInt32(payload.count)
                for word in 0..<payloadWords {
                    payload.append(PyroWaveFraming.readU32(data, position + 4 * word))
                }
            }
            position += packetSize
            size -= packetSize
        }
        // Did not consume the packet completely
        return size == 0
    }

    /// Whether the bands up to [bands] (the coarsest LL first, then the high bands of the coarsest levels) all arrived
    /// (`has_pristine_bands` without an active block mask).
    func hasPristineBands(_ bands: Int) -> Bool {
        let levels = PyroWaveLayout.decompositionLevels
        func complete(_ info: PyroWaveLayout.BlockInfo) -> Bool {
            !(info.offset..<(info.offset + info.count)).contains { offsets[$0] == Self.missing }
        }
        for band in 0..<bands {
            for component in layout.blockMeta {
                if band == 0 {
                    guard complete(component[levels - 1][0]) else { return false }
                } else {
                    // With the LH, HL and HH bands the higher-resolution LL band can be generated
                    for high in 1..<PyroWaveLayout.bandsPerLevel where !complete(component[levels - band][high]) { return false }
                }
            }
        }
        return true
    }

    /// Whether the frame can be decoded now (`decode_is_ready`): all its announced blocks are there, or with
    /// [allowPartialFrame] at least its two coarsest bands and more than 90 % of its blocks. At least some LL bands must
    /// be received properly, otherwise the picture has extreme artifacts.
    func isReady(allowPartialFrame: Bool, pristineBands: Int = 2, receivedRatio: Float = 0.9) -> Bool {
        guard !decodedFrameForCurrentSequence, lastSequence != .max else { return false }
        if decodedBlocks < totalBlocksInSequence {
            guard allowPartialFrame, hasPristineBands(pristineBands),
                  Float(decodedBlocks) > Float(totalBlocksInSequence) * receivedRatio else { return false }
        }
        return true
    }

    /// The frame went to the GPU: it is not decoded again.
    mutating func markDecoded() { decodedFrameForCurrentSequence = true }
}

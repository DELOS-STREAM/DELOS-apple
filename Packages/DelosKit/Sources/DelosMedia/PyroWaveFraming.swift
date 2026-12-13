/// Parses one PyroWave frame as the core delivers it into the runs of whole records the decoder takes
/// (``PyroWavePackets/push(_:)``). A port of `pyrowaveframing.cpp` of DELOS for Android (from Nonary/moonlight-qt
/// `app/streaming/video/pyrowave`, GPL-3.0, the official Vibepollo client), without its optional LZ4 detail compression,
/// which neither DELOS client negotiates. Supports both framings of Vibepollo's `docs/pyrowave-protocol.md`:
///
/// - Record framing: a sequence header, block records and padding records (0xFFFFFFFF, N, N zero words), concatenated.
/// - Length-prefixed framing: `[u32 count] { [u32 size] [packet] } * count`.
///
/// Everything that reaches the decoder is validated here first: a block record shorter than its header, a record running
/// past the frame, a sequence header for another size or chroma mode, or an out-of-range block index rejects the whole
/// frame. Frames are independent, so the next frame simply replaces it.
///
/// A record-framed frame may arrive with packets missing (zero-filled by the core). Records that lost any byte are
/// skipped. When a record header itself was lost, parsing resumes at the next received packet that the host flagged as
/// starting with a record. Without flags, it resumes at the next received packet once the finer levels' oversized records
/// (larger than a packet, sent before their other records) are behind, since the host packs every other record without
/// crossing a packet boundary. The frame is then marked partial.
///
/// A partial frame is only worth decoding if every block of the coarsest wavelet level arrived. The host sends those
/// blocks (block indices below ``PyroWaveLayout/coarseBlockCount``) first, right after the sequence header, protects the
/// packets holding them with parity, and announces how many packets that is in the frame header. Hosts that do not
/// announce it still send them first, so they are known to be intact when no loss precedes the first finer block.
enum PyroWaveFraming {
    enum Framing: Sendable, Equatable {
        case records
        case lengthPrefixed
    }

    /// A byte range of the input that holds whole records and no padding.
    struct Span: Sendable, Equatable {
        var offset: Int
        var size: Int
    }

    /// The part of the frame one RTP packet carried, whether that packet was lost (its bytes are then zero-filled and
    /// meaningless), and whether the host flagged it as starting with a record.
    struct Segment: Sendable, Equatable {
        var offset: Int
        var size: Int
        var lost: Bool
        var recordStart = false
    }

    struct Frame: Sendable, Equatable {
        var framing = Framing.records
        var spans: [Span] = []
        /// Block records passed on (sequence headers and padding not counted).
        var blockRecords = 0
        /// `total_blocks` of the sequence header, 0 when there was none.
        var announcedBlocks = 0
        var sequenceHeaderSeen = false
        var paddingBytes = 0
        /// Some records were lost with their packets.
        var partial = false
        /// Every coarsest-level block that was sent arrived (always true when not partial).
        var coarseLevelIntact = true
    }

    struct ParseError: Error, Equatable, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    static let paddingMagic: UInt32 = 0xFFFF_FFFF
    private static let headerBytes = 8
    private static let headerWords: UInt32 = 2

    /// [segments] must tile the frame in order, or be empty for a frame that arrived whole and whose packet boundaries are
    /// unknown. [criticalPackets] is the number of leading packets the host announced as holding the coarsest level, or 0.
    /// [frame] keeps its span storage from call to call.
    static func parse(
        _ data: UnsafeRawBufferPointer, segments: [Segment] = [], criticalPackets: Int = 0, layout: PyroWaveLayout,
        into frame: inout Frame
    ) throws(ParseError) {
        var spans = frame.spans
        spans.removeAll(keepingCapacity: true)
        frame = Frame()
        frame.spans = spans
        let size = data.count
        guard size >= headerBytes, size % 4 == 0 else { throw ParseError("frame is empty or not word aligned") }

        var tiled = 0
        for segment in segments {
            guard segment.offset == tiled, segment.size > 0 else { throw ParseError("packet map does not tile the frame") }
            tiled += segment.size
        }
        guard segments.isEmpty || tiled == size else { throw ParseError("packet map does not tile the frame") }

        var packets = SegmentMap(segments)
        // The first packet carries the sequence header; without it nothing decodes
        guard !packets.lost(0, headerBytes) else { throw ParseError("the frame's first packet was lost") }

        let firstWord = readU32(data, 0)
        // A record-framed frame starts with a sequence header (extended bit set, which a padding record also has); a
        // packet count never sets bit 31.
        if firstWord & 0x8000_0000 != 0 {
            frame.framing = .records
            // With the count announced, the coarsest level is intact exactly when its packets are; parity has usually
            // repaired them already.
            let coarseLevelKnown = criticalPackets != 0 && !segments.isEmpty
            if coarseLevelKnown {
                frame.coarseLevelIntact = !segments.prefix(criticalPackets).contains { $0.lost }
            }
            try walkRecordFrame(data, packets: packets, coarseLevelKnown: coarseLevelKnown, layout: layout, frame: &frame)
        } else {
            frame.framing = .lengthPrefixed
            // Packet lengths cannot be recovered once one is lost
            guard !packets.anyLost else { throw ParseError("packet loss in a length-prefixed frame") }
            let count = Int(firstWord)
            guard count != 0, count <= (size - 4) / 8 else { throw ParseError("invalid packet count \(count)") }
            var pos = 4
            for _ in 0..<count {
                guard size - pos >= 4 else { throw ParseError("packet length runs past the end of the frame") }
                let packetSize = Int(readU32(data, pos))
                pos += 4
                guard packetSize != 0, packetSize % 4 == 0, packetSize <= size - pos else {
                    throw ParseError("invalid packet length \(packetSize)")
                }
                try walkPacket(data, base: pos, size: packetSize, layout: layout, frame: &frame)
                pos += packetSize
            }
            guard pos == size else { throw ParseError("bytes after the last packet") }
        }

        guard frame.sequenceHeaderSeen else { throw ParseError("frame has no sequence header") }
        // A partial frame is decoded if the decoder finds enough of it intact
        if !frame.partial, frame.blockRecords != frame.announcedBlocks {
            throw ParseError("frame carries \(frame.blockRecords) of \(frame.announcedBlocks) announced blocks")
        }
    }

    static func readU32(_ data: UnsafeRawBufferPointer, _ offset: Int) -> UInt32 {
        UInt32(littleEndian: data.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
    }

    /// The frame's packets, looked up by byte offset. Without segments, the frame is one received packet of unknown
    /// boundaries.
    private struct SegmentMap {
        let segments: [Segment]
        let anyLost: Bool
        /// Record traversal moves forward, often looking up the same packet several times: the lookup advances from the
        /// last packet found rather than searching the whole map for each record.
        private var index = 0

        init(_ segments: [Segment]) {
            self.segments = segments
            anyLost = segments.contains { $0.lost }
        }

        /// Whether any byte of [start, end) was lost.
        mutating func lost(_ start: Int, _ end: Int) -> Bool {
            // Most frames are intact: no packet lookup for every record then
            guard anyLost else { return false }
            var i = indexOf(start)
            while i < segments.count, segments[i].offset < end {
                if segments[i].lost { return true }
                i += 1
            }
            return false
        }

        /// Whether [start, end) came in a single packet.
        mutating func withinOnePacket(_ start: Int, _ end: Int) -> Bool {
            let i = indexOf(start)
            return i < segments.count && end <= segments[i].offset + segments[i].size
        }

        /// Frame bytes a full RTP packet carries: the first packet is full whenever another follows, and also carries the
        /// 8-byte frame header. `Int.max` when unknown (a single packet, or no packet map).
        var payloadSize: Int { segments.count >= 2 ? segments[0].size + 8 : .max }

        /// Whether the host flags the packets that start with a record (it always flags the first, which starts with the
        /// sequence header).
        var recordStartsFlagged: Bool { segments.first?.recordStart ?? false }

        /// The start of the first received packet after [pos] (flagged as starting with a record when [flagRequired]),
        /// or `Int.max`.
        mutating func nextReceivedStart(_ pos: Int, flagRequired: Bool) -> Int {
            var i = indexOf(pos) + 1
            while i < segments.count {
                if !segments[i].lost, segments[i].recordStart || !flagRequired { return segments[i].offset }
                i += 1
            }
            return .max
        }

        /// The index of the segment holding [pos] (segments tile the frame).
        private mutating func indexOf(_ pos: Int) -> Int {
            guard !segments.isEmpty else { return 0 }
            if pos >= segments[index].offset {
                while index + 1 < segments.count, segments[index + 1].offset <= pos { index += 1 }
                return index
            }
            // upper_bound: the first segment that starts after pos
            var low = 0, high = segments.count
            while low < high {
                let mid = (low + high) / 2
                if pos < segments[mid].offset { high = mid } else { low = mid + 1 }
            }
            guard low > 0 else { return segments.count }
            index = low - 1
            return index
        }
    }

    private static func checkSequenceHeader(
        _ word0: UInt32, _ word1: UInt32, layout: PyroWaveLayout, frame: inout Frame
    ) throws(ParseError) {
        let width = Int(word0 & 0x3FFF) + 1
        let height = Int((word0 >> 14) & 0x3FFF) + 1
        let totalBlocks = Int(word1 & 0xFF_FFFF)
        let code = (word1 >> 24) & 0x3
        let chroma444 = (word1 >> 26) & 0x1 != 0

        // Code 1 is the Solarflare "keep previous coefficients" frame, which upstream PyroWave cannot decode
        guard code == 0 else { throw ParseError("unsupported sequence header code \(code)") }
        guard width == layout.width, height == layout.height else {
            throw ParseError("sequence header size \(width)x\(height) differs from the stream")
        }
        guard chroma444 == layout.chroma444 else { throw ParseError("sequence header chroma subsampling differs from the stream") }
        guard totalBlocks <= layout.blockCount else {
            throw ParseError("sequence header announces more blocks than the frame can hold")
        }
        frame.sequenceHeaderSeen = true
        frame.announcedBlocks = totalBlocks
    }

    /// Walks a record-framed frame, skipping records that lost bytes with their packets. The host sends the sequence
    /// header, the coarsest wavelet level, then the finer levels: first their oversized records (too large to share a
    /// packet with a padding record), then the rest packed so that none crosses a packet boundary. Once a finer record of
    /// ordinary size shows the oversized ones are behind, a lost record header is recovered from at the next received
    /// packet. Before that, and for hosts that let ordinary records straddle packets, the rest of the frame is lost.
    private static func walkRecordFrame(
        _ data: UnsafeRawBufferPointer, packets: SegmentMap, coarseLevelKnown: Bool, layout: PyroWaveLayout, frame: inout Frame
    ) throws(ParseError) {
        var segments = packets
        let size = data.count
        let coarseBlocks = layout.coarseBlockCount
        let payloadSize = segments.payloadSize
        let flagged = segments.recordStartsFlagged
        var pos = 0
        var spanStart = 0
        var sequence: UInt32 = 0
        // Every later packet starts with a record
        var aligned = false
        // Every coarsest-level block has been passed
        var pastCoarseLevel = false

        func skip(to next: Int, _ frame: inout Frame) {
            if pos > spanStart { frame.spans.append(Span(offset: spanStart, size: pos - spanStart)) }
            pos = next
            spanStart = next
        }

        func noteLoss(_ frame: inout Frame) {
            frame.partial = true
            if !pastCoarseLevel, !coarseLevelKnown { frame.coarseLevelIntact = false }
        }

        while pos < size {
            if segments.lost(pos, min(pos + headerBytes, size)) {
                noteLoss(&frame)
                skip(to: flagged || aligned ? min(segments.nextReceivedStart(pos, flagRequired: flagged), size) : size, &frame)
                continue
            }
            guard size - pos >= headerBytes else { throw ParseError("trailing bytes shorter than a record header") }

            let word0 = readU32(data, pos)
            let word1 = readU32(data, pos + 4)

            if word0 == paddingMagic {
                let padBytes = headerBytes + Int(word1) * 4
                guard padBytes <= size - pos else { throw ParseError("padding record runs past the end of the frame") }
                frame.paddingBytes += padBytes
                skip(to: pos + padBytes, &frame)
                continue
            }

            if word0 & 0x8000_0000 != 0 {
                guard !frame.sequenceHeaderSeen else { throw ParseError("second sequence header") }
                try checkSequenceHeader(word0, word1, layout: layout, frame: &frame)
                sequence = (word0 >> 28) & 0x7
                pos += headerBytes
                continue
            }

            // BitstreamHeader
            let payloadWords = (word0 >> 16) & 0xFFF
            let blockIndex = Int(word1 >> 8)

            guard frame.sequenceHeaderSeen else { throw ParseError("block record before the sequence header") }
            guard (word0 >> 28) & 0x7 == sequence else { throw ParseError("block record from another frame") }
            guard payloadWords >= headerWords else { throw ParseError("block record shorter than its header") }
            guard Int(payloadWords) * 4 <= size - pos else { throw ParseError("block record runs past the end of the frame") }
            guard blockIndex < layout.blockCount else { throw ParseError("block index \(blockIndex) is out of range") }

            // The whole coarsest level precedes the first finer block
            if blockIndex >= coarseBlocks { pastCoarseLevel = true }

            let end = pos + Int(payloadWords) * 4
            if segments.lost(pos, end) {
                // Only a record that spans packets can lose its payload but not its header
                noteLoss(&frame)
                aligned = false
                skip(to: end, &frame)
                continue
            }

            // Only the finer level's ordinary records are packed so that none crosses a packet boundary; its oversized
            // ones come first.
            let ordinary = end - pos + headerBytes <= payloadSize
            aligned = segments.anyLost && ordinary && blockIndex >= coarseBlocks && segments.withinOnePacket(pos, end)
            frame.blockRecords += 1
            pos = end
        }

        skip(to: pos, &frame)
    }

    /// Walks one length-prefixed packet, which never contains padding.
    private static func walkPacket(
        _ data: UnsafeRawBufferPointer, base: Int, size: Int, layout: PyroWaveLayout, frame: inout Frame
    ) throws(ParseError) {
        var pos = 0
        while pos < size {
            guard size - pos >= headerBytes else { throw ParseError("trailing bytes shorter than a record header") }
            let word0 = readU32(data, base + pos)
            let word1 = readU32(data, base + pos + 4)
            guard word0 != paddingMagic else { throw ParseError("padding record inside a length-prefixed packet") }
            if word0 & 0x8000_0000 != 0 {
                try checkSequenceHeader(word0, word1, layout: layout, frame: &frame)
                pos += headerBytes
                continue
            }
            // BitstreamHeader
            let payloadWords = (word0 >> 16) & 0xFFF
            let blockIndex = Int(word1 >> 8)
            guard payloadWords >= headerWords else { throw ParseError("block record shorter than its header") }
            guard Int(payloadWords) * 4 <= size - pos else { throw ParseError("block record runs past the end of the frame") }
            guard blockIndex < layout.blockCount else { throw ParseError("block index \(blockIndex) is out of range") }
            frame.blockRecords += 1
            pos += Int(payloadWords) * 4
        }
        if size != 0 { frame.spans.append(Span(offset: base, size: size)) }
    }
}

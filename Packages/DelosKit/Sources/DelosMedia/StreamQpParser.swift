/// Reads each picture's base quantiser and type from the stream's own bitstream, ported 1:1 from DELOS for Android's
/// `StreamQpParser.java` (#116, "Stream QP" in docs/PEARL.md): H.264 and HEVC from the picture parameter set's initial QP
/// plus the first slice's `slice_qp_delta`, AV1 from the frame header's `base_q_idx`. These are plain Exp-Golomb and
/// fixed-length fields before the arithmetic-coded data, so no decoder is involved.
///
/// One parser per stream, fed every decode unit in order on the receive thread (``parse(_:)``). It keeps the parameter
/// sets (and for AV1 the sequence header and the reference slots) it needs, in arrays made once per parameter set id:
/// parsing a picture allocates nothing. Unknown or malformed syntax gives ``unknown``, never a trap; the parser recovers
/// with the next parameter sets or key frame.
/// Unchecked: ``StreamQp`` keeps its parser inside its lock, the only place it is used.
final class StreamQpParser: @unchecked Sendable {
    static let noPicture = Int.min
    static let unknown = Int.min + 1
    static let typeIntra = 1, typeInter = 2

    /// The picture's QP (H.264/HEVC slice QP, AV1 base_q_idx) of a ``parse(_:)`` result.
    static func qp(_ result: Int) -> Int { Int(Int16(truncatingIfNeeded: result)) }
    /// ``typeIntra`` or ``typeInter`` of a ``parse(_:)`` result.
    static func type(_ result: Int) -> Int { (result >> 16) & 3 }

    private static func result(_ qp: Int, intra: Bool) -> Int { (qp & 0xFFFF) | ((intra ? typeIntra : typeInter) << 16) }

    private let codec: VideoCodec
    private var bits = Bits()

    init(codec: VideoCodec) {
        self.codec = codec
    }

    /// Reads the decode unit: Annex B NAL units for H.264 and HEVC, OBUs of one temporal unit for AV1. Returns the
    /// picture's ``qp(_:)``/``type(_:)`` result, ``noPicture`` or ``unknown``.
    func parse(_ data: UnsafeRawBufferPointer) -> Int {
        switch codec {
        case .h264, .hevc: return parseAnnexB(data)
        case .av1: return parseAv1(data)
        }
    }

    // MARK: H.264 and HEVC

    private func parseAnnexB(_ data: UnsafeRawBufferPointer) -> Int {
        var result = Self.noPicture
        var at = Self.nextNal(data, from: 0)
        while at >= 0 {
            // Each NAL's header is read up to the unit's end, not its own: finding where a NAL ends would scan the whole
            // picture, and a well-formed header never reaches its NAL's end. Only the NALs before the first slice are scanned
            let r = codec == .hevc ? hevcNal(data, at) : h264Nal(data, at)
            if r == Self.unknown { result = Self.unknown } else if r != Self.noPicture { return r }
            at = Self.nextNal(data, from: at)
        }
        return result
    }

    /// The index after the next 00 00 01 start code at or after `from`, or -1.
    private static func nextNal(_ data: UnsafeRawBufferPointer, from: Int) -> Int {
        var i = from + 2
        while i < data.count {
            if data[i] == 1 && data[i - 1] == 0 && data[i - 2] == 0 { return i + 1 }
            i += 1
        }
        return -1
    }

    // MARK: H.264 (ITU-T H.264 7.3.2.1, 7.3.2.2, 7.3.3)

    private static let h264Sps = 32, h264Pps = 256
    private var avcSpsValid = [Bool](repeating: false, count: h264Sps)
    private var avcChromaArrayType = [Int](repeating: 0, count: h264Sps), avcLog2MaxFrameNum = [Int](repeating: 0, count: h264Sps)
    private var avcPocType = [Int](repeating: 0, count: h264Sps), avcLog2MaxPocLsb = [Int](repeating: 0, count: h264Sps)
    private var avcSeparateColourPlane = [Bool](repeating: false, count: h264Sps)
    private var avcDeltaPocAlwaysZero = [Bool](repeating: false, count: h264Sps), avcFrameMbsOnly = [Bool](repeating: false, count: h264Sps)
    private var avcPpsValid = [Bool](repeating: false, count: h264Pps), avcCabac = [Bool](repeating: false, count: h264Pps)
    private var avcBottomFieldPoc = [Bool](repeating: false, count: h264Pps), avcWeightedPred = [Bool](repeating: false, count: h264Pps)
    private var avcRedundantPicCnt = [Bool](repeating: false, count: h264Pps)
    private var avcPpsSps = [Int](repeating: 0, count: h264Pps), avcRefL0Default = [Int](repeating: 0, count: h264Pps)
    private var avcRefL1Default = [Int](repeating: 0, count: h264Pps), avcWeightedBipred = [Int](repeating: 0, count: h264Pps)
    private var avcInitQp = [Int](repeating: 0, count: h264Pps)

    private func h264Nal(_ data: UnsafeRawBufferPointer, _ start: Int) -> Int {
        if start >= data.count { return Self.noPicture }
        let header = Int(data[start])
        let type = header & 31
        bits.reset(data, start + 1, emulationPrevention: true)
        switch type {
        case 7: avcSps(); return Self.noPicture
        case 8: avcPps(); return Self.noPicture
        case 1, 5: return avcSlice(idr: type == 5, nalRefIdc: (header >> 5) & 3)
        default: return Self.noPicture
        }
    }

    private func avcSps() {
        let profile = bits.u(8)
        bits.skip(16) // constraint flags, reserved, level_idc
        let id = bits.ue()
        guard id >= 0, id < Self.h264Sps else { return }
        avcSpsValid[id] = false
        var chromaFormat = 1
        var separate = false
        if [100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135].contains(profile) {
            chromaFormat = bits.ue()
            if chromaFormat == 3 { separate = bits.u(1) == 1 }
            _ = bits.ue() // bit_depth_luma_minus8
            _ = bits.ue() // bit_depth_chroma_minus8
            bits.skip(1) // qpprime_y_zero_transform_bypass_flag
            if bits.u(1) == 1 { // seq_scaling_matrix_present_flag
                let lists = chromaFormat != 3 ? 8 : 12
                for i in 0..<lists where bits.u(1) == 1 { skipAvcScalingList(i < 6 ? 16 : 64) }
            }
        }
        let log2MaxFrameNum = bits.ue() + 4
        let pocType = bits.ue()
        var log2MaxPocLsb = 0
        var alwaysZero = false
        if pocType == 0 {
            log2MaxPocLsb = bits.ue() + 4
        } else if pocType == 1 {
            alwaysZero = bits.u(1) == 1
            _ = bits.se() // offset_for_non_ref_pic
            _ = bits.se() // offset_for_top_to_bottom_field
            let cycle = bits.ue()
            guard cycle >= 0, cycle <= 255 else { return }
            for _ in 0..<cycle { _ = bits.se() }
        } else if pocType != 2 {
            return
        }
        _ = bits.ue() // max_num_ref_frames
        bits.skip(1) // gaps_in_frame_num_value_allowed_flag
        _ = bits.ue() // pic_width_in_mbs_minus1
        _ = bits.ue() // pic_height_in_map_units_minus1
        let frameMbsOnly = bits.u(1) == 1
        guard !bits.failed, chromaFormat >= 0, chromaFormat <= 3, log2MaxFrameNum <= 16, log2MaxPocLsb <= 16 else { return }
        avcChromaArrayType[id] = separate ? 0 : chromaFormat
        avcSeparateColourPlane[id] = separate
        avcLog2MaxFrameNum[id] = log2MaxFrameNum
        avcPocType[id] = pocType
        avcLog2MaxPocLsb[id] = log2MaxPocLsb
        avcDeltaPocAlwaysZero[id] = alwaysZero
        avcFrameMbsOnly[id] = frameMbsOnly
        avcSpsValid[id] = true
    }

    private func skipAvcScalingList(_ size: Int) {
        var last = 8, next = 8
        var j = 0
        while j < size && !bits.failed {
            if next != 0 { next = (last + bits.se() + 256) % 256 }
            if next != 0 { last = next }
            j += 1
        }
    }

    private func avcPps() {
        let id = bits.ue()
        guard id >= 0, id < Self.h264Pps else { return }
        avcPpsValid[id] = false
        let sps = bits.ue()
        let cabac = bits.u(1) == 1
        let bottomFieldPoc = bits.u(1) == 1
        // Slice groups (Baseline's FMO) change the map syntax in this set: not read
        guard bits.ue() == 0 else { return }
        let l0 = bits.ue(), l1 = bits.ue()
        let weighted = bits.u(1) == 1
        let bipred = bits.u(2)
        let initQp = 26 + bits.se()
        _ = bits.se() // pic_init_qs_minus26
        _ = bits.se() // chroma_qp_index_offset
        bits.skip(2) // deblocking_filter_control_present_flag, constrained_intra_pred_flag
        let redundant = bits.u(1) == 1
        guard !bits.failed, sps >= 0, sps < Self.h264Sps, (0...31).contains(l0), (0...31).contains(l1) else { return }
        avcPpsSps[id] = sps
        avcCabac[id] = cabac
        avcBottomFieldPoc[id] = bottomFieldPoc
        avcRefL0Default[id] = l0
        avcRefL1Default[id] = l1
        avcWeightedPred[id] = weighted
        avcWeightedBipred[id] = bipred
        avcInitQp[id] = initQp
        avcRedundantPicCnt[id] = redundant
        avcPpsValid[id] = true
    }

    private func avcSlice(idr: Bool, nalRefIdc: Int) -> Int {
        let firstMb = bits.ue()
        if firstMb != 0 { return Self.noPicture } // a later slice of the picture; the first one carries the base QP
        let sliceType = bits.ue()
        let ppsId = bits.ue()
        guard !bits.failed, (0...9).contains(sliceType), ppsId >= 0, ppsId < Self.h264Pps, avcPpsValid[ppsId] else { return Self.unknown }
        let sps = avcPpsSps[ppsId]
        guard avcSpsValid[sps] else { return Self.unknown }
        let kind = sliceType % 5 // 0 P, 1 B, 2 I, 3 SP, 4 SI
        let p = kind == 0 || kind == 3, b = kind == 1
        if avcSeparateColourPlane[sps] { bits.skip(2) }
        bits.skip(avcLog2MaxFrameNum[sps])
        var field = false
        if !avcFrameMbsOnly[sps] {
            field = bits.u(1) == 1
            if field { bits.skip(1) }
        }
        if idr { _ = bits.ue() }
        if avcPocType[sps] == 0 {
            bits.skip(avcLog2MaxPocLsb[sps])
            if avcBottomFieldPoc[ppsId] && !field { _ = bits.se() }
        } else if avcPocType[sps] == 1 && !avcDeltaPocAlwaysZero[sps] {
            _ = bits.se()
            if avcBottomFieldPoc[ppsId] && !field { _ = bits.se() }
        }
        if avcRedundantPicCnt[ppsId] { _ = bits.ue() }
        if b { bits.skip(1) } // direct_spatial_mv_pred_flag
        var l0 = avcRefL0Default[ppsId], l1 = avcRefL1Default[ppsId]
        if p || b {
            if bits.u(1) == 1 {
                l0 = bits.ue()
                if b { l1 = bits.ue() }
                guard (0...31).contains(l0), (0...31).contains(l1) else { return Self.unknown }
            }
        }
        if kind != 2 && kind != 4 {
            guard avcSkipListModification() else { return Self.unknown }
            if b, !avcSkipListModification() { return Self.unknown }
        }
        if (avcWeightedPred[ppsId] && p) || (avcWeightedBipred[ppsId] == 1 && b) {
            let chroma = avcChromaArrayType[sps] != 0
            _ = bits.ue()
            if chroma { _ = bits.ue() }
            avcSkipWeights(l0, chroma: chroma)
            if b { avcSkipWeights(l1, chroma: chroma) }
        }
        if nalRefIdc != 0 {
            if idr {
                bits.skip(2)
            } else if bits.u(1) == 1 {
                var i = 0
                while true {
                    let op = bits.ue()
                    if op == 0 { break }
                    if op < 0 || op > 6 || i > 64 || bits.failed { return Self.unknown }
                    if op == 1 || op == 3 { _ = bits.ue() }
                    if op == 2 { _ = bits.ue() }
                    if op == 3 || op == 6 { _ = bits.ue() }
                    if op == 4 { _ = bits.ue() }
                    i += 1
                }
            }
        }
        if avcCabac[ppsId] && kind != 2 && kind != 4 { _ = bits.ue() } // cabac_init_idc
        let qp = avcInitQp[ppsId] + bits.se()
        guard !bits.failed, (-12...51).contains(qp) else { return Self.unknown }
        return Self.result(qp, intra: idr || kind == 2 || kind == 4)
    }

    private func avcSkipListModification() -> Bool {
        if bits.u(1) == 0 { return true }
        for _ in 0...33 {
            let idc = bits.ue()
            if idc == 3 { return true }
            if idc < 0 || idc > 5 || bits.failed { return false }
            _ = bits.ue()
        }
        return false
    }

    private func avcSkipWeights(_ refsMinus1: Int, chroma: Bool) {
        var i = 0
        while i <= refsMinus1 && !bits.failed {
            if bits.u(1) == 1 { _ = bits.se(); _ = bits.se() }
            if chroma && bits.u(1) == 1 { _ = bits.se(); _ = bits.se(); _ = bits.se(); _ = bits.se() }
            i += 1
        }
    }

    // MARK: HEVC (ITU-T H.265 7.3.2.2, 7.3.2.3, 7.3.6.1, 7.3.7)

    private static let hevcSpsCount = 16, hevcPpsCount = 64, maxRps = 64, maxDeltas = 16

    /// One sequence parameter set's fields the slice header needs, made once per SPS id.
    private final class HevcSps {
        var valid = false, separateColourPlane = false, longTermRefs = false, temporalMvp = false, sao = false
        var chromaArrayType = 0, log2MaxPocLsb = 0, numStRps = 0, numLongTermSps = 0, longTermUsedSps = 0
        /// Short-term reference sets 0..<numStRps, plus the slice's own at index numStRps; entry `set * maxDeltas + i`.
        var numNegative = [Int](repeating: 0, count: maxRps + 1), numPositive = [Int](repeating: 0, count: maxRps + 1)
        var deltaS0 = [Int](repeating: 0, count: (maxRps + 1) * maxDeltas), deltaS1 = [Int](repeating: 0, count: (maxRps + 1) * maxDeltas)
        var usedS0 = [Bool](repeating: false, count: (maxRps + 1) * maxDeltas)
        var usedS1 = [Bool](repeating: false, count: (maxRps + 1) * maxDeltas)
    }

    private var hevcSps = [HevcSps?](repeating: nil, count: hevcSpsCount)
    private var hevcPpsValid = [Bool](repeating: false, count: hevcPpsCount)
    private var hevcOutputFlag = [Bool](repeating: false, count: hevcPpsCount), hevcCabacInit = [Bool](repeating: false, count: hevcPpsCount)
    private var hevcWeightedPred = [Bool](repeating: false, count: hevcPpsCount), hevcWeightedBipred = [Bool](repeating: false, count: hevcPpsCount)
    private var hevcListsModification = [Bool](repeating: false, count: hevcPpsCount)
    private var hevcPpsSps = [Int](repeating: 0, count: hevcPpsCount), hevcExtraBits = [Int](repeating: 0, count: hevcPpsCount)
    private var hevcRefL0Default = [Int](repeating: 0, count: hevcPpsCount), hevcRefL1Default = [Int](repeating: 0, count: hevcPpsCount)
    private var hevcInitQp = [Int](repeating: 0, count: hevcPpsCount)
    // Scratch for an inter-predicted reference set (7.3.7): its flags per entry of the set it predicts from
    private var rpsUsed = [Bool](repeating: false, count: 2 * maxDeltas + 1), rpsUseDelta = [Bool](repeating: false, count: 2 * maxDeltas + 1)

    private func hevcNal(_ data: UnsafeRawBufferPointer, _ start: Int) -> Int {
        if start + 1 >= data.count { return Self.noPicture }
        let type = Int(data[start] >> 1) & 63
        bits.reset(data, start + 2, emulationPrevention: true)
        if type == 33 { hevcSpsRead(); return Self.noPicture }
        if type == 34 { hevcPps(); return Self.noPicture }
        if type <= 21 && (type <= 9 || type >= 16) { return hevcSlice(type) }
        return Self.noPicture
    }

    private func hevcSpsRead() {
        bits.skip(4) // sps_video_parameter_set_id
        let subLayers = bits.u(3)
        bits.skip(1)
        skipProfileTierLevel(subLayers)
        let id = bits.ue()
        guard id >= 0, id < Self.hevcSpsCount, !bits.failed else { return }
        let s = hevcSps[id] ?? HevcSps()
        hevcSps[id] = s
        s.valid = false
        let chromaFormat = bits.ue()
        guard (0...3).contains(chromaFormat) else { return }
        s.separateColourPlane = chromaFormat == 3 && bits.u(1) == 1
        s.chromaArrayType = s.separateColourPlane ? 0 : chromaFormat
        let width = bits.ue(), height = bits.ue()
        if bits.u(1) == 1 { _ = bits.ue(); _ = bits.ue(); _ = bits.ue(); _ = bits.ue() } // conformance window
        _ = bits.ue() // bit_depth_luma_minus8
        _ = bits.ue() // bit_depth_chroma_minus8
        s.log2MaxPocLsb = bits.ue() + 4
        let ordering = bits.u(1) == 1
        for _ in (ordering ? 0 : subLayers)...subLayers { _ = bits.ue(); _ = bits.ue(); _ = bits.ue() }
        let log2MinCb = bits.ue() + 3
        let log2Ctb = log2MinCb + bits.ue()
        _ = bits.ue(); _ = bits.ue(); _ = bits.ue(); _ = bits.ue() // transform block sizes, hierarchy depths
        guard !bits.failed, s.log2MaxPocLsb <= 16, (4...6).contains(log2Ctb), width > 0, height > 0 else { return }
        if bits.u(1) == 1 && bits.u(1) == 1 { skipHevcScalingListData() }
        bits.skip(1) // amp_enabled_flag
        s.sao = bits.u(1) == 1
        if bits.u(1) == 1 { bits.skip(8); _ = bits.ue(); _ = bits.ue(); bits.skip(1) } // PCM
        s.numStRps = bits.ue()
        guard (0...Self.maxRps).contains(s.numStRps) else { return }
        for i in 0..<s.numStRps {
            guard hevcStRps(s, i) else { return }
        }
        s.longTermRefs = bits.u(1) == 1
        s.numLongTermSps = 0
        s.longTermUsedSps = 0
        if s.longTermRefs {
            s.numLongTermSps = bits.ue()
            guard (0...32).contains(s.numLongTermSps) else { return }
            for i in 0..<s.numLongTermSps {
                bits.skip(s.log2MaxPocLsb)
                if bits.u(1) == 1 { s.longTermUsedSps |= 1 << i }
            }
        }
        s.temporalMvp = bits.u(1) == 1
        s.valid = !bits.failed
    }

    private func skipProfileTierLevel(_ subLayers: Int) {
        bits.skip(88) // general profile space .. general_inbld/reserved
        bits.skip(8) // general_level_idc
        var profilePresent = 0, levelPresent = 0
        for i in 0..<subLayers {
            if bits.u(1) == 1 { profilePresent |= 1 << i }
            if bits.u(1) == 1 { levelPresent |= 1 << i }
        }
        if subLayers > 0 { bits.skip(2 * (8 - subLayers)) }
        for i in 0..<subLayers {
            if profilePresent & (1 << i) != 0 { bits.skip(88) }
            if levelPresent & (1 << i) != 0 { bits.skip(8) }
        }
    }

    private func skipHevcScalingListData() {
        for size in 0..<4 {
            var matrix = 0
            while matrix < 6 {
                if bits.u(1) == 0 {
                    _ = bits.ue()
                } else {
                    let coefs = min(64, 1 << (4 + (size << 1)))
                    if size > 1 { _ = bits.se() }
                    for _ in 0..<coefs { _ = bits.se() }
                }
                if bits.failed { return }
                matrix += size == 3 ? 3 : 1
            }
        }
    }

    /// st_ref_pic_set(idx) (7.3.7) into `s`'s set `idx`, with the derivation of 7.4.8. False if invalid.
    private func hevcStRps(_ s: HevcSps, _ idx: Int) -> Bool {
        let m = Self.maxDeltas
        let predicted = idx != 0 && bits.u(1) == 1
        if predicted {
            let deltaIdx = idx == s.numStRps ? bits.ue() + 1 : 1
            let ref = idx - deltaIdx
            guard ref >= 0, ref < idx else { return false }
            let sign = bits.u(1)
            let abs = bits.ue() + 1
            guard abs > 0, abs <= 1 << 15 else { return false }
            let deltaRps = sign == 1 ? -abs : abs
            let refNeg = s.numNegative[ref], refPos = s.numPositive[ref], refCount = refNeg + refPos
            for j in 0...refCount {
                rpsUsed[j] = bits.u(1) == 1
                rpsUseDelta[j] = rpsUsed[j] || bits.u(1) == 1
            }
            var i = 0
            for j in stride(from: refPos - 1, through: 0, by: -1) {
                let d = s.deltaS1[ref * m + j] + deltaRps
                if d < 0 && rpsUseDelta[refNeg + j] {
                    if i == m { return false }
                    s.deltaS0[idx * m + i] = d; s.usedS0[idx * m + i] = rpsUsed[refNeg + j]; i += 1
                }
            }
            if deltaRps < 0 && rpsUseDelta[refCount] {
                if i == m { return false }
                s.deltaS0[idx * m + i] = deltaRps; s.usedS0[idx * m + i] = rpsUsed[refCount]; i += 1
            }
            for j in 0..<refNeg {
                let d = s.deltaS0[ref * m + j] + deltaRps
                if d < 0 && rpsUseDelta[j] {
                    if i == m { return false }
                    s.deltaS0[idx * m + i] = d; s.usedS0[idx * m + i] = rpsUsed[j]; i += 1
                }
            }
            s.numNegative[idx] = i
            i = 0
            for j in stride(from: refNeg - 1, through: 0, by: -1) {
                let d = s.deltaS0[ref * m + j] + deltaRps
                if d > 0 && rpsUseDelta[j] {
                    if i == m { return false }
                    s.deltaS1[idx * m + i] = d; s.usedS1[idx * m + i] = rpsUsed[j]; i += 1
                }
            }
            if deltaRps > 0 && rpsUseDelta[refCount] {
                if i == m { return false }
                s.deltaS1[idx * m + i] = deltaRps; s.usedS1[idx * m + i] = rpsUsed[refCount]; i += 1
            }
            for j in 0..<refPos {
                let d = s.deltaS1[ref * m + j] + deltaRps
                if d > 0 && rpsUseDelta[refNeg + j] {
                    if i == m { return false }
                    s.deltaS1[idx * m + i] = d; s.usedS1[idx * m + i] = rpsUsed[refNeg + j]; i += 1
                }
            }
            s.numPositive[idx] = i
        } else {
            let neg = bits.ue(), pos = bits.ue()
            guard (0...m).contains(neg), (0...m).contains(pos) else { return false }
            var poc = 0
            for i in 0..<neg {
                poc -= bits.ue() + 1
                s.deltaS0[idx * m + i] = poc
                s.usedS0[idx * m + i] = bits.u(1) == 1
            }
            poc = 0
            for i in 0..<pos {
                poc += bits.ue() + 1
                s.deltaS1[idx * m + i] = poc
                s.usedS1[idx * m + i] = bits.u(1) == 1
            }
            s.numNegative[idx] = neg
            s.numPositive[idx] = pos
        }
        return !bits.failed
    }

    private func hevcPps() {
        let id = bits.ue()
        guard id >= 0, id < Self.hevcPpsCount else { return }
        hevcPpsValid[id] = false
        let sps = bits.ue()
        bits.skip(1) // dependent_slice_segments_enabled_flag: a picture's first segment is never dependent
        let outputFlag = bits.u(1) == 1
        let extraBits = bits.u(3)
        bits.skip(1) // sign_data_hiding_enabled_flag
        let cabacInit = bits.u(1) == 1
        let l0 = bits.ue(), l1 = bits.ue()
        let initQp = 26 + bits.se()
        bits.skip(2) // constrained_intra_pred_flag, transform_skip_enabled_flag
        if bits.u(1) == 1 { _ = bits.ue() } // diff_cu_qp_delta_depth
        _ = bits.se(); _ = bits.se() // pps_cb_qp_offset, pps_cr_qp_offset
        bits.skip(1) // pps_slice_chroma_qp_offsets_present_flag
        let weighted = bits.u(1) == 1, bipred = bits.u(1) == 1
        bits.skip(1) // transquant_bypass_enabled_flag
        let tiles = bits.u(1) == 1
        bits.skip(1) // entropy_coding_sync_enabled_flag
        if tiles {
            let cols = bits.ue(), rows = bits.ue()
            guard (0...64).contains(cols), (0...64).contains(rows) else { return }
            if bits.u(1) == 0 {
                for _ in 0..<cols { _ = bits.ue() }
                for _ in 0..<rows { _ = bits.ue() }
            }
            bits.skip(1)
        }
        bits.skip(1) // pps_loop_filter_across_slices_enabled_flag
        if bits.u(1) == 1 { // deblocking_filter_control_present_flag
            bits.skip(1)
            if bits.u(1) == 0 { _ = bits.se(); _ = bits.se() }
        }
        if bits.u(1) == 1 { skipHevcScalingListData() }
        let lists = bits.u(1) == 1
        guard !bits.failed, sps >= 0, sps < Self.hevcSpsCount, (0...14).contains(l0), (0...14).contains(l1) else { return }
        hevcPpsSps[id] = sps
        hevcOutputFlag[id] = outputFlag
        hevcExtraBits[id] = extraBits
        hevcCabacInit[id] = cabacInit
        hevcRefL0Default[id] = l0
        hevcRefL1Default[id] = l1
        hevcInitQp[id] = initQp
        hevcWeightedPred[id] = weighted
        hevcWeightedBipred[id] = bipred
        hevcListsModification[id] = lists
        hevcPpsValid[id] = true
    }

    private func hevcSlice(_ nalType: Int) -> Int {
        // Only a picture's first slice segment is read: it is never a dependent one, and it carries the base QP
        if bits.u(1) == 0 { return Self.noPicture }
        if nalType >= 16 { bits.skip(1) } // no_output_of_prior_pics_flag
        let ppsId = bits.ue()
        guard !bits.failed, ppsId >= 0, ppsId < Self.hevcPpsCount, hevcPpsValid[ppsId],
              let s = hevcSps[hevcPpsSps[ppsId]], s.valid else { return Self.unknown }
        let m = Self.maxDeltas
        bits.skip(hevcExtraBits[ppsId])
        let sliceType = bits.ue() // 0 B, 1 P, 2 I
        guard (0...2).contains(sliceType) else { return Self.unknown }
        if hevcOutputFlag[ppsId] { bits.skip(1) }
        if s.separateColourPlane { bits.skip(2) }
        var temporalMvp = false
        var numPicTotalCurr = 0
        if nalType != 19 && nalType != 20 { // not IDR
            bits.skip(s.log2MaxPocLsb)
            let rps: Int
            if bits.u(1) == 0 {
                rps = s.numStRps
                guard hevcStRps(s, rps) else { return Self.unknown }
            } else {
                guard s.numStRps > 0 else { return Self.unknown }
                rps = s.numStRps > 1 ? bits.u(Self.ceilLog2(s.numStRps)) : 0
                guard rps < s.numStRps else { return Self.unknown }
            }
            for i in 0..<s.numNegative[rps] where s.usedS0[rps * m + i] { numPicTotalCurr += 1 }
            for i in 0..<s.numPositive[rps] where s.usedS1[rps * m + i] { numPicTotalCurr += 1 }
            if s.longTermRefs {
                let fromSps = s.numLongTermSps > 0 ? bits.ue() : 0
                let pics = bits.ue()
                guard fromSps >= 0, fromSps <= s.numLongTermSps, (0...32).contains(pics) else { return Self.unknown }
                for i in 0..<(fromSps + pics) {
                    if i < fromSps {
                        let lt = s.numLongTermSps > 1 ? bits.u(Self.ceilLog2(s.numLongTermSps)) : 0
                        if s.longTermUsedSps & (1 << lt) != 0 { numPicTotalCurr += 1 }
                    } else {
                        bits.skip(s.log2MaxPocLsb)
                        if bits.u(1) == 1 { numPicTotalCurr += 1 }
                    }
                    if bits.u(1) == 1 { _ = bits.ue() } // delta_poc_msb_cycle_lt
                }
            }
            if s.temporalMvp { temporalMvp = bits.u(1) == 1 }
        }
        if s.sao {
            bits.skip(1)
            if s.chromaArrayType != 0 { bits.skip(1) }
        }
        if sliceType != 2 {
            let b = sliceType == 0
            var l0 = hevcRefL0Default[ppsId], l1 = hevcRefL1Default[ppsId]
            if bits.u(1) == 1 {
                l0 = bits.ue()
                if b { l1 = bits.ue() }
                guard (0...14).contains(l0), (0...14).contains(l1) else { return Self.unknown }
            }
            if hevcListsModification[ppsId] && numPicTotalCurr > 1 {
                let entryBits = Self.ceilLog2(numPicTotalCurr)
                if bits.u(1) == 1 { bits.skip(entryBits * (l0 + 1)) }
                if b && bits.u(1) == 1 { bits.skip(entryBits * (l1 + 1)) }
            }
            if b { bits.skip(1) } // mvd_l1_zero_flag
            if hevcCabacInit[ppsId] { bits.skip(1) }
            if temporalMvp {
                let fromL0 = !b || bits.u(1) == 1
                if (fromL0 && l0 > 0) || (!fromL0 && l1 > 0) { _ = bits.ue() } // collocated_ref_idx
            }
            if (hevcWeightedPred[ppsId] && !b) || (hevcWeightedBipred[ppsId] && b) {
                let chroma = s.chromaArrayType != 0
                _ = bits.ue()
                if chroma { _ = bits.se() }
                hevcSkipWeights(l0, chroma: chroma)
                if b { hevcSkipWeights(l1, chroma: chroma) }
            }
            _ = bits.ue() // five_minus_max_num_merge_cand
        }
        let qp = hevcInitQp[ppsId] + bits.se()
        guard !bits.failed, (-12...51).contains(qp) else { return Self.unknown }
        return Self.result(qp, intra: nalType >= 16 || sliceType == 2)
    }

    private func hevcSkipWeights(_ refsMinus1: Int, chroma: Bool) {
        var luma = 0, chromaFlags = 0
        for i in 0...refsMinus1 where bits.u(1) == 1 { luma |= 1 << i }
        if chroma { for i in 0...refsMinus1 where bits.u(1) == 1 { chromaFlags |= 1 << i } }
        var i = 0
        while i <= refsMinus1 && !bits.failed {
            if luma & (1 << i) != 0 { _ = bits.se(); _ = bits.se() }
            if chromaFlags & (1 << i) != 0 { _ = bits.se(); _ = bits.se(); _ = bits.se(); _ = bits.se() }
            i += 1
        }
    }

    // MARK: AV1 (AV1 bitstream specification 5.3 OBUs, 5.5 sequence header, 5.9 uncompressed frame header)

    private static let select = 2
    private var seqValid = false, reducedStill = false, decoderModelInfo = false, equalPictureInterval = false
    private var frameIdNumbers = false, use128 = false, enableOrderHint = false, enableRefFrameMvs = false
    private var enableSuperres = false, disableCdfUpdate = false
    private var frameWidthBits = 0, frameHeightBits = 0, maxWidth = 0, maxHeight = 0, idLength = 0, deltaFrameIdLength = 0
    private var orderHintBits = 0, forceScreenContentTools = 0, forceIntegerMv = 0, bufferDelayLength = 0
    private var framePresentationLength = 0, bufferRemovalLength = 0, operatingPoints = 0
    private var opIdc = [Int](repeating: 0, count: 32)
    private var opDecoderModel = 0 // bit per operating point
    /// Per reference slot: the frame's upscaled width and height (0: unknown), its base_q_idx and intra flag.
    private var slotWidth = [Int](repeating: 0, count: 8), slotHeight = [Int](repeating: 0, count: 8)
    private var slotQ = [Int](repeating: 0, count: 8), slotIntra = [Bool](repeating: false, count: 8)
    private var refIdx = [Int](repeating: 0, count: 7)
    private var frameWidth = 0, upscaledWidth = 0, frameHeight = 0

    private func parseAv1(_ data: UnsafeRawBufferPointer) -> Int {
        let length = data.count
        var at = 0, shown = Self.noPicture
        while at < length {
            let header = Int(data[at])
            let type = (header >> 3) & 15
            let extensionFlag = header & 4 != 0, hasSize = header & 2 != 0
            var temporalId = 0, spatialId = 0
            at += 1
            if extensionFlag {
                if at >= length { return Self.unknown }
                temporalId = Int(data[at] >> 5) & 7
                spatialId = Int(data[at] >> 3) & 3
                at += 1
            }
            let size: Int
            if hasSize {
                var value: UInt64 = 0
                var i = 0
                while i < 8 {
                    if at >= length { return Self.unknown }
                    let b = UInt64(data[at])
                    at += 1
                    value |= (b & 0x7F) << (7 * UInt64(i))
                    if b & 0x80 == 0 { break }
                    i += 1
                }
                if i == 8 || value > UInt64(length - at) { return Self.unknown }
                size = Int(value)
            } else {
                size = length - at
            }
            let end = at + size
            if type == 1 { // sequence header
                bits.reset(UnsafeRawBufferPointer(rebasing: data[at..<end]), 0, emulationPrevention: false)
                av1SequenceHeader()
            } else if type == 3 || type == 6 { // frame header, frame
                bits.reset(UnsafeRawBufferPointer(rebasing: data[at..<end]), 0, emulationPrevention: false)
                let r = av1FrameHeader(temporalId: temporalId, spatialId: spatialId)
                if r == Self.unknown { invalidateSlots() }
                if r != Self.noPicture { shown = r }
            }
            at = end
        }
        return shown
    }

    private func invalidateSlots() {
        for i in 0..<8 { slotWidth[i] = 0 }
    }

    private func av1SequenceHeader() {
        seqValid = false
        bits.skip(3) // seq_profile
        bits.skip(1) // still_picture
        reducedStill = bits.u(1) == 1
        decoderModelInfo = false
        equalPictureInterval = false
        opDecoderModel = 0
        if reducedStill {
            operatingPoints = 1
            opIdc[0] = 0
            bits.skip(5)
        } else {
            if bits.u(1) == 1 { // timing_info_present_flag
                bits.skip(64)
                equalPictureInterval = bits.u(1) == 1
                if equalPictureInterval {
                    var zeros = 0
                    while bits.u(1) == 0 {
                        zeros += 1
                        if zeros >= 32 || bits.failed { return }
                    }
                    bits.skip(zeros)
                }
                decoderModelInfo = bits.u(1) == 1
                if decoderModelInfo {
                    bufferDelayLength = bits.u(5) + 1
                    bits.skip(32)
                    bufferRemovalLength = bits.u(5) + 1
                    framePresentationLength = bits.u(5) + 1
                }
            }
            let initialDisplayDelay = bits.u(1) == 1
            operatingPoints = bits.u(5) + 1
            for i in 0..<operatingPoints {
                opIdc[i] = bits.u(12)
                if bits.u(5) > 7 { bits.skip(1) } // seq_level_idx, seq_tier
                if decoderModelInfo && bits.u(1) == 1 {
                    opDecoderModel |= 1 << i
                    bits.skip(2 * bufferDelayLength + 1)
                }
                if initialDisplayDelay && bits.u(1) == 1 { bits.skip(4) }
            }
        }
        frameWidthBits = bits.u(4) + 1
        frameHeightBits = bits.u(4) + 1
        maxWidth = bits.u(frameWidthBits) + 1
        maxHeight = bits.u(frameHeightBits) + 1
        frameIdNumbers = !reducedStill && bits.u(1) == 1
        if frameIdNumbers {
            deltaFrameIdLength = bits.u(4) + 2
            idLength = bits.u(3) + 1 + deltaFrameIdLength
        }
        use128 = bits.u(1) == 1
        bits.skip(2) // enable_filter_intra, enable_intra_edge_filter
        if reducedStill {
            enableOrderHint = false
            enableRefFrameMvs = false
            forceScreenContentTools = Self.select
            forceIntegerMv = Self.select
            orderHintBits = 0
        } else {
            bits.skip(4) // interintra, masked compound, warped motion, dual filter
            enableOrderHint = bits.u(1) == 1
            enableRefFrameMvs = false
            if enableOrderHint {
                bits.skip(1) // enable_jnt_comp
                enableRefFrameMvs = bits.u(1) == 1
            }
            forceScreenContentTools = bits.u(1) == 1 ? Self.select : bits.u(1)
            if forceScreenContentTools > 0 { forceIntegerMv = bits.u(1) == 1 ? Self.select : bits.u(1) } else { forceIntegerMv = Self.select }
            orderHintBits = enableOrderHint ? bits.u(3) + 1 : 0
        }
        enableSuperres = bits.u(1) == 1
        seqValid = !bits.failed
    }

    /// The frame header's result if it shows a frame, ``noPicture`` for a hidden one, or ``unknown``.
    private func av1FrameHeader(temporalId: Int, spatialId: Int) -> Int {
        guard seqValid else { return Self.unknown }
        let frameType: Int
        let showFrame: Bool, errorResilient: Bool
        if reducedStill {
            frameType = 0
            showFrame = true
            errorResilient = true
        } else {
            if bits.u(1) == 1 { // show_existing_frame
                let slot = bits.u(3)
                guard !bits.failed, slotWidth[slot] != 0 else { return Self.unknown }
                return Self.result(slotQ[slot], intra: slotIntra[slot])
            }
            frameType = bits.u(2)
            showFrame = bits.u(1) == 1
            if showFrame && decoderModelInfo && !equalPictureInterval { bits.skip(framePresentationLength) }
            if !showFrame { bits.skip(1) } // showable_frame
            errorResilient = frameType == 3 || (frameType == 0 && showFrame) || bits.u(1) == 1
        }
        let intra = frameType == 0 || frameType == 2
        disableCdfUpdate = bits.u(1) == 1
        let screenContent = forceScreenContentTools == Self.select ? bits.u(1) : forceScreenContentTools
        var forceInteger = intra
        if screenContent != 0 {
            let force = forceIntegerMv == Self.select ? bits.u(1) : forceIntegerMv
            forceInteger = forceInteger || force != 0
        }
        if frameIdNumbers { bits.skip(idLength) }
        let sizeOverride = frameType == 3 || (!reducedStill && bits.u(1) == 1)
        bits.skip(orderHintBits)
        if !intra && !errorResilient { bits.skip(3) } // primary_ref_frame
        if decoderModelInfo && bits.u(1) == 1 { // buffer_removal_time_present_flag
            for op in 0..<operatingPoints where opDecoderModel & (1 << op) != 0 {
                let idc = opIdc[op]
                if idc == 0 || ((idc >> temporalId) & 1 != 0 && (idc >> (spatialId + 8)) & 1 != 0) { bits.skip(bufferRemovalLength) }
            }
        }
        let refresh = frameType == 3 || (frameType == 0 && showFrame) ? 0xFF : bits.u(8)
        if (!intra || refresh != 0xFF) && errorResilient && enableOrderHint { bits.skip(8 * orderHintBits) }
        if intra {
            guard av1FrameSize(override: sizeOverride) else { return Self.unknown }
            av1RenderSize()
            if screenContent != 0 && upscaledWidth == frameWidth { bits.skip(1) } // allow_intrabc
        } else {
            let shortSignaling = enableOrderHint && bits.u(1) == 1
            if shortSignaling { bits.skip(6) } // last_frame_idx, gold_frame_idx
            for i in 0..<7 {
                // With short signalling the references follow from the order hints (7.8); the sizes below then use
                // the first slot's, which is the stream's size in a stream of one resolution
                refIdx[i] = shortSignaling ? 0 : bits.u(3)
                if frameIdNumbers { bits.skip(deltaFrameIdLength) }
            }
            if sizeOverride && !errorResilient {
                var found = false
                var i = 0
                while i < 7 && !found {
                    if bits.u(1) == 1 {
                        let slot = refIdx[i]
                        guard slotWidth[slot] != 0 else { return Self.unknown }
                        upscaledWidth = slotWidth[slot]
                        frameWidth = upscaledWidth
                        frameHeight = slotHeight[slot]
                        found = true
                    }
                    i += 1
                }
                if !found {
                    guard av1FrameSize(override: true) else { return Self.unknown }
                    av1RenderSize()
                } else {
                    av1Superres()
                }
            } else {
                guard av1FrameSize(override: sizeOverride) else { return Self.unknown }
                av1RenderSize()
            }
            if !forceInteger { bits.skip(1) } // allow_high_precision_mv
            if bits.u(1) == 0 { bits.skip(2) } // is_filter_switchable, interpolation_filter
            bits.skip(1) // is_motion_mode_switchable
            if !errorResilient && enableRefFrameMvs { bits.skip(1) } // use_ref_frame_mvs
        }
        if !reducedStill && !disableCdfUpdate { bits.skip(1) } // disable_frame_end_update_cdf
        guard av1SkipTileInfo() else { return Self.unknown }
        let q = bits.u(8)
        guard !bits.failed else { return Self.unknown }
        for i in 0..<8 where refresh & (1 << i) != 0 {
            slotWidth[i] = upscaledWidth
            slotHeight[i] = frameHeight
            slotQ[i] = q
            slotIntra[i] = intra
        }
        return showFrame ? Self.result(q, intra: intra) : Self.noPicture
    }

    private func av1FrameSize(override: Bool) -> Bool {
        if override {
            frameWidth = bits.u(frameWidthBits) + 1
            frameHeight = bits.u(frameHeightBits) + 1
        } else {
            frameWidth = maxWidth
            frameHeight = maxHeight
        }
        upscaledWidth = frameWidth
        av1Superres()
        return !bits.failed
    }

    private func av1Superres() {
        if enableSuperres && bits.u(1) == 1 {
            let denom = bits.u(3) + 9
            frameWidth = (upscaledWidth * 8 + denom / 2) / denom
        }
    }

    private func av1RenderSize() {
        if bits.u(1) == 1 { bits.skip(32) }
    }

    /// tile_info() (5.9.15). False if the frame's size does not allow it.
    private func av1SkipTileInfo() -> Bool {
        let miCols = 2 * ((frameWidth + 7) >> 3), miRows = 2 * ((frameHeight + 7) >> 3)
        let sbCols = use128 ? (miCols + 31) >> 5 : (miCols + 15) >> 4
        let sbRows = use128 ? (miRows + 31) >> 5 : (miRows + 15) >> 4
        let sbSize = (use128 ? 5 : 4) + 2
        let maxTileWidthSb = 4096 >> sbSize
        let maxTileAreaSb = (4096 * 2304) >> (2 * sbSize)
        let minLog2TileCols = Self.tileLog2(maxTileWidthSb, sbCols)
        let maxLog2TileCols = Self.tileLog2(1, min(sbCols, 64))
        let maxLog2TileRows = Self.tileLog2(1, min(sbRows, 64))
        let minLog2Tiles = max(minLog2TileCols, Self.tileLog2(maxTileAreaSb, sbRows * sbCols))
        var colsLog2: Int, rowsLog2: Int
        if bits.u(1) == 1 { // uniform_tile_spacing_flag
            colsLog2 = minLog2TileCols
            while colsLog2 < maxLog2TileCols && bits.u(1) == 1 { colsLog2 += 1 }
            rowsLog2 = max(minLog2Tiles - colsLog2, 0)
            while rowsLog2 < maxLog2TileRows && bits.u(1) == 1 { rowsLog2 += 1 }
        } else {
            var widest = 0, start = 0, cols = 0
            while start < sbCols {
                let size = ns(min(sbCols - start, maxTileWidthSb)) + 1
                widest = max(widest, size)
                start += size
                cols += 1
                if cols > 64 || bits.failed { return false }
            }
            colsLog2 = Self.tileLog2(1, cols)
            let area = minLog2Tiles > 0 ? (sbRows * sbCols) >> (minLog2Tiles + 1) : sbRows * sbCols
            let maxTileHeightSb = max(area / widest, 1)
            var rows = 0
            start = 0
            while start < sbRows {
                start += ns(min(sbRows - start, maxTileHeightSb)) + 1
                rows += 1
                if rows > 64 || bits.failed { return false }
            }
            rowsLog2 = Self.tileLog2(1, rows)
        }
        if colsLog2 > 0 || rowsLog2 > 0 { bits.skip(colsLog2 + rowsLog2 + 2) }
        return !bits.failed
    }

    private static func tileLog2(_ blockSize: Int, _ target: Int) -> Int {
        var k = 0
        while (blockSize << k) < target { k += 1 }
        return k
    }

    /// ns(n) (4.10.10): a value below `n` in the fewest bits.
    private func ns(_ n: Int) -> Int {
        let w = Int.bitWidth - n.leadingZeroBitCount
        let m = (1 << w) - n
        let v = bits.u(w - 1)
        return v < m ? v : (v << 1) - m + bits.u(1)
    }

    private static func ceilLog2(_ n: Int) -> Int {
        n <= 1 ? 0 : Int.bitWidth - (n - 1).leadingZeroBitCount
    }

    /// An MSB-first bit reader over a buffer from a start index, optionally skipping H.264/HEVC emulation prevention
    /// bytes (00 00 03). Reads past the end give zeros and set ``failed``.
    struct Bits {
        private var data = UnsafeRawBufferPointer(start: nil, count: 0)
        private var pos = 0, zeros = 0, cached = 0
        private var cache: UInt64 = 0
        private var epb = false
        private(set) var failed = false

        mutating func reset(_ data: UnsafeRawBufferPointer, _ start: Int, emulationPrevention: Bool) {
            self.data = data
            pos = start
            epb = emulationPrevention
            zeros = 0
            cache = 0
            cached = 0
            failed = false
        }

        private mutating func nextByte() -> UInt64 {
            if pos >= data.count { failed = true; return 0 }
            var b = data[pos]
            pos += 1
            if epb {
                if zeros >= 2 && b == 3 {
                    zeros = 0
                    if pos >= data.count { failed = true; return 0 }
                    b = data[pos]
                    pos += 1
                }
                zeros = b == 0 ? zeros + 1 : 0
            }
            return UInt64(b)
        }

        /// The next `n` bits (0...32) as an unsigned value.
        mutating func u(_ n: Int) -> Int {
            if n <= 0 { return 0 }
            while cached < n {
                cache = (cache << 8) | nextByte()
                cached += 8
            }
            cached -= n
            return Int((cache >> UInt64(cached)) & ((1 << UInt64(n)) - 1))
        }

        mutating func skip(_ count: Int) {
            var n = count
            while n > 32 { _ = u(32); n -= 32 }
            _ = u(n)
        }

        /// ue(v), or -1 for a code longer than 31 bits (not valid in the fields read here) or past the end.
        mutating func ue() -> Int {
            var zeros = 0
            while u(1) == 0 {
                zeros += 1
                if zeros > 31 || failed { failed = true; return -1 }
            }
            return (1 << zeros) - 1 + (zeros == 0 ? 0 : u(zeros))
        }

        /// se(v).
        mutating func se() -> Int {
            let k = ue()
            if k < 0 { return 0 }
            return k & 1 != 0 ? (k + 1) >> 1 : -(k >> 1)
        }
    }
}

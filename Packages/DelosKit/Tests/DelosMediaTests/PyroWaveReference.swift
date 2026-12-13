import DelosCore
@testable import DelosMedia

/// A slow double-precision CPU reference of PyroWave, written from its bit stream specification (pyrowave
/// `bitstream/bitstream.md`), not from the shaders or DELOS for Android's decoder: the CDF 9/7 wavelet transform (ITU-T T.800
/// F.4.8.2, whole-sample symmetric extension), the deadzone quantiser and the block coding. The tests encode a picture with
/// it, decode the frame on the GPU and compare the planes with the CPU's inverse transform of the same coefficients.
enum PyroWaveReference {
    static let alpha = -1.586134342059924
    static let beta = -0.052980118572961
    static let gamma = 0.882911075530934
    static let delta = 0.443506852043971
    static let k = 1.230174104914001
    /// Lifting reads two samples either side, four steps deep.
    static let margin = 4

    /// Whole-sample symmetric extension.
    static func mirror(_ index: Int, count: Int) -> Int {
        var j = index
        if j < 0 { j = -j }
        if j >= count { j = 2 * (count - 1) - j }
        return j
    }

    /// Analysis of one signal of even length: low-pass at even, high-pass at odd positions.
    static func forward(_ x: [Double]) -> [Double] {
        let n = x.count
        var e = (0..<(n + 2 * margin)).map { x[mirror($0 - margin, count: n)] }
        for j in stride(from: 1, to: e.count - 1, by: 2) { e[j] += alpha * (e[j - 1] + e[j + 1]) }
        for j in stride(from: 2, to: e.count - 2, by: 2) { e[j] += beta * (e[j - 1] + e[j + 1]) }
        for j in stride(from: 3, to: e.count - 3, by: 2) { e[j] += gamma * (e[j - 1] + e[j + 1]) }
        for j in stride(from: 4, to: e.count - 4, by: 2) { e[j] += delta * (e[j - 1] + e[j + 1]) }
        return (0..<n).map { $0 % 2 == 0 ? e[$0 + margin] / k : e[$0 + margin] * k }
    }

    /// Synthesis, the inverse of ``forward(_:)``.
    static func inverse(_ y: [Double]) -> [Double] {
        let n = y.count
        var e = (0..<(n + 2 * margin)).map { y[mirror($0 - margin, count: n)] }
        for j in 0..<e.count { e[j] = j % 2 == 0 ? e[j] * k : e[j] / k }
        for j in stride(from: 2, to: e.count - 1, by: 2) { e[j] -= delta * (e[j - 1] + e[j + 1]) }
        for j in stride(from: 3, to: e.count - 2, by: 2) { e[j] -= gamma * (e[j - 1] + e[j + 1]) }
        for j in stride(from: 4, to: e.count - 3, by: 2) { e[j] -= beta * (e[j - 1] + e[j + 1]) }
        for j in stride(from: 5, to: e.count - 4, by: 2) { e[j] -= alpha * (e[j - 1] + e[j + 1]) }
        return (0..<n).map { e[$0 + margin] }
    }

    /// A row-major image of doubles.
    struct Plane: Equatable {
        var width: Int
        var height: Int
        var values: [Double]

        init(width: Int, height: Int, _ value: (Int, Int) -> Double) {
            self.width = width
            self.height = height
            values = (0..<(width * height)).map { value($0 % width, $0 / width) }
        }

        subscript(x: Int, y: Int) -> Double {
            get { values[y * width + x] }
            set { values[y * width + x] = newValue }
        }
    }

    /// The four bands of one level in layer order: LL, HL (horizontal high-pass), LH, HH.
    typealias Bands = [Plane]

    static func forward2D(_ plane: Plane) -> Bands {
        var rows = plane
        for y in 0..<plane.height {
            let line = forward((0..<plane.width).map { plane[$0, y] })
            for x in 0..<plane.width { rows[x, y] = line[x] }
        }
        var both = rows
        for x in 0..<plane.width {
            let line = forward((0..<plane.height).map { rows[x, $0] })
            for y in 0..<plane.height { both[x, y] = line[y] }
        }
        let w = plane.width / 2, h = plane.height / 2
        return [
            Plane(width: w, height: h) { both[2 * $0, 2 * $1] }, Plane(width: w, height: h) { both[2 * $0 + 1, 2 * $1] },
            Plane(width: w, height: h) { both[2 * $0, 2 * $1 + 1] }, Plane(width: w, height: h) { both[2 * $0 + 1, 2 * $1 + 1] },
        ]
    }

    static func inverse2D(_ bands: Bands) -> Plane {
        let w = 2 * bands[0].width, h = 2 * bands[0].height
        var interleaved = Plane(width: w, height: h) { x, y in bands[(x % 2) + 2 * (y % 2)][x / 2, y / 2] }
        for x in 0..<w {
            let line = inverse((0..<h).map { interleaved[x, $0] })
            for y in 0..<h { interleaved[x, y] = line[y] }
        }
        for y in 0..<h {
            let line = inverse((0..<w).map { interleaved[$0, y] })
            for x in 0..<w { interleaved[x, y] = line[x] }
        }
        return interleaved
    }

    /// [levels] decompositions of [plane], finest first; `result[i + 1]` decomposes `result[i][0]`.
    static func forwardPyramid(_ plane: Plane, levels: Int) -> [Bands] {
        var result: [Bands] = []
        var current = plane
        for _ in 0..<levels {
            let bands = forward2D(current)
            result.append(bands)
            current = bands[0]
        }
        return result
    }

    /// Only the coarsest LL band is used; the finer ones are rebuilt.
    static func inversePyramid(_ pyramid: [Bands]) -> Plane {
        var current = inverse2D(pyramid[pyramid.count - 1])
        for level in stride(from: pyramid.count - 2, through: 0, by: -1) {
            var bands = pyramid[level]
            bands[0] = current
            current = inverse2D(bands)
        }
        return current
    }

    // MARK: Quantiser and block coding

    /// `Block32x32Scale` of the specification.
    static func blockScale(_ quantCode: Int) -> Double {
        let e = 4 - (quantCode >> 3), m = quantCode & 7
        return Double((8 + m) << (20 + e)) / (8 * 1024 * 1024)
    }

    /// The 8 x 8 scale code the encoder writes (`Block8x8Scale(6)` = 1.0).
    static let quantScaleCode = 6

    /// The quantised magnitude and sign of [value] at [scale] (deadzone: towards zero).
    static func quantise(_ value: Double, scale: Double) -> (magnitude: Int, negative: Bool) {
        (Int((abs(value) / scale).rounded(.down)), value < 0)
    }

    /// What a decoder makes of a quantised coefficient.
    static func dequantise(_ q: (magnitude: Int, negative: Bool), scale: Double) -> Double {
        guard q.magnitude != 0 else { return 0 }
        return (Double(q.magnitude) + 0.5) * scale * (q.negative ? -1 : 1)
    }

    /// A position within an 8 x 8 block of a linear index (subblock * 8 + pixel), as the specification's `unswizzle8x8`.
    static func unswizzle8x8(_ index: Int) -> (x: Int, y: Int) {
        var y = index & 1
        var x = (index >> 1) & 3
        y |= ((index >> 3) & 3) << 1
        x |= ((index >> 5) & 1) << 2
        return (x, y)
    }

    /// One coded 32 x 32 block (`BitstreamHeader` and its arrays), or nil when every coefficient quantises to zero.
    static func block(_ band: Plane, blockX: Int, blockY: Int, blockIndex: Int, quantCode: Int, sequence: Int) -> [UInt8]? {
        let scale = blockScale(quantCode) * (Double(quantScaleCode) / 8 + 0.25)
        var ballot = 0
        var codeWords: [UInt16] = [], qScales: [UInt8] = [], payload: [UInt8] = [], signs: [Bool] = []
        for block8 in 0..<16 {
            let originX = blockX * 32 + (block8 % 4) * 8, originY = blockY * 32 + (block8 / 4) * 8
            // The 64 coefficients in subblock order
            let values: [(magnitude: Int, negative: Bool)] = (0..<64).map { index in
                let (x, y) = unswizzle8x8(index)
                let px = originX + x, py = originY + y
                guard px < band.width, py < band.height else { return (0, false) }
                return quantise(band[px, py], scale: scale)
            }
            guard values.contains(where: { $0.magnitude != 0 }) else { continue }
            ballot |= 1 << block8
            let planes = (0..<8).map { s in values[(s * 8)..<(s * 8 + 8)].map { Int.bitWidth - $0.magnitude.leadingZeroBitCount }.max()! }
            // The planes every subblock has. A decoder takes an 8 x 8 block whose 16-bit code word is zero for an empty one
            // (`wavelet_dequant.comp`; PyroWave's encoder only sets the ballot bit of a block with a non-zero code word),
            // so the largest subblock keeps at least one plane of its own.
            let qBits = max(0, planes.max()! - 3)
            var codeWord = 0
            for s in 0..<8 {
                let control = max(0, planes[s] - qBits)
                codeWord |= control << (2 * s)
                for plane in stride(from: qBits + control - 1, through: 0, by: -1) {
                    var byte = 0
                    for p in 0..<8 { byte |= ((values[s * 8 + p].magnitude >> plane) & 1) << p }
                    payload.append(UInt8(byte))
                }
            }
            codeWords.append(UInt16(codeWord))
            qScales.append(UInt8(qBits | quantScaleCode << 4))
            signs += values.filter { $0.magnitude != 0 }.map(\.negative)
        }
        guard ballot != 0 else { return nil }
        var bytes: [UInt8] = []
        func u16(_ v: Int) { bytes += [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
        u16(ballot)
        u16(0)  // payload_words and the sequence, filled in below
        bytes += [UInt8(quantCode), UInt8(blockIndex & 0xFF), UInt8((blockIndex >> 8) & 0xFF), UInt8((blockIndex >> 16) & 0xFF)]
        for word in codeWords { u16(Int(word)) }
        bytes += qScales + payload
        var signBytes = [UInt8](repeating: 0, count: (signs.count + 7) / 8)
        for (i, negative) in signs.enumerated() where negative { signBytes[i / 8] |= 1 << (i % 8) }
        bytes += signBytes
        while bytes.count % 4 != 0 { bytes.append(0) }
        let words = bytes.count / 4
        precondition(words < 4096)
        let half = words | sequence << 12
        bytes[2] = UInt8(half & 0xFF)
        bytes[3] = UInt8(half >> 8)
        return bytes
    }

    /// `BitstreamSequenceHeader` of a frame.
    static func sequenceHeader(width: Int, height: Int, chroma444: Bool, totalBlocks: Int, sequence: Int) -> [UInt8] {
        let word0 = UInt32(width - 1) | UInt32(height - 1) << 14 | UInt32(sequence) << 28 | 1 << 31
        let word1 = UInt32(totalBlocks) | (chroma444 ? 1 << 26 : 0)
        return withUnsafeBytes(of: word0.littleEndian, Array.init) + withUnsafeBytes(of: word1.littleEndian, Array.init)
    }

    /// A picture's planes (values 0...1, luma at the full size and chroma at the plane size of [layout]) as one frame of
    /// records: the sequence header, then every coded block in block index order. Also returns each record's block index,
    /// and the planes the decoder must produce from these coefficients.
    struct Encoded {
        var header: [UInt8]
        var records: [(blockIndex: Int, bytes: [UInt8])]
        var expected: [Plane]

        var frame: [UInt8] { header + records.flatMap(\.bytes) }
    }

    static func encode(_ planes: [Plane], layout: PyroWaveLayout, quantCode: Int = 120, sequence: Int = 3,
                       dropping dropped: Set<Int> = []) -> Encoded {
        let scale = blockScale(quantCode) * (Double(quantScaleCode) / 8 + 0.25)
        var records: [(Int, [UInt8])] = []
        var expected: [Plane] = []
        for component in 0..<3 {
            let source = planes[component]
            let first = layout.levels(of: component).lowerBound
            // The encoder's clamp-to-edge padding to the aligned size of the component, minus the DC offset
            let paddedWidth = layout.alignedWidth >> first, paddedHeight = layout.alignedHeight >> first
            let padded = Plane(width: paddedWidth, height: paddedHeight) {
                source[min($0, source.width - 1), min($1, source.height - 1)] - 0.5
            }
            var pyramid = forwardPyramid(padded, levels: PyroWaveLayout.decompositionLevels - first)
            for (offset, bands) in pyramid.enumerated() {
                let level = first + offset
                for band in (level == PyroWaveLayout.decompositionLevels - 1 ? 0 : 1)..<4 {
                    let meta = layout.blockMeta[component][level][band]
                    let plane = bands[band]
                    for index in 0..<meta.count {
                        let blockIndex = meta.offset + index
                        if let bytes = block(plane, blockX: index % meta.stride, blockY: index / meta.stride,
                                             blockIndex: blockIndex, quantCode: quantCode, sequence: sequence) {
                            records.append((blockIndex, bytes))
                        }
                    }
                    // What the decoder sees: the dequantised coefficients, zero for a dropped block
                    var decoded = plane
                    for y in 0..<plane.height {
                        for x in 0..<plane.width {
                            let blockIndex = meta.offset + (y / 32) * meta.stride + x / 32
                            decoded[x, y] = dropped.contains(blockIndex)
                                ? 0 : dequantise(quantise(plane[x, y], scale: scale), scale: scale)
                        }
                    }
                    pyramid[offset][band] = decoded
                }
            }
            let decoded = inversePyramid(pyramid)
            expected.append(Plane(width: source.width, height: source.height) { min(max(decoded[$0, $1] + 0.5, 0), 1) })
        }
        records.sort { $0.0 < $1.0 }
        let header = sequenceHeader(
            width: layout.width, height: layout.height, chroma444: layout.chroma444, totalBlocks: records.count, sequence: sequence)
        return Encoded(header: header, records: records.map { (blockIndex: $0.0, bytes: $0.1) }, expected: expected)
    }
}

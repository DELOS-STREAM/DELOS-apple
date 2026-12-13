/// How PyroWave lays out a frame (pyrowave `bitstream/bitstream.md`, "Image dimension alignment and padding" and "Block
/// index ordering"; `WaveletBuffers::init` and `init_block_meta` of `pyrowave_common.cpp` in DELOS for Android): the padded
/// size, the bands of the five wavelet levels and the linear index of every 32 x 32 block of coefficients. Pure arithmetic.
struct PyroWaveLayout: Sendable, Equatable {
    static let decompositionLevels = 5
    static let alignment = 1 << decompositionLevels
    /// If the final decomposition band is too small, the mirroring breaks since it starts double mirroring.
    static let minimumImageSize = 4 << decompositionLevels
    static let components = 3
    static let bandsPerLevel = 4

    /// Where one band's blocks are in the block index (`WaveletBuffers::BlockInfo`).
    struct BlockInfo: Sendable, Equatable {
        var offset = 0
        /// Blocks per row of the band.
        var stride = 0
        var count = 0
    }

    let width: Int
    let height: Int
    let chroma444: Bool
    let alignedWidth: Int
    let alignedHeight: Int
    /// `blockMeta[component][level][band]`; zero for a band the frame does not have (4:2:0 chroma's finest level, the
    /// LL band of every level but the coarsest).
    let blockMeta: [[[BlockInfo]]]
    /// The number of 32 x 32 blocks a frame can index (`block_count_32x32`).
    let blockCount: Int

    /// Nil for a size the bit stream cannot carry: 1 to 16,384 each way, and even for 4:2:0.
    init?(width: Int, height: Int, chroma444: Bool) {
        guard (1...(1 << 14)).contains(width), (1...(1 << 14)).contains(height),
              chroma444 || (width % 2 == 0 && height % 2 == 0) else { return nil }
        self.width = width
        self.height = height
        self.chroma444 = chroma444
        alignedWidth = max(Self.align(width), Self.minimumImageSize)
        alignedHeight = max(Self.align(height), Self.minimumImageSize)
        var meta = Array(
            repeating: Array(repeating: Array(repeating: BlockInfo(), count: Self.bandsPerLevel), count: Self.decompositionLevels),
            count: Self.components)
        var count = 0
        for level in stride(from: Self.decompositionLevels - 1, through: 0, by: -1) {
            let bandWidth = alignedWidth >> (level + 1), bandHeight = alignedHeight >> (level + 1)
            let blocksX = (bandWidth + 31) / 32, blocksY = (bandHeight + 31) / 32
            for component in 0..<Self.components {
                // 4:2:0 has no finest chroma level
                if level == 0, component != 0, !chroma444 { continue }
                for band in (level == Self.decompositionLevels - 1 ? 0 : 1)..<Self.bandsPerLevel {
                    meta[component][level][band] = BlockInfo(offset: count, stride: blocksX, count: blocksX * blocksY)
                    count += blocksX * blocksY
                }
            }
        }
        blockMeta = meta
        blockCount = count
    }

    static func align(_ value: Int) -> Int { (value + alignment - 1) & ~(alignment - 1) }

    /// The size of every band of `level` (0 is the finest), the same for all components.
    func bandSize(level: Int) -> (width: Int, height: Int) {
        (alignedWidth >> (level + 1), alignedHeight >> (level + 1))
    }

    /// The levels a component has bands for: 4:2:0 chroma has no finest level.
    func levels(of component: Int) -> ClosedRange<Int> {
        component != 0 && !chroma444 ? 1...(Self.decompositionLevels - 1) : 0...(Self.decompositionLevels - 1)
    }

    /// The size of the decoded plane of a component.
    func planeSize(of component: Int) -> (width: Int, height: Int) {
        component != 0 && !chroma444 ? (width / 2, height / 2) : (width, height)
    }

    /// The level whose inverse transform writes a component's plane.
    func finalLevel(of component: Int) -> Int { levels(of: component).lowerBound }

    /// The blocks of the coarsest level, all four bands of every component (`coarseBlockCount`, pyrowaveframing.cpp): the
    /// host sends them first; a frame missing any of them decodes with extreme artifacts.
    var coarseBlockCount: Int {
        let (bandWidth, bandHeight) = bandSize(level: Self.decompositionLevels - 1)
        return ((bandWidth + 31) / 32) * ((bandHeight + 31) / 32) * Self.bandsPerLevel * Self.components
    }
}

import Foundation
import Metal

/// PyroWave's decoder on the GPU: a port of `Decoder::Impl::decode` of `pyrowave_decoder.cpp` in DELOS for Android to Metal
/// (docs/PYROWAVE_APPLE.md). Uploads a frame's received blocks (``PyroWavePackets``), dequantises every coded band
/// (`dequant`, 42 dispatches for 4:2:0, 48 for 4:4:4) and runs the inverse wavelet transform level by level, coarsest first
/// (`idwt`, 13 or 15 dispatches); the transform of the finest level writes the luma plane, and the chroma planes go into
/// the CbCr plane of the same pixel buffer (``PyroWaveShaders.metal``). One serial compute encoder: every dispatch sees the
/// writes of the ones before it, as the barriers between Android's passes give it.
///
/// Arithmetic as Android's default (`PYROWAVE_PRECISION=1`): band images of the two finest levels in 16-bit floats, the
/// others in 32-bit floats. Apple GPU family 7 (A14, M1) or newer: the dequantiser's SIMD-group scans need it
/// (``isSupported(_:)``). Used from one thread at a time.
final class PyroWaveDecoder {
    /// Frames that may be on the GPU at once, each with its own upload buffers.
    static let slots = 3
    /// Levels stored as 16-bit floats (`WaveletFP16Levels`); the coarser ones keep 32 bits.
    static let halfStoredLevels = 2
    /// Bytes after a frame's payload that the dequantiser may read: its eager loads read one byte past a subblock's planes
    /// and one sign word past the last, and a malformed block (its control words claim more planes than it holds) reads at
    /// most about 2.6 KB past its start, so no read leaves the buffer whatever the content.
    static let payloadPadding = 4096

    /// Whether this device can decode PyroWave: Apple GPU family 7 (A14, M1) or newer, the SIMD-group reductions and
    /// scans PyroWave's Vulkan decoder also needs (arithmetic subgroup operations).
    static func isSupported(_ device: any MTLDevice) -> Bool { device.supportsFamily(.apple7) }

    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    let device: any MTLDevice
    let layout: PyroWaveLayout
    /// 10-bit planes (`r16Unorm`, the samples in the high bits): an HDR10 stream.
    let tenBit: Bool

    /// `bands[component][level]`: the four bands LL, HL, LH, HH as layers; nil where a component has no such level.
    private var bands: [[(any MTLTexture)?]]
    /// The LL layer of each level as a texture of its own: the inverse transform of the next coarser level writes it.
    private var llViews: [[(any MTLTexture)?]]
    /// The decoded Cb and Cr planes before they are interleaved into the pixel buffer.
    private let chromaPlanes: [any MTLTexture]

    private struct DequantPass {
        let component: Int
        let level: Int
        var params: DequantParams
        let groups: MTLSize
    }

    private struct IDWTPass {
        let component: Int
        let level: Int
        var params: IDWTParams
        let groups: MTLSize
        let pipeline: any MTLComputePipelineState
        /// Writes the decoded plane: luma into the pixel buffer, chroma into ``chromaPlanes``.
        let writesPlane: Bool
    }

    private struct DequantParams {
        var resolution: SIMD2<Int32>
        var outputLayer: Int32
        var blockOffset32x32: Int32
        var blockStride32x32: Int32
    }

    private struct IDWTParams {
        var resolution: SIMD2<Int32>
        var invResolution: SIMD2<Float>
    }

    private let dequantHalf: any MTLComputePipelineState
    private let dequantFloat: any MTLComputePipelineState
    private let interleave: any MTLComputePipelineState
    private var dequantPasses: [DequantPass] = []
    private var idwtPasses: [IDWTPass] = []
    private var offsetBuffers: [any MTLBuffer] = []
    private var payloadBuffers: [(any MTLBuffer)?]
    private var nextSlot = 0

    init(device: any MTLDevice, layout: PyroWaveLayout, tenBit: Bool) throws(Failure) {
        guard Self.isSupported(device) else { throw Failure(description: "the GPU is older than Apple family 7") }
        let library: any MTLLibrary
        do {
            library = try device.makeDefaultLibrary(bundle: .module)
        } catch {
            throw Failure(description: "shader library: \(error)")
        }
        self.device = device
        self.layout = layout
        self.tenBit = tenBit

        func function(_ name: String, dcShift: Bool = false, tenBitOutput: Bool = false) throws(Failure) -> any MTLComputePipelineState {
            let constants = MTLFunctionConstantValues()
            var shift = dcShift, ten = tenBitOutput
            constants.setConstantValue(&shift, type: .bool, index: 0)
            constants.setConstantValue(&ten, type: .bool, index: 1)
            do {
                let function = try library.makeFunction(name: name, constantValues: constants)
                return try device.makeComputePipelineState(function: function)
            } catch {
                throw Failure(description: "pipeline \(name): \(error)")
            }
        }
        func texture(_ descriptor: MTLTextureDescriptor, _ what: String) throws(Failure) -> any MTLTexture {
            guard let texture = device.makeTexture(descriptor: descriptor) else { throw Failure(description: "texture \(what)") }
            return texture
        }

        dequantHalf = try function("pyrowave_dequant_h")
        dequantFloat = try function("pyrowave_dequant_f")
        interleave = try function("pyrowaveInterleave", tenBitOutput: tenBit)

        let levels = PyroWaveLayout.decompositionLevels
        bands = Array(repeating: Array(repeating: nil, count: levels), count: PyroWaveLayout.components)
        llViews = bands
        for component in 0..<PyroWaveLayout.components {
            for level in layout.levels(of: component) {
                let size = layout.bandSize(level: level)
                let descriptor = MTLTextureDescriptor()
                descriptor.textureType = .type2DArray
                descriptor.pixelFormat = Self.bandFormat(level: level)
                descriptor.width = size.width
                descriptor.height = size.height
                descriptor.arrayLength = PyroWaveLayout.bandsPerLevel
                descriptor.usage = [.shaderRead, .shaderWrite]
                descriptor.storageMode = .private
                let array = try texture(descriptor, "band image \(component)/\(level)")
                bands[component][level] = array
                guard let view = array.makeTextureView(
                    pixelFormat: array.pixelFormat, textureType: .type2D, levels: 0..<1, slices: 0..<1)
                else { throw Failure(description: "LL view \(component)/\(level)") }
                llViews[component][level] = view
            }
        }
        var planes: [any MTLTexture] = []
        for component in 1..<PyroWaveLayout.components {
            let size = layout.planeSize(of: component)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .r32Float, width: size.width, height: size.height, mipmapped: false)
            descriptor.usage = [.shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            planes.append(try texture(descriptor, "chroma plane \(component)"))
        }
        chromaPlanes = planes

        // De-quantize: every coded band, finest level first (Android's order; the passes are independent)
        for level in 0..<levels {
            let size = layout.bandSize(level: level)
            for component in 0..<PyroWaveLayout.components where layout.levels(of: component).contains(level) {
                for band in (level == levels - 1 ? 0 : 1)..<PyroWaveLayout.bandsPerLevel {
                    let meta = layout.blockMeta[component][level][band]
                    dequantPasses.append(DequantPass(
                        component: component, level: level,
                        params: DequantParams(
                            resolution: SIMD2(Int32(size.width), Int32(size.height)), outputLayer: Int32(band),
                            blockOffset32x32: Int32(meta.offset), blockStride32x32: Int32(meta.stride)),
                        groups: MTLSize(width: (size.width + 31) / 32, height: (size.height + 31) / 32, depth: 1)))
                }
            }
        }

        // The inverse transform, coarsest level first; each level's four bands make the next finer level's LL band, the
        // final level of a component its plane. The kernel transposes on load: the resolution is (height, width).
        var pipelines: [String: any MTLComputePipelineState] = [:]
        for level in stride(from: levels - 1, through: 0, by: -1) {
            let size = layout.bandSize(level: level)
            for component in 0..<PyroWaveLayout.components where layout.levels(of: component).contains(level) {
                let writesPlane = level == layout.finalLevel(of: component)
                let input = Self.bandFormat(level: level) == .r32Float ? "f" : "h"
                let output: String
                if writesPlane {
                    // Luma goes straight into the pixel buffer's plane: 8-bit through half, 10-bit through float so its
                    // code survives; chroma goes into the float planes before the interleave
                    output = component == 0 && !tenBit ? "h" : "f"
                } else {
                    output = Self.bandFormat(level: level - 1) == .r32Float ? "f" : "h"
                }
                let name = "pyrowave_idwt_\(input)_\(output)"
                let quantize = writesPlane && component == 0 && tenBit
                let key = "\(name)/\(writesPlane)/\(quantize)"
                let pipeline: any MTLComputePipelineState
                if let cached = pipelines[key] {
                    pipeline = cached
                } else {
                    pipeline = try function(name, dcShift: writesPlane, tenBitOutput: quantize)
                    pipelines[key] = pipeline
                }
                idwtPasses.append(IDWTPass(
                    component: component, level: level,
                    params: IDWTParams(
                        resolution: SIMD2(Int32(size.height), Int32(size.width)),
                        invResolution: SIMD2(1 / Float(size.height), 1 / Float(size.width))),
                    groups: MTLSize(width: (size.height + 15) / 16, height: (size.width + 15) / 16, depth: 1),
                    pipeline: pipeline, writesPlane: writesPlane))
            }
        }

        for _ in 0..<Self.slots {
            guard let buffer = device.makeBuffer(length: max(layout.blockCount, 1) * 4, options: .storageModeShared) else {
                throw Failure(description: "offset buffer")
            }
            offsetBuffers.append(buffer)
        }
        payloadBuffers = Array(repeating: nil, count: Self.slots)
    }

    /// `PRECISION == 1`: 16-bit floats for the two finest levels, 32-bit below.
    static func bandFormat(level: Int) -> MTLPixelFormat { level < halfStoredLevels ? .r16Float : .r32Float }

    /// The plane formats of the pixel buffer the decoder writes: luma, and the interleaved CbCr.
    static func planeFormats(tenBit: Bool) -> (luma: MTLPixelFormat, chroma: MTLPixelFormat) {
        tenBit ? (.r16Unorm, .rg16Unorm) : (.r8Unorm, .rg8Unorm)
    }

    /// Encodes the decoding of [packets] into [commandBuffer]: [luma] is the pixel buffer's luma plane and [chroma] its
    /// CbCr plane, both writable. The upload buffers of the frame are the next of ``slots``: at most that many frames may be
    /// on the GPU at once.
    func encode(_ packets: PyroWavePackets, into commandBuffer: any MTLCommandBuffer, luma: any MTLTexture,
                chroma: any MTLTexture) throws(Failure) {
        precondition(packets.layout == layout)
        let slot = nextSlot
        nextSlot = (nextSlot + 1) % Self.slots

        // Uploads (upload_payload, the offset table)
        let offsets = offsetBuffers[slot]
        packets.offsets.withUnsafeBytes { offsets.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        let payloadBytes = packets.payload.count * 4
        let needed = payloadBytes + Self.payloadPadding
        if (payloadBuffers[slot]?.length ?? 0) < needed {
            guard let buffer = device.makeBuffer(length: max(64 * 1024, needed * 2), options: .storageModeShared) else {
                throw Failure(description: "payload buffer")
            }
            payloadBuffers[slot] = buffer
        }
        let payload = payloadBuffers[slot]!
        if payloadBytes > 0 {
            packets.payload.withUnsafeBytes { payload.contents().copyMemory(from: $0.baseAddress!, byteCount: payloadBytes) }
        }

        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { throw Failure(description: "compute encoder") }
        encoder.label = "PyroWave"
        let dequantThreads = MTLSize(width: 128, height: 1, depth: 1)
        encoder.setBuffer(offsets, offset: 0, index: 0)
        encoder.setBuffer(payload, offset: 0, index: 1)
        for var pass in dequantPasses {
            let target = bands[pass.component][pass.level]!
            encoder.setComputePipelineState(target.pixelFormat == .r32Float ? dequantFloat : dequantHalf)
            encoder.setTexture(target, index: 0)
            encoder.setBytes(&pass.params, length: MemoryLayout<DequantParams>.size, index: 2)
            encoder.dispatchThreadgroups(pass.groups, threadsPerThreadgroup: dequantThreads)
        }

        let idwtThreads = MTLSize(width: 64, height: 1, depth: 1)
        for var pass in idwtPasses {
            let output: any MTLTexture
            if pass.writesPlane {
                output = pass.component == 0 ? luma : chromaPlanes[pass.component - 1]
            } else {
                output = llViews[pass.component][pass.level - 1]!
            }
            encoder.setComputePipelineState(pass.pipeline)
            encoder.setTexture(bands[pass.component][pass.level], index: 0)
            encoder.setTexture(output, index: 1)
            encoder.setBytes(&pass.params, length: MemoryLayout<IDWTParams>.size, index: 0)
            encoder.dispatchThreadgroups(pass.groups, threadsPerThreadgroup: idwtThreads)
        }

        encoder.setComputePipelineState(interleave)
        encoder.setTexture(chromaPlanes[0], index: 0)
        encoder.setTexture(chromaPlanes[1], index: 1)
        encoder.setTexture(chroma, index: 2)
        encoder.dispatchThreadgroups(
            MTLSize(width: (chroma.width + 15) / 16, height: (chroma.height + 15) / 16, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding()
    }
}

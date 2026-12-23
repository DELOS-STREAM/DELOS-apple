import CoreVideo
import DelosCore
import Foundation
import Metal

/// The PyroWave path of a stream (`PyroWave_SubmitDecodeUnit` and `Renderer::submit` of `pyrowave_renderer.cpp` in DELOS for
/// Android): each frame of the core is parsed (``PyroWaveFraming``), its records indexed (``PyroWavePackets``) and, once
/// enough of it is there, decoded on the GPU (``PyroWaveDecoder``) into an IOSurface-backed two-plane pixel buffer of the
/// same formats VideoToolbox gives (``ColorConversion/pixelFormats``), which the renderer shows like any decoded picture:
/// pacing, upscaling, DELOS Tide, Picture in Picture and screenshots work unchanged.
///
/// Every PyroWave frame is independent: a frame that cannot be decoded is skipped and the host is never asked for a key
/// frame. Called on the core's video thread, one frame at a time; a frame's picture reaches the renderer from Metal's
/// completion thread once the GPU decoded it. At most ``PyroWaveDecoder/slots`` frames are on the GPU at once; the video
/// thread waits for a free one, as Android's decoder waits for its fence.
final class PyroWaveStream: @unchecked Sendable {
    /// What happened to one frame.
    enum Outcome: Equatable {
        /// Decoding on the GPU; the picture follows.
        case decoding
        /// Not decodable (malformed, too much of it lost, or the GPU work could not be made).
        case skipped
    }

    let layout: PyroWaveLayout
    let tenBit: Bool
    private let renderer: any VideoRenderer
    private let decoder: PyroWaveDecoder
    private let queue: any MTLCommandQueue
    private let textureCache: CVMetalTextureCache
    private let pool: CVPixelBufferPool
    private let pixelFormat: OSType
    /// The colour description every picture carries while the host is not in HDR mode.
    private let sdrAttachments: [CFString: Any]
    private var packets: PyroWavePackets
    private var parsed = PyroWaveFraming.Frame()
    private let inFlight = DispatchSemaphore(value: PyroWaveDecoder.slots)
    private var decoded = 0

    /// [colorSpace] and [fullRange] are what the stream asked the host for (Android passes `getPreferredColorSpace()` and
    /// `prefs.fullRange`); a 10-bit stream is BT.2020 PQ while the host is in HDR mode. Nil where this device cannot decode
    /// PyroWave or the size is not one PyroWave carries.
    init?(width: Int, height: Int, chroma444: Bool, tenBit: Bool, fullRange: Bool, colorSpace: ColorSpace,
          renderer: any VideoRenderer, device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) {
        guard let device, PyroWaveDecoder.isSupported(device),
              let layout = PyroWaveLayout(width: width, height: height, chroma444: chroma444),
              let decoder = try? PyroWaveDecoder(device: device, layout: layout, tenBit: tenBit),
              let queue = device.makeCommandQueue() else { return nil }
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess, let cache else { return nil }
        let format = Self.pixelFormat(chroma444: chroma444, tenBit: tenBit, fullRange: fullRange)
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: format, kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
            kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
        ]
        var created: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &created) == kCVReturnSuccess,
              let pool = created else { return nil }
        queue.label = "PyroWave"
        self.layout = layout
        self.tenBit = tenBit
        self.renderer = renderer
        self.decoder = decoder
        self.queue = queue
        textureCache = cache
        self.pool = pool
        pixelFormat = format
        sdrAttachments = Self.colourAttachments(colorSpace: colorSpace)
        packets = PyroWavePackets(layout: layout)
    }

    /// The pixel buffer format of a stream: two planes, 4:2:0 or 4:4:4, 8 or 10 bits, in the stream's range.
    static func pixelFormat(chroma444: Bool, tenBit: Bool, fullRange: Bool) -> OSType {
        switch (chroma444, tenBit, fullRange) {
        case (false, false, false): kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        case (false, false, true): kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        case (false, true, false): kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        case (false, true, true): kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
        case (true, false, false): kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange
        case (true, false, true): kCVPixelFormatType_444YpCbCr8BiPlanarFullRange
        case (true, true, false): kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange
        case (true, true, true): kCVPixelFormatType_444YpCbCr10BiPlanarFullRange
        }
    }

    /// The `kCVImageBuffer` colour attachments of an SDR picture in [colorSpace].
    static func colourAttachments(colorSpace: ColorSpace) -> [CFString: Any] {
        let matrix: CFString, primaries: CFString
        switch colorSpace {
        case .rec601: (matrix, primaries) = (kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVImageBufferColorPrimaries_SMPTE_C)
        case .rec2020: (matrix, primaries) = (kCVImageBufferYCbCrMatrix_ITU_R_2020, kCVImageBufferColorPrimaries_ITU_R_2020)
        default: (matrix, primaries) = (kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVImageBufferColorPrimaries_ITU_R_709_2)
        }
        return [
            kCVImageBufferYCbCrMatrixKey: matrix, kCVImageBufferColorPrimariesKey: primaries,
            kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
        ]
    }

    /// The attachments of an HDR10 picture: BT.2020 with PQ, and the host's mastering display and light levels.
    static func hdrAttachments(_ metadata: HDRMetadata?) -> [CFString: Any] {
        var attachments: [CFString: Any] = [
            kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_2020,
            kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_2020,
            kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ,
        ]
        if let metadata {
            attachments[kCVImageBufferMasteringDisplayColorVolumeKey] = metadata.masteringDisplayColorVolume
            if let level = metadata.contentLightLevelInfo { attachments[kCVImageBufferContentLightLevelInfoKey] = level }
        }
        return attachments
    }

    /// One frame: its bytes as the core joined them, per RTP packet whether it was lost and whether it starts a record,
    /// and the number of leading packets that hold the coarsest level. [hdr]: the host is in HDR mode, [metadata] its
    /// mastering display and light levels; [sourceTime] the frame's host time in seconds; [completeAt] when the frame was
    /// complete (host clock seconds; nil: unknown), the start of the total latency's client part as for every codec.
    func submit(_ frame: UnsafeRawBufferPointer, segments: [PyroWaveFraming.Segment], criticalPackets: Int, hdr: Bool,
                metadata: HDRMetadata?, sourceTime: Double?, completeAt: Double?) -> Outcome {
        do {
            try PyroWaveFraming.parse(frame, segments: segments, criticalPackets: criticalPackets, layout: layout, into: &parsed)
        } catch {
            DiagLog.w("PyroWave", "Dropping frame: \(error)")
            return .skipped
        }
        // Independent reconstruction also prevents stale sequence state after dropped frames
        packets.clear()
        for span in parsed.spans {
            guard packets.push(UnsafeRawBufferPointer(rebasing: frame[span.offset..<(span.offset + span.size)])) else {
                DiagLog.w("PyroWave", "Dropping frame: the decoder rejected a packet")
                return .skipped
            }
        }
        // A partial frame decodes whenever its coarsest wavelet level is intact: every other loss only blurs the area it
        // covered
        guard parsed.partial ? parsed.coarseLevelIntact && packets.isReady(allowPartialFrame: true)
                             : packets.isReady(allowPartialFrame: false) else { return .skipped }
        return decode(hdr: hdr, metadata: metadata, sourceTime: sourceTime, completeAt: completeAt) ? .decoding : .skipped
    }

    private func decode(hdr: Bool, metadata: HDRMetadata?, sourceTime: Double?, completeAt: Double?) -> Bool {
        let started = DispatchTime.now().uptimeNanoseconds
        var created: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &created) == kCVReturnSuccess,
              let pixelBuffer = created else { return false }
        let formats = PyroWaveDecoder.planeFormats(tenBit: tenBit)
        guard let luma = planeTexture(pixelBuffer, plane: 0, format: formats.luma),
              let chroma = planeTexture(pixelBuffer, plane: 1, format: formats.chroma),
              let lumaTexture = CVMetalTextureGetTexture(luma), let chromaTexture = CVMetalTextureGetTexture(chroma) else {
            return false
        }
        // A 10-bit stream is HDR10 while the host is in HDR mode (Android: `hdrActive = tenBit && host HDR mode`)
        let attachments = hdr && tenBit ? Self.hdrAttachments(metadata) : sdrAttachments
        CVBufferSetAttachments(pixelBuffer, attachments as CFDictionary, .shouldPropagate)

        inFlight.wait()
        guard let commands = queue.makeCommandBuffer() else {
            inFlight.signal()
            return false
        }
        do {
            try decoder.encode(packets, into: commands, luma: lumaTexture, chroma: chromaTexture)
        } catch {
            DiagLog.w("PyroWave", "Dropping frame: \(error)")
            inFlight.signal()
            return false
        }
        packets.markDecoded()
        decoded += 1
        if decoded % 60 == 0 { CVMetalTextureCacheFlush(textureCache, 0) }
        let held = HeldTextures([luma, chroma], of: pixelBuffer, cache: textureCache)
        let renderer = renderer
        let semaphore = inFlight
        commands.addCompletedHandler { buffer in
            // The slot is free once the picture is handed over: ``finish()`` then knows every picture reached the renderer
            defer { semaphore.signal() }
            guard buffer.status == .completed else { return }
            let seconds = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000
            withExtendedLifetime(held) {
                _ = renderer.enqueue(decoded: held.pixelBuffer, sourceTime: sourceTime, decodeSeconds: seconds, completeAt: completeAt)
            }
        }
        commands.commit()
        return true
    }

    /// Waits until the frames on the GPU have reached the renderer (the stream's end).
    func finish() {
        for _ in 0..<PyroWaveDecoder.slots { inFlight.wait() }
        for _ in 0..<PyroWaveDecoder.slots { inFlight.signal() }
    }

    private func planeTexture(_ pixelBuffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat) -> CVMetalTexture? {
        let attributes = [kCVMetalTextureUsage: MTLTextureUsage([.shaderRead, .shaderWrite]).rawValue] as CFDictionary
        var texture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache, pixelBuffer, attributes, format, CVPixelBufferGetWidthOfPlane(pixelBuffer, plane),
            CVPixelBufferGetHeightOfPlane(pixelBuffer, plane), plane, &texture)
        return status == kCVReturnSuccess ? texture : nil
    }
}

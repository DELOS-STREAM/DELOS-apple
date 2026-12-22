import DelosCore
import Foundation
import QuartzCore
import Synchronization

/// Receives the core's video frames and shows them with a ``VideoRenderer``. The core calls it on its video thread,
/// one call at a time, so its state needs no lock. It runs on the core's receive thread (direct submit), so a frame
/// costs one copy out of the core's buffers into storage kept from frame to frame, and one into the sample's block.
/// A PyroWave stream's frames go to its own decoder (``PyroWaveStream``) instead of VideoToolbox.
public final class VideoOutput: VideoDecodeUnitSink, @unchecked Sendable {
    public let renderer: any VideoRenderer
    /// The formats this device can decode, for the stream configuration.
    public let supportedFormats: VideoFormats
    public let statistics = VideoStatistics()
    private var samples: VideoSamples?
    /// The frame being submitted, joined from the core's buffers, which are valid only during the call.
    private var frame: [UInt8] = []
    /// Where the HDR metadata of the host comes from while its HDR mode is on: the core.
    private let hdrMetadata: @Sendable () -> HDRMetadata?
    private var hdrActive = false
    /// The receive thread runs at the interactive quality of service from the stream's first frame on.
    private var threadRaised = false
    /// Debug builds: the per-second throughput line (``StreamPerf``).
    private let perf: StreamPerf?
    /// The stream test's records of the frames; nil for every other stream.
    private let probe: StreamTestProbe?
    /// A console's 16-bit frame index unwrapped for StreamPerf's gap count: the last index and the wraps so far.
    private var consoleIndex: (last: Int, wraps: Int)?
    /// The bitrate the stream was configured with (kilobits per second): DELOS Pearl's bit-rate input until the first frame.
    private let configuredBitrateKbps = Atomic(0)
    /// DELOS Pearl's bit-rate input (#116), measured from the frames' sizes; made per stream in ``setup(format:width:height:frameRate:)``.
    private var pearlQuality: PearlQuality?
    /// A PyroWave stream's decoder; nil for the other codecs.
    private var pyroWave: PyroWaveStream?
    /// The RTP packets of the PyroWave frame being submitted: where each starts in ``frame``, whether it was lost and
    /// whether it starts a record.
    private var segments: [PyroWaveFraming.Segment] = []
    /// The host's HDR metadata while a PyroWave stream is in HDR mode, read when the mode changes and at key frames.
    private var pyroWaveMetadata: HDRMetadata?
    /// The colours the stream asked the host for: a PyroWave picture is in them (VideoToolbox reads them from the stream).
    private let colours = Mutex((space: ColorSpace.rec709, range: ColorRange.limited))

    /// `test`: the phase of the stream test this connection belongs to (nil: none).
    public convenience init(
        renderer: any VideoRenderer, supportedFormats: VideoFormats,
        hdrMetadata: @escaping @Sendable () -> HDRMetadata? = HDRMetadata.current, test: StreamTestRecorder? = nil
    ) {
        self.init(
            renderer: renderer, supportedFormats: supportedFormats, hdrMetadata: hdrMetadata, perf: StreamPerf.standard,
            probe: test?.probe)
    }

    init(
        renderer: any VideoRenderer, supportedFormats: VideoFormats, hdrMetadata: @escaping @Sendable () -> HDRMetadata?,
        perf: StreamPerf?, probe: StreamTestProbe? = nil
    ) {
        self.probe = probe
        self.renderer = renderer
        self.supportedFormats = supportedFormats
        self.hdrMetadata = hdrMetadata
        self.perf = perf
    }

    /// Direct submit, and reference frame invalidation for HEVC and AV1 as DELOS for Android and Moonlight for iOS
    /// advertise it (`MediaCodecHelper.decoderSupportsRefFrameInvalidationHevc/Av1`: decoders that do not buffer frames).
    /// After a loss the host then sends a frame that refers to an older, intact one instead of a key frame; VideoToolbox
    /// decodes it like any other frame, in its real-time mode (``VideoDecoder``), and a failure still asks for a key frame.
    /// H.264 stays without it, as on Android outside its short list of decoders. (An AV1 start that failed with it on
    /// 2026-11-18 was a quick restart during the previous stop, not RFI: DELOS-apple#20.)
    public var capabilities: VideoDecoderCapabilities {
        [.directSubmit, .referenceFrameInvalidationHEVC, .referenceFrameInvalidationAV1]
    }

    /// Raises the calling thread (the core's receive thread, which submits the frames) to the user-interactive quality of
    /// service: Android raises its stream threads (`latency_threads.c`, from the receive thread's first frame). Apple has no
    /// core placement or performance hint session for apps; the quality of service is the scheduler's input.
    static func raiseCurrentThread() {
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
    }

    /// The codec of a format the host chose.
    public static func codec(for format: VideoFormats) -> VideoCodec? {
        if !format.isDisjoint(with: .allH264) { return .h264 }
        if !format.isDisjoint(with: .allHEVC) { return .hevc }
        if !format.isDisjoint(with: .allAV1) { return .av1 }
        return nil
    }

    /// The bitrate the next stream is configured with, before it starts (Android `prefs.bitrate`), and the colour space and
    /// range it asks the host for.
    public func configure(bitrateKbps: Int, colorSpace: ColorSpace = .rec709, colorRange: ColorRange = .limited) {
        configuredBitrateKbps.store(bitrateKbps, ordering: .relaxed)
        colours.withLock { $0 = (colorSpace, colorRange) }
    }

    public func setup(format: VideoFormats, width: Int, height: Int, frameRate: Int) -> Bool {
        let tenBit = !format.isDisjoint(with: .tenBit)
        let name: String
        if !format.isDisjoint(with: .allPyroWave) {
            // PyroWave frames go from the core straight to the GPU decoder (Android: the native PyroWave renderer)
            let colours = colours.withLock { $0 }
            guard let stream = PyroWaveStream(
                width: width, height: height, chroma444: !format.isDisjoint(with: .yuv444), tenBit: tenBit,
                fullRange: colours.range == .full, colorSpace: colours.space, renderer: renderer)
            else {
                DiagLog.w("PyroWave", "Unable to create the PyroWave decoder for \(width)x\(height)")
                return false
            }
            pyroWave = stream
            samples = nil
            // DELOS Pearl's bit-rate input reads H.264, HEVC and AV1 streams; a PyroWave picture is upscaled without it
            pearlQuality = nil
            renderer.setPearlQuality(nil)
            name = "PyroWave"
        } else {
            guard let codec = Self.codec(for: format) else { return false }
            let quality = PearlQuality(
                width: width, height: height, bitrateKbps: configuredBitrateKbps.load(ordering: .relaxed), fps: frameRate,
                codec: codec)
            pearlQuality = quality
            renderer.setPearlQuality(quality)
            samples = VideoSamples(codec: codec)
            pyroWave = nil
            switch codec {
            case .h264: name = "H.264"
            case .hevc: name = "HEVC"
            case .av1: name = "AV1"
            }
        }
        threadRaised = false
        consoleIndex = nil
        statistics.configure(width: width, height: height, codec: name, renderer: renderer.name)
        renderer.flush()
        renderer.setHDR(tenBit)
        // The frame rate the core negotiated with the host: the one the stream asked for
        perf?.begin(requestedFPS: frameRate)
        return true
    }

    private func updateHDR(_ active: Bool) {
        guard active || hdrActive else { return }
        hdrActive = active
        samples?.setHDRMetadata(active ? hdrMetadata() : nil)
    }

    public func start() {}
    public func stop() {}

    public func cleanup() {
        // The frames still on the GPU reach the renderer before it is flushed
        pyroWave?.finish()
        pyroWave = nil
        pyroWaveMetadata = nil
        renderer.setHDR(false)
        hdrActive = false
        samples = nil
        frame = []
        segments = []
        renderer.flush()
        perf?.end()
    }

    public func submit(_ unit: borrowing DecodeUnit) -> DecodeResult {
        guard samples != nil || pyroWave != nil else { return .ok }
        if !threadRaised {
            Self.raiseCurrentThread()
            threadRaised = true
        }
        let started = perf == nil ? 0 : DispatchTime.now().uptimeNanoseconds
        // The frame complete on the renderers' clock (the host clock): when its last packet arrived (Moonlight's start of
        // the client's time, the total latency's client part)
        let completeAt = unit.completeAgeUs.map { CACurrentMediaTime() - Double($0) / 1_000_000 }
        perf?.received(
            frameNumber: unit.frameNumber, bytes: unit.fullLength, firstPacketUs: unit.receiveTimeUs,
            completeUs: unit.enqueueTimeUs, hostTimeUs: unit.presentationTimeUs)
        statistics.record(
            frameNumber: UInt32(truncatingIfNeeded: unit.frameNumber), bytes: unit.fullLength,
            hostLatencyTenths: unit.hostProcessingLatencyTenthsOfMs, hdr: unit.hdrActive, completeUs: unit.enqueueTimeUs)
        pearlQuality?.add(frameNumber: unit.frameNumber, bytes: unit.fullLength)
        frame.removeAll(keepingCapacity: true)
        frame.reserveCapacity(unit.fullLength)
        let pyroWave = pyroWave
        segments.removeAll(keepingCapacity: true)
        unit.forEachBuffer { type, bytes in
            if pyroWave != nil {
                segments.append(PyroWaveFraming.Segment(
                    offset: frame.count, size: bytes.count, lost: type == .lost, recordStart: type == .recordStart))
            }
            frame.append(contentsOf: UnsafeBufferPointer(
                start: bytes.baseAddress?.assumingMemoryBound(to: UInt8.self), count: bytes.count))
        }
        let hostTimeUs = unit.presentationTimeUs
        if let pyroWave {
            let hdr = unit.hdrActive
            record(unit, completeAt: completeAt, keyFrame: false)
            if hdr != hdrActive || (hdr && unit.isIDRFrame) {
                hdrActive = hdr
                pyroWaveMetadata = hdr ? hdrMetadata() : nil
            }
            _ = frame.withUnsafeBytes {
                pyroWave.submit(
                    $0, segments: segments, criticalPackets: Int(unit.pyroWaveCriticalPackets), hdr: hdr,
                    metadata: pyroWaveMetadata, sourceTime: Double(hostTimeUs) / 1_000_000, completeAt: completeAt)
            }
            if let perf { perf.submitted(seconds: Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000) }
            // Every PyroWave frame is independent: never ask the host for a key frame
            return .ok
        }
        readQp(frame, ptsUs: hostTimeUs)
        let keyFrame = unit.isIDRFrame
        // Each key frame is where the picture's description may change: the host's HDR mode and metadata are read then
        if keyFrame { updateHDR(unit.hdrActive) }
        let sample = frame.withUnsafeBytes { try? samples!.sample(for: $0, keyFrame: keyFrame, hostTimeUs: hostTimeUs) }
        record(unit, completeAt: completeAt, keyFrame: keyFrame)
        let accepted = sample.map { renderer.enqueue($0, completeAt: completeAt) } ?? false
        if let perf { perf.submitted(seconds: Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000) }
        return accepted ? .ok : .needIDRFrame
    }

    /// The stream test's record of a frame, just before the renderer gets it.
    private func record(_ unit: borrowing DecodeUnit, completeAt: Double?, keyFrame: Bool) {
        probe?.received(
            number: unit.frameNumber, hostUs: unit.presentationTimeUs, complete: completeAt, handed: CACurrentMediaTime(),
            bytes: unit.fullLength, keyFrame: keyFrame)
    }

    /// The assembled frame's quantiser for DELOS Pearl (Android `submitDecodeUnit`'s `streamQp.add`), the presentation time
    /// `ptsUs` its picture goes into the decoder with (`streamQp.queued`: Pearl finds the drawn picture's record by it,
    /// ``StreamQp/drawn(ptsUs:)``), and its 5 s summary.
    private func readQp(_ unit: [UInt8], ptsUs: UInt64?) {
        guard let qp = pearlQuality?.qp else { return }
        unit.withUnsafeBytes { qp.add($0) }
        if let ptsUs { qp.queued(ptsUs: ptsUs) }
        if let line = qp.takeSummary(nowMs: DispatchTime.now().uptimeNanoseconds / 1_000_000) { DiagLog.i("Stream", line) }
    }

    /// One frame that is already a whole Annex B access unit (a PlayStation stream's, which does not come through the core):
    /// the same path as ``submit(_:)`` without the core's buffer chain. `frameNumber` is the console's 16-bit frame index,
    /// `receiveTimeUs` its first packet's arrival, `hostTimeUs` the frame's source time on the receive clock
    /// (``DecodedFrame/sourceTime``); `hdr` is the stream's dynamic range (no metadata). The frame is complete now: the
    /// console's assembler hands it over as its last piece arrives.
    public func submit(annexB frame: [UInt8], frameNumber: Int, keyFrame: Bool, receiveTimeUs: UInt64, hostTimeUs: UInt64,
                       hdr: Bool) -> DecodeResult {
        guard samples != nil else { return .ok }
        let completeAt = CACurrentMediaTime()
        if !threadRaised {
            Self.raiseCurrentThread()
            threadRaised = true
        }
        let started = perf == nil ? 0 : DispatchTime.now().uptimeNanoseconds
        if let perf {
            let index = frameNumber & 0xFFFF
            var wraps = consoleIndex?.wraps ?? 0
            if let last = consoleIndex?.last, index < last, last - index > 0x8000 { wraps += 1 }
            consoleIndex = (index, wraps)
            perf.received(frameNumber: wraps << 16 | index, bytes: frame.count, firstPacketUs: receiveTimeUs,
                          completeUs: started / 1000, hostTimeUs: hostTimeUs)
        }
        statistics.record(frameNumber: UInt32(truncatingIfNeeded: frameNumber), bytes: frame.count, hostLatencyTenths: 0, hdr: hdr,
                          completeUs: DispatchTime.now().uptimeNanoseconds / 1000)
        pearlQuality?.add(frameNumber: frameNumber, bytes: frame.count)
        readQp(frame, ptsUs: hostTimeUs)
        if keyFrame, hdr != hdrActive { hdrActive = hdr; renderer.setHDR(hdr) }
        let sample = frame.withUnsafeBytes { try? samples!.sample(for: $0, keyFrame: keyFrame, hostTimeUs: hostTimeUs) }
        let accepted = sample.map { renderer.enqueue($0, completeAt: completeAt) } ?? false
        if let perf { perf.submitted(seconds: Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000) }
        return accepted ? .ok : .needIDRFrame
    }
}

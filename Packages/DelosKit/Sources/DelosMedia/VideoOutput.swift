import DelosCore
import Foundation
import Synchronization

/// Receives the core's video frames and shows them with a ``VideoRenderer``. The core calls it on its video thread,
/// one call at a time, so its state needs no lock. It runs on the core's receive thread (direct submit), so a frame
/// costs one copy out of the core's buffers into storage kept from frame to frame, and one into the sample's block.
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
    /// A console's 16-bit frame index unwrapped for StreamPerf's gap count: the last index and the wraps so far.
    private var consoleIndex: (last: Int, wraps: Int)?
    /// The bitrate the stream was configured with (kilobits per second): DELOS Pearl's bit-rate input until the first frame.
    private let configuredBitrateKbps = Atomic(0)
    /// DELOS Pearl's bit-rate input (#116), measured from the frames' sizes; made per stream in ``setup(format:width:height:frameRate:)``.
    private var pearlQuality: PearlQuality?

    public convenience init(
        renderer: any VideoRenderer, supportedFormats: VideoFormats,
        hdrMetadata: @escaping @Sendable () -> HDRMetadata? = HDRMetadata.current
    ) {
        self.init(renderer: renderer, supportedFormats: supportedFormats, hdrMetadata: hdrMetadata, perf: StreamPerf.standard)
    }

    init(
        renderer: any VideoRenderer, supportedFormats: VideoFormats, hdrMetadata: @escaping @Sendable () -> HDRMetadata?,
        perf: StreamPerf?
    ) {
        self.renderer = renderer
        self.supportedFormats = supportedFormats
        self.hdrMetadata = hdrMetadata
        self.perf = perf
    }

    /// Direct submit only. Reference frame invalidation (HEVC/AV1) stays off until it is verified against a real PC: with
    /// it advertised, an AV1 stream to the owner's PC failed in the RTSP handshake (2026-11-18).
    public var capabilities: VideoDecoderCapabilities { [.directSubmit] }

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

    /// The bitrate the next stream is configured with, before it starts (Android `prefs.bitrate`).
    public func configure(bitrateKbps: Int) { configuredBitrateKbps.store(bitrateKbps, ordering: .relaxed) }

    public func setup(format: VideoFormats, width: Int, height: Int, frameRate: Int) -> Bool {
        guard let codec = Self.codec(for: format) else { return false }
        let quality = PearlQuality(
            width: width, height: height, bitrateKbps: configuredBitrateKbps.load(ordering: .relaxed), fps: frameRate,
            codec: codec)
        pearlQuality = quality
        renderer.setPearlQuality(quality)
        samples = VideoSamples(codec: codec)
        threadRaised = false
        consoleIndex = nil
        let name: String
        switch codec {
        case .h264: name = "H.264"
        case .hevc: name = "HEVC"
        case .av1: name = "AV1"
        }
        statistics.configure(width: width, height: height, codec: name, renderer: renderer.name)
        renderer.flush()
        renderer.setHDR(!format.isDisjoint(with: .tenBit))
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
        renderer.setHDR(false)
        hdrActive = false
        samples = nil
        frame = []
        renderer.flush()
        perf?.end()
    }

    public func submit(_ unit: borrowing DecodeUnit) -> DecodeResult {
        guard samples != nil else { return .ok }
        if !threadRaised {
            Self.raiseCurrentThread()
            threadRaised = true
        }
        let started = perf == nil ? 0 : DispatchTime.now().uptimeNanoseconds
        perf?.received(
            frameNumber: unit.frameNumber, bytes: unit.fullLength, firstPacketUs: unit.receiveTimeUs,
            completeUs: unit.enqueueTimeUs, hostTimeUs: unit.presentationTimeUs)
        statistics.record(
            frameNumber: UInt32(truncatingIfNeeded: unit.frameNumber), bytes: unit.fullLength,
            hostLatencyTenths: unit.hostProcessingLatencyTenthsOfMs, hdr: unit.hdrActive, completeUs: unit.enqueueTimeUs)
        pearlQuality?.add(frameNumber: unit.frameNumber, bytes: unit.fullLength)
        frame.removeAll(keepingCapacity: true)
        frame.reserveCapacity(unit.fullLength)
        unit.forEachBuffer { _, bytes in
            frame.append(contentsOf: UnsafeBufferPointer(
                start: bytes.baseAddress?.assumingMemoryBound(to: UInt8.self), count: bytes.count))
        }
        let hostTimeUs = unit.presentationTimeUs
        readQp(frame, ptsUs: hostTimeUs)
        let keyFrame = unit.isIDRFrame
        // Each key frame is where the picture's description may change: the host's HDR mode and metadata are read then
        if keyFrame { updateHDR(unit.hdrActive) }
        let sample = frame.withUnsafeBytes { try? samples!.sample(for: $0, keyFrame: keyFrame, hostTimeUs: hostTimeUs) }
        let accepted = sample.map { renderer.enqueue($0) } ?? false
        if let perf { perf.submitted(seconds: Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000) }
        return accepted ? .ok : .needIDRFrame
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
    /// (``DecodedFrame/sourceTime``); `hdr` is the stream's dynamic range (no metadata).
    public func submit(annexB frame: [UInt8], frameNumber: Int, keyFrame: Bool, receiveTimeUs: UInt64, hostTimeUs: UInt64,
                       hdr: Bool) -> DecodeResult {
        guard samples != nil else { return .ok }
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
        let accepted = sample.map { renderer.enqueue($0) } ?? false
        if let perf { perf.submitted(seconds: Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000) }
        return accepted ? .ok : .needIDRFrame
    }
}

@preconcurrency import AVFoundation
import COpus
import DelosCore
import Foundation

/// The device microphone for a PlayStation console's voice chat (PsMicrophone of DELOS for Android, spec 8.5): 10 ms frames of
/// 48 kHz mono with the system's voice processing (echo cancelling), each encoded as a 40-byte Opus packet (restricted low delay,
/// constant 32 kbit/s) and handed to `send`. Only packets of exactly that size go out: the console drops others. The caller
/// holds the microphone permission. Not on Apple TV (no microphone input for apps).
public final class MicrophoneCapture: @unchecked Sendable {
    public static let frame = 480
    public static let packet = 40
    private static let rate = 48_000.0
    private static let bitrate: Int32 = 32_000

    private let send: @Sendable ([UInt8]) -> Void
    private let engine = AVAudioEngine()
    private var encoder: OpaquePointer?
    private var converter: AVAudioConverter?
    private var pending: [Int16] = []
    private let lock = NSLock()
    private var mutedFlag = false
    private var tapInstalled = false
    /// Serialize engine start/route recovery/stop without ever blocking capture on this lock.
    private let lifecycle = NSRecursiveLock()
    private var routeObserver: (any NSObjectProtocol)?
    private let recovery: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "io.github.meitoncz.delos.microphone.restart"
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    /// Whether frames are dropped instead of sent (the stream menu's microphone mute).
    public var muted: Bool {
        get { lock.withLock { mutedFlag } }
        set { lock.withLock { mutedFlag = newValue } }
    }

    public init(send: @escaping @Sendable ([UInt8]) -> Void) {
        self.send = send
    }

    deinit {
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        recovery.cancelAllOperations()
    }

    /// Starts capturing. The stream owns and prepares the audio session before playback or capture starts.
    public func start() throws -> Bool {
        #if os(tvOS)
        return false
        #else
        lifecycle.lock()
        defer { lifecycle.unlock() }
        var error: Int32 = 0
        guard let enc = opus_encoder_create(Int32(Self.rate), 1, OPUS_APPLICATION_RESTRICTED_LOWDELAY, &error), error == OPUS_OK else {
            return false
        }
        encoder = enc
        delos_opus_set_cbr(enc, Self.bitrate)
        let input = engine.inputNode
        // Voice processing switches the session to voice chat, which has a volume of its own: the app's own session
        // change for the volume dial (AudioSessionChanges), as is starting the engine with it
        do { try AudioSessionChanges.during { try input.setVoiceProcessingEnabled(true) } } catch { stop(); throw error }
        let native = input.outputFormat(forBus: 0)
        guard let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.rate, channels: 1, interleaved: true),
              let conv = AVAudioConverter(from: native, to: target) else { stop(); return false }
        converter = conv
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(native.sampleRate / 100), format: native) { [weak self] buffer, _ in
            // On the tap's own thread: one 10 ms buffer converts and encodes in well under its duration
            self?.lock.withLock { self?.convertAndEncode(buffer, to: target) }
        }
        tapInstalled = true
        do { try AudioSessionChanges.during { try engine.start() } } catch { stop(); throw error }
        // A USB output escape also changes the input to the built-in microphone. AVAudioEngine stops on hardware
        // configuration changes; restart the existing fixed-format tap so console voice chat survives that change.
        routeObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                object: engine, queue: nil) { [weak self] _ in
            self?.recovery.addOperation { [weak self] in self?.restartAfterRouteChange() }
        }
        return true
        #endif
    }

    private func restartAfterRouteChange() {
        lifecycle.lock()
        defer { lifecycle.unlock() }
        guard tapInstalled, !engine.isRunning else { return }
        do {
            try engine.start()
            DiagLog.i("Audio", "PlayStation microphone restarted after route change")
        } catch { DiagLog.e("Audio", "PlayStation microphone route recovery failed: \(error)") }
    }

    private func convertAndEncode(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) {
        guard let converter, let encoder else { return }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Self.rate / buffer.format.sampleRate) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var consumed = false
        converter.convert(to: out, error: nil) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard let samples = out.int16ChannelData?[0] else { return }
        pending.append(contentsOf: UnsafeBufferPointer(start: samples, count: Int(out.frameLength)))
        var packet = [UInt8](repeating: 0, count: 256)
        while pending.count >= Self.frame {
            let length = pending.withUnsafeBufferPointer { pcm in
                packet.withUnsafeMutableBufferPointer { opus_encode(encoder, pcm.baseAddress!, Int32(Self.frame), $0.baseAddress!, 256) }
            }
            pending.removeFirst(Self.frame)
            if length == Int32(Self.packet), !mutedFlag { send(Array(packet.prefix(Self.packet))) }
        }
    }

    public func stop() {
        lifecycle.lock()
        defer { lifecycle.unlock() }
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        routeObserver = nil
        recovery.cancelAllOperations()
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        engine.stop()
        lock.withLock {
            if let encoder { opus_encoder_destroy(encoder) }
            encoder = nil
            converter = nil
            pending = []
        }
    }
}

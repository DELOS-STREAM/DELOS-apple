@preconcurrency import AVFoundation
import COpus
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

    /// Whether frames are dropped instead of sent (the stream menu's microphone mute).
    public var muted: Bool {
        get { lock.withLock { mutedFlag } }
        set { lock.withLock { mutedFlag = newValue } }
    }

    public init(send: @escaping @Sendable ([UInt8]) -> Void) {
        self.send = send
    }

    /// Starts capturing; false when the microphone or the encoder is not available.
    public func start() -> Bool {
        #if os(tvOS)
        return false
        #else
        var error: Int32 = 0
        guard let enc = opus_encoder_create(Int32(Self.rate), 1, OPUS_APPLICATION_RESTRICTED_LOWDELAY, &error), error == OPUS_OK else {
            return false
        }
        encoder = enc
        delos_opus_set_cbr(enc, Self.bitrate)
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers])
        try? session.setActive(true)
        #endif
        let input = engine.inputNode
        try? input.setVoiceProcessingEnabled(true)
        let native = input.outputFormat(forBus: 0)
        guard let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.rate, channels: 1, interleaved: true),
              let conv = AVAudioConverter(from: native, to: target) else { stop(); return false }
        converter = conv
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(native.sampleRate / 100), format: native) { [weak self] buffer, _ in
            // On the tap's own thread: one 10 ms buffer converts and encodes in well under its duration
            self?.lock.withLock { self?.convertAndEncode(buffer, to: target) }
        }
        do { try engine.start() } catch { stop(); return false }
        return true
        #endif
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
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        lock.withLock {
            if let encoder { opus_encoder_destroy(encoder) }
            encoder = nil
            converter = nil
            pending = []
        }
    }
}

@preconcurrency import AVFoundation
import COpus
import DelosCore
import Foundation
import Synchronization
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The system's permission to record, which the player can take back at any time. Not on Apple TV (no microphone input for apps).
public struct MicrophonePermission: Sendable {
    /// Whether it is granted now; asks nobody.
    public let isGranted: @Sendable () -> Bool
    /// Asks the player the first time; afterwards what he answered then or set since.
    public let request: @Sendable () async -> Bool

    public init(isGranted: @escaping @Sendable () -> Bool, request: @escaping @Sendable () async -> Bool) {
        (self.isGranted, self.request) = (isGranted, request)
    }

    #if os(tvOS)
    public static let system = MicrophonePermission(isGranted: { false }, request: { false })
    #else
    public static let system = MicrophonePermission(
        isGranted: { AVAudioApplication.shared.recordPermission == .granted }, request: { await AVAudioApplication.requestRecordPermission() })
    #endif
}

/// The device's microphone as ``MicrophoneCapture`` uses it, one call at a time.
protocol MicrophoneInput: AnyObject {
    /// It records now: the system stops it with a changed device, an interruption or a reset of its audio services.
    var isRunning: Bool { get }
    /// What the device records in now; nil where there is nothing to record with.
    var hardware: AVAudioFormat? { get }
    /// Takes the device of now in place of the one before, not recording yet; its buffers go to [tap] on a thread of their own. Returns their
    /// format.
    func open(_ tap: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws -> AVAudioFormat
    func start() throws
    func close()
}

enum MicrophoneFailure: Error { case noEncoder, noInput, notRecording }

/// An `AVAudioEngine` with the system's voice processing (echo cancelling).
private final class EngineMicrophone: MicrophoneInput {
    private var engine: AVAudioEngine?
    var isRunning: Bool { engine?.isRunning == true }
    var hardware: AVAudioFormat? { engine.flatMap(Self.hardware) }

    /// A tap in a format without a rate or a channel (no device, or the session is not for recording) raises an exception.
    private static func hardware(of engine: AVAudioEngine) -> AVAudioFormat? {
        let format = engine.inputNode.inputFormat(forBus: 0)
        return format.sampleRate > 0 && format.channelCount > 0 ? format : nil
    }

    /// With an engine of its own each time: the nodes of a used one keep the formats of the device before, and those of before a reset are dead.
    func open(_ tap: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws -> AVAudioFormat {
        close()
        let engine = AVAudioEngine()
        guard Self.hardware(of: engine) != nil else { throw MicrophoneFailure.noInput }
        let input = engine.inputNode
        // Voice processing switches the session to voice chat, which has a volume of its own: the app's own session
        // change for the volume dial (AudioSessionChanges), as is starting the engine with it
        try AudioSessionChanges.during { try input.setVoiceProcessingEnabled(true) }
        let native = input.outputFormat(forBus: 0)
        guard native.sampleRate > 0, native.channelCount > 0 else { throw MicrophoneFailure.noInput }
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(native.sampleRate / 100), format: native) { buffer, _ in tap(buffer) }
        self.engine = engine
        return native
    }

    func start() throws {
        guard let engine else { throw MicrophoneFailure.noInput }
        try AudioSessionChanges.during { try engine.start() }
    }

    func close() {
        guard let engine else { return }
        self.engine = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

/// The device microphone for a PlayStation console's voice chat (PsMicrophone of DELOS for Android, spec 8.5): 10 ms frames of
/// 48 kHz mono with the system's voice processing (echo cancelling), each encoded as a 40-byte Opus packet (restricted low delay,
/// constant 32 kbit/s) and handed to `send`. Only packets of exactly that size go out: the console drops others. The caller
/// holds the microphone permission. Not on Apple TV (no microphone input for apps).
///
/// The system stops the microphone with a changed device, a call or a reset of its audio services. It records again at the next good moment, by
/// the rules the stream's sound has (``AudioRestarter``): the interruption ended, the session can be activated or was set up anew, the app is in
/// front; muted as it was, and never after ``stop()``.
public final class MicrophoneCapture: @unchecked Sendable {
    public static let frame = 480
    public static let packet = 40
    private static let rate = 48_000.0
    private static let bitrate: Int32 = 32_000
    /// Failed attempts a changed configuration alone may cause one after another: opening the microphone changes the configuration itself.
    static let changeLimit = 3

    private let send: @Sendable ([UInt8]) -> Void
    private let permitted: @Sendable () -> Bool
    private let activate: @Sendable () -> Bool
    private let activateAgain: TimeInterval
    /// Guards what the tap's thread uses: the encoder, the converter, the samples waiting and the mute.
    private let lock = NSLock()
    private var encoder: OpaquePointer?
    private var converter: AVAudioConverter?
    private var pending: [Int16] = []
    private var mutedFlag = false
    /// Whether the microphone records, for the stream menu: never waits for a restart in progress.
    private let recording = Atomic<Bool>(false)
    /// Used by ``start()``, then under the restarter's lock, and by ``stop()`` once nothing restarts any more.
    private let input: any MicrophoneInput
    /// What the device recorded in when the microphone last started; nil: it did not, and is opened anew.
    private var opened: AVAudioFormat?
    private var restarter: AudioRestarter?
    private var observers: [any NSObjectProtocol] = []
    /// The events arrive here, one after another, never on the thread that posts them: starting the engine posts some itself.
    private let events: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "io.github.meitoncz.delos.microphone.restart"
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    // The events queue's
    private var failures = 0
    private var activationWaits = false

    /// Whether frames are dropped instead of sent (the stream menu's microphone mute).
    public var muted: Bool {
        get { lock.withLock { mutedFlag } }
        set { lock.withLock { mutedFlag = newValue } }
    }

    /// Whether the microphone records, muted or not: false before ``start()`` and while the system keeps it stopped.
    public var isRecording: Bool { recording.load(ordering: .acquiring) }

    public convenience init(send: @escaping @Sendable ([UInt8]) -> Void) {
        self.init(EngineMicrophone(), permitted: MicrophonePermission.system.isGranted, activate: Self.activateSession, send: send)
    }

    /// [activateAgain]: seconds until a refused activation is tried again.
    init(_ input: any MicrophoneInput, permitted: @escaping @Sendable () -> Bool, activate: @escaping @Sendable () -> Bool, activateAgain: TimeInterval = 1,
         send: @escaping @Sendable ([UInt8]) -> Void) {
        (self.input, self.permitted, self.activate, self.activateAgain, self.send) = (input, permitted, activate, activateAgain, send)
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        if let encoder { opus_encoder_destroy(encoder) }
    }

    /// Starts capturing. The stream owns and prepares the audio session before playback or capture starts.
    public func start() throws {
        #if os(tvOS)
        throw MicrophoneFailure.noInput
        #else
        var error: Int32 = 0
        guard let made = opus_encoder_create(Int32(Self.rate), 1, OPUS_APPLICATION_RESTRICTED_LOWDELAY, &error), error == OPUS_OK else {
            throw MicrophoneFailure.noEncoder
        }
        delos_opus_set_cbr(made, Self.bitrate)
        lock.withLock { encoder = made }
        do { try record() } catch { stop(); throw error }
        recording.store(true, ordering: .releasing)
        let restarter = AudioRestarter(isRunning: { [weak self] in
            guard let self else { return false }
            let runs = input.isRunning
            recording.store(runs, ordering: .releasing)
            return runs
        }, activate: { [weak self] in
            guard let self else { return false }
            guard permitted() else {
                DiagLog.w("Audio", "PlayStation microphone is not permitted any more")
                return false
            }
            if activate() { return true }
            activationRefused()
            return false
        }, restart: { [weak self] in
            self?.recordAgain() == true
        }, rebuild: { [weak self] in
            self?.opened = nil
            return self?.recordAgain() == true
        })
        restarter.setWanted(true)
        self.restarter = restarter
        observe()
        #endif
    }

    /// Ends the capture: a restart in progress is waited for, and none follows.
    public func stop() {
        restarter?.setWanted(false)
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        events.cancelAllOperations()
        recording.store(false, ordering: .releasing)
        input.close()
        opened = nil
        lock.withLock {
            if let encoder { opus_encoder_destroy(encoder) }
            encoder = nil
            converter = nil
            pending = []
        }
    }

    /// The stream's audio session was set up anew (after a reset of the system's audio services it is not one for recording until then).
    public func sessionRenewed() { tell(.retry) }

    private static func activateSession() -> Bool {
        #if !os(macOS)
        do {
            // The console owns the category, not activation after an interruption.
            try AudioSessionChanges.during { try AVAudioSession.sharedInstance().setActive(true) }
        } catch {
            DiagLog.w("Audio", "Microphone: audio session activation failed: \(error)")
            return false
        }
        #endif
        return true
    }

    // MARK: Recording

    /// Records with the device of now: the microphone as it is open, or, when the device records in another format than before or that one does
    /// not start, opened anew with a tap and a converter for it.
    private func record() throws {
        if opened != nil, input.hardware == opened, (try? input.start()) != nil, input.isRunning { return }
        opened = nil
        let native = try input.open { [weak self] buffer in
            // On the tap's own thread: one 10 ms buffer converts and encodes in well under its duration
            self?.lock.withLock { self?.convertAndEncode(buffer) }
        }
        guard let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.rate, channels: 1, interleaved: true),
              let made = AVAudioConverter(from: native, to: target) else { throw MicrophoneFailure.noInput }
        lock.withLock {
            converter = made
            pending = []
        }
        try input.start()
        guard input.isRunning else { throw MicrophoneFailure.notRecording }
        opened = input.hardware
    }

    /// Under the restarter's lock.
    private func recordAgain() -> Bool {
        do {
            try record()
            failures = 0
            recording.store(true, ordering: .releasing)
            DiagLog.i("Audio", "PlayStation microphone records again")
            return true
        } catch {
            failures += 1
            recording.store(false, ordering: .releasing)
            DiagLog.e("Audio", "PlayStation microphone does not record: \(error)")
            return false
        }
    }

    // MARK: Events

    private func observe() {
        let center = NotificationCenter.default
        func watch(_ name: Notification.Name, object: Any? = nil, _ event: @escaping @Sendable (Notification) -> AudioRestarter.Event?) {
            observers.append(center.addObserver(forName: name, object: object, queue: nil) { [weak self] notification in
                if let event = event(notification) { self?.tell(event) }
            })
        }
        // A USB output escape also changes the input to the built-in microphone, and the engine stops. The change of the
        // stream's other engine says the same of the hardware.
        watch(.AVAudioEngineConfigurationChange) { _ in .configurationChange }
        #if os(macOS)
        watch(NSApplication.didBecomeActiveNotification) { _ in .appBecameActive }
        #else
        watch(UIApplication.didBecomeActiveNotification) { _ in .appBecameActive }
        let session = AVAudioSession.sharedInstance()
        watch(AVAudioSession.mediaServicesWereResetNotification, object: session) { _ in .mediaServicesReset }
        watch(AVAudioSession.interruptionNotification, object: session) { notification in
            let type = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            return switch type {
            case .began: .interruptionBegan
            case .ended: .interruptionEnded(shouldResume: true)
            default: nil
            }
        }
        #endif
    }

    func tell(_ event: AudioRestarter.Event) {
        events.addOperation { [weak self] in self?.handle(event) }
    }

    private func handle(_ event: AudioRestarter.Event) {
        switch event {
        case .configurationChange: if failures >= Self.changeLimit { return }
        case .interruptionBegan: recording.store(false, ordering: .releasing)
        default: failures = 0
        }
        restarter?.handle(event)
    }

    /// Another app may hold the sound for a moment longer than its interruption: asked again until the session is active, unless the next
    /// interruption begins.
    private func activationRefused() {
        guard !activationWaits else { return }
        activationWaits = true
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + activateAgain) { [weak self] in
            self?.events.addOperation { [weak self] in
                self?.activationWaits = false
                self?.handle(.probe(samples: 0, callbacks: 0))
            }
        }
    }

    /// Waits until every event so far was taken (tests).
    func settle() { events.waitUntilAllOperationsAreFinished() }

    /// Under ``lock``.
    private func convertAndEncode(_ buffer: AVAudioPCMBuffer) {
        guard let converter, let encoder else { return }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Self.rate / buffer.format.sampleRate) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return }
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
}

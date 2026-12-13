#if os(iOS)
import DelosCore
import Foundation

/// A Razer Kishi's rumble on an iPad: a ``RazerHapticsStream`` whose frames go through DELOS's haptics driver
/// (``KishiDriverLink``) and whose 30 ms clock is a dispatch timer. The stream keeps the device rules; the driver itself also
/// refuses anything but a stream frame and silences the pad when this output's connection closes (also when the output is
/// let go without ``close()``).
public final class KishiDriverOutput: Sendable {
    private let stream: RazerHapticsStream
    private let transport: DriverTransport

    /// [onDead]: the pad stayed silent through ``RazerHaptics/deadAfterUnanswered`` frames (it may need replugging); called
    /// once per silence, with the stream's lock held, on the thread that sent the frame.
    public init(link: KishiDriverLink, onDead: @escaping @Sendable () -> Void = {}) {
        transport = DriverTransport(link: link, onDead: onDead)
        stream = RazerHapticsStream(transport: transport)
        transport.stream = stream
    }

    /// Opens the running driver's connection; nil when the driver is not running.
    public static func open(onDead: @escaping @Sendable () -> Void = {}) -> KishiDriverOutput? {
        guard case let .success(link) = KishiDriverLink.open() else { return nil }
        return KishiDriverOutput(link: link, onDead: onDead)
    }

    /// The rumble from now on, each motor 0-255 (left = heavy, right = light).
    public func setLevels(left: Int, right: Int) {
        stream.setLevels(left: left, right: right)
    }

    /// One unit of DualSense haptics PCM to play as its waveform (``RazerHapticsStream/playWaveform(_:sampleRate:strength:)``).
    public func playWaveform(_ pcm: [UInt8], sampleRate: Int, strength: Int) {
        stream.playWaveform(pcm, sampleRate: sampleRate, strength: strength)
    }

    /// One interface click's frames (``RazerHapticsStream/playOnce(_:)``).
    public func playOnce(_ frames: [[UInt8]]) {
        stream.playOnce(frames)
    }

    /// What the driver counted.
    public func counters() -> KishiDriverLink.Counters? { transport.link.counters() }

    /// What the driver found on the pad (``KishiDriverLink/info()``).
    public func info() -> String? { transport.link.info() }

    /// What this output's sends returned, as one line for Debug info.
    public var sendSummary: String { transport.sendSummary }

    /// Stops a running rumble with the silent frame; the output sends nothing afterwards.
    public func close() {
        stream.close()
    }

    deinit {
        stream.close()
    }
}

/// The stream's transport: writes through the driver link, ticks on a dispatch timer.
private final class DriverTransport: RazerHapticsTransport, @unchecked Sendable {
    let link: KishiDriverLink
    weak var stream: RazerHapticsStream?
    private let queue = DispatchQueue(label: "io.github.meitoncz.delos.kishi-haptics", qos: .userInteractive)
    private let onDead: @Sendable () -> Void
    // Touched only by the stream's transport calls, which the stream makes under its lock
    private var timer: DispatchSourceTimer?
    private var echoes: UInt64 = 0
    private let statsLock = NSLock()
    private var sends = 0
    private var failedSends = 0
    private var lastFailure: Int32 = 0

    var sendSummary: String {
        statsLock.withLock { "app sends \(sends), failed \(failedSends), last failure \(String(format: "0x%08x", lastFailure))" }
    }

    init(link: KishiDriverLink, onDead: @escaping @Sendable () -> Void) {
        self.link = link
        self.onDead = onDead
    }

    deinit {
        timer?.cancel()
    }

    func send(_ report: [UInt8]) -> Bool {
        let (result, answered) = link.send(report)
        statsLock.withLock {
            sends += 1
            if result != KERN_SUCCESS {
                failedSends += 1
                lastFailure = result
            }
        }
        // The pad answers about 1 ms after a frame, so a frame's echo is counted by the next call: any new echo is an answer
        if answered > echoes {
            echoes = answered
            queue.async { [weak self] in self?.stream?.echo() }
        }
        return result == KERN_SUCCESS
    }

    func startTicks() {
        timer?.cancel()
        let source = DispatchSource.makeTimerSource(queue: queue)
        let period = DispatchTimeInterval.milliseconds(RazerHaptics.frameMilliseconds)
        source.schedule(deadline: .now() + period, repeating: period, leeway: .milliseconds(2))
        source.setEventHandler { [weak self] in self?.stream?.tick() }
        source.resume()
        timer = source
    }

    func stopTicks() {
        timer?.cancel()
        timer = nil
    }

    func silent() {
        DiagLog.w("Rumble", "Razer haptics: the Kishi stopped answering frames; they go on until it answers (\(state))")
    }

    func answering(after unanswered: Int) {
        DiagLog.i("Rumble", "Razer haptics: the Kishi answers again after \(unanswered) unanswered frames (\(state))")
    }

    /// The driver's counters and what this connection's sends returned, for the log.
    private var state: String {
        [link.counters()?.summary ?? "no driver counters", sendSummary].joined(separator: "; ")
    }

    func dead() {
        onDead()
    }
}
#endif

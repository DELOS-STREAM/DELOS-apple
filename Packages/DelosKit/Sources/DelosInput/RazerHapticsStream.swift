import Foundation

/// When frames go to a Kishi's haptics interface (``RazerHaptics``), ported 1:1 from DELOS for Android's
/// `RazerHapticsStream.java` (binding/input/razer). The device rules, from rumblebridge and the tests on the XL, live here so
/// every platform keeps them:
/// 1. Only stream frames (``RazerHaptics/report(leftBands:rightBands:)``: one band per channel, or two for DualSense
///    haptics' detail and deep body) are ever written; anything else (a query, a setting, another report) leaves the pad
///    silent until it is unplugged.
/// 2. While the rumble is audible, one 30 ms frame every 30 ms; when it stops, one silent frame at once. A frame plays for
///    30 ms only, so a sender that stalls or dies stops the motors by itself.
/// 3. Nothing while idle: idle keep-alive frames kept the pad awake through its 15-minute sleep and it then answered frames
///    without vibrating.
/// 4. The pad echoes every frame. ``RazerHaptics/silentAfterUnanswered`` frames in a row without an echo mean it stopped
///    answering (``RazerHapticsTransport/silent()``). The frames go on, because the pad comes back by itself: a Kishi V3 Pro
///    XL stopped answering everything, buttons and sticks too, after a few changes of its own vibration strength (Razer
///    button with L1/R1) and woke when a stick moved (iPad, 2026-12-13). Its next echo says so
///    (``RazerHapticsTransport/answering(after:)``) and the frames vibrate again. A pad still silent after
///    ``RazerHaptics/deadAfterUnanswered`` frames is reported once for replugging (``RazerHapticsTransport/dead()``), again
///    only after it has answered in between.
///
/// Three sources fill the frames: two-level rumble (``setLevels(left:right:)``), a DualSense haptics waveform
/// (``playWaveform(_:sampleRate:strength:)``, turned into keyframes by a ``SensaAnalyser``) and interface clicks of one or
/// more frames (``playOnce(_:)``). A click takes the next frames; while the waveform's frame vibrates it plays instead of the
/// levels; "audible" is any of them. The analyser runs on the tick, under the stream's lock.
///
/// The platform supplies the writes and a repeating 30 ms tick (``RazerHapticsTransport``); the stream is pure logic. Its
/// methods are safe from any thread (Java's `synchronized`: a recursive lock, so a transport may answer from inside a call).
public final class RazerHapticsStream: @unchecked Sendable {
    private let transport: any RazerHapticsTransport
    private let lock = NSRecursiveLock()
    private var left = 0
    private var right = 0
    private var streaming = false
    private var closed = false
    /// Frames written since the pad's last echo.
    private var unanswered = 0
    /// The frames of a click still to play, one per frame.
    private var once: ArraySlice<[UInt8]> = []
    /// The waveform's analyser, made with the first unit.
    private var sensa: SensaAnalyser?

    public init(transport: any RazerHapticsTransport) {
        self.transport = transport
    }

    /// The rumble to play from now on, each channel 0-255 (left = heavy motor, right = light motor). Starts the 30 ms frames
    /// when it becomes audible and sends the silent frame when it stops (once a waveform playing too has ended); a change
    /// while streaming goes out with the next tick.
    public func setLevels(left: Int, right: Int) {
        lock.withLock {
            if closed { return }
            self.left = max(0, min(255, left))
            self.right = max(0, min(255, right))
            let audible = RazerHaptics.audible(left: self.left, right: self.right)
            if audible && !streaming {
                start()
            } else if !audible && streaming && once.isEmpty && sensa?.isIdle ?? true {
                stopStreaming()
            }
        }
    }

    /// One unit of DualSense haptics PCM (signed 16-bit little-endian stereo at [sampleRate]: a PS5's 6 kHz or a PC's 48 kHz)
    /// to play as its waveform, at the user's controller rumble [strength] (0-100 %). Starts the frames on the first unit
    /// above the silence floor; the frames stop by themselves, with the silent frame, once the waveform's frame is silent.
    public func playWaveform(_ pcm: [UInt8], sampleRate: Int, strength: Int) {
        lock.withLock {
            if closed { return }
            let sensa = self.sensa ?? SensaAnalyser()
            self.sensa = sensa
            sensa.strength = max(0, min(100, strength))
            // Units that came while the pad was still are stale: the frames start at the unit that made them start
            if !streaming { sensa.discardQueued() }
            if sensa.feed(pcm, sampleRate: sampleRate) && !streaming { start() }
        }
    }

    /// Plays [frames], an interface click (``RazerHaptics/clickFrames(_:sensa:)``), as the next frames, back to back: the
    /// first at once while the pad is idle, else with the next tick, each in place of the waveform's or the levels' frame.
    /// The frames stop after the last with the silent frame when nothing else vibrates. A newer click replaces the frames of
    /// one still waiting.
    public func playOnce(_ frames: [[UInt8]]) {
        lock.withLock {
            if closed || frames.isEmpty { return }
            once = frames[...]
            if !streaming { start() }
        }
    }

    /// One tick of the 30 ms clock: the next frame with the waveform or the levels in effect, or the silent frame and the end
    /// of the ticks when neither vibrates any more.
    public func tick() {
        lock.withLock {
            if !streaming { return }
            if !sendFrame() { stopStreaming() }
        }
    }

    /// The pad answered a frame (input report 1 echoing it).
    public func echo() {
        lock.withLock {
            if unanswered > RazerHaptics.silentAfterUnanswered { transport.answering(after: unanswered) }
            unanswered = 0
        }
    }

    /// The interface goes away (unplugged, released at the end of a stream): a running rumble stops with the silent frame.
    public func close() {
        lock.withLock {
            if closed { return }
            if streaming { stopStreaming() }
            closed = true
        }
    }

    /// Whether frames are going out right now.
    public var isStreaming: Bool { lock.withLock { streaming } }

    private func start() {
        streaming = true
        if sendFrame() { transport.startTicks() } else { streaming = false }
    }

    /// Writes the next frame: a waiting click, else the waveform's while it vibrates, else the levels'. False, writing
    /// nothing, when none does.
    private func sendFrame() -> Bool {
        if let report = once.popFirst() {
            write(report)
            return true
        }
        if let frame = sensa?.nextFrame(), frame.audible {
            write(frame.twoBandReport)
            return true
        }
        guard RazerHaptics.audible(left: left, right: right) else { return false }
        write(RazerHaptics.report(left: left, right: right))
        return true
    }

    private func stopStreaming() {
        streaming = false
        transport.stopTicks()
        write(RazerHaptics.silentReport())
    }

    /// Writes one frame. The frames counted before it have had their time to be echoed (the pad answers in about 1 ms, the
    /// next frame comes 30 ms later), so a silence is reported before the frame that completes it.
    private func write(_ report: [UInt8]) {
        if unanswered == RazerHaptics.silentAfterUnanswered { transport.silent() }
        if unanswered == RazerHaptics.deadAfterUnanswered { transport.dead() }
        unanswered += 1
        _ = transport.send(report)
    }
}

/// What a platform does for a ``RazerHapticsStream``. Called with the stream's lock held.
public protocol RazerHapticsTransport: AnyObject, Sendable {
    /// Writes one 64-byte output report to the haptics interface; false when the write failed.
    func send(_ report: [UInt8]) -> Bool
    /// Starts calling ``RazerHapticsStream/tick()`` every ``RazerHaptics/frameMilliseconds`` ms until ``stopTicks()``.
    func startTicks()
    /// Stops the ticks; a tick already on its way is ignored by the stream.
    func stopTicks()
    /// The pad stopped answering (``RazerHaptics/silentAfterUnanswered`` frames in a row without an echo); the frames go on.
    func silent()
    /// The pad answers again after ``silent()``: its echo came [unanswered] frames after the one before.
    func answering(after unanswered: Int)
    /// The pad stayed silent through ``RazerHaptics/deadAfterUnanswered`` frames: tell the user once to replug it.
    func dead()
}

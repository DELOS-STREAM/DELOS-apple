import Foundation

/// When frames go to a Kishi's haptics interface (``RazerHaptics``), ported 1:1 from DELOS for Android's
/// `RazerHapticsStream.java` (binding/input/razer). The device rules, from rumblebridge and the tests on the XL, live here so
/// every platform keeps them:
/// 1. Only stream frames (``RazerHaptics/report(left:right:)``) are ever written; anything else (a query, a setting, another
///    report) leaves the pad silent until it is unplugged.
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

    public init(transport: any RazerHapticsTransport) {
        self.transport = transport
    }

    /// The rumble to play from now on, each channel 0-255 (left = heavy motor, right = light motor). Starts the 30 ms frames
    /// when it becomes audible and sends the silent frame when it stops; a change while streaming goes out with the next tick.
    public func setLevels(left: Int, right: Int) {
        lock.withLock {
            if closed { return }
            self.left = max(0, min(255, left))
            self.right = max(0, min(255, right))
            let audible = RazerHaptics.audible(left: self.left, right: self.right)
            if audible && !streaming {
                streaming = true
                sendFrame()
                transport.startTicks()
            } else if !audible && streaming {
                stopStreaming()
            }
        }
    }

    /// One tick of the 30 ms clock: the next frame with the levels in effect.
    public func tick() {
        lock.withLock {
            if !streaming { return }
            sendFrame()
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

    private func sendFrame() {
        write(RazerHaptics.report(left: left, right: right))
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

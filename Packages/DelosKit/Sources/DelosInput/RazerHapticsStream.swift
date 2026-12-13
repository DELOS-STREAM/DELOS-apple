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
/// 4. The pad echoes every frame. ``RazerHaptics/deadAfterUnanswered`` frames in a row without an echo mean the haptics are
///    dead: the stream stops for good and says so once (``RazerHapticsTransport/dead()``); a replugged pad gets a new stream.
///
/// The platform supplies the writes and a repeating 30 ms tick (``RazerHapticsTransport``); the stream is pure logic. Its
/// methods are safe from any thread (Java's `synchronized`: a recursive lock, so a transport may answer from inside a call).
public final class RazerHapticsStream: @unchecked Sendable {
    private let transport: any RazerHapticsTransport
    private let lock = NSRecursiveLock()
    private var left = 0
    private var right = 0
    private var streaming = false
    private var dead = false
    private var closed = false
    private var unanswered = 0

    public init(transport: any RazerHapticsTransport) {
        self.transport = transport
    }

    /// The rumble to play from now on, each channel 0-255 (left = heavy motor, right = light motor). Starts the 30 ms frames
    /// when it becomes audible and sends the silent frame when it stops; a change while streaming goes out with the next tick.
    public func setLevels(left: Int, right: Int) {
        lock.withLock {
            if closed || dead { return }
            self.left = max(0, min(255, left))
            self.right = max(0, min(255, right))
            let audible = RazerHaptics.audible(left: self.left, right: self.right)
            if audible && !streaming {
                streaming = true
                sendFrame()
                if streaming { transport.startTicks() }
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
        lock.withLock { unanswered = 0 }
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

    /// Whether the haptics stopped answering (until the pad is replugged).
    public var isDead: Bool { lock.withLock { dead } }

    private func sendFrame() {
        if unanswered >= RazerHaptics.deadAfterUnanswered {
            streaming = false
            dead = true
            transport.stopTicks()
            transport.dead()
            return
        }
        unanswered += 1
        _ = transport.send(RazerHaptics.report(left: left, right: right))
    }

    private func stopStreaming() {
        streaming = false
        transport.stopTicks()
        unanswered += 1
        _ = transport.send(RazerHaptics.silentReport())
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
    /// The haptics stopped answering: tell the user once to replug the controller.
    func dead()
}

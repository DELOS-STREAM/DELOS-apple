import Foundation
import QuartzCore
import Synchronization

/// Starts and stops a renderer's refreshes (``MetalDisplayLinkTicker``, ``VideoLayerTicker``, ``DrawableTicker``). A ticker has
/// one lifetime: a new attachment makes a new one, never starts a stopped one again.
protocol RefreshTicking: AnyObject, Sendable {
    func start()
    /// No callback runs or starts once this returns; `then` is called when the display link is gone from its thread.
    func stop(then: @escaping @Sendable () -> Void)
}

/// The renderer's refreshes: one ticker at a time. The next one starts only after the display link before it is invalidated:
/// two links on one `CAMetalLayer` share its drawables, and `nextDrawable()` throws while a link is attached.
final class RefreshTickerSlot: Sendable {
    private struct State {
        var current: (any RefreshTicking)?
        var leaving = false
        /// Starts when the leaving one is gone; a newer one replaces it before it ever ran.
        var next: (any RefreshTicking)?
    }

    private let state = Mutex(State())

    /// Stops the ticker that runs (its callback has returned when this returns) and starts `next` once it is gone.
    func replace(with next: (any RefreshTicking)?) {
        let (stops, starts, unused) = state.withLock { s -> ((any RefreshTicking)?, (any RefreshTicking)?, (any RefreshTicking)?) in
            if s.leaving {
                defer { s.next = next }
                return (nil, nil, s.next)
            }
            if let current = s.current {
                s.current = nil
                s.leaving = true
                s.next = next
                return (current, nil, nil)
            }
            s.current = next
            return (nil, next, nil)
        }
        unused?.stop {}
        stops?.stop { [self] in left() }
        starts?.start()
    }

    private func left() {
        let starts = state.withLock { s -> (any RefreshTicking)? in
            s.leaving = false
            s.current = s.next
            s.next = nil
            return s.current
        }
        starts?.start()
    }
}

/// The thread and run loop of one display link (the main thread is busy with the interface and would add its jitter to the
/// pictures).
final class RefreshThread: @unchecked Sendable {
    private enum Phase { case idle, running, stopping, ended }

    private let lock = NSLock()
    private var phase = Phase.idle
    private var loop: CFRunLoop?
    private var waiting: [@Sendable () -> Void] = []
    /// False once stopped; held during a callback.
    private let open = Mutex(true)

    /// Runs `attach` on a new thread (it adds the display link to the run loop) and keeps the loop running until ``stop(then:)``;
    /// what `attach` returned then ends the link on the same thread.
    func start(_ attach: @escaping @Sendable (RunLoop) -> () -> Void) {
        let starts = lock.withLock {
            guard phase == .idle else { return false }
            phase = .running
            return true
        }
        guard starts else { return }
        let thread = Thread { [self] in
            let runLoop = RunLoop.current
            lock.withLock { loop = CFRunLoopGetCurrent() }
            if isRunning {
                // Keeps the run loop alive between callbacks
                runLoop.add(Port(), forMode: .default)
                let detach = attach(runLoop)
                while isRunning {
                    autoreleasepool { _ = runLoop.run(mode: .default, before: Date(timeIntervalSinceNow: 0.25)) }
                }
                detach()
            }
            let calls = lock.withLock {
                phase = .ended
                loop = nil
                defer { waiting = [] }
                return waiting
            }
            calls.forEach { $0() }
        }
        thread.name = "DELOS display link"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private var isRunning: Bool { lock.withLock { phase == .running } }

    /// Runs `body` unless stopped. ``stop(then:)`` waits for it, so a replacement cannot encode into the old drawer concurrently.
    func callback(_ body: () -> Void) {
        open.withLock { if $0 { body() } }
    }

    func stop(then: @escaping @Sendable () -> Void) {
        open.withLock { $0 = false }
        let gone = lock.withLock {
            switch phase {
            case .idle, .ended:
                phase = .ended
                return true
            case .running, .stopping:
                phase = .stopping
                waiting.append(then)
                if let loop {
                    // A block, not CFRunLoopStop from here: the loop may be between two runs, where a stop would be lost
                    CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) { CFRunLoopStop(CFRunLoopGetCurrent()) }
                    CFRunLoopWakeUp(loop)
                }
                return false
            }
        }
        if gone { then() }
    }
}

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The display's frames as an async sequence, at the effects' rate (``CAFrameRateRange/effect(fps:)``; `CADisplayLink`), for a loop that
/// advances the welcome film or builds a list by itself: one step per frame shown, never a timer that drifts against the display and drops
/// or doubles frames. Nil where there is no display link (a Mac window without a screen yet).
@MainActor
final class DisplayFrames: NSObject {
    private var link: CADisplayLink?
    private var continuation: AsyncStream<Void>.Continuation?
    /// Which sequence is the last one.
    private var turn = 0

    /// A new sequence of frames; it ends, and the link stops, when the task iterating it is cancelled.
    func frames(rate: Int? = nil) -> AsyncStream<Void>? {
        stop()
        #if os(macOS)
        guard let link = NSScreen.main?.displayLink(target: self, selector: #selector(frame(_:))) else { return nil }
        #else
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        #endif
        link.preferredFrameRateRange = rate.map { CAFrameRateRange(minimum: Float($0), maximum: Float($0), preferred: Float($0)) } ?? .effect()
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        // It comes a moment later: by then the next sequence may have begun, whose link is not this one's to stop
        turn += 1
        continuation.onTermination = { [weak self, turn] _ in Task { @MainActor in if self?.turn == turn { self?.stop() } } }
        self.continuation = continuation
        link.add(to: .main, forMode: .common)
        self.link = link
        return stream
    }

    func stop() {
        link?.invalidate()
        link = nil
        // A sequence ended from here must not stop the link of the next one from its termination handler
        continuation?.onTermination = nil
        continuation?.finish()
        continuation = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        continuation?.yield()
    }
}

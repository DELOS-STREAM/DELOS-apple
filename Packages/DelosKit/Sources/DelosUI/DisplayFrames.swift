#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension CAFrameRateRange {
    /// Every refresh of the app's display (60 Hz at least): what motion the player drives asks for. A fixed 120 Hz cap drew
    /// 120 frames into 144 refreshes on a 144 Hz TV, a frame missing every sixth refresh while the covers glided
    /// (DELOS-apple#102).
    @MainActor static var fullDisplay: CAFrameRateRange {
        let rate = Float(max(AmbientSchedule.displayRefresh, 60))
        return CAFrameRateRange(minimum: 60, maximum: rate, preferred: rate)
    }
}

/// The display's frames as an async sequence, every refresh (``CAFrameRateRange/fullDisplay``; `CADisplayLink`), for a loop that
/// advances an animation by itself: one step per frame shown, never a timer that drifts against the display and drops
/// or doubles frames. Nil where there is no display link (a Mac window without a screen yet).
@MainActor
final class DisplayFrames: NSObject {
    private var link: CADisplayLink?
    private var continuation: AsyncStream<Void>.Continuation?

    /// A new sequence of frames; it ends, and the link stops, when the task iterating it is cancelled.
    func frames() -> AsyncStream<Void>? {
        stop()
        #if os(macOS)
        guard let link = NSScreen.main?.displayLink(target: self, selector: #selector(frame(_:))) else { return nil }
        #else
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        #endif
        link.preferredFrameRateRange = .fullDisplay
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.stop() } }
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

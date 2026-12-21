import DelosCore
import Foundation

/// The exported diagnostic log's low-frequency video readings. Unlike `StreamPerf`, it is also active in Release.
@MainActor
public final class StreamVideoLog {
    public static let standard = StreamVideoLog { DiagLog.i("Stream", $0) }

    private let write: (String) -> Void
    private var sampling: Task<Void, Never>?
    private var previous: VideoPresentationCounters?
    private var lastPlan: String?
    private var lastLayer: String?

    init(write: @escaping (String) -> Void) {
        self.write = write
    }

    public func plan(_ text: String, nativeSize: CGSize, nativeScale: CGFloat, maximumFramesPerSecond: Int) {
        let line = "video: \(text) native=\(Self.size(nativeSize)) nativeScale=\(Self.scalar(Double(nativeScale))) maxFPS=\(maximumFramesPerSecond)"
        guard line != lastPlan else { return }
        lastPlan = line
        write(line)
    }

    public func layer(renderer: String, pixelFormat: String, drawableSize: CGSize, colorSpace: String?) {
        let line = "video: layer renderer=\(renderer) pixelFormat=\(pixelFormat) drawable=\(Self.size(drawableSize)) "
            + "colorSpace=\(colorSpace ?? "-")"
        guard line != lastLayer else { return }
        lastLayer = line
        write(line)
    }

    /// Takes an immediate baseline, then one cumulative snapshot per ten seconds. The provider should not consume
    /// statistics-overlay windows. A missing sample does not discard the baseline.
    public func start(poll: @escaping @Sendable () async -> VideoPresentationCounters?) {
        sampling?.cancel()
        previous = nil
        sampling = Task { [weak self] in
            while !Task.isCancelled {
                let snapshot = await poll()
                guard !Task.isCancelled, self != nil else { return }
                if let snapshot { self?.counters(snapshot) }
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
            }
        }
    }

    public func stop() {
        sampling?.cancel()
        sampling = nil
        previous = nil
        lastPlan = nil
        lastLayer = nil
    }

    /// Records a baseline on first use and after a renderer reset; never emits lifetime counters as interval counts.
    public func counters(_ current: VideoPresentationCounters) {
        let baseline = previous
        previous = current
        guard let baseline,
              current.totalFrames >= baseline.totalFrames, current.droppedFrames >= baseline.droppedFrames else { return }
        let accounted = current.totalFrames - baseline.totalFrames
        let dropped = current.droppedFrames - baseline.droppedFrames
        guard dropped <= accounted else { return }
        var line = "video: counters shown=\(accounted - dropped) dropped=\(dropped)"
        func count(_ key: String, _ now: Int?, _ before: Int?) {
            if let now, let before, now >= before { line += " \(key)=\(now - before)" }
        }
        func seconds(_ key: String, _ now: Double?, _ before: Double?) {
            if let now, let before, now >= before { line += " \(key)=\(Self.scalar(now - before))" }
        }
        count("decoded", current.decodedFrames, baseline.decodedFrames)
        seconds("decodeSeconds", current.accumulatedDecodeSeconds, baseline.accumulatedDecodeSeconds)
        seconds("delaySeconds", current.accumulatedDelaySeconds, baseline.accumulatedDelaySeconds)
        count("refreshes", current.refreshes, baseline.refreshes)
        count("repeated", current.repeatedRefreshes, baseline.repeatedRefreshes)
        count("queuedSum", current.waitingSum, baseline.waitingSum)
        count("late", current.lateRefreshes, baseline.lateRefreshes)
        count("gpuBusy", current.gpuBusySkipped, baseline.gpuBusySkipped)
        if current.frameGeneration || baseline.frameGeneration {
            count("generated", current.generatedFrames, baseline.generatedFrames)
            count("pictures", current.pictures, baseline.pictures)
        }
        count("clientFrames", current.client?.frames, baseline.client?.frames)
        seconds("clientSeconds", current.client?.seconds, baseline.client?.seconds)
        write(line)
    }

    private static func scalar(_ value: Double) -> String { String(format: "%.3f", value) }

    private static func size(_ size: CGSize) -> String {
        String(format: "%.0fx%.0f", Double(size.width), Double(size.height))
    }
}

import Foundation
import Metal
import QuartzCore
import Synchronization

/// Keeps the GPU's clock up while DELOS Tide or the upscaler misses refreshes.
///
/// iPadOS and iOS lower the GPU's clock until the work just fills the time there is, about 20 s into a stream with the thermal state
/// nominal. Tide's pictures have a deadline every refresh, which a work that fills the whole time misses; a step whose refresh has
/// passed is left out, the load drops with it and the clock stays down: the owner's iPad Pro (M5) fell from 118 to 65 of 120 pictures
/// a second and never came back (2027-01-02). No API asks for a clock. So once the drawings come late, the time between them is filled
/// with a work of one small threadgroup, which the system counts as a busy GPU and which takes next to no power. It runs only while no
/// drawing is on the GPU and gives way within ``chunkSeconds``, and never in Low Power Mode or on a hot device. Filling from the
/// start gained nothing over this: with Tide and DELOS Pearl the clock settled at the same middle step.
final class GpuClockKeeper: Sendable {
    /// The judgement, separate from the GPU so it can be tested: late drawings start it, and it holds as long as the same work runs
    /// and the device may spend the power.
    struct Judge: Sendable {
        /// Drawings judged together (half a second at 120 Hz), and how many of them late start the filling.
        static let window = 60, lateShare = 0.1
        private var drawings = 0, late = 0
        private(set) var holds = false

        /// `mayHold` is asked once a window.
        mutating func drawn(late isLate: Bool, mayHold: () -> Bool) {
            drawings += 1
            if isLate { late += 1 }
            guard drawings >= Self.window else { return }
            holds = (holds || Double(late) > Self.lateShare * Double(drawings)) && mayHold()
            (drawings, late) = (0, 0)
        }
    }

    /// How long one filling takes at most: what a drawing may wait for.
    static let chunkSeconds = 0.0008
    /// How long after a drawing the filling goes on without another.
    static let lastsSeconds = 0.05
    private struct State {
        var judge = Judge()
        var wanted = false, filling = false
        var drawings = 0
        /// When the last drawing was committed, seconds: without the next one the filling ends by itself (a paused stream, the
        /// background, where GPU work is not allowed).
        var committed = 0.0
        var iterations: UInt32 = 20_000
        /// Fillings done.
        var filled = 0
    }

    private let queue: any MTLCommandQueue
    private let pipeline: any MTLComputePipelineState
    /// Only the GPU writes it, nobody reads it.
    private nonisolated(unsafe) let output: any MTLBuffer
    private let state = Mutex(State())

    init?(device: any MTLDevice, cache: MetalPipelineCache) {
        guard let queue = device.makeCommandQueue(maxCommandBufferCount: 2), let pipeline = cache.compute("tideKeepClock", constants: nil),
              let output = device.makeBuffer(length: 256, options: .storageModePrivate) else { return nil }
        (self.queue, self.pipeline, self.output) = (queue, pipeline, output)
        queue.label = "DELOS clock keeper"
    }

    /// Whether the filling has started in this stream.
    var holds: Bool { state.withLock { $0.judge.holds && $0.wanted } }
    var filling: Bool { state.withLock { $0.filling } }
    var filled: Int { state.withLock { $0.filled } }

    /// Before a drawing is committed; `heavy`: DELOS Tide or the upscaler draws it for the display.
    func committing(heavy: Bool) {
        state.withLock {
            $0.drawings += 1
            $0.committed = CACurrentMediaTime()
            if $0.wanted, !heavy { $0.judge = Judge() }
            $0.wanted = heavy
        }
    }

    func completed(late: Bool) {
        let fills = state.withLock { s in
            s.drawings = max(0, s.drawings - 1)
            if s.wanted { s.judge.drawn(late: late, mayHold: Self.mayHold) }
            return Self.starts(&s)
        }
        if fills { fill() }
    }

    private static func mayHold() -> Bool {
        let device = ProcessInfo.processInfo
        return !device.isLowPowerModeEnabled && (device.thermalState == .nominal || device.thermalState == .fair)
    }

    /// The stream pauses or ends: nothing is filled until the next drawing.
    func stop() { state.withLock { $0.wanted = false } }

    private static func starts(_ s: inout State) -> Bool {
        guard s.wanted, s.judge.holds, s.drawings == 0, !s.filling,
              CACurrentMediaTime() - s.committed < lastsSeconds else { return false }
        s.filling = true
        return true
    }

    private func fill() {
        var iterations = state.withLock { $0.iterations }
        guard let command = queue.makeCommandBuffer(), let encoder = command.makeComputeCommandEncoder() else {
            state.withLock { $0.filling = false }
            return
        }
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(output, offset: 0, index: 0)
        encoder.setBytes(&iterations, length: MemoryLayout<UInt32>.size, index: 1)
        encoder.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
        encoder.endEncoding()
        command.addCompletedHandler { [weak self] done in
            let took = done.gpuEndTime - done.gpuStartTime
            let again = self?.state.withLock { s in
                s.filling = false
                s.filled += 1
                if done.status == .completed, took > 0 {
                    s.iterations = UInt32(min(max(Double(s.iterations) * min(max(Self.chunkSeconds / took, 0.5), 2), 1000), 4_000_000))
                }
                return Self.starts(&s)
            } ?? false
            if again { self?.fill() }
        }
        command.commit()
    }
}

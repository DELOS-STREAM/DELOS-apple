import DelosMedia
import Foundation
import Synchronization
import Testing
@testable import DelosUI

/// The GPU benchmark never runs during a stream (owner, 2026-12-14): it waits for the stream's end, and one that a stream
/// interrupts is measured again afterwards.
@Suite struct GpuBenchmarkGateTests {
    /// A benchmark: each attempt counts, then runs passes until its stop says so (nil, as ``GpuBenchmark`` does) or it is
    /// told to finish (`finish`, a cost).
    private final class Benchmark: Sendable {
        private let state = Mutex((attempts: 0, running: false, finish: false))
        var attempts: Int { state.withLock { $0.attempts } }
        var running: Bool { state.withLock { $0.running } }
        func finish() { state.withLock { $0.finish = true } }

        func run(_ stop: GpuBenchmark.Stop) -> Int? {
            state.withLock {
                $0.attempts += 1
                $0.running = true
            }
            defer { state.withLock { $0.running = false } }
            while !stop() {
                if state.withLock({ $0.finish }) { return 42 }
                Thread.sleep(forTimeInterval: 0.001)
            }
            return nil
        }
    }

    private func eventually(_ condition: () -> Bool) async {
        for _ in 0..<1000 where !condition() {
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test func aBenchmarkWaitsForTheStreamToEnd() async {
        let gate = GpuBenchmarkGate(rest: .milliseconds(20))
        let benchmark = Benchmark()
        let stream = gate.streamStarted()
        let task = Task.detached { await gate.run { benchmark.run($0) } }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(benchmark.attempts == 0)
        gate.streamEnded(stream)
        await eventually { benchmark.running }
        benchmark.finish()
        #expect(await task.value == 42)
        #expect(benchmark.attempts == 1)
    }

    @Test func aStreamStopsARunningBenchmarkWhichRunsAgainAfterIt() async {
        let gate = GpuBenchmarkGate(rest: .milliseconds(20))
        let benchmark = Benchmark()
        let task = Task.detached { await gate.run { benchmark.run($0) } }
        await eventually { benchmark.running }
        let stream = gate.streamStarted()
        // Stopped before its next pass, and not started again while the stream runs
        await eventually { !benchmark.running }
        #expect(!benchmark.running)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(benchmark.attempts == 1)
        gate.streamEnded(stream)
        await eventually { benchmark.running }
        #expect(benchmark.attempts == 2)
        benchmark.finish()
        #expect(await task.value == 42)
    }

    @Test func theLastOfTwoStreamsLetsTheBenchmarkGoOn() async {
        let gate = GpuBenchmarkGate(rest: .zero)
        let benchmark = Benchmark()
        let first = gate.streamStarted(), second = gate.streamStarted()
        let task = Task.detached { await gate.run { benchmark.run($0) } }
        gate.streamEnded(first)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(benchmark.attempts == 0)
        gate.streamEnded(second)
        await eventually { benchmark.running }
        benchmark.finish()
        #expect(await task.value == 42)
    }

    @Test func aFailedOrAbandonedBenchmarkIsNotRunAgain() async {
        let gate = GpuBenchmarkGate(rest: .zero)
        var failures = 0
        let failed: Int? = await gate.run { _ in
            failures += 1
            return nil
        }
        #expect(failed == nil)
        #expect(failures == 1)
        let abandoned: Int? = await gate.run(abandoned: { true }) { _ in 42 }
        #expect(abandoned == nil)
    }
}

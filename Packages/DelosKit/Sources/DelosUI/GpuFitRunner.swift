import DelosData
import DelosMedia
import Observation

/// Runs Settings' GPU benchmark in the background (Android `rememberGpuFit`, NativeSettings.kt): sizes nothing was measured for
/// are benchmarked (``GpuBenchmark``) once the settings rest for a moment, one at a time, and stored (``GpuFitStore``); the
/// screens that read ``revision`` then grey out what does not fit. Until a measurement exists nothing is greyed out except DELOS
/// Tide without room.
@MainActor @Observable
final class GpuFitRunner {
    static let shared = GpuFitRunner()

    /// Grows with every stored measurement: reading it makes a screen's rows follow the results.
    private(set) var revision = 0
    @ObservationIgnored private var last: Task<Void, Never>?

    /// How long the settings rest before a benchmark runs, so stepping through resolutions measures only the one chosen
    /// (Android `GPU_BENCHMARK_SETTLE_MS`).
    static let settle: Duration = .milliseconds(600)

    /// Measures `size` unless it was measured already; nil (PyroWave) measures nothing. Cancelled while it settles, it skips.
    func measure(_ size: GpuFit.Size?) async {
        guard let size, GpuFitStore().cost(size) == nil else { return }
        try? await Task.sleep(for: Self.settle)
        guard !Task.isCancelled else { return }
        let previous = last
        let task = Task.detached(priority: .utility) {
            await previous?.value
            let store = GpuFitStore()
            guard store.cost(size) == nil, let cost = GpuBenchmark.run(size) else { return }
            store.record(size, cost)
        }
        last = task
        await task.value
        revision += 1
    }
}

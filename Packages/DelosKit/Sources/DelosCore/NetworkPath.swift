import Foundation
import Network

/// Whether the network in use costs by the byte (`ConnectivityManager.isActiveNetworkMetered` of Android): an expensive
/// path (cellular, a personal hotspot) or one in Low Data Mode.
public enum NetworkPath {
    public static func isMetered() async -> Bool {
        let monitor = NWPathMonitor()
        let metered = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let once = OnceFlag()
            monitor.pathUpdateHandler = { path in
                if once.take() { continuation.resume(returning: path.isExpensive || path.isConstrained) }
            }
            monitor.start(queue: DispatchQueue(label: "io.github.meitoncz.delos.metered"))
        }
        monitor.cancel()
        return metered
    }
}

/// Lets one of several callbacks through.
private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var taken = false

    func take() -> Bool {
        lock.withLock {
            defer { taken = true }
            return !taken
        }
    }
}

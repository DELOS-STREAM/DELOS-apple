import Foundation
import Network

/// Whether the network in use costs by the byte (`ConnectivityManager.isActiveNetworkMetered` of Android): an expensive
/// path (cellular, a personal hotspot) or one in Low Data Mode.
public enum NetworkPath {
    public static func isMetered() async -> Bool { await current { $0.isExpensive || $0.isConstrained } }

    /// Whether this device is on Wi-Fi now, a cable or mobile data not in use.
    public static func isWiFi() async -> Bool { await current { $0.usesInterfaceType(.wifi) && !$0.usesInterfaceType(.wiredEthernet) } }

    private static func current(_ read: @escaping @Sendable (NWPath) -> Bool) async -> Bool {
        let monitor = NWPathMonitor()
        let answer = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let once = OnceFlag()
            monitor.pathUpdateHandler = { path in
                if once.take() { continuation.resume(returning: read(path)) }
            }
            monitor.start(queue: DispatchQueue(label: "io.github.meitoncz.delos.path"))
        }
        monitor.cancel()
        return answer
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

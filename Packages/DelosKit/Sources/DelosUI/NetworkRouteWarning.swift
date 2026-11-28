import Foundation

/// Public path information only: cellular signal strength and Wi-Fi RSSI are unavailable.
struct NetworkRouteWarning {
    enum Route { case none, wifi, cellular, other }
    enum Problem: Equatable { case noRoute, cellular, unstableWifi }
    private(set) var route = Route.other
    private(set) var problem: Problem?
    private var losses: [TimeInterval] = []
    private var pending: Problem?
    private var pendingSince: TimeInterval = 0
    var nextCheck: TimeInterval? {
        let transition = pending != problem ? pendingSince + (pending == nil ? 10 : 5) : nil
        let expiry = route == .wifi && losses.count >= 2 ? losses.first.map { $0 + 30 } : nil
        if let transition, let expiry { return min(transition, expiry) }
        return transition ?? expiry
    }

    mutating func update(_ route: Route, now: TimeInterval) {
        if self.route == .wifi && route != .wifi { losses.append(now) }
        self.route = route
        tick(now: now)
    }

    mutating func tick(now: TimeInterval) {
        losses.removeAll { now - $0 >= 30 }
        let candidate: Problem? = switch route {
        case .none: .noRoute
        case .cellular: .cellular
        case .wifi: losses.count >= 2 ? .unstableWifi : nil
        case .other: nil
        }
        guard candidate != problem else { pending = candidate; pendingSince = now; return }
        if candidate != pending { pending = candidate; pendingSince = now }
        if now - pendingSince >= (candidate == nil ? 10 : 5) { problem = candidate }
    }
}

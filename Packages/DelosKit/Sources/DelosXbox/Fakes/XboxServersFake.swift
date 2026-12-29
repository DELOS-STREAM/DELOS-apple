#if DEBUG && DELOS_XBOX_CLOUD
import Foundation
import Observation

/// Invented numbers for the real names. `later`: they come in one by one, the last after 13 seconds; `gone`, `refused`: what became of the chosen one.
@MainActor @Observable package final class XboxServersFake: XboxServers {
    private static let all = [
        "WESTEUROPE": 18, "UKSOUTH": 31, "SWEDENCENTRAL": 39, "EASTUS": 97, "EASTUS2": 101, "NORTHCENTRALUS": 116, "SOUTHCENTRALUS": 131, "WESTUS3": 152, "WESTUS": 163, "WESTUS2": 168,
        "MEXICOCENTRAL": 160, "CENTRALINDIA": 142, "SOUTHINDIA": 158, "BRAZILSOUTH": 211, "CHILECENTRAL": 224, "JAPANEAST": 243, "KOREACENTRAL": 252, "AUSTRALIAEAST": 281,
        "AUSTRALIASOUTHEAST": CloudServers.silent,
    ]
    private static let order = all.keys.sorted { (all[$0]! < 0 ? 9_999 : all[$0]!) < (all[$1]! < 0 ? 9_999 : all[$1]!) }
    package private(set) var state: CloudServers
    @ObservationIgnored private let later: Bool

    package init(_ name: String) {
        later = name == "later"
        let chosen = name == "gone" ? "NORWAYEAST" : ["refused", "chosen"].contains(name) ? "SWEDENCENTRAL" : nil
        state = CloudServers(servers: later ? XboxPlaces.near("WESTEUROPE", Array(Self.all.keys)) : Self.order, automatic: "WESTEUROPE", chosen: chosen, ms: later ? [:] : Self.all,
                             refused: name == "refused" ? ["SWEDENCENTRAL"] : [])
    }

    package func enter() {}
    package func attend() async {
        guard later, state.ms.isEmpty else { return }
        for server in state.servers {
            guard (try? await Task.sleep(for: .milliseconds(700))) != nil else { return }
            state.ms[server] = Self.all[server]
        }
        guard (try? await Task.sleep(for: .milliseconds(520))) != nil else { return }
        state.servers = Self.order
    }

    package func arrange() {}
    package func opened() {}
    package func choose(_ name: String?) { (state.chosen, state.refused) = (name, []) }
    package func leave() {}
    package func forget() {}
}
#endif

#if DELOS_XBOX && DELOS_XBOX_CLOUD && DEBUG
import Observation

/// Debug builds only: what the invented consoles have (`-DelosXboxInstalled`): "yes" every game, "no" none, "unknown" no answer, "late" an answer after a
/// while, "mixed" the first console every game, the second none, the third no answer.
@MainActor @Observable
package final class XboxConsoleGamesFake: XboxConsoleGames {
    package private(set) var installed: [String: Set<String>] = [:]
    @ObservationIgnored private let name: String
    @ObservationIgnored private let all: Set<String>

    package init(_ name: String?, games: [CloudGame]) { (self.name, all) = (name ?? "yes", Set(games.map(\.id))) }

    package func look(_ consoles: [String]) {
        let now: [String: Set<String>] = switch name {
        case "unknown", "late": [:]
        case "no": Dictionary(uniqueKeysWithValues: consoles.map { ($0, []) })
        case "mixed": Dictionary(uniqueKeysWithValues: consoles.prefix(2).enumerated().map { i, id in (id, i == 0 ? all : []) })
        default: Dictionary(uniqueKeysWithValues: consoles.map { ($0, all) })
        }
        if now != installed { installed = now }
        guard name == "late" else { return }
        Task {
            try? await Task.sleep(for: .seconds(2))
            installed = Dictionary(uniqueKeysWithValues: consoles.map { ($0, []) })
        }
    }
}
#endif

#if DELOS_XBOX
import Foundation
import Observation

/// What DELOS knows about whether a console can be played now (XboxConsoles.kt).
package enum XboxStatus: Sendable {
    case on
    /// In its sleep mode: DELOS can wake it.
    case asleep
    /// Shut down: only its button turns it on.
    case off
    /// Not connected to the XBOX service, or its remote features are off: the last list left it out, or a start said so.
    case unreachable
    /// Not asked yet, or a state the service does not name.
    case unknown

    /// The service's `powerState` (4.1).
    static func of(_ power: String) -> XboxStatus {
        switch power {
        case "On": .on
        case "ConnectedStandby": .asleep
        case "Off": .off
        default: .unknown
        }
    }
}

/// What the service warns about on a console (4.1).
package enum XboxWarning: Sendable { case wireless, away }

/// A console the player put on the start screen. `id` and `name` are personal: shown, never logged.
package struct XboxKept: Hashable, Sendable, CustomStringConvertible {
    package let id: String
    package let name: String
    package let type: String

    /// Everything about it that may be logged.
    package var description: String { type }
}

/// A kept console as the start screen shows it.
package struct XboxEntry: Equatable, Sendable, Identifiable {
    package let console: XboxKept
    package let status: XboxStatus
    package let warnings: Set<XboxWarning>
    package var id: String { console.id }
    package var name: String { console.name }
    package var model: String { xboxModel(console.type) }
}

/// The product name of a `consoleType` (4.1); the family's name for one DELOS does not know. Names are not translated.
package func xboxModel(_ type: String) -> String {
    switch type {
    case "XboxSeriesX": "XBOX Series X"
    case "XboxSeriesS": "XBOX Series S"
    case "XboxOneX": "XBOX One X"
    case "XboxOneS": "XBOX One S"
    case "XboxOne": "XBOX One"
    default: "XBOX"
    }
}

extension XboxConsole {
    package var warnings: Set<XboxWarning> { Set((wirelessWarning ? [.wireless] : []) + (awayWarning ? [.away] : [])) }
    fileprivate var kept: XboxKept { XboxKept(id: id, name: name, type: type) }
}

/// A console of the account's list as the start screen would show it.
package func xboxListed(_ console: XboxConsole) -> XboxEntry { XboxEntry(console: console.kept, status: .of(console.power), warnings: console.warnings) }

/// `kept` with what the last list (`listed`; nil: none yet) says of them; `unreachable`: consoles a start did not reach since.
package func xboxEntries(_ kept: [XboxKept], listed: [XboxConsole]?, unreachable: Set<String>) -> [XboxEntry] {
    kept.map { console in
        let now = listed?.first { $0.id == console.id }
        let status: XboxStatus = if listed == nil { .unknown } else if let now, !unreachable.contains(console.id) { .of(now.power) } else { .unreachable }
        return XboxEntry(console: console, status: status, warnings: now?.warnings ?? [])
    }
}

/// The consoles the player put on the start screen, in his order, so that they are there before Microsoft's list is. They go with the sign-in.
@MainActor @Observable
package final class XboxConsoleStore {
    @ObservationIgnored private let prefs: UserDefaults
    package private(set) var consoles: [XboxKept] = []

    private static let key = "consoles"
    private static let owner = "consoles_account"

    package init(_ prefs: UserDefaults) {
        self.prefs = prefs
        consoles = (prefs.string(forKey: Self.key).flatMap(Json.init(parsing:))?.list ?? []).compactMap { entry in
            guard let o = entry.object, let id = o.text("id"), let name = o.text("name"), let type = o.text("type") else { return nil }
            return XboxKept(id: id, name: name, type: type)
        }
    }

    /// Adds `console` at the end; one that is there stays where it is.
    package func add(_ console: XboxConsole) {
        if !consoles.contains(where: { $0.id == console.id }) { save(consoles + [console.kept]) }
    }

    /// Takes a console off the start screen; the returned function puts it back where it was.
    @discardableResult
    package func remove(_ id: String) -> @MainActor () -> Void {
        guard let index = consoles.firstIndex(where: { $0.id == id }) else { return {} }
        let gone = consoles[index]
        save(consoles.filter { $0.id != id })
        return { [self] in
            guard !consoles.contains(where: { $0.id == id }) else { return }
            var back = consoles
            back.insert(gone, at: min(index, back.count))
            save(back)
        }
    }

    /// Takes all of them off; the returned function puts them back, unless others were added since.
    @discardableResult
    package func clear() -> @MainActor () -> Void {
        let gone = consoles
        save([])
        prefs.removeObject(forKey: Self.owner)
        return { [self] in if consoles.isEmpty { save(gone) } }
    }

    /// The consoles are those of `account` (``XboxStore/account``) from now on: another one's leave the start screen.
    func belongTo(_ account: String?) {
        let owner = prefs.string(forKey: Self.owner)
        guard let account, account != owner else { return }
        if owner != nil, !consoles.isEmpty { save([]) }
        prefs.set(account, forKey: Self.owner)
    }

    /// A new list from the service: a console renamed on the console itself has its new name here too.
    func update(_ listed: [XboxConsole]) {
        let next = consoles.map { old in listed.first { $0.id == old.id }?.kept ?? old }
        if next != consoles { save(next) }
    }

    private func save(_ list: [XboxKept]) {
        prefs.set(Json.list(list.map { ["id": .text($0.id), "name": .text($0.name), "type": .text($0.type)] }).description, forKey: Self.key)
        consoles = list
    }
}
#endif

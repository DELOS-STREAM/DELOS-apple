#if DELOS_XBOX_CLOUD
import DelosXbox
import Foundation

/// Where the service's servers stand, in the app's language (`XboxServerRow.kt · serverName`); an unknown one by its own name, made readable.
enum XboxServerNames {
    static func name(_ name: String, _ locale: Locale = Locale(identifier: Bundle.module.preferredLocalizations.first ?? "en")) -> String {
        let id = name.uppercased()
        if places.contains(id) { return L("xbox_server_\(id.lowercased())") }
        if let place = elsewhere[id] {
            let code = String(place.prefix(2)), country = locale.localizedString(forRegionCode: code) ?? code
            return place.count > 2 ? "\(country), \(place.dropFirst(3))" : country
        }
        return readable(id)
    }

    private static let places: Set<String> = [
        "WESTEUROPE", "SWEDENCENTRAL", "UKSOUTH", "EASTUS", "EASTUS2", "NORTHCENTRALUS", "SOUTHCENTRALUS", "WESTUS", "WESTUS2", "WESTUS3", "CENTRALUS", "WESTCENTRALUS", "MEXICOCENTRAL",
        "BRAZILSOUTH", "CHILECENTRAL", "JAPANEAST", "KOREACENTRAL", "CENTRALINDIA", "SOUTHINDIA", "AUSTRALIAEAST", "AUSTRALIASOUTHEAST",
    ]

    /// Azure's other regions, which the cloud may use one day or did: the country, and the city where a country has several.
    private static let elsewhere = [ // l10n-ignore
        "NORTHEUROPE": "IE", "UKWEST": "GB Cardiff", "FRANCECENTRAL": "FR Paris", "FRANCESOUTH": "FR Marseille", "GERMANYWESTCENTRAL": "DE Frankfurt", "GERMANYNORTH": "DE Berlin", // l10n-ignore
        "SWITZERLANDNORTH": "CH Zürich", "SWITZERLANDWEST": "CH Genève", "NORWAYEAST": "NO Oslo", "NORWAYWEST": "NO Stavanger", "SWEDENSOUTH": "SE Malmö", "DENMARKEAST": "DK", // l10n-ignore
        "POLANDCENTRAL": "PL", "ITALYNORTH": "IT", "SPAINCENTRAL": "ES", "AUSTRIAEAST": "AT", "BELGIUMCENTRAL": "BE", "CANADACENTRAL": "CA Toronto", "CANADAEAST": "CA Québec", // l10n-ignore
        "BRAZILSOUTHEAST": "BR Rio de Janeiro", "JAPANWEST": "JP Osaka", "KOREASOUTH": "KR Busan", "EASTASIA": "HK", "SOUTHEASTASIA": "SG", "WESTINDIA": "IN Mumbai", // l10n-ignore
        "INDONESIACENTRAL": "ID", "MALAYSIAWEST": "MY", "TAIWANNORTH": "TW", "NEWZEALANDNORTH": "NZ", "AUSTRALIACENTRAL": "AU Canberra", "UAENORTH": "AE Dubai", // l10n-ignore
        "UAECENTRAL": "AE Abu Dhabi", "QATARCENTRAL": "QA", "ISRAELCENTRAL": "IL", "SOUTHAFRICANORTH": "ZA Johannesburg", "SOUTHAFRICAWEST": "ZA Cape Town", // l10n-ignore
    ]

    /// "MARSCENTRAL2" as "Mars Central 2".
    private static func readable(_ name: String) -> String {
        let ways = ["NORTH", "SOUTH", "EAST", "WEST", "CENTRAL"]
        var rest = Substring(name), before: [String] = [], after: [String] = []
        let number = String(rest.reversed().prefix { $0.isNumber }.reversed())
        if !number.isEmpty { after = [number]; rest = rest.dropLast(number.count) }
        while let way = ways.first(where: { rest.count > $0.count && rest.hasSuffix($0) }) { after.insert(way, at: 0); rest = rest.dropLast(way.count) }
        while let way = ways.first(where: { rest.count > $0.count && rest.hasPrefix($0) }) { before.append(way); rest = rest.dropFirst(way.count) }
        return (before + [String(rest)] + after).map { $0.count <= 2 || $0 == "UAE" ? $0 : $0.prefix(1) + $0.dropFirst().lowercased() }.joined(separator: " ")
    }
}

/// The row "Server" of the XBOX settings, which opens the list of servers (`XboxServerRow.kt`).
@MainActor enum XboxServerRow {
    private static let automatic = ""
    /// As many as the login lists (19 on 2026-12-28), and Automatic: the card has its height before they are known.
    private static let most = 20

    private static func reading(_ state: CloudServers, _ server: String?) -> Reading {
        let silent = L("xbox_server_silent"), ms = server.flatMap { state.ms[$0] } ?? (state.failed ? CloudServers.silent : nil)
        return Reading(text: ms.map { $0 == CloudServers.silent ? silent : "\($0) ms" }, silent: ms == CloudServers.silent, widest: [silent, "888 ms"]) // l10n-ignore
    }

    /// Automatic with the server Microsoft gives, the chosen one if it is not offered any more, then every server in the order of [state].
    /// While the servers are not known (the login runs, or there is no network) the chosen one stands there alone.
    static func entries(_ state: CloudServers) -> [LiveEntry] {
        [LiveEntry(id: automatic, label: L("xbox_settings_resolution_auto"), detail: state.automatic.map { XboxServerNames.name($0) }, reading: reading(state, state.automatic))]
            + (state.gone ? state.chosen.map { [LiveEntry(id: $0, label: XboxServerNames.name($0), detail: L("xbox_server_unavailable"), enabled: false)] } ?? [] : [])
            + (state.servers.isEmpty ? [state.chosen].compactMap(\.self) : state.servers).map { LiveEntry(id: $0, label: XboxServerNames.name($0), detail: state.refused.contains($0) ? L("xbox_server_refuses") : nil, reading: reading(state, $0)) }
    }

    /// What the help says besides: why the chosen server does not play.
    static func note(_ state: CloudServers) -> String? {
        guard let chosen = state.chosen else { return nil }
        return state.gone ? L("xbox_server_gone", XboxServerNames.name(chosen)) : state.refused.contains(chosen) ? L("xbox_server_refused", XboxServerNames.name(chosen)) : nil
    }

    static func row(_ state: CloudServers) -> SettingRow {
        let note = note(state)
        // Automatic where the chosen one cannot play: the value is what plays
        let value = note == nil ? state.chosen.map { XboxServerNames.name($0) } : nil
        return SettingRow(id: XboxSettings.server, tab: .stream, section: "", icon: Symbols.cloud, label: L("xbox_server"),
                          value: .list(label: value ?? L("xbox_settings_resolution_auto"), reading: reading(state, state.plays)),
                          help: [note, L("xbox_server_help")].compactMap(\.self).joined(separator: "\n\n"))
    }

    static func list(_ servers: any XboxServers) -> RowList {
        RowList(most: most, selected: servers.state.chosen ?? automatic, entries: { entries(servers.state) }, willOpen: { servers.arrange() },
                onPick: { servers.choose($0.isEmpty ? nil : $0) }, whileOpen: { servers.opened() })
    }
}
#endif

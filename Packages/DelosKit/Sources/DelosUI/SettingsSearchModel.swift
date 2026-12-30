import DelosData
import Foundation
import Observation

/// What a settings search looks through, made off the main thread (``SettingsSearchModel``): the row each result shows, the texts it
/// is found by, folded once and not at every letter, and the widest result as drawn.
struct SettingsSearchIndex: Sendable {
    /// A row with the name of its tab (the PlayStation settings' own tabs, `SettingsSearchEntry.place`).
    struct Placed: Equatable, Sendable {
        let row: SettingRow
        let place: String
    }

    /// The type sizes a result is drawn in, points: its name and its place.
    struct Sizes: Equatable, Sendable {
        let name: Double
        let place: Double
    }

    /// The results' rows, in the order of the rows they stand for: an action row with the setting's id, icon and name and, under it,
    /// where the setting is.
    let rows: [SettingRow]
    /// The widest name (28 px SemiBold) or place (21 px), points.
    let widest: Double
    private let texts: [SettingsSearchText.Folded]

    init(_ placed: [Placed], language: String = SettingsSearch.language, sizes: Sizes? = nil) {
        rows = placed.map { item in
            SettingRow(id: item.row.id, tab: item.row.tab, section: item.row.section, icon: item.row.icon, label: item.row.label,
                       value: .action(label: nil), help: "", note: SettingsPageText.joined([item.place, item.row.section]), scopes: item.row.scopes)
        }
        texts = placed.map { SettingsSearch.folded($0.row, place: $0.place, language: language) }
        guard let sizes else { widest = 0; return }
        let name = DelosFonts.figtreeFont(sizes.name, weight: 600), place = DelosFonts.figtreeFont(sizes.place, weight: 400)
        widest = rows.map { Double(max(DelosFonts.width($0.label, name), DelosFonts.width($0.note ?? "", place))) }.max() ?? 0
    }

    /// The rows whose texts contain every word of [query], in any order and case (`searchSettings`).
    func results(_ query: String) -> [SettingRow] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map { SettingsSearchText.Word(String($0)) }
        if words.isEmpty { return rows }
        return rows.indices.compactMap { index in words.allSatisfy(texts[index].contains) ? rows[index] : nil }
    }
}

/// Where the rows a search looks through come from.
enum SettingsSearchSource: Equatable, Sendable {
    /// Settings: every tab's rows are made with the index.
    case settings(SettingsRowSource)
    /// The PlayStation settings: rows made by their screen.
    case rows([SettingsSearchIndex.Placed])

    fileprivate func placed() -> [SettingsSearchIndex.Placed] {
        switch self {
        case .settings(let source): source.allRows().map { .init(row: $0, place: $0.tab.label) }
        case .rows(let rows): rows
        }
    }
}

/// A settings search: its query, its index and what it found. The index is made off the main thread, ahead of the first opening while
/// the settings rest (``prepare(_:urgent:)``): making every tab's rows and texts, measuring them and drawing all results at once
/// blocked an Apple TV 4K (2nd generation) for 1.4 s when the search opened (DELOS-apple#93).
@MainActor @Observable
final class SettingsSearchModel {
    /// What an index is made from; equal ones make the same index.
    struct Key: Equatable, Sendable {
        let source: SettingsSearchSource
        let sizes: SettingsSearchIndex.Sizes?
    }

    /// What is looked for, ``SettingsSearch/maxLength`` characters at most (a hardware keyboard types past the picker's limit).
    var query = "" {
        didSet {
            if query.count > SettingsSearch.maxLength { query = String(query.prefix(SettingsSearch.maxLength)) } else if query != oldValue { find() }
        }
    }
    /// Nil until the first index is made. A new one takes the place of the old when it is ready.
    private(set) var index: SettingsSearchIndex?
    /// The results of ``query``; written only when they change, so a letter that changes nothing redraws nothing.
    private(set) var found: [SettingRow] = []

    @ObservationIgnored private var prepared: Key?
    @ObservationIgnored private var making: (key: Key, task: Task<SettingsSearchIndex, Never>)?

    /// How long the settings rest before their index is made ahead: past the screen's entrance and a run of steps.
    static let rest = Duration.milliseconds(700)

    /// Makes the index of [key] unless it is there already; not [urgent] (the search is not open): once the settings have rested.
    func prepare(_ key: Key, urgent: Bool) async {
        guard prepared != key else { return }
        if !urgent {
            try? await Task.sleep(for: Self.rest)
            guard !Task.isCancelled else { return }
        }
        let task: Task<SettingsSearchIndex, Never>
        if let making, making.key == key {
            task = making.task
        } else {
            task = Task.detached(priority: urgent ? .userInitiated : .utility) { SettingsSearchIndex(key.source.placed(), sizes: key.sizes) }
            making = (key, task)
        }
        let index = await task.value
        // Another index was asked for meanwhile
        guard making?.key == key else { return }
        making = nil
        prepared = key
        self.index = index
        find()
    }

    private func find() {
        BodyCount.note("searched")
        let next = index?.results(query) ?? []
        if next != found { found = next }
    }

    // MARK: The letter picker

    func type(_ text: String) { query += text.lowercased() }
    func delete() { query = String(query.dropLast()) }
    func clear() { query = "" }
}

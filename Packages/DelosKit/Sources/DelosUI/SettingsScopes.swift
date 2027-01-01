import Foundation
import SwiftUI

/// Whose value a settings row holds: the player's one for every platform, or that of one side alone (`ValueScope` of Rows.kt).
enum ValueScope: Equatable, Sendable {
    case global
    case own(PlatformSide)

    var icon: String {
        switch self {
        case .global: Symbols.public
        case .own(let side): side == .pc ? Symbols.monitor : side.logo
        }
    }

    var label: String {
        switch self {
        case .global: L("settings_scope_global")
        case .own(let side): side.label
        }
    }
}

/// What the help says of whose value a row holds: its [scope]'s mark before the [text].
struct ScopeLine: Equatable {
    let scope: ValueScope
    let text: String
}

/// Whose values the rows of the settings of a side hold (`SettingsScopes.kt`, ``SettingScopes``): the badges behind their names and the sentence in their
/// help. An app with one platform says nothing of it.
enum SettingsScopes {
    /// The badge of the row [id] on [side].
    static func badges(_ id: String, _ side: PlatformSide, shown: [PlatformSide]) -> [ValueScope] {
        shown.count < 2 || !SettingScopes.known(id) ? [] : [SettingScopes.global(id) ? .global : .own(side)]
    }

    /// The badges of a subpage's entry: those of the rows behind it, the side's own first.
    static func badges(behind rows: [SettingRow]) -> [ValueScope] {
        let all = rows.flatMap(\.scopes)
        return [all.first { $0 != .global }, all.first { $0 == .global }].compactMap(\.self)
    }

    /// What the help of [row] says of it; nil: nothing.
    static func line(_ row: SettingRow, _ side: PlatformSide, shown: [PlatformSide]) -> ScopeLine? {
        guard let badge = row.scopes.first else { return nil }
        let name = side.label
        // A row that opens or only says something holds no value
        let fact = switch row.value {
        case .action, .info, .appSettings: true
        default: false
        }
        if row.scopes.count > 1 { return ScopeLine(scope: badge, text: L("settings_scope_mixed", name)) }
        if SettingsPage.isEntry(row.id) {
            return ScopeLine(scope: badge, text: badge == .global ? L("settings_scope_for", names(shown)) : L("settings_scope_only_for", name))
        }
        if badge == .global { return ScopeLine(scope: badge, text: L(fact ? "settings_scope_same_for" : "settings_scope_for", names(shown))) }
        let others = SettingScopes.others(GeranosPrefs.setting(row.id), side).filter(shown.contains), only = L("settings_scope_only_for", name)
        if others.isEmpty { return ScopeLine(scope: badge, text: fact ? L("settings_scope_only_in", name) : "\(only) \(L("settings_scope_nowhere_else"))") }
        if fact { return ScopeLine(scope: badge, text: only) }
        return ScopeLine(scope: badge, text: "\(only) \(L(others.count > 1 ? "settings_scope_have_own" : "settings_scope_has_own", names(others)))")
    }

    /// The platforms [sides] as one phrase.
    static func names(_ sides: [PlatformSide]) -> String { joined(sides.map(\.label)) }

    static func joined(_ names: [String]) -> String {
        switch names.count {
        case 2: L("settings_scope_two", names[0], names[1])
        case 3: L("settings_scope_three", names[0], names[1], names[2])
        default: names.joined(separator: ", ")
        }
    }
}

/// The badge of [scope]: a globe on the accent's tint, or the platform's mark in a thin outline (`ScopeBadge`).
struct ScopeBadge: View {
    let scope: ValueScope
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let global = scope == .global, color = global ? colors.accentText : colors.text2
        HStack(spacing: stage.px(7)) {
            SymbolView(symbol: scope.icon, size: 21, color: color, filled: true)
            Text(scope.label)
                .font(DelosFonts.figtree(stage.tpx(16), .bold))
                .foregroundStyle(color.color)
                .lineLimit(1)
        }
        .fixedSize()
        .padding(.leading, stage.px(8))
        .padding(.trailing, stage.px(11))
        .frame(height: stage.px(max(26, stage.textStagePx(16) + 7)))
        .background { if global { Capsule().fill(colors.accent.opacity(0.18).color) } }
        .overlay { if !global { Capsule().strokeBorder(colors.text3.opacity(0.42).color, lineWidth: stage.px(1.5)) } }
    }
}

/// A name with its badges behind it, centred on its line; those that do not fit there go under it, on its left edge (`BadgedName`). The first subview is the
/// name, the others the badges.
struct BadgedName: Layout {
    /// From the name to a badge behind it, and from its line to the badges under it.
    let gap: CGFloat, under: CGFloat

    /// What the name and the badges measured, and the arrangements so far: each is asked once, however often the row is laid out. SwiftUI starts
    /// an empty one when one of them changes.
    struct Cache {
        fileprivate var ideal: (name: CGFloat, badges: [CGSize])?
        fileprivate var arranged: [(width: CGFloat?, size: CGSize, places: [CGRect])] = []
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    private func arrange(_ width: CGFloat?, _ subviews: Subviews, _ cache: inout Cache) -> (size: CGSize, places: [CGRect]) {
        if let known = cache.arranged.first(where: { $0.width == width }) { return (known.size, known.places) }
        let (whole, badges) = cache.ideal ?? (subviews[0].sizeThatFits(.unspecified).width, subviews.dropFirst().map { $0.sizeThatFits(.unspecified) })
        cache.ideal = (whole, badges)
        let room = width ?? .infinity
        // As many badges as the name leaves room for on its line; a name of two lines keeps them all under it
        var used = whole, beside = 0
        while beside < badges.count, used + gap + badges[beside].width <= room { used += gap + badges[beside].width; beside += 1 }
        let name = subviews[0].sizeThatFits(ProposedViewSize(width: min(whole, room), height: nil))
        let line = max(name.height, badges.prefix(beside).map(\.height).max() ?? 0)
        var places = [CGRect(x: 0, y: (line - name.height) / 2, width: min(name.width, room), height: name.height)], x = min(whole, name.width) + gap
        for badge in badges.prefix(beside) {
            places.append(CGRect(x: x, y: (line - badge.height) / 2, width: badge.width, height: badge.height))
            x += badge.width + gap
        }
        x = 0
        for badge in badges.dropFirst(beside) {
            places.append(CGRect(x: x, y: line + under, width: badge.width, height: badge.height))
            x += badge.width + gap
        }
        let rest = badges.dropFirst(beside).map(\.height).max()
        let size = CGSize(width: max(places.map(\.maxX).max() ?? 0, 0), height: line + (rest.map { $0 + under } ?? 0))
        // A window that is resized asks for one width after another
        if cache.arranged.count >= 8 { cache.arranged = [] }
        cache.arranged.append((width, size, places))
        return (size, places)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize { arrange(proposal.width, subviews, &cache).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        for (subview, place) in zip(subviews, arrange(proposal.width ?? bounds.width, subviews, &cache).places) {
            subview.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }
}

/// [line] under a row's name in its help (`ScopeSentence`).
struct ScopeSentence: View {
    let line: ScopeLine
    let size: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: stage.px(12)) {
            SymbolView(symbol: line.scope.icon, size: size + 6, color: line.scope == .global ? colors.accentText : colors.text2)
            GlyphTextView(text: line.text, size: size, weight: .semibold, color: colors.text, lineHeight: 1.45)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

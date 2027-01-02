import DelosData
import Foundation
import SwiftUI

/// A subpage of a settings tab (`SettingsPage` of DELOS for Android): the tab lists it as an entry ([labelKey], [icon], a line of its main values and
/// [helpKey]) that opens its rows, the usual ones in [groups] and those most players never need under [advanced].
struct SettingsPage: Equatable, Sendable {
    /// Rows under a heading; without a [titleKey] they are what the page is named after.
    struct Group: Equatable, Sendable {
        var titleKey: String?
        var keys: [String]
    }

    let id: String
    let labelKey: String
    let icon: String
    var helpKey: String
    var groups: [Group]
    var advanced: [String] = []

    var keys: [String] { groups.flatMap(\.keys) + advanced }
    /// The id of the entry that opens it.
    var entry: String { Self.entryMark + id }

    private static let entryMark = "page:"
    /// The row that shows and hides a page's ``advanced`` rows.
    static let advancedID = "page_advanced"

    static func isEntry(_ id: String) -> Bool { id.hasPrefix(entryMark) }
    /// An entry or the switch of the advanced rows: no setting.
    static func isPart(_ id: String) -> Bool { isEntry(id) || id == advancedID }

    /// The heading the row [key] stands under; nil: none.
    func heading(_ key: String) -> String? { groups.first { $0.keys.contains(key) }?.titleKey }

    /// The page as [side] has it; nil when none of its rows is there.
    func on(_ side: PlatformSide) -> SettingsPage? {
        func there(_ id: String) -> Bool { SettingScopes.of(id, side) != nil }
        var page = self
        page.groups = groups.map { Group(titleKey: $0.titleKey, keys: $0.keys.filter(there)) }.filter { !$0.keys.isEmpty }
        page.advanced = advanced.filter(there)
        return page.keys.isEmpty ? nil : page
    }
}

/// The subpages of Controls (owner, 2026-12-31; `ControlsPages.kt`), the same on every side (``on(_:)``). The one table the
/// sections, an app's rows and the search follow. A row this device does not have is simply not met.
enum ControlsPages {
    static let gamepad = "gamepad", rumble = "rumble", gyroscope = "gyroscope", geranos = "geranos", mouse = "mouse", keyboard = "keyboard", menu = "menu"

    /// Every row of every side.
    static let all: [SettingsPage] = [
        SettingsPage(id: gamepad, labelKey: "settings_page_gamepad", icon: Symbols.sportsEsports, helpKey: "settings_page_gamepad_plain_help", groups: [
            .init(keys: ["seekbar_deadzone", "checkbox_flip_face_buttons", "ps_touchscreen_touchpad"]),
        ], advanced: ["checkbox_multi_controller", "checkbox_gamepad_enable_battery_report"]),
        SettingsPage(id: rumble, labelKey: "settings_section_rumble", icon: Symbols.vibration, helpKey: "settings_page_rumble_help", groups: [
            .init(keys: ["checkbox_enable_rumble", "list_rumble_feel", "controller_rumble_intensity", "list_device_vibration", "seekbar_vibrate_fallback_strength", "ui_haptics"]),
        ]),
        SettingsPage(id: gyroscope, labelKey: "settings_page_gyroscope", icon: Symbols.motionSensors, helpKey: "settings_page_gyroscope_help", groups: [
            .init(keys: ["checkbox_gamepad_motion_sensors", "ps_gyro_aim", "ps_gyro_aim_h", "ps_gyro_aim_v", "list_device_motion", "seekbar_gyro_smoothing"]),
        ], advanced: ["checkbox_gamepad_motion_other_pads"]),
        SettingsPage(id: geranos, labelKey: "title_checkbox_geranos", icon: Symbols.delosGeranos, helpKey: "settings_page_geranos_help", groups: [
            .init(keys: ["checkbox_geranos", "checkbox_geranos_only_without_controller", "list_geranos_layout", "list_geranos_pins", "list_geranos_main", "list_geranos_camera", "seekbar_geranos_sensitivity",
                         "checkbox_geranos_invert", "seekbar_geranos_scale", "seekbar_geranos_opacity", "checkbox_geranos_toggle", "checkbox_geranos_haptics",
                         "checkbox_geranos_rumble", "osc_preview"]),
            // Rumble feel and the device's strength of the Rumble page once more (``GeranosPrefs/places``)
        ], advanced: ["seekbar_geranos_dead_zone", "geranos_rumble_feel", "geranos_vibrate_strength"]),
        SettingsPage(id: mouse, labelKey: "settings_page_mouse", icon: Symbols.mouse, helpKey: "settings_page_mouse_help", groups: [
            .init(titleKey: "settings_section_touchscreen", keys: ["mouse_mode_list", "seekbar_touchpad_sensitivity_opacity", "checkbox_enable_touch_sensitivity",
                                                                    "seekbar_touch_sensitivity_opacity_x", "checkbox_multi_touch_gestures", "checkbox_remember_zoom_pan"]),
            .init(titleKey: "settings_page_mouse", keys: ["checkbox_absolute_mouse_mode", "seekbar_trackpad_sensitivity_x"]),
            .init(titleKey: "title_checkbox_mouse_emulation", keys: ["checkbox_mouse_emulation", "analog_scrolling", "checkbox_gamepad_touchpad_as_mouse"]),
        ], advanced: ["checkbox_enable_global_touch_sensitivity", "checkbox_enable_touch_sensitivity_rotation_auto", "checkbox_mouse_local_cursor",
                      "checkbox_mouse_nav_buttons", "checkbox_trackpad_swap_axis"]),
        SettingsPage(id: keyboard, labelKey: "settings_page_keyboard", icon: Symbols.keyboard, helpKey: "settings_page_keyboard_help", groups: [
            .init(titleKey: "settings_section_onscreen_keyboard", keys: ["checkbox_system_text_keyboard", "seekbar_keyboard_axi_opacity", "checkbox_vibrate_keyboard",
                                                                          "checkbox_enable_sticky_modifier_key_virtual_keyboard"]),
            .init(titleKey: "settings_section_physical_keyboard", keys: ["checkbox_right_alt_as_meta"]),
            .init(titleKey: "settings_section_send_keys", keys: ["import_special_button_file", "option_help_custom_keys"]),
            .init(titleKey: "settings_section_clipboard", keys: ["checkbox_smart_clipboard_sync"]),
        ], advanced: ["checkbox_enable_commit_text", "checkbox_enable_clear_default_special_button", "checkbox_smart_clipboard_sync_toast", "checkbox_hide_clipboard_content"]),
        SettingsPage(id: menu, labelKey: "settings_native_section_stream_menu", icon: Symbols.streamMenuButtons, helpKey: "settings_page_menu_help", groups: [
            .init(keys: ["ui_stream_menu_buttons", "ui_stream_menu_swipe"]),
        ]),
    ]

    private static let sides: [PlatformSide: [SettingsPage]] = Dictionary(uniqueKeysWithValues: PlatformSide.allCases.map { side in
        (side, all.compactMap { page in
            var page = page.on(side)
            if page?.id == keyboard, side != .pc { page?.helpKey = "settings_page_keyboard_console_help" }
            return page
        })
    })

    /// The subpages with a row on [side], with its rows (``SettingScopes``).
    static func on(_ side: PlatformSide) -> [SettingsPage] { sides[side] ?? [] }

    /// The subpages of a tab of Settings and of an app's settings.
    static func of(_ tab: SettingsTab, _ side: PlatformSide = .pc) -> [SettingsPage] { tab == .controls ? on(side) : [] }
}

/// Where the player stands in a settings tab with subpages: at its entries or on one [page], whose advanced rows are shown or not (`SettingsPlace.kt`).
struct SettingsPlace: Equatable {
    private(set) var page: SettingsPage?
    var advanced = false

    mutating func open(_ page: SettingsPage) { self = SettingsPlace(page: page) }

    /// Back to the entries: the entry the page was opened from, which takes the focus; nil where no page is open.
    mutating func close() -> String? {
        defer { leave() }
        return page?.entry
    }

    /// To the entries of whatever tab comes next.
    mutating func leave() { self = SettingsPlace() }

    /// To where the row [id] stands among [pages], its page's advanced rows shown when it is one of them; an entry or a row of no page: the entries.
    mutating func reveal(_ id: String?, _ pages: [SettingsPage]) {
        page = id.flatMap { id in pages.first { $0.keys.contains(id) } }
        advanced = id.flatMap { page?.advanced.contains($0) } == true
    }

    /// Whether the row [id] can stand here.
    func holds(_ id: String) -> Bool { page.map { $0.keys.contains(id) || id == SettingsPage.advancedID } ?? true }
}

/// The tab and the subpage whose rows a settings screen shows: what its ``TabTurn`` turns.
struct SettingsSpot<Tab: Hashable>: Hashable {
    let tab: Tab
    var page: String?

    init(_ tab: Tab, _ page: SettingsPage? = nil) { (self.tab, self.page) = (tab, page?.id) }

    /// How far inside its tab it is: a subpage comes in from the right (``View/tabSwipe(turn:selected:place:count:wraps:depth:canStep:starts:onStep:)``).
    static func depth(_ spot: Self) -> Int { spot.page == nil ? 0 : 1 }
}

extension SettingsSpot: Sendable where Tab: Sendable {}

/// What a settings screen lists of a tab's rows: all of them for a tab without subpages; else the entries of the pages with a row, or the rows of the open
/// page, its advanced ones apart under their switch (`PagedRows` of SettingsPages.kt).
struct PagedRows: Equatable, Sendable {
    /// The list's rows with the switch.
    var list: [SettingRow]
    /// The rows under the switch, whether they show or not.
    var advanced: [SettingRow] = []
    var open = false

    /// Every row of the place, for a help dock as high as the longest help.
    var whole: [SettingRow] { list + advanced }
    /// The rows right under a heading.
    var headed: Set<String> { Self.headed(list) }
    static func headed(_ rows: [SettingRow]) -> Set<String> {
        Set(rows.indices.filter { !rows[$0].section.isEmpty && ($0 == 0 || rows[$0 - 1].section != rows[$0].section) }.map { rows[$0].id })
    }
    /// The rows the focus walks.
    var shown: [SettingRow] { open ? whole : list }

    init(_ rows: [SettingRow]) { list = rows }

    /// [all]: the tab's rows. [page]: the open one's id among [pages]. [inside]: what an app has of its own behind an entry or the switch over some keys.
    init(_ all: [SettingRow], pages: [SettingsPage], page id: String?, open: Bool, inside: ([String]) -> String? = { _ in nil }) {
        guard !pages.isEmpty, let tab = all.first?.tab else { self.init(all); return }
        let rows = Dictionary(all.map { ($0.id, $0) }) { first, _ in first }
        guard let page = pages.first(where: { $0.id == id }) else {
            self.init(pages.filter { $0.keys.contains { rows[$0] != nil } }.map { Self.entry($0, rows, tab: tab, inside: inside($0.keys)) })
            return
        }
        func row(_ key: String) -> SettingRow? {
            guard var row = rows[key] else { return nil }
            row.section = page.heading(key).map { L($0) } ?? ""
            return row
        }
        self.init(page.groups.flatMap(\.keys).compactMap(row))
        advanced = page.advanced.compactMap(row).map { row in
            var row = row
            row.inset = true
            return row
        }
        guard !advanced.isEmpty else { return }
        self.open = open
        let names = advanced.map(\.label)
        var more = SettingRow(id: SettingsPage.advancedID, tab: tab, section: "", icon: Symbols.advanced, label: L("debug_advanced_label"), value: .toggle(open),
                              help: ([L("settings_page_advanced_help")] + names).joined(separator: "\n"), line: names.joined(separator: ", "))
        more.inside = inside(page.advanced)
        list.append(more)
    }

    /// The entry of [page] with its main values on the second line; its help says what the page holds and repeats the line whole.
    private static func entry(_ page: SettingsPage, _ rows: [String: SettingRow], tab: SettingsTab, inside: String?) -> SettingRow {
        let line = SettingsPageText.line(page) { rows[$0] }
        // Without a motor of its own the device has no part in it, and DELOS gives no feedback through it
        let help = page.id != ControlsPages.rumble ? page.helpKey : rows["list_device_vibration"] == nil ? "settings_page_rumble_gamepad_help" : page.helpKey
        return SettingRow(id: page.entry, tab: tab, section: "", icon: page.icon, label: L(page.labelKey), value: .action(label: nil),
                          help: L(help) + (line.isEmpty ? "" : "\n\n" + L("settings_page_now", line)), line: line.isEmpty ? nil : line, inside: inside,
                          scopes: SettingsScopes.badges(behind: page.keys.compactMap { rows[$0] }))
    }

    /// [all] for the search: the entries first, then every row with the way to it for its section ("Gyroscope · Advanced").
    static func searched(_ all: [SettingRow], _ pages: [SettingsPage]) -> [SettingRow] {
        guard !pages.isEmpty else { return all }
        return PagedRows(all, pages: pages, page: nil, open: false).list + all.map { row in
            var row = row
            row.section = SettingsPageText.way(row.id, pages) ?? row.section
            return row
        }
    }
}

enum SettingsPageText {
    static func joined(_ parts: [String?]) -> String {
        parts.compactMap(\.self).filter { !$0.isEmpty }.reduce("") { $0.isEmpty ? $1 : L("settings_screen_dot_join", $0, $1) }
    }

    /// Where the row [id] stands inside its tab, for the search: its page and whether it is one of the advanced rows; nil outside [pages].
    static func way(_ id: String, _ pages: [SettingsPage]) -> String? {
        pages.first { $0.keys.contains(id) }.map { page in joined([L(page.labelKey), page.advanced.contains(id) ? L("debug_advanced_label") : nil]) }
    }

    /// How many of an app's own values stand behind an entry; nil: none.
    static func custom(_ count: Int) -> String? { count == 0 ? nil : LPlural("settings_page_custom_values", count) }

    /// The one or two values a player asks for first on [page], for its entry's second line (`pageLine`); [row]: nil where the device has no such row.
    static func line(_ page: SettingsPage, language: String = SettingsSearch.language, _ row: (String) -> SettingRow?) -> String {
        // German keeps its capitals; elsewhere a value inside a sentence starts small
        func small(_ text: String) -> String { language == "de" ? text : text.prefix(1).lowercased() + text.dropFirst() }
        func text(_ key: String) -> String? { row(key)?.accessibilityValue }
        func on(_ key: String) -> Bool? { if case .toggle(let on)? = row(key)?.value { on } else { nil } }
        func part(_ name: String, _ key: String) -> String? { text(key).map { L(name, small($0)) } }
        switch page.id {
        case ControlsPages.gamepad:
            return joined([part("settings_page_line_dead_zone", "seekbar_deadzone"),
                           on("checkbox_flip_face_buttons").map { L($0 ? "settings_page_line_buttons_swapped" : "settings_page_line_buttons") }])
        case ControlsPages.rumble:
            let values = [text("controller_rumble_intensity"), text("list_rumble_feel").map(small)].compactMap(\.self).joined(separator: ", ")
            return joined([on("checkbox_enable_rumble") == false ? part("settings_page_line_gamepad", "checkbox_enable_rumble")
                               : values.isEmpty ? nil : L("settings_page_line_gamepad", values),
                           part("settings_page_line_device", "list_device_vibration")])
        case ControlsPages.gyroscope:
            return joined([part("settings_page_line_gamepad", "checkbox_gamepad_motion_sensors"), part("settings_page_line_aiming", "ps_gyro_aim"),
                           part("settings_page_line_device", "list_device_motion")])
        case ControlsPages.geranos:
            return joined([text("checkbox_geranos"), text("list_geranos_layout").map(small), part("settings_page_line_size", "seekbar_geranos_scale")])
        case ControlsPages.mouse:
            let parts = [part("settings_page_line_touch", "mouse_mode_list"), part("settings_page_line_trackpad", "seekbar_trackpad_sensitivity_x")]
            return joined(parts.contains { $0 != nil } ? parts : [part("settings_page_line_mouse", "checkbox_mouse_emulation")])
        case ControlsPages.keyboard:
            return joined([on("checkbox_system_text_keyboard").map { L($0 ? "settings_page_line_keyboard_system" : "settings_page_line_keyboard_own") },
                           on("checkbox_smart_clipboard_sync").map { L($0 ? "settings_page_line_clipboard_on" : "settings_page_line_clipboard_off") }])
        case ControlsPages.menu:
            var buttons: String?
            if case .choice(let label, _, let selected)? = row("ui_stream_menu_buttons")?.value, selected != 0 { buttons = L("settings_page_line_menu_buttons", label) }
            return ["Select + Start", buttons, on("ui_stream_menu_swipe") == true ? L("settings_page_line_menu_swipe") : nil].compactMap(\.self).joined(separator: " ")
        default: return ""
        }
    }
}

// MARK: Drawn

/// The rows of a settings list, each section under its heading, the advanced ones in an inset group that opens under their switch; [row] draws one at its
/// place in the list. [built]: how many of ``PagedRows/list`` are made yet (``PacedRows``).
struct SettingsPagedRows<Row: View>: View {
    let rows: PagedRows
    let focus: FocusModel
    var built = Int.max
    @ViewBuilder let row: (Int, SettingRow) -> Row
    @Environment(\.rowCarriesHelp) private var rowCarriesHelp

    var body: some View {
        ForEach(Array(rows.list.prefix(built).enumerated()), id: \.element.id) { index, item in
            if let heading = RowHeading.of(item), index == 0 || rows.list[index - 1].section != item.section {
                SettingsHeading(heading: heading, first: index == 0, focus: focus) { now in
                    rows.list.contains { AnyHashable($0.id) == now && $0.section == item.section }
                }
            }
            if item.id == SettingsPage.advancedID, !rowCarriesHelp {
                VStack(spacing: 0) {
                    row(index, item)
                    InsetGroup(open: rows.open, gapBefore: Self.gap) {
                        ForEach(Array(rows.advanced.enumerated()), id: \.element.id) { i, member in
                            row(index + 1 + i, member).insetRow(open: rows.open, index: i)
                        }
                    }
                    // Closed, no finger and no focus finds them
                    .allowsHitTesting(rows.open)
                    .accessibilityHidden(!rows.open)
                    #if os(tvOS)
                    .disabled(!rows.open)
                    #endif
                }
            } else {
                row(index, item)
            }
        }
        // Where the rows open for their help they are laid out one by one (``DuoRows``), which draws the group behind them
        if rowCarriesHelp, rows.open, built > rows.list.count {
            ForEach(Array(rows.advanced.enumerated()), id: \.element.id) { i, member in row(rows.list.count + i, member) }
        }
    }

    /// From the switch to its group, stage pixels.
    private static var gap: Double { 8 }
}

extension EnvironmentValues {
    /// The title is drawn unseen for its width (``SettingsHeader``): without the change from one to the next.
    @Entry var titleMeasured = false
}

/// A settings screen's title: [entries] ("Settings", or an app's name), or on a subpage its [page]'s name under [over] (the look of an app's title,
/// ``EyebrowTitle``). They change as the content does (Directional fade-through).
struct SettingsTitle<Entries: View>: View {
    let page: SettingsPage?
    let over: String
    @ViewBuilder let entries: () -> Entries
    @Environment(\.stage) private var stage
    @Environment(\.titleMeasured) private var measured
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        if measured { title } else {
            FadeThrough(identity: AnyHashable(page?.id), travel: reduced ? 0 : page == nil ? -1 : 1) { title }
        }
    }

    @ViewBuilder private var title: some View {
        // iPhone Duo's title has one line, and its tabs under it name the tab
        if let page {
            if stage.duo != nil { HeaderTitle(text: L(page.labelKey)) } else { EyebrowTitle(eyebrow: over, name: L(page.labelKey), whole: true) }
        } else {
            entries()
        }
    }
}

extension SettingsTitle where Entries == HeaderTitle {
    init(page: SettingsPage?, over: String) { self.init(page: page, over: over) { HeaderTitle(text: L("settings_screen_title")) } }
}

/// A header row's title of two lines: a small [eyebrow] over the [name] (an app's settings, a subpage of a tab), with the prototype's text shadows, which keep
/// it legible on a bright game background. A long name scrolls in the room it gets; [whole]: it is short, keeps its width and the eyebrow never asks for more
/// than that or ``GameSettingsLayout/titleMin``.
struct EyebrowTitle: View {
    let eyebrow: String
    let name: String
    var whole = false
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let shadow = colors.dark ? Color.black.opacity(0.5) : .clear
        EyebrowLayout(gap: stage.px(GameSettingsLayout.titleGap), least: whole ? stage.px(GameSettingsLayout.titleMin) : nil) {
            Text(eyebrow.uppercased(with: .current))
                .font(DelosFonts.figtree(stage.tpx(GameSettingsLayout.eyebrowSize), .bold))
                .tracking(stage.tpx(GameSettingsLayout.eyebrowSize) * 0.06)
                .foregroundStyle(colors.accent2Text.color)
                .lineLimit(1)
                .textShadow(color: shadow, radius: stage.px(12), y: stage.px(3))
            Group {
                if whole { Text(name).lineLimit(1) } else { MarqueeLabel(text: name, active: true) }
            }
            .font(DelosFonts.unbounded(stage.tpx(SettingsHeaderLayout.titleSize(stage))))
            .foregroundStyle(colors.text.color)
            .textShadow(color: shadow, radius: stage.px(12), y: stage.px(3))
        }
    }
}

/// The eyebrow [gap] over the name. [least]: the eyebrow is as wide as the name or that wide at most; nil: as wide as it is.
private struct EyebrowLayout: Layout {
    let gap: CGFloat
    let least: CGFloat?

    private func sizes(_ width: CGFloat?, _ subviews: Subviews) -> (over: CGSize, under: CGSize) {
        let under = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
        var room = width
        if let least { room = min(max(under.width, least), width ?? .infinity) }
        var over = subviews[0].sizeThatFits(ProposedViewSize(width: room, height: nil))
        if let room { over.width = min(over.width, room) }
        return (over, under)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (over, under) = sizes(proposal.width, subviews)
        return CGSize(width: max(over.width, under.width), height: over.height + gap + under.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (over, under) = sizes(bounds.width, subviews)
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(over))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + over.height + gap), proposal: ProposedViewSize(under))
    }
}

import Foundation

/// How the settings family (Settings, PlayStation settings, per-game settings, Debug info) arranges its list and the focused row's help
/// (owner, 2026-12-15; prototype `build/layout-protos2/b/p5-settings.html`, variant C; docs/DESIGN_SYSTEM.md L6 of DELOS for Android;
/// Android `screens/SettingsFit.kt`). Stage pixels.
///
/// - ``Variant/wide``: every shape but the compact one, the list with the description panel beside it (``widePanel(_:margin:)``).
/// - ``Variant/dock``: a compact stage whose list shows ``minWholeRows`` whole rows above the help dock at the tab's start
///   (``HelpDockLayout/wholeRows(stageHeight:rowsTop:bottom:rowHeight:)``): the list at full width, the dock under it.
/// - ``Variant/beside``: a compact stage where the dock leaves fewer (the AYN Thor's lower screen at every interface size, the
///   shorter panels): the panel beside the list, ``panelShare`` of the content's width and ``panelGap`` from the list, from the list's
///   top to the content area's bottom; every value row stacks (its value in a ``SelectorPill`` under its name) while any of them does
///   not fit its name and its value on one line (``RowStack``), a switch or an action's chevron stays at the right, and Debug info's rows
///   leave their description to the panel.
enum SettingsFit {
    enum Variant: Sendable { case wide, dock, beside }

    /// The whole rows the dock arrangement has to show at the tab's start; with fewer the panel moves beside the list.
    static let minWholeRows = 3

    /// The wide layout's description panel (Android `SettingsFit.WIDE_PANEL`): 520 stage px on the Odin (its share of the content
    /// between the 150 px side margins), and that same share of a wider stage's content, so a tablet's or a 21:9 panel's help grows
    /// with the room instead of leaving it all to the list (L15, owner 2026-12-18: free room is used).
    static let widePanelMin = 520.0
    static let widePanelShare = widePanelMin / (1920 - 2 * SettingsLayout.titleX)

    /// The wide panel's width on a stage [stageWidth] wide whose content keeps [margin] at each side, whole pixels.
    static func widePanel(_ stageWidth: Double, margin: Double = SettingsLayout.titleX) -> Double {
        max(widePanelMin, ((stageWidth - 2 * margin) * widePanelShare).rounded())
    }

    /// Tablet A, "Live help panel" (owner, 2026-12-18, #306; prototype `build/tablet-proto/settings.html`, A;
    /// `SettingsFit.TABLET_PANEL_SHARE`): where the content area is clearly taller than the Odin's
    /// (``RoomShare/tablet(compact:areaHeight:)``) the wide panel takes this share of the content's width: room for the help and,
    /// under it, a large live preview of the rows that change the game background.
    static let tabletPanelShare = 0.4

    /// Whether [stage] takes the settings family's tablet panel.
    static func tablet(_ stage: Stage) -> Bool { RoomShare.tablet(compact: stage.compact, areaHeight: SettingsLayout.area(stage).height) }

    /// The wide panel on [stage]: the tablet's share first (``tablet(_:)``), else ``widePanel(_:margin:)`` by the stage's width.
    static func widePanel(_ stage: Stage) -> Double {
        tablet(stage) ? ((stage.width - 2 * SettingsLayout.titleX) * tabletPanelShare).rounded() : widePanel(stage.width)
    }

    /// The panel beside a compact list: this share of the content's width (between the side margins), this far from the list's box.
    static let panelShare = 0.4, panelGap = 28.0

    /// The variant of a list whose first row starts at [rowsTop] (under its tabs or title and the first section's heading) on [stage]:
    /// the dock's whole rows are counted with the tallest row the list can hold (``SettingsLayout/tallRow(_:)``) above the dock
    /// ``HelpDockLayout/height(stageHeight:rowsTop:bottom:rowHeight:)`` gives that list, so they follow the interface size.
    static func variant(_ stage: Stage, rowsTop: Double) -> Variant {
        guard stage.compact else { return .wide }
        let whole = HelpDockLayout.wholeRows(stageHeight: stage.height, rowsTop: rowsTop, bottom: SettingsLayout.bottom(stage),
                                             rowHeight: SettingsLayout.tallRow(stage))
        return whole >= minWholeRows ? .dock : .beside
    }

    /// The width of the panel beside a compact list (``Variant/beside``): ``panelShare`` of the content between the side margins,
    /// whole pixels.
    static func panelWidth(_ stage: Stage) -> Double { ((stage.width - 2 * SettingsLayout.margin(stage)) * panelShare).rounded() }

    /// The width of a row of the list beside the panel (``Variant/beside``): the content between the side margins without the panel, its
    /// gap and the room the list keeps at both sides for the focused row's plate.
    static func rowWidth(_ stage: Stage) -> Double {
        let edges = SettingsHeaderLayout.edges(stage)
        return stage.width - edges.left - edges.right - panelGap - panelWidth(stage) - 2 * SettingsRowsRoom.side
    }
}

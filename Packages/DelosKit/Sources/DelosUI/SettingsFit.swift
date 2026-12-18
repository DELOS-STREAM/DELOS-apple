import Foundation

/// How the settings family (Settings, PlayStation settings, per-game settings, Debug info) arranges its list and the focused row's help
/// (owner, 2026-12-15; prototype `build/layout-protos2/b/p5-settings.html`, variant C; docs/DESIGN_SYSTEM.md L6 of DELOS for Android;
/// Android `screens/SettingsFit.kt`). Stage pixels.
///
/// - ``Variant/wide``: every shape but the compact one, the list with the 520 px description panel beside it (unchanged).
/// - ``Variant/dock``: a compact stage whose list shows ``minWholeRows`` whole rows above the help dock at the tab's start
///   (``HelpDockLayout/wholeRows(stageHeight:rowsTop:bottom:rowHeight:)``): the list at full width, the dock under it.
/// - ``Variant/beside``: a compact stage where the dock leaves fewer (the AYN Thor's lower screen at every interface size, the
///   shorter panels): the panel beside the list, ``panelShare`` of the content's width and ``panelGap`` from the list, from the list's
///   top to the content area's bottom; a row's value goes under its name only where the two do not fit on one line of the row
///   (``EnvironmentValues/rowValueUnder``, ``RowValueFit``), a switch or an action's chevron stays at the right, and Debug info's rows
///   leave their description to the panel.
enum SettingsFit {
    enum Variant: Sendable { case wide, dock, beside }

    /// The whole rows the dock arrangement has to show at the tab's start; with fewer the panel moves beside the list.
    static let minWholeRows = 3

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
}

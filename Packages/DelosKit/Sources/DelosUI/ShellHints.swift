import DelosInput
import Foundation

/// What the focused screen says about its own buttons beyond what its kind implies (`FocusTracker.adjustable` and the
/// screen's reset action of DELOS for Android): Settings and the app settings set it as the focus moves.
struct ScreenHints: Equatable, Sendable {
    /// The focused row changes its value with left and right (the adjust hint).
    var adjustable = false
    /// Options opens something on the focused settings row (``RowOptions``): its list of values, its slider, or the menu of a
    /// custom app setting.
    var rowOptions = false
    /// The focused settings row is a subpage's entry: A opens it.
    var opensPage = false
    /// A filter sheet is open (the artwork's or the library's): its own buttons, reset and done or close.
    var sheetOpen = false
    /// The home screen's label for Y ("Filter", "Filter • 2 active"); nil: the library has nothing to filter.
    var filterLabel: String?
    /// What A does on the focused item of the Artwork screen (the hint bar's A button): the screen sets it as the focus moves.
    var artworkSouth = ArtworkSouth.useImage
    /// The Artwork screen of one of DELOS's own entries: A and B both go back.
    var artworkBuiltIn = false
    /// The result of a failed stream is up (`shell.result`): Select and Back to library.
    var streamResult = false
    /// The screen waits for an answer: there is nothing to select.
    var searching = false
    /// The Settings screen's search is open (`Screen.SettingsSearch`): Select and Back.
    var settingsSearch = false
    /// The popover of the focused row is open (Android's `shell.picker`): a list of values or a slider.
    var rowPopup: RowPopupKind?
    /// The game overview is open on the home screen: Select and Back.
    var overview = false
    /// The overview's screenshot viewer is open, on a screenshot or a video.
    var overviewViewer: OverviewViewerItem?
    /// The viewer's overlay (count, controls) shows; after ~3 s without input it hides, the hint bar with it.
    var overviewViewerControlsVisible = true
    /// Console pairing is an in-screen flow of Start, with Select and Back rather than Connect and Menu.
    var playStationPairing = false
    /// Settings → About → Device details shows its facts in pages (``DeviceDetailsFit``): the hint bar names D-pad ← → (ShellState.kt
    /// `deviceDetailsPages`).
    var deviceDetailsPages = false
    #if DELOS_XBOX_CLOUD
    /// The cloud's page: what its buttons do now, and its note.
    var cloud: CloudBar?
    #endif
}

/// What the shell around a screen (its bars, its backdrop) takes from the screen's hints: what is open on it. Each part is observed by itself: Game
/// info opens without the root, which reads others of them.
@MainActor @Observable
final class ScreenChrome {
    private(set) var settingsSearch = false
    private(set) var overview = false
    /// The overview's viewer is open, and its overlay shows.
    private(set) var viewer = false
    private(set) var viewerControls = true
    private(set) var playStationPairing = false
    private(set) var sheetOpen = false
    private(set) var streamResult = false

    /// Something open inside the screen takes Back, so the arrow is there though the screen itself may have nowhere to go back to.
    var capturesBack: Bool { settingsSearch || overview || playStationPairing }

    func take(_ hints: ScreenHints) {
        func set(_ part: ReferenceWritableKeyPath<ScreenChrome, Bool>, _ now: Bool) { if self[keyPath: part] != now { self[keyPath: part] = now } }
        set(\.settingsSearch, hints.settingsSearch)
        set(\.overview, hints.overview)
        set(\.viewer, hints.overviewViewer != nil)
        set(\.viewerControls, hints.overviewViewerControlsVisible)
        set(\.playStationPairing, hints.playStationPairing)
        set(\.sheetOpen, hints.sheetOpen)
        set(\.streamResult, hints.streamResult)
    }
}

/// The button hints of the shell (`hints` in DELOS for Android's `Shell.kt`, the prototype's `updateHints`): by screen and
/// layer, which buttons do what. The home screen's filter hint and the Artwork screen's are here too.
enum ShellHints {
    enum Layer: Equatable, Sendable {
        /// A context menu; [root]: its first level (B closes it), else B goes back one level.
        case context(root: Bool)
        case dialog
    }

    struct Context: Sendable {
        var screen: Screen
        var layer: Layer?
        var sideMenu = false
        /// The side menu's focused row changes its value with left and right (Theme, Background): the adjust hint.
        var sideMenuAdjustable = false
        /// Its rows run something, none has a value to change.
        var sideMenuSelects = false
        /// The portal into a PC is up: nil when it is not, else whether B can cancel it.
        var portalCancellable: Bool?
        var canGoBack = false
        /// The focused item has a context menu (the right menu button and X open it).
        var hasContextMenu = false
        /// The focused item's id: on the start screen it says what A does (``StartFocus/southLabel(_:)``), on Home whether it is a picture.
        var focused: String?
        var screenHints = ScreenHints()
    }

    /// The hints for the kind of input in use: the controller's own, or what the other kinds do (``adapt(_:to:remote:)``).
    @MainActor static func hints(_ c: Context, kind: InputKind = ControllerGlyphs.shared.kind) -> [Hint] {
        adapt(padHints(c), to: kind, remote: ControllerGlyphs.shared.remote)
    }

    /// The hints written for a controller, turned into the ones of [kind]. The rules (docs/ARCHITECTURE.md, "Input kind"):
    /// - controller: unchanged; while a TV [remote] is the controller, without the hints for keys it lacks (Android
    ///   `HintKinds.adaptedTo`);
    /// - touch: only the primary action stays, with the tap symbol (every other action has a control on the screen), and a
    ///   tappable hint (the library's Filter), which the bar draws as a glass pill with its symbol;
    /// - pointer (mouse, trackpad): the primary action with the click, the right menu button (the context menu) with the
    ///   secondary click, and the tappable hint as a pill;
    /// - keyboard: every button with its key (``KeyCap/of(_:)``: Return, Esc, Tab, O, F, [ and ], the arrows), the tappable
    ///   hint too (a key is pressed, not the pill); X and the right menu button are both O, so it shows once.
    nonisolated static func adapt(_ hints: [Hint], to kind: InputKind, remote: RemoteKeys? = nil) -> [Hint] {
        func map(_ hint: Hint, _ button: HintButton?) -> Hint? {
            button.map {
                Hint(button: $0, label: hint.label, shortLabel: hint.shortLabel, keep: hint.keep, pill: hint.pill, focused: hint.focused, hold: hint.hold)
            }
        }
        switch kind {
        case .controller:
            guard let remote else { return hints }
            return hints.filter { hint in
                switch hint.button {
                case .pad(let role): remote.shows(role)
                case .pair(let first, let second): remote.shows(first) && remote.shows(second)
                default: true
                }
            }
        case .touch:
            // A tappable hint (Filter) stays: it is the control on the screen, as a glass pill with its symbol
            return hints.compactMap { $0.tappable || $0.pill ? $0 : map($0, $0.button == .pad(.south) ? .tap : nil) }
        case .pointer:
            return hints.compactMap { hint -> Hint? in
                if hint.tappable || hint.pill { return hint }
                switch hint.button {
                case .pad(.south): return map(hint, .click)
                case .pad(.menuRight): return map(hint, .secondaryClick)
                default: return nil
                }
            }
        case .keyboard:
            var shown = Set<KeyCap>()
            return hints.compactMap { hint -> Hint? in
                guard let cap = hint.key ?? KeyCap.of(hint.button), shown.insert(cap).inserted else { return nil }
                return map(hint, .key(cap))
            }
        }
    }

    @MainActor private static func padHints(_ c: Context) -> [Hint] {
        func hint(_ role: GlyphRole, _ label: String, short: String? = nil) -> Hint {
            Hint(button: .pad(role), label: label, shortLabel: short)
        }
        let adjust = Hint(button: .adjust, label: L("shell_hint_adjust"))
        let options = hint(.menuRight, L("shell_hint_options"))
        let select = hint(.south, L("shell_hint_select"))
        let change = hint(.south, L(c.screenHints.opensPage ? "shell_hint_open" : "shell_hint_change"))
        let back = hint(.east, L("shell_hint_back"))
        let tabs = [hint(.leftShoulder, L("shell_hint_previous_tab")), hint(.rightShoulder, L("shell_hint_next_tab"))]
        let menu = hint(.menuLeft, L("shell_hint_menu"))
        if let cancellable = c.portalCancellable { return cancellable ? [hint(.east, L("shell_hint_cancel"))] : [] }
        switch c.screenHints.rowPopup {
        case .options?, .list?: return [select, hint(.east, L("shell_hint_close"))]
        case .slider?: return [adjust, hint(.south, L("shell_hint_done")), hint(.east, L("shell_hint_close"))]
        case nil: break
        }
        if c.sideMenu { return (c.sideMenuAdjustable ? [adjust] : []) + [hint(.south, L(c.sideMenuSelects ? "shell_hint_select" : "shell_hint_change")), hint(.east, L("shell_hint_close"))] }
        switch c.layer {
        case .context(let root)?: return [select, hint(.east, L(root ? "shell_hint_close" : "shell_hint_back"))]
        case .dialog?: return [select, hint(.east, L("shell_hint_cancel"))]
        case nil: break
        }
        if c.screenHints.playStationPairing { return [select, back] }
        let adjustHint = c.screenHints.adjustable ? [adjust] : []
        let optionsHint = c.hasContextMenu ? [options] : []
        switch c.screen {
        case .home:
            if c.screenHints.sheetOpen {
                // The library's filter sheet (Android's `Layer.Filters`): Y applies the choices, B drops them. On a keyboard Space
                // toggles a chip and Return applies (`HomeScreen.captureSheet`)
                return [
                    Hint(button: .pad(.south), label: L("shell_hint_select"), key: .space), hint(.west, L("shell_hint_reset")),
                    Hint(button: .pad(.north), label: L("shell_hint_apply"), key: .returnKey), hint(.east, L("shell_hint_close")),
                ]
            }
            if let viewer = c.screenHints.overviewViewer { return viewerHints(viewer) }
            if c.screenHints.overview { return [select, back] }
            let filter = c.screenHints.filterLabel.map { [Hint(button: .pad(.north), label: $0, tappable: true, icon: Symbols.filter)] } ?? []
            // B goes back to the start screen's PC and PlayStation tabs (Android Shell.kt hints, owner 2026-12-01: shown for
            // every controller)
            // A picture on iPhone Duo is opened, not started
            return [HomeDuoPicture.holds(c.focused) ? select : hint(.south, L("shell_hint_start"))] + filter + [menu] + optionsHint + [back]
        case .settings:
            if c.screenHints.settingsSearch { return [select, back] }
            return adjustHint + tabs + [hint(.north, L("shell_hint_search")), change]
                + (c.screenHints.rowOptions ? [options] : []) + [back]
        case .start:
            let south = StartFocus.southLabel(c.focused)
            return (south.isEmpty ? [] : [hint(.south, L(south))]) + [menu] + optionsHint
        #if DELOS_XBOX_CLOUD
        case .xboxCloud: return cloudHints(c.screenHints.cloud ?? CloudBar(), viewer: c.screenHints.overviewViewer)
        #endif
        #if DELOS_XBOX
        case .xbox: return c.screenHints.searching ? [back] : [select, back]
        case .xboxSettings:
            if c.screenHints.settingsSearch { return [select, back] }
            return adjustHint + tabs + [hint(.north, L("shell_hint_search")), change] + (c.screenHints.rowOptions ? [options] : []) + [back]
        case .xboxStream: return c.screenHints.streamResult ? [select, hint(.east, L("ps_back_to_start"), short: L("shell_hint_back"))] : []
        #endif
        case .boot: return [select] + (c.canGoBack ? [back] : [])
        case .createProfile: return [select, back]
        case .pair, .playStationInternetSignIn, .playStationPair: return [select, back] + optionsHint
        case .pin, .pairCode: return [hint(.east, L("shell_hint_cancel"))]
        case .playStationSettings:
            // The search as in Settings (Android `Screen.PsSettingsSearch`)
            if c.screenHints.settingsSearch { return [select, back] }
            return adjustHint + tabs + [hint(.north, L("shell_hint_search")), change] + (c.screenHints.rowOptions ? [options] : []) + [back]
        case .stream, .playStationStream:
            return c.screenHints.streamResult
                ? [select, hint(.east, L("shell_hint_back_to_library"), short: L("shell_hint_back"))] : []
        case .oscPreview, .streamMenuPreview: return []
        case .debugInfo, .hapticsTrial: return adjustHint + [select, back]
        case .phoneKey, .reportCode: return [select, back]
        case .tutorial: return [] // Each page draws its own input-aware hints
        case .deviceBenchmark: return [] // The page owns its hints and its note
        case .deviceDetails:
            // No horizontal D-pad glyph on Apple yet: the two arrows of the adjust cue (Android `Glyph.DPAD_HORIZONTAL` → ARROWS)
            return (c.screenHints.deviceDetailsPages ? [Hint(button: .adjust, label: L("overview_hint_browse"))] : [])
                + [hint(.south, L("device_details_ok")), back]
        case .artwork:
            if c.screenHints.artworkBuiltIn { return [hint(.south, L("shell_hint_back")), back] }
            if c.screenHints.sheetOpen {
                return [
                    hint(.south, L("shell_hint_choose")), hint(.west, L("shell_hint_reset_filters"), short: L("shell_hint_reset")),
                    hint(.north, L("shell_hint_done")), hint(.east, L("shell_hint_close")),
                ]
            }
            let south: Hint
            switch c.screenHints.artworkSouth {
            case .useImage: south = hint(.south, L("shell_hint_use_image"), short: L("shell_hint_choose"))
            case .select: south = select
            case .searchName: south = hint(.south, L("shell_hint_search_name"), short: L("shell_hint_search"))
            case .filter: south = hint(.south, L("shell_hint_filter"))
            case .resetFilters: south = hint(.south, L("shell_hint_reset_filters"), short: L("shell_hint_reset"))
            case .changeFilters: south = hint(.south, L("filters_art_change"), short: L("shell_hint_filter"))
            }
            // X is the search by name here and resets the filters only inside the sheet, which has its own buttons above
            return tabs + [south, hint(.west, L("shell_hint_search_name"), short: L("shell_hint_search")), hint(.north, L("shell_hint_filter")), back]
        case .appSettings:
            return adjustHint + tabs + [change] + (c.screenHints.rowOptions ? [options] : []) + [back]
        case .profile, .devices: return [select, back, menu]
        }
    }

    /// The viewer: on a video that plays the D-pad seeks on the timeline (the volume on its slider), A plays or pauses there (selects on
    /// the other buttons), Y mutes; L1 and R1 browse everywhere.
    @MainActor private static func viewerHints(_ viewer: OverviewViewerItem) -> [Hint] {
        func hint(_ role: GlyphRole, _ label: String) -> Hint { Hint(button: .pad(role), label: L(label)) }
        let select = hint(.south, "shell_hint_select"), back = hint(.east, "shell_hint_back")
        let browse = Hint(button: .pair(.leftShoulder, .rightShoulder), label: L("overview_hint_browse"))
        guard case .video(let playing, let muted, let focus) = viewer else { return [select, browse, back] }
        let onTransport = focus == .timeline || focus == .play
        return [
            Hint(button: .adjust, label: focus == .volume ? L("overview_video_volume") : L("overview_hint_seek")),
            onTransport ? hint(.south, playing ? "overview_hint_pause" : "overview_hint_play") : select,
            hint(.north, muted ? "overview_hint_unmute" : "overview_hint_mute"),
            browse, back,
        ]
    }

    #if DELOS_XBOX_CLOUD
    /// The cloud's page (`XboxCloudScreen.kt · CloudBarTexts`), its layers and a game's own page.
    @MainActor private static func cloudHints(_ bar: CloudBar, viewer: OverviewViewerItem?) -> [Hint] {
        func hint(_ role: GlyphRole, _ label: String) -> Hint { Hint(button: .pad(role), label: L(label)) }
        let select = hint(.south, "shell_hint_select"), start = hint(.south, "shell_hint_start"), back = hint(.east, "shell_hint_back")
        switch bar.sheet {
        case .filter?: return [select, hint(.west, "shell_hint_reset"), hint(.north, "shell_hint_done"), hint(.east, "shell_hint_close")]
        case .start?: return [bar.downloads ? hint(.south, "xbox_way_hint_get") : bar.starts ? start : select, back]
        case nil: break
        }
        if let viewer { return viewerHints(viewer) }
        if bar.info { return [bar.downloads ? hint(.south, "xbox_way_hint_get") : bar.starts ? start : select, back] }
        if bar.zone == .loading { return [back] }
        if bar.zone == .message { return [select, back] }
        let game = bar.zone == .game, leave = hint(.east, bar.up ? "xbox_cloud_hint_up" : "shell_hint_back")
        if bar.searching { return [game ? start : select] + (game ? [hint(.west, "overview_game_info"), hint(.menuRight, "shell_hint_options")] : []) + [leave] }
        // Only Apple TV's focus stands on the tools, where X searches
        let west = game ? hint(.west, "overview_game_info") : XboxCloudModel.skipsTools ? nil : hint(.west, "shell_hint_search")
        return [game ? start : select, west, hint(.north, "shell_hint_filter")].compactMap(\.self)
            + (game && bar.sizes ? [Hint(button: .pair(.leftTrigger, .rightTrigger), label: L("xbox_cloud_hint_size"))] : [])
            + (game ? [hint(.menuRight, "shell_hint_options")] : []) + [leave]
    }
    #endif

    /// Whether left and right change [row]'s value: a slider or a list of values of a row that is available.
    static func adjustable(_ row: SettingRow?) -> Bool {
        guard let row, row.enabled else { return false }
        switch row.value {
        case .slider, .choice: return true
        case .toggle, .action, .text, .appSettings, .list, .info: return false
        }
    }

    /// The note on the left of the home screen's bar: how many apps the PC has.
    @MainActor static func libraryNote(apps: Int, pc: String) -> String {
        String.localizedStringWithFormat(Bundle.module.localizedString(forKey: "shell_home_apps_on_pc", value: nil, table: nil), apps, pc)
    }
}

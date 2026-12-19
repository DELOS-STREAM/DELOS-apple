import DelosData
import DelosInput
import GameController

/// The input in use now, as the tutorial and the hints name it (`FirstUseHintTexts.kt · currentTutorialInput`): a TV remote, touch, the
/// keyboard or the pointer, or a controller.
@MainActor func currentTutorialInput() -> TutorialInput {
    switch ControllerGlyphs.shared.kind {
    case .touch: .touch
    case .keyboard, .pointer: .keyboard
    case .controller: ControllerGlyphs.shared.remote != nil ? .remote : .controller
    }
}

/// What this device has (`ControllerGlyphsInput.android.kt`): a touch screen (iPhone, iPad), a keyboard or a mouse connected now (always
/// on a Mac; on iPad only one connected, GameController's), a TV (Apple TV).
enum TutorialHardware {
    static var tv: Bool {
        #if os(tvOS)
        true
        #else
        false
        #endif
    }

    static var touchscreen: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    /// A keyboard or a mouse is connected now (no Apple device makes one up, so it is also the K + M card's "Connected").
    @MainActor static var keyboardOrMouse: Bool {
        #if os(macOS)
        true
        #elseif os(tvOS)
        false
        #else
        #if DEBUG
        // The demo's keyboard or pointer input counts one as connected, as its controller input does a pad (the simulator has neither)
        if UserDefaults.standard.bool(forKey: "DelosDemo"), ["keyboard", "pointer"].contains(UserDefaults.standard.string(forKey: "DelosDemoInput")) {
            return true
        }
        #endif
        return GCKeyboard.coalesced != nil || GCMouse.current != nil
        #endif
    }
}

/// This device as the tutorial and the hints see it (`FirstUseHintTexts.kt · tutorialDevice`), for the profile's stream [settings] and the
/// controller family in use. No Apple device has a system Back the player can press (no phone gesture, no handheld key), a Steam Deck or
/// a handheld's built-in pad.
@MainActor func tutorialDevice(_ settings: StreamSettings) -> TutorialDevice {
    let tv = TutorialHardware.tv
    return TutorialDevice(
        tv: tv, touchscreen: TutorialHardware.touchscreen && !tv, keyboard: TutorialHardware.keyboardOrMouse && !tv,
        keyboardConnected: TutorialHardware.keyboardOrMouse && !tv, pad: TutorialPlan.padKind(ControllerGlyphs.shared.family),
        deviceBack: false, windowsBack: settings.bool(.backGameBar), menuButtons: ShortcutButton.parse(settings.streamMenuButtons))
}

/// The hint texts of each place (`FirstUseHintTexts.kt`).
@MainActor enum FirstUseHintTexts {
    private static var playStationPad: Bool { ControllerGlyphs.shared.family == .dualSense || ControllerGlyphs.shared.family == .dualShock }

    /// The text of [control]'s hint with its argument: the keyboard shortcut or a TV's buttons.
    static func streamHintText(_ control: StreamControl) -> String {
        if !control.chord.isEmpty { return L(control.hint, StreamMenuButtonsText.label(control.chord)) }
        if let arg = control.arg { return L(control.hint, arg) }
        return L(control.hint)
    }

    /// Home's first visit (prototype "First Home"): Game info, options and Back for the input in hand.
    static func home() -> HintContent {
        let text = switch currentTutorialInput() {
        case .touch: "hint_home_touch"
        case .keyboard: "hint_home_keys"
        case .remote: "hint_home_remote"
        case .controller: playStationPad ? "hint_home_ps" : "hint_home_pad"
        }
        return HintContent(text: L(text))
    }

    /// Game info's first visit (prototype "First Game info"): scroll for more, Back. The text names the keys ({DOWN}, {B}); only touch,
    /// whose text names a gesture, draws the swipe beside it (``GlyphText/sideGlyphs(_:_:)``, `FirstUseHintTexts.kt · gameInfoHint`).
    static func gameInfo() -> HintContent {
        let input = currentTutorialInput()
        let text = switch input {
        case .touch: "hint_game_info_touch"
        case .keyboard: "hint_game_info_keys"
        case .remote: "hint_game_info_remote"
        case .controller: playStationPad ? "hint_game_info_ps" : "hint_game_info_pad"
        }
        return HintContent(text: L(text), glyphs: input == .touch ? [[.icon(Symbols.swipeUp)]] : [])
    }

    /// The first stream (prototype "First stream"): how [input] opens the stream menu on [device]; nil where it cannot.
    static func stream(_ input: TutorialInput, _ device: TutorialDevice) -> HintContent? {
        guard let control = TutorialPlan.streamControl(input, device) else { return nil }
        return HintContent(text: streamHintText(control), glyphs: control.glyphs, backIsAction: control.backIsAction)
    }

    /// The stream menu's first opening (prototype "First stream menu"): Hold for Guide where the input can send Guide (with the Windows
    /// Back line on a handheld), and DELOS Pearl's verdict from the device benchmark ([verdict]); nil where it has neither.
    static func streamMenu(_ input: TutorialInput, _ device: TutorialDevice, verdict: GpuVerdict?) -> HintContent? {
        let guide: (glyphs: [[HintButton]], text: String)? = if input != .controller || device.tv { nil } else {
            switch device.pad {
            case .deck: ([[TutorialPlan.guide]], "hint_guide_deck")
            case .handheld: device.windowsBack ? ([[TutorialPlan.guide]], "hint_guide_other")
                : ([[TutorialPlan.padBack], [TutorialPlan.guide]], "tutorial_hold_body")
            case .playStation: ([[TutorialPlan.guide]], "hint_guide_ps")
            case .other: ([[TutorialPlan.guide]], "hint_guide_other")
            case .xbox: ([[TutorialPlan.guide]], "hint_guide_xbox")
            }
        }
        let pearl: String? = verdict.flatMap { v in
            guard v.measured else { return nil }
            return v.pearl == .tooSlow ? L("hint_pearl_slow") : L("hint_pearl_fits", v.lines, v.fps)
        }
        let rows = [guide.map { HintRow(text: L($0.text), glyphs: $0.glyphs) }, pearl.map { HintRow(text: $0, icon: Symbols.delosPearl) }]
            .compactMap { $0 }
        if rows.isEmpty { return nil }
        let note = device.pad == .handheld && guide != nil && !device.windowsBack ? L("hint_windows_back") : nil
        return HintContent(text: L(guide != nil ? "tutorial_hold_title" : "stream_menu_tile_upscaler"), rows: rows, note: note, card: true)
    }

    /// The first PlayStation stream (prototype "First PlayStation stream"): the PS button, the touchpad and Create on the input in hand
    /// (owner's device facts, 2026-12-16): another pad's View and held Guide; a DualSense's own buttons, only its held PS named; a TV
    /// keeps Home, so no PS; touch: the screen is the touchpad; a remote: connect a controller. Nil for the keyboard.
    static func playStation(_ input: TutorialInput, _ device: TutorialDevice) -> HintContent? {
        let icon = Symbols.playstationMark
        switch input {
        case .keyboard: return nil
        case .remote: return HintContent(text: L("hint_ps_remote"), icon: icon)
        case .touch: return HintContent(text: L("tutorial_ps_touch_body"), glyphs: [[.pad(.touchpad)]], icon: icon, card: true)
        case .controller:
            let ps = L("hint_ps_ps"), touchpad = L("hint_ps_touchpad"), create = L("hint_ps_create")
            let view: [[HintButton]] = [[.pad(.menuLeft)]]
            let rows: [HintRow]
            switch device.pad {
            case .playStation:
                rows = device.tv ? [] : [HintRow(text: L("hint_ps_hold_ps"), glyphs: [[TutorialPlan.guide]], result: ps)]
            case .handheld:
                rows = [
                    HintRow(text: L("tutorial_ps_back_hold"), glyphs: [[TutorialPlan.backKey]], result: ps),
                    HintRow(text: L("tutorial_ps_select_tap"), glyphs: view, result: touchpad),
                    HintRow(text: L("tutorial_ps_select_hold"), glyphs: view, result: create),
                ]
            default:
                let guide: HintRow? = device.tv ? nil
                    : device.pad == .deck ? HintRow(text: L("hint_ps_press_l4"), glyphs: [[TutorialPlan.guide]], result: ps)
                    : HintRow(text: L("hint_ps_hold_guide"), glyphs: [[TutorialPlan.guide]], result: ps)
                rows = [guide, HintRow(text: L("hint_ps_tap_view"), glyphs: view, result: touchpad),
                        HintRow(text: L("hint_ps_hold_view"), glyphs: view, result: create)].compactMap { $0 }
            }
            let note = L(device.tv ? "hint_ps_note_tv"
                : device.pad == .playStation ? "hint_ps_note_ps"
                : device.pad == .handheld ? "hint_ps_note_handheld"
                : device.pad == .deck ? "hint_ps_note_deck" : "hint_ps_note_pad")
            return HintContent(text: L("hint_ps_title"), rows: rows, note: note, icon: icon, card: true)
        }
    }
}

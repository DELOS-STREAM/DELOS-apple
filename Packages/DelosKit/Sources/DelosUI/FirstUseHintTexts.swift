import DelosData
import DelosInput
import GameController

/// The input in use now, as the tutorial and the hints name it (`FirstUseHintTexts.kt · currentTutorialInput`): a TV remote, touch, the
/// keyboard or the pointer, or a controller.
@MainActor func currentTutorialInput(_ glyphs: ControllerGlyphs = .shared) -> TutorialInput {
    switch glyphs.kind {
    case .touch: .touch
    case .keyboard, .pointer: .keyboard
    case .controller: glyphs.remote != nil ? .remote : .controller
    }
}

/// The input the Guide hint teaches (`guideInput`, FirstUseHintTexts.kt:48): a connected pad's, whatever touched the game last. In a
/// stream the pointer or a touch comes without meaning to leave the pad, and the hint is about the pad's Guide all the same.
@MainActor func guideInput(_ glyphs: ControllerGlyphs = .shared) -> TutorialInput {
    glyphs.hasGamepad && glyphs.remote == nil ? .controller : currentTutorialInput(glyphs)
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
        deviceBack: false, windowsBack: settings.bool(.backGameBar))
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

    /// The first stream (prototype "First stream"): how [input] opens the stream menu on [device].
    static func stream(_ input: TutorialInput, _ device: TutorialDevice) -> HintContent {
        let control = TutorialPlan.streamControl(input, device)
        return HintContent(text: streamHintText(control), glyphs: control.glyphs, backIsAction: control.backIsAction)
    }

    /// Android `FirstUseHintTexts.kt · tourHint`. Apple names the actual tiles rather than sharing Android's overloaded slots.
    static func tourHint(_ step: StreamMenuTour.Step, index: Int, count: Int, label: String, variant: StreamMenuVariant, leavingQuits: Bool = false,
                         verdict: GpuVerdict?) -> HintContent {
        let key = variant.tourKey(step.item, leavingQuits: leavingQuits) ?? { switch step.item {
        case .resume: "stream_tour_resume"
        case .keyboard: "stream_tour_keyboard"
        case .overlay: "stream_tour_overlay"
        case .brightness: "stream_tour_brightness"
        case .bitrate: "stream_tour_bitrate"
        case .upscaler: "stream_tour_upscaler"
        case .frameGeneration: "stream_tour_frame_gen"
        case .touch: "stream_tour_touch"
        case .more: "stream_tour_more"
        case .disconnect: "stream_tour_disconnect"
        case .quit: "stream_tour_quit"
        } }()
        let text = L(key, label) + (step.kind == .try ? " " + L("stream_tour_try") : "")
        var rows: [HintRow] = []
        if step.item == .upscaler, let verdict, verdict.measured {
            rows.append(HintRow(text: verdict.pearl == .tooSlow ? L("hint_pearl_slow") : L("hint_pearl_fits", verdict.lines, verdict.fps),
                                icon: Symbols.delosPearl))
        }
        var chips = [HintChip(id: StreamMenuTour.chipNext, glyph: .dpadHorizontal,
                              label: L(index == count - 1 ? "stream_tour_done" : "stream_tour_next"))]
        if index > 0 { chips.append(HintChip(id: StreamMenuTour.chipBack, glyph: .dpadHorizontal, label: L("stream_tour_back"))) }
        chips.append(HintChip(id: StreamMenuTour.chipEnd, glyph: .pad(.east), label: L("stream_tour_end")))
        return HintContent(text: text, rows: rows, card: true, step: L("stream_tour_step", index + 1, count), chips: chips)
    }

    /// How the input sends Guide from the game (Android `FirstUseHintTexts.kt · guideHint`).
    static func guideHint(_ input: TutorialInput, _ device: TutorialDevice) -> HintContent? {
        guard input == .controller else { return nil }
        let glyphs: [[HintButton]]
        let key: String
        switch device.pad {
        case .deck: (glyphs, key) = ([[TutorialPlan.guide]], "hint_guide_deck")
        case .handheld: (glyphs, key) = ([[TutorialPlan.guide], [TutorialPlan.padBack]], device.windowsBack ? "hint_guide_back" : "hint_guide_handheld")
        default: (glyphs, key) = ([[TutorialPlan.guide]], "hint_guide_pc")
        }
        // Android's line that a few TVs keep Guide and that Back sends it there is not for an Apple TV: it leaves Home to the app, and no
        // controller has a Back (``GuideTapHold``)
        let note = device.pad == .handheld && !device.windowsBack ? L("hint_windows_back") : nil
        return HintContent(text: L("hint_guide_title"), rows: [HintRow(text: L(key), glyphs: glyphs)], note: note, card: true,
                           backIsAction: device.pad == .handheld)
    }

    #if DELOS_XBOX
    /// The first XBOX stream: a handheld's Back is the XBOX button there; nil where nothing has such a Back (a pad's own Guide needs no hint).
    static func xbox(_ input: TutorialInput, _ device: TutorialDevice) -> HintContent? {
        input == .controller && device.pad == .handheld ? HintContent(text: L("hint_xbox_back"), glyphs: [[TutorialPlan.padBack]], icon: Symbols.xboxMark) : nil
    }
    #endif

    /// The first PlayStation stream (prototype "First PlayStation stream"): the PS button, the touchpad and Create on the input in hand
    /// Another pad's View and Guide; only PS on DualSense. Most TVs pass the button to the app (DELOS-android #320).
    /// Touch: the screen is the touchpad; a remote: connect a controller. Nil for the keyboard.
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
                rows = [HintRow(text: L("hint_ps_press_ps"), glyphs: [[TutorialPlan.guide]], result: ps)]
            case .handheld:
                rows = [
                    HintRow(text: L("hint_ps_press_back"), glyphs: [[TutorialPlan.padBack]], result: ps),
                    HintRow(text: L("tutorial_ps_select_tap"), glyphs: view, result: touchpad),
                    HintRow(text: L("tutorial_ps_select_hold"), glyphs: view, result: create),
                ]
            default:
                let guide = device.pad == .deck ? "hint_ps_press_l4" : "hint_ps_press_guide"
                rows = [HintRow(text: L(guide), glyphs: [[TutorialPlan.guide]], result: ps),
                        HintRow(text: L("hint_ps_tap_view"), glyphs: view, result: touchpad),
                        HintRow(text: L("hint_ps_hold_view"), glyphs: view, result: create)]
            }
            let note = L(device.pad == .playStation ? "hint_ps_note_ps"
                : device.pad == .handheld ? "hint_ps_note_handheld"
                : device.pad == .deck ? "hint_ps_note_deck" : "hint_ps_note_pad")
            return HintContent(text: L("hint_ps_title"), rows: rows, note: note, icon: icon, card: true)
        }
    }
}

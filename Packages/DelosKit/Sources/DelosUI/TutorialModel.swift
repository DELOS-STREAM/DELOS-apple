import DelosInput
import Foundation

enum Tutorial {
    /// The tutorial's three chapters (owner, 2026-11-24): getting around, playing, the PlayStation's own buttons.
    enum Chapter: Int, Sendable, Hashable {
        case navigate = 1
        case play
        case playStation

        /// Its number on its card ("Chapter 1").
        var number: Int { rawValue }

        var titleKey: String {
            switch self {
            case .navigate: return "tutorial_chapter_navigate"
            case .play: return "tutorial_chapter_play"
            case .playStation: return "tutorial_chapter_ps"
            }
        }
        
        var noteKey: String {
            switch self {
            case .navigate: return "tutorial_chapter_navigate_note"
            case .play: return "tutorial_chapter_play_note"
            case .playStation: return "tutorial_chapter_ps_note"
            }
        }
    }
    
    /// What a lesson puts on its stage.
    enum Scene: Sendable, Hashable {
        case row
        case cover
        case side
        case switchTabs
        case nav
        case stream
        case hold
        case windowsBack
        case leave
        case trackpad
        case osc
        case psButtons
        case psTouch
    }
    
    /// Ghost path for tutorial animations
    enum GhostPath: Sendable, Hashable {
        case swipeLeft
        case doubleTap
        case pullUp
        case hold
        case edgeRight
        case swipeUpBottom
        case tap
        
        var cycleMs: Int {
            switch self {
            case .swipeLeft: return 2200
            case .doubleTap: return 2200
            case .pullUp: return 2200
            case .hold: return 2600
            case .edgeRight: return 2400
            case .swipeUpBottom: return 2400
            case .tap: return 1800
            }
        }

        /// Where the finger is at [t] (0 to 1 of the cycle) in stage pixels from the stage's middle, how visible, how far it
        /// presses and how full its hold ring is (`GhostPath.at` of `TutorialParts.kt:398`).
        func at(_ t: Double) -> GhostState {
            func ease(_ x: Double) -> Double { Motion.easeOut(min(max(x, 0), 1)) }
            func fade(_ from: Double, _ to: Double) -> Double {
                if t < from { return 0 }
                if t < from + 0.08 { return (t - from) / 0.08 }
                if t < to - 0.08 { return 1 }
                if t < to { return (to - t) / 0.08 }
                return 0
            }
            func down(_ from: Double, _ to: Double) -> Double { t >= from && t <= to ? 1 : 0 }
            switch self {
            case .swipeLeft: return GhostState(x: 220 - 440 * ease((t - 0.15) / 0.5), y: 40, alpha: fade(0.05, 0.8), press: down(0.12, 0.7))
            case .doubleTap: return GhostState(x: 0, y: 40, alpha: fade(0.05, 0.8), press: max(down(0.25, 0.32), down(0.45, 0.52)))
            case .pullUp: return GhostState(x: 0, y: 120 - 240 * ease((t - 0.2) / 0.45), alpha: fade(0.05, 0.8), press: down(0.15, 0.68))
            case .hold:
                return GhostState(x: 0, y: 40, alpha: fade(0.05, 0.85), press: down(0.15, 0.75),
                                  hold: t > 0.75 ? 0 : min(max((t - 0.15) / 0.45, 0), 1))
            case .edgeRight: return GhostState(x: -400 + 380 * ease((t - 0.2) / 0.45), y: 0, alpha: fade(0.05, 0.8), press: down(0.15, 0.68))
            case .swipeUpBottom: return GhostState(x: 0, y: 300 - 260 * ease((t - 0.2) / 0.45), alpha: fade(0.05, 0.8), press: down(0.15, 0.68))
            case .tap: return GhostState(x: 0, y: 0, alpha: fade(0.05, 0.7), press: down(0.3, 0.4))
            }
        }
    }

    struct GhostState: Equatable {
        let x: Double, y: Double, alpha: Double
        var press = 0.0
        var hold = 0.0
    }
    
    /// Glyphs for tutorial lessons
    enum Glyph: Sendable, Hashable {
        case tap
        case dpadHorizontal
        case dpadDown
        case a
        case b
        case menuLeft
        case menuRight
        case r1
        case backButton
        case guide

        /// The controller button it stands for (nil: a finger's tap, or Back, which Apple's controllers do not report).
        var role: GlyphRole? {
            switch self {
            case .tap, .backButton: nil
            case .dpadHorizontal, .dpadDown: .dpad
            case .a: .south
            case .b: .east
            case .menuLeft: .menuLeft
            case .menuRight: .menuRight
            case .r1: .rightShoulder
            case .guide: .guide
            }
        }
    }
    
    /// A lesson in the tutorial
    enum Lesson: Sendable, Hashable {
        case move
        case choose
        case back
        case info
        case options
        case side
        case switchTabs
        case stream
        case holdGuide
        case windowsBack
        case leave
        case psButtons
        case swipe
        case tap
        case pull
        case hold
        case edge
        case nav
        case streamTouch
        case trackpad
        case osc
        case leaveTouch
        case psTouch
        
        var chapter: Chapter {
            switch self {
            case .move, .choose, .back, .info, .options, .side, .switchTabs, .swipe, .tap, .pull, .hold, .edge, .nav: return .navigate
            case .stream, .holdGuide, .windowsBack, .leave, .streamTouch, .trackpad, .osc, .leaveTouch: return .play
            case .psButtons, .psTouch: return .playStation
            }
        }
        
        var titleKey: String {
            switch self {
            case .move: return "tutorial_move_title"
            case .choose: return "tutorial_choose_title"
            case .back: return "tutorial_back_title"
            case .info: return "tutorial_info_title"
            case .options: return "tutorial_options_title"
            case .side: return "tutorial_side_title"
            case .switchTabs: return "tutorial_switch_title"
            case .stream: return "tutorial_stream_title"
            case .holdGuide: return "tutorial_hold_title"
            case .windowsBack: return "tutorial_windows_back_title"
            case .leave: return "tutorial_leave_title"
            case .psButtons: return "tutorial_ps_buttons_title"
            case .swipe: return "tutorial_swipe_title"
            case .tap: return "tutorial_choose_title"
            case .pull: return "tutorial_info_title"
            case .hold: return "tutorial_options_title"
            case .edge: return "tutorial_side_title"
            case .nav: return "tutorial_nav_title"
            case .streamTouch: return "tutorial_stream_title"
            case .trackpad: return "tutorial_trackpad_title"
            case .osc: return "tutorial_osc_title"
            case .leaveTouch: return "tutorial_leave_title"
            case .psTouch: return "tutorial_ps_touch_title"
            }
        }
        
        var bodyKey: String {
            switch self {
            case .move: return "tutorial_move_body"
            case .choose: return "tutorial_choose_body"
            case .back: return "tutorial_back_body"
            case .info: return "tutorial_info_body"
            case .options: return "tutorial_options_body"
            case .side: return "tutorial_side_body"
            case .switchTabs: return "tutorial_switch_body"
            case .stream: return "tutorial_stream_body"
            case .holdGuide: return "tutorial_hold_body"
            case .windowsBack: return "tutorial_windows_back_body"
            case .leave: return "tutorial_leave_body"
            case .psButtons: return "tutorial_ps_buttons_body"
            case .swipe: return "tutorial_swipe_body"
            case .tap: return "tutorial_tap_body"
            case .pull: return "tutorial_pull_body"
            case .hold: return "tutorial_hold_touch_body"
            case .edge: return "tutorial_edge_body"
            case .nav: return "tutorial_nav_body"
            case .streamTouch: return "tutorial_stream_touch_body"
            case .trackpad: return "tutorial_trackpad_body"
            case .osc: return "tutorial_osc_body"
            case .leaveTouch: return "tutorial_leave_body"
            case .psTouch: return "tutorial_ps_touch_body"
            }
        }
        
        var actionKey: String {
            switch self {
            case .move: return "tutorial_move_try"
            case .choose: return "tutorial_choose_try"
            case .back: return "tutorial_back_try"
            case .info: return "tutorial_info_try"
            case .options: return "tutorial_options_try"
            case .side: return "tutorial_side_try"
            case .switchTabs: return "tutorial_switch_try"
            case .stream: return "tutorial_stream_try"
            case .holdGuide: return "tutorial_hold_try"
            case .windowsBack: return "tutorial_windows_back_try"
            case .leave: return "tutorial_leave_try"
            case .psButtons: return "tutorial_ps_buttons_try"
            case .swipe: return "tutorial_swipe_try"
            case .tap: return "tutorial_tap_try"
            case .pull: return "tutorial_pull_try"
            case .hold: return "tutorial_hold_touch_try"
            case .edge: return "tutorial_edge_try"
            case .nav: return "tutorial_nav_try"
            case .streamTouch: return "tutorial_stream_touch_try"
            case .trackpad: return "tutorial_trackpad_try"
            case .osc: return "tutorial_osc_try"
            case .leaveTouch: return "tutorial_leave_touch_try"
            case .psTouch: return "tutorial_ps_touch_try"
            }
        }
        
        var scene: Scene {
            switch self {
            case .move: return .row
            case .choose: return .cover
            case .back: return .cover
            case .info: return .cover
            case .options: return .cover
            case .side: return .side
            case .switchTabs: return .switchTabs
            case .stream: return .stream
            case .holdGuide: return .hold
            case .windowsBack: return .windowsBack
            case .leave: return .leave
            case .psButtons: return .psButtons
            case .swipe: return .row
            case .tap: return .cover
            case .pull: return .cover
            case .hold: return .cover
            case .edge: return .side
            case .nav: return .nav
            case .streamTouch: return .stream
            case .trackpad: return .trackpad
            case .osc: return .osc
            case .leaveTouch: return .leave
            case .psTouch: return .psTouch
            }
        }
        
        var glyphs: [Glyph] {
            switch self {
            case .move: return [.dpadHorizontal]
            case .choose: return [.a]
            case .back: return [.b]
            case .info: return [.dpadDown]
            case .options: return [.menuRight]
            case .side: return [.menuLeft]
            case .switchTabs: return [.r1]
            case .stream: return [.backButton, .guide]
            case .holdGuide: return [.backButton, .guide]
            case .windowsBack: return [.a]
            case .leave: return [.a]
            case .psButtons: return [.menuLeft]
            case .swipe: return [.tap]
            case .tap: return [.tap]
            case .pull: return [.tap]
            case .hold: return [.tap]
            case .edge: return [.tap]
            case .nav: return [.tap]
            case .streamTouch: return [.tap]
            case .trackpad: return [.tap]
            case .osc: return [.tap]
            case .leaveTouch: return [.tap]
            case .psTouch: return [.tap]
            }
        }
        
        var ghost: GhostPath? {
            switch self {
            case .swipe: return .swipeLeft
            case .tap: return .doubleTap
            case .pull: return .pullUp
            case .hold: return .hold
            case .edge: return .edgeRight
            case .nav: return .tap
            case .streamTouch: return .swipeUpBottom
            case .psTouch: return .tap
            default: return nil
            }
        }
    }
    
    /// Pages in the tutorial
    enum Page: Sendable, Hashable {
        case intro
        case input
        case opening(Chapter)
        case learn(Lesson)
        case end
    }
    
    /// All lessons for pad-based controls
    static let padLessons: [Lesson] = [
        .move, .choose, .back, .info, .options, .side, .switchTabs,
        .stream, .holdGuide, .windowsBack, .leave, .psButtons
    ]
    
    /// All lessons for touch-based controls
    static let touchLessons: [Lesson] = [
        .swipe, .tap, .pull, .hold, .edge, .nav,
        .streamTouch, .trackpad, .osc, .leaveTouch, .psTouch
    ]
    
    /// The pages in order (`pages` of `TutorialScreen.kt:138`): the intro on a replay, "How do you play?", then each chapter's
    /// card before its lessons, and the end.
    /// - tv: Apple TV, where the system keeps Guide (Home): no hold-for-Guide lesson, and the stream menu lesson only with
    ///   the stream menu's own buttons set ([shortcut]).
    /// - remote: the Siri Remote is the controller: the lessons for buttons it lacks (the left menu button, R1) are left
    ///   out, as its hints are.
    /// The PlayStation buttons lesson is not on Apple: a PlayStation stream here sends Select as Create and has no
    /// tap-and-hold stand-ins for the touchpad and the PS button to teach.
    static func pages(touch: Bool, replay: Bool, tv: Bool, shortcut: Bool, remote: RemoteKeys? = nil) -> [Page] {
        var result: [Page] = replay ? [.intro, .input] : [.input]
        var chapter: Chapter?
        for lesson in touch ? touchLessons : padLessons {
            if lesson == .psButtons { continue }
            if tv && (lesson == .holdGuide || (lesson == .stream && !shortcut)) { continue }
            if let remote, lesson.glyphs.contains(where: { $0.role.map { !remote.shows($0) } ?? false }) { continue }
            if lesson.chapter != chapter {
                chapter = lesson.chapter
                result.append(.opening(lesson.chapter))
            }
            result.append(.learn(lesson))
        }
        result.append(.end)
        return result
    }
}
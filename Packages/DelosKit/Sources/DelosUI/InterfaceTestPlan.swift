import DelosInput
import Foundation

/// A press the interface test can make (docs/ARCHITECTURE.md, "The interface test"). There is no accept, no side menu and no other
/// button among them on purpose: the test can move, open what a direction or a menu button opens and go back, but it has no way to
/// activate anything, so it cannot start a game, choose a value, type or send anything.
enum InterfaceTestPress: String, CaseIterable, Sendable {
    case up, down, left, right, back
    /// The right menu button: a game's context menu, a settings row's list of values.
    case options
    /// R1: Settings' next tab.
    case nextTab
    /// Y in Settings: the search.
    case search

    var command: MenuCommand {
        switch self {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .back: .back
        case .options: .options
        case .nextTab: .nextTab
        case .search: .toastAction
        }
    }
}

/// The screens the interface test walks through.
enum InterfaceTestPlace: String, CaseIterable, Sendable {
    case start, home, settings
    /// The stream menu over a synthetic moving picture (``StreamMenuPreview``).
    case streamMenu = "stream_menu"
}

/// What is open on the screen as a press is about to be made (``InterfaceTestGuard``).
struct InterfaceTestContext: Equatable, Sendable {
    /// The screen shown; nil: one the test does not walk through.
    var place: InterfaceTestPlace?
    /// Game info over the library, a settings row's popover, the settings search, a context menu, a page of the stream menu.
    var overview = false, popup = false, search = false, layer = false, page = false
    /// Something the test never presses into: the side menu, the problem or update card, the portal into a PC, a text field, a
    /// toast with an action.
    var blocked = false
}

/// What a part of a step opens; the test looks whether it is there before it goes on, so the Back that closes it never leaves the
/// screen instead.
enum InterfaceTestOpening: Equatable, Sendable {
    case overview, layer, popup, search

    func isOpen(in context: InterfaceTestContext) -> Bool {
        switch self {
        case .overview: context.overview
        case .layer: context.layer
        case .popup: context.popup
        case .search: context.search
        }
    }
}

/// The second lock beside ``InterfaceTestPress``: which press does nothing but navigate where. Left and Right change a settings
/// row's value, R1 on the start screen changes the world and Y runs a toast's action, so the same button is a move on one screen
/// and an edit on another. Asked before every press; a refused one ends its leg.
enum InterfaceTestGuard {
    static func allows(_ press: InterfaceTestPress, in context: InterfaceTestContext) -> Bool {
        guard !context.blocked, let place = context.place else { return false }
        let settingsRows = place == .settings && !context.search && !context.popup && !context.layer
        switch press {
        case .up, .down: return true
        case .left, .right:
            guard !context.layer, !context.popup, !context.page else { return false }
            return place != .settings || context.search
        case .back:
            // Never at the start screen, where Back is the system's
            return place != .start || context.layer
        case .options:
            guard !context.layer, !context.overview else { return false }
            return place == .home || settingsRows
        case .nextTab, .search: return settingsRows
        }
    }
}

/// One thing the test does.
enum InterfaceTestMove: Equatable, Sendable {
    /// A press, then [ms] for what it starts.
    case press(InterfaceTestPress, ms: Int)
    /// A press held: [count] steps at the pace of a held direction (``HoldPace/step``).
    case hold(InterfaceTestPress, InterfaceTestCount)
    /// A screen opens with the shared screen transition, as its button in the interface opens it.
    case show(InterfaceTestPlace, ms: Int)
    /// The stream menu's preview opens or closes its menu or its Statistics page (a page opens with A only, which the test
    /// does not have).
    case streamMenu(open: Bool, ms: Int), streamPage(open: Bool, ms: Int)
    case wait(ms: Int)
}

/// How many steps a held direction makes: known only once the library or the list is there.
enum InterfaceTestCount: Equatable, Sendable {
    /// To the other end of the library's row, or of Settings' longest list, at most ``limit``.
    case library, list

    /// A second and a half of a held direction.
    static let limit = 10
}

/// What has to be found before a step can run; not measured.
enum InterfaceTestPreparation: Equatable, Sendable {
    /// A cover of a game whose Game info opens.
    case gameWithInfo
    /// A settings row with a list of values or a slider.
    case popupRow
    /// The settings tab with the most rows.
    case longestTab
}

/// When the animation a press started counts as over.
enum InterfaceTestEnding: Equatable, Sendable {
    /// Nothing is timed (a rest).
    case none
    /// The focused item stands still again.
    case still
    /// The motion's own length (``Motion`` and its likes, ms) after its first frame, and the focused item stands still.
    case after(Double)
    /// The app said so (``InterfaceTestSignals``).
    case signal(InterfaceTestSignals.Kind)
}

/// A measured part of a step: opening something, moving in it, closing it.
struct InterfaceTestLeg: Equatable, Sendable {
    let name: String
    let ending: InterfaceTestEnding
    let moves: [InterfaceTestMove]
    /// The first round has a line of its own; false for small moves, whose rounds are alike.
    var apart = true
    var opens: InterfaceTestOpening?

    /// The same leg with one line for all its rounds.
    var together: Self {
        var leg = self
        leg.apart = false
        return leg
    }

    func opening(_ opens: InterfaceTestOpening) -> Self {
        var leg = self
        leg.opens = opens
        return leg
    }
}

/// A step of the test: [legs] done [rounds] times on [place]; the first round is reported apart from the later ones (cold: views,
/// images and shaders are made for the first time).
struct InterfaceTestStep: Equatable, Sendable {
    let name: String
    let place: InterfaceTestPlace
    var preparation: InterfaceTestPreparation?
    var rounds = 1
    let legs: [InterfaceTestLeg]
    /// What the second round repeats, where the whole step is too long for it.
    var again: [InterfaceTestLeg]?
}

/// The costly things the second round switches off one at a time, each to a look the app already has (docs/ARCHITECTURE.md).
enum InterfaceTestEffect: String, CaseIterable, Sendable {
    /// The animated background stands still.
    case ambient
    /// Every glass surface is its flat plate, nothing under a layer blurs, the lists' edges fade without their blur.
    case glass
    /// Covers, logos and game backgrounds show their still pictures, the game background does not tilt.
    case artwork
    /// The interface is drawn at 1x (only where the display is 2x or more and the interface is not 1x already).
    case scale
}

/// The steps in their order (docs/ARCHITECTURE.md, "The interface test").
enum InterfaceTestPlan {
    /// How long a screen gets to appear before a step that needs it begins.
    static let settle = 900
    /// The stream menu waits for its stream to settle and is made then (``StreamMenuKeeper``).
    static func settle(_ place: InterfaceTestPlace) -> Int { place == .streamMenu ? 2500 : settle }
    /// The rest between two rounds of the second round: the switched look draws its first frames.
    static let switchSettle = 500
    /// How many of the worst steps the second round repeats.
    static let repeated = 4

    static func steps(tabs: Int) -> [InterfaceTestStep] {
        [
            InterfaceTestStep(name: "start", place: .start, rounds: 3, legs: [
                leg("move", .still, .press(.right, ms: 350), .press(.left, ms: 350)).together,
                leg("home_open", .after(screenIn), .show(.home, ms: 1200)),
                leg("home_close", .after(screenIn), .press(.back, ms: 900)),
            ]),
            InterfaceTestStep(name: "home_rest", place: .home, legs: [leg("rest", .none, .wait(ms: 10_000))],
                              again: [leg("rest", .none, .wait(ms: 3000))]),
            InterfaceTestStep(name: "row_slow", place: .home, legs: [
                leg("move", .still, taps(.right, 6, ms: 400) + taps(.left, 6, ms: 400)),
            ], again: [leg("move", .still, taps(.right, 3, ms: 400) + taps(.left, 3, ms: 400))]),
            InterfaceTestStep(name: "row_fast", place: .home, legs: [
                leg("move", .still, taps(.right, 12, ms: 100) + [.wait(ms: 600)] + taps(.left, 12, ms: 100) + [.wait(ms: 600)]),
            ]),
            InterfaceTestStep(name: "library", place: .home, legs: [
                leg("scroll", .still, .hold(.right, .library), .wait(ms: 700), .hold(.left, .library), .wait(ms: 700)),
            ]),
            InterfaceTestStep(name: "navigation", place: .home, legs: [
                leg("move", .still, .press(.up, ms: 500), .press(.down, ms: 500), .press(.up, ms: 500), .press(.down, ms: 500)),
            ]),
            InterfaceTestStep(name: "game_info", place: .home, preparation: .gameWithInfo, rounds: 3, legs: [
                leg("open", .signal(.overviewOpened), .press(.down, ms: 1900)).opening(.overview),
                // One step less up than down: Up from the header would close it
                leg("move", .still, taps(.down, 3, ms: 250) + taps(.up, 2, ms: 250)),
                leg("close", .signal(.overviewClosed), .press(.back, ms: 1700)),
            ]),
            InterfaceTestStep(name: "context_menu", place: .home, rounds: 3, legs: [
                leg("open", .after(menuIn), .press(.options, ms: 800)).opening(.layer),
                leg("move", .still, taps(.down, 2, ms: 250)).together,
                leg("close", .after(Motion.exit), .press(.back, ms: 500)),
            ]),
            InterfaceTestStep(name: "settings", place: .home, rounds: 3, legs: [
                leg("open", .after(listIn), .show(.settings, ms: 1200)),
                leg("close", .after(screenIn), .press(.back, ms: 900)),
            ]),
            InterfaceTestStep(name: "tabs", place: .settings, rounds: 2, legs: [
                leg("next", .after(tabTurn), taps(.nextTab, tabs, ms: 600)),
            ], again: [leg("next", .after(tabTurn), taps(.nextTab, 4, ms: 600))]),
            InterfaceTestStep(name: "list", place: .settings, preparation: .longestTab, legs: [
                leg("scroll", .still, .hold(.down, .list), .wait(ms: 900), .hold(.up, .list), .wait(ms: 900)),
            ]),
            InterfaceTestStep(name: "row_popup", place: .settings, preparation: .popupRow, rounds: 3, legs: [
                leg("open", .after(Motion.popIn), .press(.options, ms: 800)).opening(.popup),
                leg("close", .after(200), .press(.back, ms: 500)),
            ]),
            InterfaceTestStep(name: "search", place: .settings, rounds: 3, legs: [
                leg("open", .after(listIn), .press(.search, ms: 1000)).opening(.search),
                leg("move", .still, taps(.right, 2, ms: 250) + taps(.down, 2, ms: 250)).together,
                leg("close", .after(listIn), .press(.back, ms: 900)),
            ]),
            InterfaceTestStep(name: "stream_menu", place: .streamMenu, rounds: 3, legs: [
                leg("open", .after(StreamDockLayout.enterTotal(count: StreamMenuCapabilities.platform.tiles.count)), .streamMenu(open: true, ms: 1200)),
                leg("move", .still, taps(.right, 3, ms: 250)).together,
                leg("page_open", .after(Motion.popIn), .streamPage(open: true, ms: 700)),
                leg("page_move", .still, taps(.down, 2, ms: 250)).together,
                leg("page_close", .after(Motion.exit), .streamPage(open: false, ms: 450)),
                leg("close", .after(StreamDockLayout.closeTotal(count: StreamMenuCapabilities.platform.tiles.count)), .streamMenu(open: false, ms: 600)),
            ]),
        ]
    }

    /// The whole test's planned time, ms: every step with its rounds, a screen's settling where the place changes, and the second
    /// round for the [repeated] longest steps with [effects] of them (what a device that keeps up needs at most).
    static func duration(_ steps: [InterfaceTestStep], effects: Int, library: Int, list: Int) -> Int {
        func ms(_ legs: [InterfaceTestLeg]) -> Int { legs.flatMap(\.moves).reduce(0) { $0 + self.ms($1, library: library, list: list) } }
        var place: InterfaceTestPlace?
        var total = 0
        for step in steps {
            if step.place != place { total += settle(step.place) }
            place = step.place
            total += ms(step.legs) * step.rounds
        }
        let longest = steps.map { ms($0.again ?? $0.legs) }.sorted(by: >).prefix(repeated)
        return total + longest.reduce(0) { $0 + settle + ($1 + switchSettle) * (effects + 1) }
    }

    static func ms(_ move: InterfaceTestMove, library: Int, list: Int) -> Int {
        switch move {
        case .press(_, let ms), .show(_, let ms), .streamMenu(_, let ms), .streamPage(_, let ms), .wait(let ms): ms
        case .hold(_, .library): steps(library) * HoldPace.stepMs
        case .hold(_, .list): steps(list) * HoldPace.stepMs
        }
    }

    /// The steps from one end of [count] items to the other, at most ``InterfaceTestCount/limit``.
    static func steps(_ count: Int) -> Int { min(max(count - 1, 0), InterfaceTestCount.limit) }

    // MARK: The motions' own lengths, ms

    private static let screenIn = ScreenMotion.enter * 1000
    /// A list's rows rise one after the other over the screen's transition.
    private static let listIn = Motion.staggerDelay(Motion.staggerCap) + Motion.rowIn
    private static let menuIn = Motion.staggerDelay(6, base: Motion.menuDelay) + Motion.rowIn
    private static let tabTurn = Motion.infoOut + Motion.titleIn

    private static func leg(_ name: String, _ ending: InterfaceTestEnding, _ moves: InterfaceTestMove...) -> InterfaceTestLeg {
        InterfaceTestLeg(name: name, ending: ending, moves: moves)
    }

    private static func leg(_ name: String, _ ending: InterfaceTestEnding, _ moves: [InterfaceTestMove]) -> InterfaceTestLeg {
        InterfaceTestLeg(name: name, ending: ending, moves: moves)
    }

    private static func taps(_ press: InterfaceTestPress, _ count: Int, ms: Int) -> [InterfaceTestMove] {
        Array(repeating: .press(press, ms: ms), count: count)
    }
}

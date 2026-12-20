import CoreGraphics
import DelosInput
import Foundation
import Testing
@testable import DelosUI

/// The first-use hints' rules (owner, 2026-12-16; Android `FirstUseHintsTest`): a hint has no timer, it stays until its feature is used or
/// it is closed, and either ends it for good; B closes a hint first and does nothing else, unless Back is what the hint teaches.
@MainActor
@Suite struct FirstUseHintsTests {
    @Test func aHintShowsUntilItEndsAndAtMostThreeTimesWhenItNeverDoes() {
        #expect(FirstUseHints.eligible(done: false, showings: 0))
        #expect(FirstUseHints.eligible(done: false, showings: FirstUseHints.maxShowings - 1))
        #expect(!FirstUseHints.eligible(done: false, showings: FirstUseHints.maxShowings))
        // Used or closed: never again
        #expect(!FirstUseHints.eligible(done: true, showings: 0))
    }

    @Test func bAndEscapeCloseTheHintAndNothingElse() {
        for backIsAction in [false, true] {
            // B and Escape are both MenuCommand.back from a controller or a keyboard
            #expect(FirstUseHints.key(.back, fromRemote: false, backIsAction: backIsAction) == .close)
        }
    }

    @Test func aRemotesBackClosesItTooUnlessBackIsWhatItTeaches() {
        #expect(FirstUseHints.key(.back, fromRemote: true, backIsAction: false) == .close)
        // A TV remote's stream hint: Back opens the stream menu, which ends the hint
        #expect(FirstUseHints.key(.back, fromRemote: true, backIsAction: true) == .act)
    }

    @Test func otherCommandsPassOnToTheScreenOrTheGame() {
        for command in [MenuCommand.accept, .down, .options, .toastAction, .menu] {
            #expect(FirstUseHints.key(command, fromRemote: false, backIsAction: false) == .pass)
        }
    }

    @Test func theStoreCountsShowingsAndEndsForGood() throws {
        let defaults = try #require(UserDefaults(suiteName: "FirstUseHintsTests-\(UUID().uuidString)"))
        #expect(FirstUseHintStore.shows(.home, defaults))
        for _ in 0..<FirstUseHints.maxShowings { FirstUseHintStore.shown(.home, defaults) }
        #expect(!FirstUseHintStore.shows(.home, defaults))
        #expect(FirstUseHintStore.shows(.gameInfo, defaults))
        FirstUseHintStore.finish(.gameInfo, defaults)
        #expect(!FirstUseHintStore.shows(.gameInfo, defaults))
        // Replaying the tutorial shows them all again
        FirstUseHintStore.resetAll(defaults)
        #expect(FirstUseHintStore.shows(.home, defaults) && FirstUseHintStore.shows(.gameInfo, defaults))
    }

    @Test func aHintStateShowsOnceReadyAndFinishesForGood() async throws {
        FirstUseHintStore.resetAll()
        defer { FirstUseHintStore.resetAll() }
        let state = FirstUseHintState(.streamMenu)
        #expect(!state.shown)
        // It shows Motion.hintDelay after the screen is ready (its entrance is seen), not at once
        state.ready()
        #expect(!state.shown)
        // Polled: the delay runs on the main actor, which a loaded test run keeps busy
        for _ in 0..<100 where !state.shown { try await Task.sleep(for: .milliseconds(50)) }
        #expect(state.shown)
        state.finish()
        #expect(!state.shown && !FirstUseHintStore.shows(.streamMenu))
        // A screen asking again does not bring it back
        let again = FirstUseHintState(.streamMenu)
        again.ready()
        try await Task.sleep(for: .milliseconds(Int(Motion.hintDelay) + 150))
        #expect(!again.shown)
        // A screen that stops being ready within the delay waits again
        FirstUseHintStore.resetAll()
        let left = FirstUseHintState(.streamMenu)
        left.ready()
        left.unready()
        try await Task.sleep(for: .milliseconds(Int(Motion.hintDelay) + 150))
        #expect(!left.shown)
    }

    @Test func theHostsHintClosesOnBAndOnlyItsOwnKindHidesIt() {
        let host = FirstUseHintHost()
        var closed = 0
        host.show(ShellHint(kind: .home, content: HintContent(text: "x"), place: .bottom) { closed += 1 })
        host.hide(.gameInfo)
        #expect(host.hint?.kind == .home)
        #expect(!host.close(on: .accept, fromRemote: false))
        #expect(host.close(on: .back, fromRemote: false))
        #expect(closed == 1)
        host.hide(.home)
        #expect(host.hint == nil)
    }
}

/// Where the hints stand and how their caret is drawn (Android `TutorialRemasterFitTest`): every hint stays in its content area and off
/// its anchor, on 16:9, Thor and 1:1 at every interface size; the caret is one outline inside the hint.
@Suite struct HintLayoutTests {
    private var shapes: [(name: String, width: Double, height: Double)] {
        [TestPanels.odin, TestPanels.thor, TestPanels.square].flatMap { panel in
            TestPanels.sizes.map { size -> (name: String, width: Double, height: Double) in
                let stage = panel.stage(size)
                return ("\(panel) at \(size)", stage.width, stage.height)
            }
        }
    }

    @Test func everyHintStaysInItsContentAreaAndOffItsAnchor() {
        for shape in shapes {
            do {
                let area = ContentArea(stageHeight: shape.height, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar)
                let bottom = shape.height - area.bottom
                // A focused cover at the row's start (Home), the stream menu's Upscaler tile, the Game info cue
                let anchors = [HintBox(left: 150, top: bottom - 360, right: 450, bottom: bottom),
                               HintBox(left: shape.width / 2 - 75, top: bottom - 150, right: shape.width / 2 + 75, bottom: bottom),
                               HintBox(left: shape.width / 2 - 200, top: bottom - 40, right: shape.width / 2 + 200, bottom: bottom)]
                for anchor in anchors {
                    for place in [HintPlace.bottom, .center(), .center(below: 200), .aboveEnd, .above] {
                        let width = min(HintLayout.width(place, stageWidth: shape.width, safeLeft: 0, safeRight: 0), HintSize.maxWidth)
                        let height = 2 * 25 * GlyphText.lineEm + 16 * 1.2 + 34 + 36 + HintSize.caret / 2
                        let box = HintLayout.place(place, stageWidth: shape.width, areaTop: area.top, areaBottom: bottom, safeLeft: 0, safeRight: 0,
                                                   hintWidth: width, hintHeight: height, anchor: anchor)
                        let at = "\(shape.name) \(place)"
                        #expect(box.left >= HintSize.side - 0.01 && box.right <= shape.width - HintSize.side + 0.01, "\(at)")
                        #expect(box.top >= area.top - 0.01 && box.bottom <= bottom + 0.01, "\(at)")
                        if case .bottom = place { continue }
                        if case .center = place { continue }
                        // Over its anchor never; beside or above it, it lands onto it by HintSize.ontoShare at most
                        #expect(HintLayout.landsOn(box, anchor), "\(at) over its anchor")
                    }
                }
            }
        }
    }

    /// A first PlayStation stream (owner, 2026-12-19; `TutorialRemasterFitTest.theCentredStreamHintStandsAboveTheBottomOne`): the
    /// PlayStation card centred in the stream's content area, in the room above the stream menu's hint where both show, never over it and
    /// never above the area's top, on every shape.
    @Test func theCentredStreamHintStandsAboveTheBottomOne() throws {
        for shape in shapes {
            let area = ContentArea(stageHeight: shape.height, safeTop: 0, safeBottom: 0, header: .edge, footer: .edge)
            let bottom = shape.height - area.bottom
            let low = HintLayout.place(.bottom, stageWidth: shape.width, areaTop: area.top, areaBottom: bottom, safeLeft: 0, safeRight: 0,
                                       hintWidth: 800, hintHeight: 150, anchor: nil)
            let alone = HintLayout.place(.center(), stageWidth: shape.width, areaTop: area.top, areaBottom: bottom, safeLeft: 0, safeRight: 0,
                                         hintWidth: 800, hintHeight: 360, anchor: nil)
            #expect(abs((alone.top - area.top) - (bottom - alone.bottom)) < 0.01, "\(shape.name)")
            #expect(abs(alone.midX - shape.width / 2) < 0.01, "\(shape.name)")
            // Alone it takes no room below; with the stream's hint it waits for that one's height, then stands above it
            #expect(HintLayout.stackBelow(bottomShown: false, bottomHeight: nil) == 0)
            #expect(HintLayout.stackBelow(bottomShown: true, bottomHeight: nil) == nil)
            let room = try #require(HintLayout.stackBelow(bottomShown: true, bottomHeight: low.height))
            let both = HintLayout.place(.center(below: room), stageWidth: shape.width, areaTop: area.top, areaBottom: bottom,
                                        safeLeft: 0, safeRight: 0, hintWidth: 800, hintHeight: 360, anchor: nil)
            #expect(both.top >= area.top - 0.01, "\(shape.name)")
            #expect(both.bottom <= low.top - HintSize.stackGap + 0.01, "\(shape.name): \(both) over \(low)")
            #expect(abs((both.top - area.top) - (low.top - HintSize.stackGap - both.bottom)) < 0.01, "\(shape.name)")
        }
    }

    @Test func homesHintStandsBesideTheCoverWhereThereIsRoom() {
        let cover = HintBox(left: 150, top: 500, right: 450, bottom: 860)
        let width = HintLayout.besideWidth(cover, stageWidth: 1920, safeRight: 0)
        #expect(width == HintSize.homeWidth)
        let box = HintLayout.place(.aboveEnd, stageWidth: 1920, areaTop: 100, areaBottom: 980, safeLeft: 0, safeRight: 0,
                                   hintWidth: width!, hintHeight: 200, anchor: cover)
        #expect(abs(box.left - (cover.right - box.width * HintSize.ontoShare)) < 0.01)
        #expect(abs(box.midY - cover.midY) < 0.01)
        // A narrow stage leaves no room beside it: above it, landing onto it
        #expect(HintLayout.besideWidth(HintBox(left: 300, top: 500, right: 700, bottom: 860), stageWidth: 1050, safeRight: 0) == nil)
    }

    /// The cover's bounds come from outside its focus look; the aim grows them by the focus scale once (HomeScreen.kt `homeHintAim`;
    /// grown twice, the light lay 82 px left of the wide cover on the iPad Pro 13).
    @Test func homesHintAimsAtTheCoverGrownByItsFocusScaleOnce() {
        let s = CoverGeometry.focusScale
        let wide = HomeHintAim.aim(CGRect(x: 101, y: 400, width: 1494, height: 360), wide: true)
        #expect(abs(wide.maxX - 1595) < 0.01)
        #expect(abs(wide.width - 1494 * s) < 0.01)
        #expect(abs(wide.minX - (1595 - 1494 * s)) < 0.01)
        #expect(abs(wide.height - 360 * s) < 0.01)
        let cover = HomeHintAim.aim(CGRect(x: 1700, y: 400, width: 300, height: 360), wide: false)
        #expect(abs(cover.midX - 1850) < 0.01)
        #expect(abs(cover.width - 300 * s) < 0.01)
    }

    /// The bubble grows out of the pointer's tip (`FirstUseHintsTest` "a hint's bubble grows out of its pointer's tip").
    @Test func aHintsBubbleGrowsOutOfItsPointersTip() {
        let box = HintBox(left: 100, top: 50, right: 600, bottom: 150)
        let down = HintBubble.tip(caret: HintCaret(side: .down, at: 125), box: box)
        #expect(abs(down.x - 0.25) < 1e-9 && down.y == 1)
        let start = HintBubble.tip(caret: HintCaret(side: .start, at: 50), box: box)
        #expect(start.x == 0 && abs(start.y - 0.5) < 1e-9)
        #expect(HintBubble.tip(caret: nil, box: box) == .center)
    }

    @Test func theCaretIsOneOutlineInsideTheHint() {
        for caret in [-50.0, 0, 120, 400, 2000] {
            let commands = HintCaretOutline.commands(width: 800, height: 140, caretX: caret, tip: 11)
            #expect(commands.filter { if case .move = $0 { true } else { false } }.count == 1, "one contour")
            let points = commands.flatMap { command -> [(Double, Double)] in
                switch command {
                case .move(let x, let y), .line(let x, let y): [(x, y)]
                case .quad(let cx, let cy, let x, let y): [(cx, cy), (x, y)]
                case .cubic(let c1x, let c1y, let c2x, let c2y, let x, let y): [(c1x, c1y), (c2x, c2y), (x, y)]
                }
            }
            #expect(points.allSatisfy { (0...800).contains($0.0) && (0...140).contains($0.1) })
            // The tail's tip reaches the bottom on the straight edge, away from the round ends (half the box's 129 px height)
            let tip = points.max { $0.1 < $1.1 }!
            #expect((64.5...735.5).contains(tip.0), "caret \(caret) tip \(tip.0)")
        }
    }

    /// The outline drawn (owner, 2026-12-19 evening; Android `HintCaretShapeTest`): every hint is a capsule, both ends a half circle of
    /// half its height whatever its size, its pointer down from the straight edge at its anchor or out of the round start end's apex.
    @Test func everyHintIsACapsuleWithItsPointer() {
        let tip = HintSize.caret / 2
        let down = HintOutline(caret: HintCaret(side: .down, at: 450), tip: tip).path(in: CGRect(x: 0, y: 0, width: 900, height: 360 + tip))
        // Its ends are half circles of half its height (180): a point an 84 px corner would hold lies outside, the end's apex inside
        #expect(!down.contains(CGPoint(x: 10.5, y: 60.5)))
        #expect(down.contains(CGPoint(x: 4.5, y: 180.5)))
        #expect(down.contains(CGPoint(x: 450.5, y: 360 + tip - 5.5)))
        #expect(!down.contains(CGPoint(x: 390.5, y: 360 + tip - 5.5)))
        // Asked for inside the round end, the down pointer comes out where the straight lower edge begins
        let edge = HintOutline(caret: HintCaret(side: .down, at: 40), tip: tip).path(in: CGRect(x: 0, y: 0, width: 900, height: 200 + tip))
        #expect(!edge.contains(CGPoint(x: 40.5, y: 200 + tip - 4)))
        #expect(edge.contains(CGPoint(x: 100 + HintCaretOutline.baseHalf(tip), y: 200 + tip - 4)))
        // The start pointer leaves the round start end's apex, also on a tall card
        for height in [150.0, 360] {
            let start = HintOutline(caret: HintCaret(side: .start, at: height / 2), tip: tip).path(in: CGRect(x: 0, y: 0, width: 900 + tip, height: height))
            #expect(start.contains(CGPoint(x: 6.5, y: height / 2)))
            #expect(!start.contains(CGPoint(x: 6.5, y: height / 2 - 40)))
            #expect(!start.contains(CGPoint(x: tip + 10.5, y: 12.5)))
        }
    }

    @Test func theRoundEndsComeInAsACircle() {
        #expect(abs(HintCapsule.inset(height: 200, y: 100)) < 0.001)
        #expect(abs(HintCapsule.inset(height: 200, y: 0) - 100) < 0.001)
        #expect(abs(HintCapsule.inset(height: 200, y: 40) - (100 - (100.0 * 100 - 60 * 60).squareRoot())) < 0.001)
    }

    /// A one-line hint keeps its own sides; a two-line one and a tall card's grow where the arc comes in, never under the base
    /// (Android `HintCaretShapeTest.theContentKeepsClearOfTheRoundEnds`).
    @Test func theContentKeepsClearOfTheRoundEnds() {
        let one = HintCapsule.sides(height: 153, top: 18, block: 57, start: 30, end: 44)
        #expect(one.start == 30 && one.end == 44)
        for (height, top, block) in [(190.0, 18.0, 92.0), (360, 26, 246), (520, 26, 400)] {
            let (s, e) = HintCapsule.sides(height: height, top: top, block: block, start: 44, end: 56)
            let r = height / 2, air = HintSize.endAir - 0.01, disc = HintSize.disc / 2
            #expect(hypot(r - (s + disc), r - (top + block / 2)) + disc <= r - HintSize.discAir + 0.01, "\(height) disc")
            #expect(s + HintSize.disc + HintSize.discGap - HintCapsule.inset(height: height, y: top) >= air, "\(height) column")
            #expect(e - HintCapsule.inset(height: height, y: top + HintSize.kicker) >= air, "\(height) first line")
            #expect(e - HintCapsule.inset(height: height, y: top + block) >= air, "\(height) last line")
            #expect(s >= 44 && e >= 56)
        }
    }

    @Test func aButtonTokenIsItsGlyphAndAWordInStarsIsBold() {
        let parts = GlyphText.parse("{DOWN} on a game: Game info. {B} always goes back, **touch and hold**.")
        #expect(parts.first == .button(.dpadDown))
        #expect(parts.contains(.button(.pad(.east))))
        #expect(parts.contains(.bold("touch and hold")))
        #expect(!GlyphText.plain("{B} goes back").contains("{"))
        // An unknown token stays as written
        #expect(GlyphText.parse("{NOPE}") == [.plain("{NOPE}")])
    }

    @Test func aKeyIsNamedOnceATextWithGlyphsDrawsNoControlsBesideIt() {
        // Steam Deck, 2026-12-19: the text said "press ↓ / S" and the bubble's end showed ↓ / S / wheel again (Android FirstUseHintsTest)
        let down: [[HintButton]] = [[.dpadDown]]
        #expect(HintContent(text: "**Scroll** or press {DOWN} for more. {B} takes you back.", glyphs: down).sideGlyphs.isEmpty)
        #expect(HintRow(text: "**Hold** {GUIDE} for Guide.", glyphs: [[.pad(.guide)]]).sideGlyphs.isEmpty)
        // A gesture or a key named by its label keeps the controls beside it: they are the only place the key shows
        #expect(HintContent(text: "**Swipe up** for more.", glyphs: down).sideGlyphs == down)
        #expect(HintRow(text: "Hold PS", glyphs: down).sideGlyphs == down)
        #expect(HintContent(text: "{NOPE}", glyphs: down).sideGlyphs == down)
        // Game info names its keys in the text for every input but touch
        for key in ["hint_game_info_pad", "hint_game_info_ps", "hint_game_info_keys", "hint_game_info_remote"] {
            #expect(GlyphText.parse(L(key)).contains(.button(.dpadDown)), "\(key)")
        }
    }

    @Test func everyTokenInTheHintAndLessonTextsIsKnown() {
        // Every {TOKEN} of the tutorial's and the hints' strings is a glyph (a stray token would show as written)
        let keys = ["hint_home_pad", "hint_home_ps", "hint_home_keys", "hint_home_remote", "hint_game_info_pad", "hint_game_info_keys",
                    "hint_game_info_remote", "hint_stream_xbox", "hint_stream_remote", "hint_guide_xbox", "tutorial_move_body_pad",
                    "tutorial_back_body", "tutorial_info_body_pad", "tutorial_stream_body_xbox", "tutorial_stream_body_remote"]
        for key in keys {
            #expect(!GlyphText.parse(L(key)).contains { if case .plain(let s) = $0 { s.contains("{") } else { false } }, "\(key)")
        }
    }

    @Test func theTryPillLabelBreaksIntoBalancedLines() {
        // A label of 10 words, each 10 px with 1 px spaces: at 60 px it takes two lines; the balanced width is the narrowest that keeps two
        let words = 10
        func lines(_ width: Double) -> Int { Int((Double(words) * 11 / width).rounded(.up)) }
        let balanced = TryPill.balancedWidth("x", max: 60) { lines($0) }
        #expect(lines(balanced) == lines(60))
        #expect(lines(balanced - 1) > lines(60))
        // One line stays as wide as it is offered
        #expect(TryPill.balancedWidth("x", max: 200) { _ in 1 } == 200)
    }
}

/// The stream menu's keyboard shortcut (owner, 2026-12-16: Control-Shift-M everywhere, the old chord kept) and the key-name table
/// (Android `StreamMenuKeyboardTest`), and the tutorial's version (`TutorialStartTest`).
@MainActor
@Suite struct StreamMenuKeyboardTests {
    @Test func theLabelFollowsThePlatformsKeyNames() {
        #expect(StreamMenuKeyboard.label(.pc) == "Ctrl+Shift+M")
        #expect(StreamMenuKeyboard.label(.mac) == "Control-Shift-M (\u{2303}\u{21E7}M)")
        #expect(StreamMenuKeyboard.label() == StreamMenuKeyboard.label(.mac))
    }

    @Test func namesAndCapsComeFromOneTablePerPlatform() {
        #expect(ModifierKey.allCases.map { KeyNames.name($0, .pc) } == ["Ctrl", "Alt", "Shift", "Win"])
        #expect(ModifierKey.allCases.map { KeyNames.name($0, .mac) } == ["Control", "Option", "Shift", "Command"])
        #expect(StreamMenuKeyboard.caps() == [.key(.control), .key(.shift), .key(.letterM)])
    }

    @Test func aHintBarNamesTheShortcutAsOneKeyLegend() {
        #expect(StreamMenuKeyboard.legend(.pc) == "Ctrl+Shift+M")
        #expect(StreamMenuKeyboard.legend(.mac) == "\u{2303}\u{21E7}M")
        #expect(KeyCap.streamMenu.symbols.count == 3)
    }

    @Test func theVersionADeviceHasSeen() {
        #expect(TutorialStore.versionOf(stored: 0, legacySeen: false) == 0)
        #expect(TutorialStore.versionOf(stored: 0, legacySeen: true) == 1)
        #expect(TutorialStore.versionOf(stored: 2, legacySeen: false) == 2)
        #expect(TutorialStore.versionOf(stored: 2, legacySeen: true) == 2)
    }

    /// 1.7.0's tutorial (owner, 2026-12-16): a player who finished or skipped the first one sees the new one once.
    @Test func anUpgradeFromTheFirstTutorialShowsTheNewOneOnce() throws {
        let defaults = try #require(UserDefaults(suiteName: "TutorialStore-\(UUID().uuidString)"))
        defaults.set(true, forKey: TutorialStore.key)
        #expect(!TutorialStore.seen(defaults))
        #expect(TutorialStore.shouldShow(seen: TutorialStore.seen(defaults), hasProfiles: true, deferForStream: false))
        TutorialStore.markSeen(defaults)
        #expect(TutorialStore.seen(defaults))
        #expect(!TutorialStore.shouldShow(seen: TutorialStore.seen(defaults), hasProfiles: true, deferForStream: false))
        // A fresh install keeps the first run's own flow (intro, profile, tutorial)
        #expect(!TutorialStore.shouldShow(seen: false, hasProfiles: false, deferForStream: false))
        // A start that opens a stream link keeps its own flow
        #expect(!TutorialStore.shouldShow(seen: false, hasProfiles: true, deferForStream: true))
    }
}

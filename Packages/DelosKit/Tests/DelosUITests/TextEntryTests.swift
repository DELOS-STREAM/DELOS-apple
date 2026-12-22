import Foundation
import Testing
@testable import DelosUI

@MainActor struct TextEntryTests {
    private final class Buffer { var text = "" }

    private func setup(_ text: String = "", tag: String = "cs", spec: TextFieldSpec = .init()) -> (TextEntry, FieldTarget, Buffer) {
        let buffer = Buffer()
        buffer.text = text
        let target = FieldTarget(text: buffer.text, write: { buffer.text = $0 })
        let entry = TextEntry()
        entry.open(.init(target: target, icon: "", label: "", spec: spec, from: .zero, onDone: {}), languageTag: tag)
        return (entry, target, buffer)
    }

    @Test func routesControllerNativeAndRemoteWithoutOverlap() {
        let entry = TextEntry()
        #expect(!entry.canOpen(.controller, languageTag: "en"))
        entry.available = true
        #expect(entry.canOpen(.controller, languageTag: "cs"))
        #expect(!entry.canOpen(.controller, languageTag: "ja"))
        #expect(!entry.canOpen(.controller, languageTag: "en", fromRemote: true))
        #expect(!entry.canOpen(.touch, languageTag: "en"))
        entry.systemKeyboard = { true }
        #expect(!entry.canOpen(.controller, languageTag: "en"))
        entry.onlyKeyboard = true
        #expect(entry.canOpen(.controller, languageTag: "ja"))
        #expect(!entry.canOpen(.pointer, languageTag: "en"))
        #expect(!entry.canOpen(.keyboard, languageTag: "en"))
    }

    @Test func unicodeCursorAndDeletionNeverSplitSurrogatePairs() {
        let (entry, target, buffer) = setup("a😀b")
        #expect(target.selection == 4..<4)
        entry.state.moveCursor(forward: false)
        #expect(target.selection == 3..<3)
        entry.state.moveCursor(forward: false)
        #expect(target.selection == 1..<1)
        entry.state.moveCursor(forward: true)
        entry.state.backspace()
        #expect(buffer.text == "ab" && target.selection == 1..<1)
    }

    @Test func theFlyingFieldShowsWhatIsTypedAndFollowsItsOwner() {
        let (entry, target, buffer) = setup("ab")
        entry.state.insert("cd")
        #expect(target.text == "abcd" && buffer.text == "abcd" && target.selection == 4..<4)
        entry.state.backspace()
        #expect(target.text == "abc")
        // The screen cleared or cut its text while the keyboard was open
        target.sync("a")
        #expect(target.text == "a" && target.selection == 1..<1)
        entry.state.insert("z")
        #expect(buffer.text == "az")
    }

    @Test func fitsUTF16AndRejectsAnEntireNonNumericPINInsert() {
        let (entry, _, buffer) = setup("a", spec: .init(maxLength: 3))
        entry.state.insert("\n😀b")
        #expect(buffer.text == "a😀")
        let (pin, _, digits) = setup("12", spec: .init(maxLength: 4, secret: true, digits: true))
        pin.state.insert("3x")
        #expect(digits.text == "12")
        pin.state.insert("3\n45")
        #expect(digits.text == "1234")
    }

    @Test func opensAccentStripAt400AndCommitsOnlyThePickedChoice() {
        let (entry, _, buffer) = setup()
        let code = TextKeys.ofChar("e")
        #expect(entry.state.touchDown(code, now: 0))
        entry.state.tick(now: 399)
        #expect(entry.state.strip == nil && buffer.text.isEmpty)
        entry.state.tick(now: 400)
        #expect(entry.state.strip?.choices == ["e", "ě", "é"])
        entry.state.touchUp(code, now: 401)
        entry.state.touchChoice(2)
        #expect(buffer.text == "é" && entry.state.strip == nil)
    }

    @Test func secretStartsInLatinAndFieldStaysHiddenUntilFlightEnds() {
        let (entry, target, _) = setup(tag: "uk", spec: .init(secret: true))
        #expect(entry.state.latin && entry.hides(target))
        entry.fieldGone(target)
        #expect(!entry.isOpen && entry.sourceGone && entry.hides(target))
        entry.ended()
        #expect(!entry.hides(target) && entry.session == nil)
    }

    @Test func keyboardMetricsMatchWideAndCompactAndroidGeometry() {
        let wide = TextKeyboardMetrics(width: 1920, height: 1080, compact: false, units: 12, rows: 5, hintBar: 106)
        #expect(wide.bodyWidth == 1530 && wide.fieldWidth == 1530 && wide.keyHeight == 68 && wide.barHeight == 616)
        let short = TextKeyboardMetrics(width: 1240, height: 720, compact: true, units: 4, rows: 5, hintBar: 106)
        #expect(short.bodyWidth == 506 && short.fieldWidth == 760)
        #expect(abs(short.keyHeight - 57.12) < 0.001 && abs(short.barHeight - 561.6) < 0.001)
    }

    @Test func keyboardFitsEveryStageUnderTheField() {
        let dimensions: [(Double, Double, Bool)] = [
            (1920, 1080, false), (2400, 1080, false), (1440, 1080, true),
            (1240, 1080, true), (1841, 829, true), (1463, 823, true),
        ]
        for (width, height, compact) in dimensions {
            for units in [4.0, 12, 14] {
                let metrics = TextKeyboardMetrics(width: width, height: height, compact: compact, units: units, rows: 5, hintBar: 106)
                #expect(metrics.barHeight < height && metrics.keyHeight >= KeyboardMetrics.minKey)
                #expect(metrics.fieldWidth >= metrics.bodyWidth && metrics.fieldWidth <= width - 2 * KeyboardMetrics.side)
            }
        }
    }

    private func key(_ code: Int, in state: TextInputState, at now: Int64 = 0) {
        #expect(state.touchDown(code, now: now))
        state.touchUp(code, now: now + 50)
    }

    private func press(_ button: TextInputState.Button, in state: TextInputState, at now: Int64 = 0) {
        #expect(state.onButton(button, down: true, now: now))
        #expect(state.onButton(button, down: false, now: now + 50))
    }

    @Test func everyAlphabetCanBeTypedInBothCases() throws {
        let latin = "abcdefghijklmnopqrstuvwxyz"
        let alphabets = [
            "en": latin, "cs": latin + "áčďéěíňóřšťúůýž", "de": latin + "äöüß", "es": latin + "áéíóúüñ",
            "fr": latin + "àâæçéèêëîïôœùûüÿ", "pt-BR": latin + "áâãàçéêíóôõú",
            "uk": "абвгґдеєжзиіїйклмнопрстуфхцчшщьюя’",
        ]
        for (tag, alphabet) in alphabets {
            for caps in [false, true] {
                let (entry, _, buffer) = setup(tag: tag)
                let state = entry.state
                var now: Int64 = 0
                for char in alphabet {
                    let source = caps && char == "ß" ? Character("ẞ") : char
                    let choices = state.rows.joined().compactMap { key -> (Int, Int)? in
                        guard let base = TextKeys.charOf(key.code),
                              let index = Array(state.letters.variants(base) ?? String(base)).firstIndex(of: source) else { return nil }
                        return (key.code, index)
                    }
                    let (code, index) = try #require(choices.first)
                    if caps && char != "ß" { press(.shift, in: state, at: now) }
                    if index == 0 { key(code, in: state, at: now + 50) }
                    else {
                        #expect(state.touchDown(code, now: now + 50))
                        state.tick(now: now + 450)
                        state.touchUp(code, now: now + 451)
                        state.touchChoice(index)
                    }
                    now += 1_000
                }
                #expect(buffer.text == (caps ? alphabet.replacingOccurrences(of: "ß", with: "ẞ").uppercased() : alphabet))
            }
        }
    }

    @Test func everySymbolTypesItselfAndUkrainianCanSwitchBackFromSymbols() {
        for layout in TextLayouts.all {
            let (entry, _, buffer) = setup(tag: layout.tag)
            let state = entry.state
            key(TextKeys.symbols, in: state)
            let keys = state.rows.joined().filter { $0.kind == .char }
            for item in keys { key(item.code, in: state) }
            #expect(buffer.text == keys.map(\.legend).joined())
        }
        let (entry, _, buffer) = setup(tag: "uk")
        let state = entry.state
        key(TextKeys.ofChar("ф"), in: state)
        key(TextKeys.script, in: state)
        #expect(state.letters.tag == "en")
        for char in "abcdefghijklmnopqrstuvwxyz'" { key(TextKeys.ofChar(char), in: state) }
        key(TextKeys.symbols, in: state)
        key(TextKeys.script, in: state)
        #expect(!state.symbols && state.letters.tag == "uk")
        key(TextKeys.ofChar("я"), in: state)
        #expect(buffer.text == "фabcdefghijklmnopqrstuvwxyz'я")
    }

    @Test func hatRepeatsAtDeadlineAndStopsWhenCentered() {
        let (entry, _, _) = setup(tag: "uk")
        let state = entry.state
        #expect(TextKeys.charOf(state.grid.key(state.focus).code) == "й")
        state.move(.left)
        #expect(state.nudgeCount == 1 && state.nudgeDirection == .left)
        state.onMotion(hatX: 1, hatY: 0, accent: 0, now: 0)
        #expect(state.focus.col == 1 && state.wakeAt == 350)
        state.tick(now: 350)
        #expect(state.focus.col == 2)
        state.onMotion(hatX: 0, hatY: 0, accent: 0, now: 350)
        #expect(state.wakeAt == nil)
    }

    @Test func overlappingTouchesAndLateReleasePreserveTheIntendedText() {
        let (entry, _, buffer) = setup()
        let state = entry.state
        let a = TextKeys.ofChar("a"), b = TextKeys.ofChar("b"), e = TextKeys.ofChar("e")
        #expect(state.touchDown(a, now: 0))
        #expect(state.touchDown(b, now: 40))
        state.touchUp(a, now: 60)
        state.touchUp(b, now: 90)
        state.tick(now: 1_000)
        #expect(buffer.text == "ab" && state.pressed.isEmpty && !state.popupOn && state.wakeAt == nil)
        #expect(state.touchDown(e, now: 1_100))
        state.touchUp(e, now: 1_520)
        #expect(state.strip?.index == 1 && buffer.text == "ab")
        press(.back, in: state, at: 1_600)
        #expect(state.strip == nil && state.isOpen && buffer.text == "ab")
    }

    @Test func shiftLocksAndAutoCapitalTracksTheCursor() {
        let (entry, _, buffer) = setup(tag: "en", spec: .init(capitalizeWords: true))
        let state = entry.state
        #expect(state.shift == .auto)
        for char in "ab" { key(TextKeys.ofChar(char), in: state) }
        press(.space, in: state)
        for char in "cd" { key(TextKeys.ofChar(char), in: state) }
        #expect(buffer.text == "Ab Cd")
        for _ in 0..<2 { press(.cursorLeft, in: state) }
        #expect(state.shift == .auto)
        press(.cursorRight, in: state)
        #expect(state.shift == .off)
        for _ in 0..<4 { press(.back, in: state) }
        #expect(buffer.text == "d" && state.shift == .auto)

        let (other, _, caps) = setup(tag: "en")
        press(.shift, in: other.state, at: 0)
        press(.shift, in: other.state, at: 150)
        #expect(other.state.shift == .caps)
        for char in "ab" { key(TextKeys.ofChar(char), in: other.state, at: 300) }
        press(.shift, in: other.state, at: 500)
        key(TextKeys.ofChar("c"), in: other.state, at: 600)
        #expect(caps.text == "ABc")
    }

    @Test func doneCanOpenAnotherFieldWithoutDroppingItsSession() {
        let (entry, target, original) = setup("a")
        let next = Buffer()
        next.text = "next"
        let nextTarget = FieldTarget(text: next.text, write: { next.text = $0 })
        entry.open(.init(target: target, icon: "", label: "", spec: .init(), from: .zero, onDone: {
            entry.open(.init(target: nextTarget, icon: "", label: "", spec: .init(), from: .zero, onDone: {}), languageTag: "en")
        }), languageTag: "en")
        press(.done, in: entry.state)
        entry.fieldGone(target)
        entry.ended()
        #expect(entry.isOpen && entry.hides(nextTarget))
        key(TextKeys.ofChar("q"), in: entry.state, at: 100)
        #expect(original.text == "a" && next.text == "nextq")
    }

    @Test func accentLayerUsesTheLegendAtPressAndSpanishPunctuationCanOpenSentences() {
        let (entry, _, text) = setup()
        let state = entry.state
        state.onButton(.accent, down: true, now: 0)
        for char in "escu" { key(TextKeys.ofChar(char), in: state) }
        press(.shift, in: state)
        key(TextKeys.ofChar("r"), in: state)
        state.onButton(.accent, down: false, now: 100)
        key(TextKeys.ofChar("e"), in: state, at: 100)
        #expect(text.text == "ěščůŘe")
        let (uk, _, ukrainian) = setup(tag: "uk")
        let g = TextKeys.ofChar("г")
        uk.state.onButton(.accent, down: true, now: 0)
        #expect(uk.state.touchDown(g, now: 0))
        uk.state.onButton(.accent, down: false, now: 10)
        uk.state.touchUp(g, now: 50)
        #expect(ukrainian.text == "ґ")
        let (es, _, spanish) = setup(tag: "es")
        key(TextKeys.symbols, in: es.state)
        for (char, now) in [(Character("?"), Int64(100)), ("!", 700)] {
            let code = TextKeys.ofChar(char)
            #expect(es.state.touchDown(code, now: now))
            es.state.tick(now: now + 400)
            es.state.touchUp(code, now: now + 401)
            press(.accept, in: es.state, at: now + 420)
        }
        #expect(spanish.text == "¿¡")
    }

    @Test func shiftTimesAndDigitModeDoNotLeakAcrossPages() {
        let (entry, _, text) = setup(tag: "en")
        let state = entry.state
        press(.shift, in: state, at: 0)
        press(.shift, in: state, at: 401)
        #expect(state.shift == .off)
        key(TextKeys.shift, in: state, at: 500)
        key(TextKeys.ofChar("a"), in: state, at: 600)
        key(TextKeys.ofChar("b"), in: state, at: 700)
        #expect(text.text == "Ab" && state.shift == .off)
        key(TextKeys.symbols, in: state, at: 800)
        press(.shift, in: state, at: 900)
        #expect(state.shift == .off)
        let (pin, _, digits) = setup(spec: .init(maxLength: 4, secret: true, digits: true))
        #expect(TextKeys.charOf(pin.state.grid.key(pin.state.focus).code) == "1")
        pin.state.insert("12a")
        press(.space, in: pin.state)
        press(.shift, in: pin.state)
        #expect(digits.text.isEmpty && pin.state.shift == .off)
        for char in "9072" { key(TextKeys.ofChar(char), in: pin.state) }
        pin.state.insert("1")
        #expect(digits.text == "9072")
    }

    @Test func revealClearsAndCanceledActionsDoNotTypeOrSubmit() {
        for close in [TextInputState.Button.done, .cancel] {
            let (entry, _, text) = setup("k", spec: .init(secret: true))
            let state = entry.state
            key(TextKeys.reveal, in: state)
            #expect(state.revealed)
            state.onButton(.accept, down: true, now: 100)
            state.onButton(.accept, down: false, canceled: true, now: 150)
            #expect(text.text == "k")
            press(close, in: state, at: 200)
            #expect(!state.isOpen && !state.revealed)
        }
    }

    @Test func clipboardIsCutWithoutBreakingASurrogatePair() {
        let (entry, _, text) = setup("ab", spec: .init(maxLength: 4))
        key(TextKeys.paste, in: entry.state)
        #expect(text.text == "ab")
        entry.clipboard = { "c😀\n" }
        key(TextKeys.paste, in: entry.state)
        #expect(text.text == "abc")
        let (long, _, overflow) = setup("abcd", spec: .init(maxLength: 2))
        key(TextKeys.ofChar("c"), in: long.state)
        #expect(overflow.text == "abcd")
    }

    @Test func replacingDeletingAndCollapsingASelectionMatchTheFieldEditor() {
        let (entry, field, buffer) = setup("abcd")
        field.select(from: 1, to: 3)
        key(TextKeys.ofChar("x"), in: entry.state)
        #expect(buffer.text == "axd")
        field.select(from: 3, to: 1)
        press(.back, in: entry.state)
        #expect(buffer.text == "a")
        let (another, otherField, _) = setup("abcd")
        otherField.select(from: 1, to: 3)
        press(.cursorRight, in: another.state)
        #expect(otherField.selection == 3..<3)
        otherField.select(from: 1, to: 3)
        press(.cursorLeft, in: another.state)
        #expect(otherField.selection == 1..<1)
    }

    @Test func theDpadReachesEveryKeyFromEveryKeyOnEveryPage() {
        let pages = TextLayouts.all.flatMap { layout in
            [false, true].flatMap { secret in
                [layout.letterRows(onLatin: false, secret: secret), layout.letterRows(onLatin: true, secret: secret), layout.symbolRows(secret: secret)]
            }
        } + [TextLayouts.digitRows(secret: false), TextLayouts.digitRows(secret: true)]
        struct Visit: Hashable { let position: KeyPos; let anchor: Double }
        for rows in pages {
            let grid = KeyGrid(rows: rows)
            let positions = rows.indices.flatMap { row in rows[row].indices.map { KeyPos(row: row, col: $0) } }
            let expected = Set(positions)
            for position in positions {
                let first = Visit(position: position, anchor: grid.land(position).anchorX)
                var seen: Set<Visit> = [first]
                var queue = [first]
                var head = 0
                while head < queue.count {
                    let current = queue[head]
                    head += 1
                    for direction in [KeyDirection.up, .down, .left, .right] {
                        guard let moved = grid.move(current.position, anchorX: current.anchor, direction) else { continue }
                        let visit = Visit(position: moved.pos, anchor: moved.anchorX)
                        if seen.insert(visit).inserted { queue.append(visit) }
                    }
                }
                #expect(Set(seen.map(\.position)) == expected)
            }
        }
    }

    @Test func backRepeatsAndOnlyClosesWhenPressedOnAnAlreadyEmptyField() {
        let (entry, _, buffer) = setup("abc")
        entry.state.onButton(.back, down: true, now: 0)
        #expect(buffer.text == "ab")
        entry.state.tick(now: 350)
        entry.state.tick(now: 450)
        #expect(buffer.text.isEmpty && entry.isOpen)
        entry.state.onButton(.back, down: false, now: 451)
        #expect(entry.isOpen)
        entry.state.onButton(.back, down: true, now: 500)
        entry.state.onButton(.back, down: false, now: 501)
        #expect(!entry.isOpen)
    }
}

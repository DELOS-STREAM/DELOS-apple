import DelosInput
import Foundation
import Observation

@MainActor protocol TextTarget: AnyObject {
    var text: String { get }
    var selection: Range<Int> { get }
    func commit(_ text: String)
    func delete(before: Int, after: Int)
    func select(_ index: Int)
}

@MainActor protocol TextInputHost: AnyObject {
    func done()
    func close()
    func paste()
    func haptic(_ cue: KeyHaptic)
}

struct TextFieldSpec: Sendable {
    var maxLength = Int.max
    var capitalizeWords = false
    var secret = false
    var digits = false
}

enum TextShift: Sendable { case off, auto, once, caps }
struct AccentStrip: Equatable, Sendable {
    let code: Int
    let choices: [String]
    var index: Int
}

/// Android `TextInputState.kt`: all times are supplied by the caller in uptime milliseconds.
@MainActor @Observable final class TextInputState {
    enum Button: Hashable { case accept, back, cancel, space, shift, cursorLeft, cursorRight, done, accent }
    private struct Held {
        let key: KeyDef
        let text: String?
        var stripAt: Int64?
        var repeatAt: Int64?
    }
    private struct Bound {
        let code: Int
        var repeatAt: Int64?
    }

    static let holdMs: Int64 = 400
    static let doublePressMs: Int64 = 400
    private(set) var isOpen = false
    private(set) var layout = TextLayouts.all[0]
    private(set) var field = TextFieldSpec()
    private(set) var symbols = false
    private(set) var latin = false
    private(set) var grid = KeyGrid(rows: [])
    var rows: [[KeyDef]] { grid.rows }
    var letters: TextLetters { (latin ? layout.latin : nil) ?? layout.letters }
    private(set) var focus = KeyPos(row: 0, col: 0)
    private(set) var input = KeyboardInputMode.controller
    private(set) var shift = TextShift.off
    private(set) var revealed = false
    private(set) var strip: AccentStrip?
    private(set) var holding = false
    private(set) var pressed: Set<Int> = []
    private(set) var popup: KeyPopup?
    private(set) var popupOn = false
    private(set) var nudgeCount = 0
    private(set) var nudgeDirection = KeyDirection.right
    private(set) var wakeAt: Int64?
    private var l2Key = false
    private var l2Axis = false
    var accentsHeld: Bool { l2Key || l2Axis }
    var hasAccents: Bool { onLetters && letters.hasL2 }
    private var onLetters: Bool { !field.digits && !symbols }

    @ObservationIgnored private weak var host: (any TextInputHost)?
    @ObservationIgnored private var target: (any TextTarget)?
    @ObservationIgnored private var anchorX = 0.0
    @ObservationIgnored private var held: Held?
    @ObservationIgnored private var bound: [Button: Bound] = [:]
    @ObservationIgnored private var armed: Button?
    @ObservationIgnored private var shiftAt: Int64?
    @ObservationIgnored private var pressStart: [Int: Int64] = [:]
    @ObservationIgnored private var releases: [Int: Int64] = [:]
    @ObservationIgnored private var popupOffAt: Int64?
    @ObservationIgnored private var dpad = DpadTracker()
    @ObservationIgnored private var analog = DirectionalRepeater()
    @ObservationIgnored private var stick: KeyDirection?
    @ObservationIgnored private var dpadKeys: Set<MenuInput.PadKey> = []

    init(host: any TextInputHost) { self.host = host }

    func open(layout: TextLayout, field: TextFieldSpec, target: any TextTarget) {
        close()
        self.layout = layout
        self.field = field
        self.target = target
        symbols = false
        latin = layout.latin != nil && field.secret
        shift = .off
        shiftAt = nil
        l2Key = false
        l2Axis = false
        input = .controller
        target.select(target.text.utf16.count)
        autoCapital(target)
        rebuild()
        land(KeyPos(row: field.digits ? 0 : 1, col: 0))
        isOpen = true
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        revealed = false
        strip = nil
        held = nil
        holding = false
        bound.removeAll()
        armed = nil
        pressStart.removeAll()
        releases.removeAll()
        pressed.removeAll()
        popupOn = false
        popupOffAt = nil
        dpad.reset()
        dpadKeys.removeAll()
        analog.reset()
        stick = nil
        target = nil
        wakeAt = nil
    }

    func label(_ key: KeyDef) -> (primary: String, secondary: String?) {
        if let char = TextKeys.charOf(key.code) {
            let second = letters.second(char).map(cased)
            if accentsHeld, let second { return (second, cased(char)) }
            return (cased(char), second)
        }
        let ownScript = layout.latin == nil ? "ABC" : "АБВ"
        switch key.code {
        case TextKeys.symbols: return (!symbols ? "?123" : latin ? "ABC" : ownScript, nil)
        case TextKeys.script: return (latin ? ownScript : "ABC", nil)
        default: return (key.legend, nil)
        }
    }

    private func cased(_ char: Character) -> String {
        let capital = char.uppercased()
        return shift != .off && capital.utf16.count == 1 ? capital : String(char)
    }

    @discardableResult func onButton(_ button: Button, down: Bool, canceled: Bool = false, now: Int64) -> Bool {
        guard isOpen else { return false }
        openDueStrip(now)
        if button == .accent { l2Key = down }
        else if down { buttonDown(button, now: now) }
        else { buttonUp(button, canceled: canceled, now: now) }
        schedule()
        return true
    }

    func padDirection(_ key: MenuInput.PadKey, down: Bool, now: Int64) {
        if down { dpadKeys.insert(key) } else { dpadKeys.remove(key) }
        let x = Double((dpadKeys.contains(.right) ? 1 : 0) - (dpadKeys.contains(.left) ? 1 : 0))
        let y = Double((dpadKeys.contains(.down) ? 1 : 0) - (dpadKeys.contains(.up) ? 1 : 0))
        if let direction = dpad.onHat(x: x, y: y, now: now) { move(direction) }
        schedule()
    }

    func onMotion(hatX: Double, hatY: Double, stickX: Double = 0, stickY: Double = 0, accent: Double, now: Int64) {
        guard isOpen else { return }
        openDueStrip(now)
        l2Axis = accent >= 0.5
        if let direction = dpad.onHat(x: hatX, y: hatY, now: now) { move(direction) }
        padStick(x: stickX, y: stickY, now: now)
    }

    func padStick(x: Double, y: Double, now: Int64) {
        stick = analogDirection(x: x, y: y)
        if let stick, analog.shouldMove(stick, now: now) { move(stick) }
        if stick == nil { analog.reset() }
        schedule()
    }

    private func buttonDown(_ button: Button, now: Int64) {
        input = .controller
        if strip != nil {
            if button == .accept { pick() }
            if button == .back || button == .cancel { strip = nil }
            return
        }
        switch button {
        case .accept: hold(grid.key(focus), now: now)
        case .back:
            if target?.text.isEmpty != false { arm(button, code: TextKeys.backspace, now: now) }
            else { bind(button, code: TextKeys.backspace, now: now) }
        case .cancel: armed = button
        case .space: if !field.digits { bind(button, code: TextKeys.space, now: now) }
        case .shift: if onLetters { bind(button, code: TextKeys.shift, now: now, repeats: false) }
        case .cursorLeft: bind(button, code: TextKeys.left, now: now)
        case .cursorRight: bind(button, code: TextKeys.right, now: now)
        case .done: arm(button, code: TextKeys.done, now: now)
        case .accent: break
        }
    }

    private func buttonUp(_ button: Button, canceled: Bool, now: Int64) {
        if button == .accept {
            if input == .controller { letGo(canceled: canceled, now: now) }
        } else if armed == button {
            armed = nil
            releasePress(button == .done ? TextKeys.done : TextKeys.backspace, now: now)
            if !canceled { leave(finished: button == .done) }
        } else if let binding = bound.removeValue(forKey: button) {
            releasePress(binding.code, now: now)
            host?.haptic(.release)
        }
    }

    private func arm(_ button: Button, code: Int, now: Int64) {
        armed = button
        showPress(code, now: now)
        host?.haptic(.press)
    }

    private func bind(_ button: Button, code: Int, now: Int64, repeats: Bool = true) {
        bound[button] = Bound(code: code, repeatAt: repeats ? now + PadRepeat.delay : nil)
        showPress(code, now: now)
        host?.haptic(.press)
        edit(code, now: now)
    }

    func move(_ direction: KeyDirection) {
        guard isOpen else { return }
        input = .controller
        if var strip {
            let index = strip.index + (direction == .left ? -1 : direction == .right ? 1 : 0)
            if index != strip.index, strip.choices.indices.contains(index) { strip.index = index; self.strip = strip }
            else { nudge(direction) }
            return
        }
        guard let next = grid.move(focus, anchorX: anchorX, direction) else { nudge(direction); return }
        focus = next.pos
        anchorX = next.anchorX
        held?.stripAt = nil
        held?.repeatAt = nil
        holding = false
        schedule()
    }

    private func nudge(_ direction: KeyDirection) { nudgeDirection = direction; nudgeCount += 1 }
    private func land(_ position: KeyPos) { let move = grid.land(position); focus = move.pos; anchorX = move.anchorX }

    @discardableResult func touchDown(_ code: Int, now: Int64) -> Bool {
        guard isOpen, let position = grid.find(code) else { return false }
        openDueStrip(now)
        strip = nil
        input = .touch
        hold(grid.key(position), now: now)
        schedule()
        return true
    }

    func touchUp(_ code: Int, canceled: Bool = false, now: Int64) {
        guard isOpen else { return }
        openDueStrip(now)
        if held?.key.code == code { letGo(canceled: canceled, now: now) }
        else { releasePress(code, now: now) }
        schedule()
    }

    func touchChoice(_ index: Int) {
        guard let strip, strip.choices.indices.contains(index) else { return }
        input = .touch
        self.strip?.index = index
        host?.haptic(.press)
        pick()
        schedule()
    }

    private func hold(_ key: KeyDef, now: Int64) {
        letGo(canceled: false, now: now)
        guard isOpen else { return }
        let legend = label(key).primary
        let character = TextKeys.charOf(key.code)
        let hasStrip = character.flatMap(letters.variants) != nil
        let repeats = key.code == TextKeys.backspace
        held = Held(key: key, text: character == nil ? nil : legend, stripAt: hasStrip ? now + Self.holdMs : nil,
                    repeatAt: repeats ? now + PadRepeat.delay : nil)
        holding = hasStrip
        if repeats { edit(key.code, now: now) }
        showPress(key.code, now: now)
        if key.hasPopup {
            popup = KeyPopup(code: key.code, text: legend)
            popupOn = true
            popupOffAt = nil
        }
        host?.haptic(.press)
    }

    private func letGo(canceled: Bool, now: Int64) {
        guard let held else { return }
        self.held = nil
        holding = false
        releasePress(held.key.code, now: now)
        if popupOn { popupOffAt = now + 75 }
        host?.haptic(.release)
        guard !canceled, held.key.code != TextKeys.backspace else { return }
        if let text = held.text { insert(text) } else { activate(held.key.code, now: now) }
    }

    private func openDueStrip(_ now: Int64) {
        guard let held, let at = held.stripAt, at <= now,
              let char = TextKeys.charOf(held.key.code), let variants = letters.variants(char) else { return }
        self.held = nil
        holding = false
        popupOn = false
        releasePress(held.key.code, now: now)
        strip = AccentStrip(code: held.key.code, choices: variants.map(cased), index: 1)
        host?.haptic(.latch)
    }

    private func pick() {
        guard let strip else { return }
        self.strip = nil
        insert(strip.choices[strip.index])
    }

    private func activate(_ code: Int, now: Int64) {
        switch code {
        case TextKeys.symbols: showPage(symbols: !symbols, latin: latin)
        case TextKeys.script: showPage(symbols: false, latin: !latin)
        case TextKeys.reveal: revealed.toggle()
        case TextKeys.paste: host?.paste()
        case TextKeys.done: leave(finished: true)
        default: edit(code, now: now)
        }
    }

    private func edit(_ code: Int, now: Int64) {
        switch code {
        case TextKeys.backspace: backspace()
        case TextKeys.space: insert(" ")
        case TextKeys.left: moveCursor(forward: false)
        case TextKeys.right: moveCursor(forward: true)
        case TextKeys.shift:
            switch shift {
            case .caps, .auto: shift = .off
            case .off: shift = .once
            case .once: shift = shiftAt.map { now - $0 < Self.doublePressMs } == true ? .caps : .off
            }
            shiftAt = shift == .once ? now : nil
        default: break
        }
    }

    private func leave(finished: Bool) { close(); if finished { host?.done() } else { host?.close() } }

    private func showPage(symbols: Bool, latin: Bool) {
        let code = grid.key(focus).code
        self.symbols = symbols
        self.latin = latin
        rebuild()
        let position = KeyPos(row: focus.row, col: min(focus.col, rows[focus.row].count - 1))
        if grid.key(position).code == code { focus = position } else { land(position) }
    }

    private func rebuild() {
        grid = KeyGrid(rows: field.digits ? TextLayouts.digitRows(secret: field.secret)
                       : symbols ? layout.symbolRows(secret: field.secret) : layout.letterRows(onLatin: latin, secret: field.secret),
                       gap: TextKeyboardMetrics.keyGap)
    }

    func insert(_ text: String) {
        guard let target else { return }
        let clean = String(String.UnicodeScalarView(text.unicodeScalars.filter { !(0...31).contains($0.value) && !(127...159).contains($0.value) }))
        if field.digits, clean.utf16.contains(where: { !(48...57).contains($0) }) { return }
        let room = max(0, field.maxLength - (target.text.utf16.count - target.selection.count))
        let units = clean.utf16
        let limit = TextUTF16.boundary(units, min(room, units.count))
        guard limit > 0 else { return }
        target.commit(String(decoding: units.prefix(limit), as: UTF16.self))
        if shift == .once { shift = .off }
        autoCapital(target)
    }

    func backspace() {
        guard let target else { return }
        if !target.selection.isEmpty { target.commit("") }
        else if target.selection.lowerBound > 0 { target.delete(before: 1, after: 0) }
        autoCapital(target)
    }

    func moveCursor(forward: Bool) {
        guard let target else { return }
        let range = target.selection
        let text = target.text.utf16
        let position = if !range.isEmpty { forward ? range.upperBound : range.lowerBound }
            else if forward { TextUTF16.next(text, range.upperBound) }
            else { TextUTF16.boundary(text, max(0, range.lowerBound - 1)) }
        target.select(position)
        autoCapital(target)
    }

    private func autoCapital(_ target: any TextTarget) {
        guard field.capitalizeWords, shift != .once, shift != .caps else { return }
        let cursor = target.selection.lowerBound
        let previous = cursor > 0 ? target.text.utf16.dropFirst(cursor - 1).first.flatMap(Unicode.Scalar.init) : nil
        shift = cursor == 0 || previous?.properties.isWhitespace == true ? .auto : .off
    }

    func tick(now: Int64) {
        guard isOpen else { return }
        openDueStrip(now)
        if let direction = dpad.repeat(now: now) { move(direction) }
        if let stick, analog.shouldMove(stick, now: now) { move(stick) }
        if let held, let due = held.repeatAt, due <= now {
            self.held?.repeatAt = now + PadRepeat.interval
            edit(held.key.code, now: now)
        }
        if strip == nil {
            for (button, binding) in bound where binding.repeatAt.map({ $0 <= now }) == true {
                bound[button]?.repeatAt = now + PadRepeat.interval
                edit(binding.code, now: now)
            }
        }
        for (code, due) in releases where due <= now { releases.removeValue(forKey: code); pressed.remove(code) }
        if let due = popupOffAt, due <= now { popupOn = false; popupOffAt = nil }
        schedule()
    }

    private func schedule() {
        guard isOpen else { return }
        var next = [held?.stripAt, held?.repeatAt, dpad.repeatAt, analog.repeatAt, popupOffAt].compactMap { $0 }.min()
        func consider(_ value: Int64) { next = min(next ?? value, value) }
        if strip == nil { for binding in bound.values { if let at = binding.repeatAt { consider(at) } } }
        for at in releases.values { consider(at) }
        wakeAt = next
    }

    private func showPress(_ code: Int, now: Int64) {
        releases.removeValue(forKey: code)
        pressStart[code] = now
        pressed.insert(code)
    }

    private func releasePress(_ code: Int, now: Int64) {
        guard let start = pressStart.removeValue(forKey: code) else { return }
        let until = start + Int64(Motion.pressHold)
        if until <= now { pressed.remove(code) } else { releases[code] = until }
    }
}

/// The Android editor offsets are UTF-16, with cursor movement and deletion by scalar, not grapheme.
enum TextUTF16 {
    static func boundary(_ text: String.UTF16View, _ index: Int) -> Int { splitsPair(text, index) ? index - 1 : index }
    static func next(_ text: String.UTF16View, _ index: Int) -> Int {
        guard index < text.count else { return text.count }
        return index + (splitsPair(text, index + 1) ? 2 : 1)
    }
    private static func splitsPair(_ text: String.UTF16View, _ index: Int) -> Bool {
        guard index > 0, let high = text.index(text.startIndex, offsetBy: index - 1, limitedBy: text.endIndex), high < text.endIndex else { return false }
        let low = text.index(after: high)
        return low < text.endIndex && (0xD800...0xDBFF).contains(text[high]) && (0xDC00...0xDFFF).contains(text[low])
    }
}

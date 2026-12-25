import DelosInput
import Foundation
import Observation

/// Stage-pixel geometry from Android `TextKeyboardLayer.kt:103-130`.
struct TextKeyboardMetrics {
    static let fieldHeight = 84.0
    static let fieldGap = 40.0
    // Android FullKeyboardInput.kt:396; Apple's full keyboard uses the wider focus clearance.
    static let keyGap = 6.0

    static func units(_ rows: [[KeyDef]]) -> Double {
        (rows.map { $0.reduce(0) { $0 + $1.weight } }.max() ?? 400) / 100
    }
    let keyHeight: Double
    let bodyWidth: Double
    let fieldWidth: Double
    let barHeight: Double

    init(width: Double, height: Double, compact: Bool, units: Double, rows: Int, hintBar: Double, maxKey: Double = KeyboardMetrics.maxKey) {
        let room = width - 2 * KeyboardMetrics.side
        let frame = KeyboardMetrics.topPad + Self.fieldHeight + Self.fieldGap + hintBar
            + Double(rows - 1) * Self.keyGap
        let proposed = compact ? (height * 0.78 - frame) / Double(rows) : width * KeyboardMetrics.widthPerKey
        keyHeight = min(maxKey, max(KeyboardMetrics.minKey, proposed))
        bodyWidth = min(units * 122 + (units - 1) * Self.keyGap, room)
        fieldWidth = max(bodyWidth, min(760, room))
        barHeight = frame + Double(rows) * keyHeight
    }
}

/// Where the text keyboard stands on iPhone Duo, in points of the window: closed over the whole width of the display, where it stays until the device
/// is open; open over the whole inner display, in the clamshell on the half below the fold, in the book in two halves clear of the fold. A pad of
/// [digits] is small enough for one thumb: it stays whole in the book.
struct DuoKeyboard: Equatable {
    /// The highest key: a finger's, as on iOS's own keyboard.
    static let maxKey = 80.0
    /// Under the keys where no hint bar stands.
    static let foot = 40.0

    let area: CGRect
    /// Where the field stands over the keys: never across the fold.
    let field: CGRect
    /// The book: how far the left half reaches and where the right one starts, stage pixels from the keyboard's margin; with the whole width between
    /// the margins.
    var split: Split?

    struct Split: Equatable { var left: Double, right: Double, total: Double }

    init(_ duo: Duo, digits: Bool = false) {
        switch duo.pose {
        case .book where digits: (area, field) = (duo.layer, duo.layer)
        case .closed, .open: (area, field) = (duo.main, duo.main)
        case .clamshell: (area, field) = (duo.lower ?? duo.main, duo.lower ?? duo.main)
        case .tall, .tent: (area, field) = (duo.window, duo.window)
        case .book:
            area = CGRect(x: 0, y: 0, width: duo.window.width, height: duo.main.height)
            field = duo.layer
            let fold = duo.fold ?? CGRect(x: duo.layer.minX, y: 0, width: 0, height: 0), side = KeyboardMetrics.side
            split = Split(left: fold.minX / duo.unit - 2 * side, right: fold.maxX / duo.unit, total: duo.window.width / duo.unit - 2 * side)
        }
    }
}

extension TextKeyboardMetrics {
    /// A key as drawn: a wide one across the middle (the space bar) is drawn twice in the split keyboard, once for each thumb.
    struct Place: Equatable, Identifiable {
        var col: Int, start: Double, end: Double, second = false
        var id: Int { second ? -1 - col : col }
        var center: Double { (start + end) / 2 }
    }

    /// The two halves' width together: no key of the left one reaches the fold.
    static func splitBody(_ body: Double, _ split: DuoKeyboard.Split, units: Double) -> Double {
        let half = min(split.left, split.total - split.right)
        // A key belongs to the half its middle is in, so it may reach half its width further
        return min(body, 2 * half * units / (units + 1.5))
    }

    /// Where the keys at [spans] of a row [body] wide stand; in the split keyboard the right half moves to the trailing edge.
    static func places(_ spans: [KeySpan], body: Double, split: DuoKeyboard.Split?, units: Double) -> [Place] {
        guard let split else { return spans.enumerated().map { Place(col: $0.offset, start: $0.element.start, end: $0.element.end) } }
        let middle = body / 2, move = split.total - body, wide = 2 * body / units
        return spans.enumerated().flatMap { col, span -> [Place] in
            if span.start < middle, span.end > middle, span.end - span.start > wide {
                return [Place(col: col, start: span.start, end: middle), Place(col: col, start: middle + move, end: span.end + move, second: true)]
            }
            let shift = span.center < middle ? 0 : move
            return [Place(col: col, start: span.start + shift, end: span.end + shift)]
        }
    }
}

/// Text, action and original frame of a field (`TextEntry.kt:15`).
@MainActor final class TextEntrySession {
    let target: any TextTarget
    let icon: String
    let label: String
    let title: String?
    let spec: TextFieldSpec
    let from: CGRect
    let onDone: () -> Void

    init(target: any TextTarget, icon: String, label: String, title: String? = nil,
         spec: TextFieldSpec, from: CGRect, onDone: @escaping () -> Void) {
        self.target = target
        self.icon = icon
        self.label = label
        self.title = title
        self.spec = spec
        self.from = from
        self.onDone = onDone
    }
}

/// Routes the shell's fields between its keyboard and the platform's (`TextEntry.kt:38`).
@MainActor @Observable final class TextEntry: TextInputHost {
    @ObservationIgnored private(set) lazy var state = TextInputState(host: self)
    var available = false
    var onlyKeyboard = false
    var systemKeyboard: () -> Bool = { false }
    private(set) var session: TextEntrySession?
    var fieldHidden = false
    private(set) var sourceGone = false
    var clipboard: () -> String? = { nil }
    var onHaptic: (KeyHaptic) -> Void = { _ in }
    var isOpen: Bool { state.isOpen }

    func canOpen(_ input: InputKind, languageTag: String, fromRemote: Bool = false) -> Bool {
        guard available else { return false }
        switch input {
        case .controller: return !fromRemote && (onlyKeyboard || (!systemKeyboard() && layout(languageTag) != nil))
        case .touch: return onlyKeyboard
        case .keyboard, .pointer: return false
        }
    }

    private func layout(_ tag: String) -> TextLayout? { TextLayouts.forTag(tag) ?? (onlyKeyboard ? TextLayouts.all[0] : nil) }

    func open(_ session: TextEntrySession, languageTag: String) {
        guard let layout = layout(languageTag) else { return }
        self.session = session
        sourceGone = false
        fieldHidden = true
        state.open(layout: layout, field: session.spec, target: session.target)
    }

    func hides(_ target: any TextTarget) -> Bool { fieldHidden && session?.target === target }

    func fieldGone(_ target: any TextTarget) {
        guard session?.target === target else { return }
        sourceGone = true
        state.close()
    }

    func cancel() { state.close() }
    func finish() {
        guard state.isOpen else { return }
        state.close()
        done()
    }
    func ended() {
        guard !state.isOpen else { return }
        session = nil
        fieldHidden = false
        sourceGone = false
    }
    func done() { session?.onDone() }
    func close() {}
    func paste() { if let text = clipboard() { state.insert(text) } }
    func haptic(_ cue: KeyHaptic) { onHaptic(cue) }
}

/// A field's text for the shell keyboard, like Compose's `FieldTarget`; the selection stays in UTF-16 units. It holds the text itself:
/// a `Binding` read while another view draws gives the value of the moment it was captured, so the flying field stayed empty.
@MainActor @Observable final class FieldTarget: TextTarget {
    private let write: (String) -> Void
    private(set) var text: String
    private(set) var selection: Range<Int> = 0..<0

    init(text: String, write: @escaping (String) -> Void) {
        self.text = text
        self.write = write
    }

    /// The field's text changed; one that did not come from the keyboard (a clamp, a clear) replaces it.
    func sync(_ now: String) {
        guard now != text else { return }
        text = now
        select(from: selection.lowerBound, to: selection.upperBound)
    }

    func commit(_ replacement: String) { replace(selection, with: replacement) }

    func delete(before: Int, after: Int) {
        let units = text.utf16
        var start = selection.lowerBound, end = selection.upperBound
        for _ in 0..<before { start = TextUTF16.boundary(units, max(0, start - 1)) }
        for _ in 0..<after { end = TextUTF16.next(units, end) }
        replace(start..<end, with: "")
    }

    func select(_ index: Int) { select(from: index, to: index) }

    func select(from first: Int, to last: Int) {
        let units = text.utf16
        let count = units.count
        let start = TextUTF16.boundary(units, min(max(0, min(first, last)), count))
        let end = TextUTF16.boundary(units, min(max(0, max(first, last)), count))
        selection = start..<end
    }

    private func replace(_ range: Range<Int>, with replacement: String) {
        var units = Array(text.utf16)
        units.replaceSubrange(range, with: replacement.utf16)
        text = String(decoding: units, as: UTF16.self)
        write(text)
        select(range.lowerBound + replacement.utf16.count)
    }
}

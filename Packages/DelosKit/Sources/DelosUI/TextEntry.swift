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

    init(width: Double, height: Double, compact: Bool, units: Double, rows: Int, hintBar: Double) {
        let room = width - 2 * KeyboardMetrics.side
        let frame = KeyboardMetrics.topPad + Self.fieldHeight + Self.fieldGap + hintBar
            + Double(rows - 1) * Self.keyGap
        let proposed = compact ? (height * 0.78 - frame) / Double(rows) : width * KeyboardMetrics.widthPerKey
        keyHeight = min(KeyboardMetrics.maxKey, max(KeyboardMetrics.minKey, proposed))
        bodyWidth = min(units * 122 + (units - 1) * Self.keyGap, room)
        fieldWidth = max(bodyWidth, min(760, room))
        barHeight = frame + Double(rows) * keyHeight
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

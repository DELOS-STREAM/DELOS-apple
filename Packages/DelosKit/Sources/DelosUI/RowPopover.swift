import DelosMercury
import DelosInput
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The card of a popover: Liquid Glass in the card's rounded body, its caret in the glass's blur and tint (``CaretCardGlass``; the
/// stream menu's material: the glass panel role), a pale sheen from the top and a 1 px rim; no drop shadow (G1).
/// The stream menu's popover and the popovers of the settings rows share it. [blurred]: a card over the rows of a list also blurs
/// what is behind it where the glass does not (before iOS 26, a material), and dims it a little so its values keep their contrast.
struct PopoverGlass<S: CaretCard>: View {
    let shape: S
    var blurred = false
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        ZStack {
            if blurred {
                if #available(iOS 26, tvOS 26, macOS 26, *) {
                    shape.fill(colors.bg2.opacity(0.35).color)
                } else {
                    if !LightLook.on { shape.fill(.regularMaterial) }
                    shape.fill(colors.bg2.opacity(0.35).color)
                }
            }
            CaretCardGlass(shape: shape, tint: colors.surface3)
        }
        .overlay {
            // Filled, not cut to the outline: a cut is a pass of its own at every frame
            shape.fill(LinearGradient(stops: [
                .init(color: colors.accent2.opacity(0.14).color, location: 0),
                .init(color: .white.opacity(0), location: 0.52),
            ], startPoint: .top, endPoint: .bottom))
            .allowsHitTesting(false)
        }
        .overlay { shape.stroke(.white.opacity(0.11), lineWidth: stage.px(1)) }
    }
}

/// The card of a settings row's popover and its caret as ONE outline: the shared ``CardCaret`` on the card's left edge, pointing left
/// at [caretY] (from the top), or, [flipped], on the right edge pointing right; or only its rounded body or its caret ([part]). The
/// shape's rect holds the caret in its first (flipped: last) ``CardCaret/depth`` stage pixels.
struct RowCardShape: CaretCard {
    var caretY: CGFloat
    var flipped = false
    /// iPhone Duo: the caret on the top or bottom edge (or none), centered at ``caretY`` from the card's left.
    var vertical: CaretSide? = nil
    /// Points per stage pixel.
    let unit: CGFloat

    var animatableData: CGFloat {
        get { caretY }
        set { caretY = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let d = CardCaret.depth * unit
        if let vertical {
            let card = CGRect(x: 0, y: vertical == .top ? d : 0, width: rect.width, height: max(rect.height - (vertical == .none ? 0 : d), 0))
            return CardCaret.outline(card: card, radius: StreamMenuLayout.popoverRadius * unit, side: vertical, center: caretY, unit: unit)
        }
        let card = CGRect(x: flipped ? 0 : d, y: 0, width: max(rect.width - d, 0), height: rect.height)
        return CardCaret.outline(card: card, radius: StreamMenuLayout.popoverRadius * unit, side: flipped ? .right : .left, center: caretY, unit: unit)
    }
}

/// The step of the slider popover and what it applies: the value lives here while the popover is open so that a held ◀ ▶
/// reads the value it has just set (the row is rebuilt a moment later).
@MainActor
@Observable
final class SliderPopupModel {
    private(set) var value: Int
    let spec: SliderSpec
    @ObservationIgnored private let onSet: (Int) -> Void
    /// A drag applies each value at once instead of on release: the game background's blur and opacity, whose effect the
    /// player watches behind the popover while dragging.
    @ObservationIgnored private let live: Bool
    @ObservationIgnored private var pending = false

    init(spec: SliderSpec, live: Bool = false, onSet: @escaping (Int) -> Void) {
        self.spec = spec
        value = spec.value
        self.live = live
        self.onSet = onSet
    }

    /// The row's value changed from outside (a key or the controller): follow it.
    func follow(_ external: Int) {
        if external != value { value = external }
    }

    /// Sets [raw] snapped to the grid and clamped; false when nothing changed.
    @discardableResult
    func apply(_ raw: Int, deferred: Bool = false) -> Bool {
        let next = spec.snap(raw)
        guard next != value else { return false }
        value = next
        if deferred && !live { pending = true } else { pending = false; onSet(next) }
        return true
    }

    /// The track previews locally; persist only the final value when the finger lifts.
    func commit() {
        guard pending else { return }
        pending = false
        onSet(value)
    }

    @discardableResult
    func step(_ steps: Int) -> Bool { apply(spec.stepped(from: value, by: steps)) }
}

/// Something a row offers besides its values (`RowAction` of RowPicker.kt).
struct RowAction {
    let icon: String
    let label: String
    let run: @MainActor () -> Void
}

/// Another place of a row's value: [run] gives it the value, [detail] is what it holds now. Without [run] it has the value ([done]) or cannot take it.
struct RowPlace {
    let label: String
    var detail: String?
    var done = false
    var run: (@MainActor () -> Void)?
}

/// What a row's popup adds to its values: under [title] the other [places] with what they hold, [all] of them at once first.
struct RowMore {
    let title: String
    let all: RowAction?
    let places: [RowPlace]

    var count: Int { 1 + (all == nil ? 0 : 1) + places.count }
}

/// The popover of a settings row on its second touch (issue #92): the stream menu's card with its caret, vertically centered on
/// the tapped row and kept inside the stage, its caret pointing into that row as if the card grew out of it (``RowPopoverLayout``).
/// An options list for a choice (the current value checked), or the slider popover: ◀ ▶ (hold to repeat), the slider and the
/// value to tap and type. A tap beside the card closes it; the controller's B does too (the screen's capture).
struct RowPopover: View {
    let row: SettingRow
    let kind: RowPopupKind
    /// The options list's focus (up and down, A picks).
    let focus: FocusModel
    /// The row's frame in this layer's space, points.
    let anchor: CGRect
    let slider: SliderPopupModel?
    var list: RowList?
    let onPick: (Int) -> Void
    /// "Reset to profile value" as the options list's last item (a custom app setting); nil: none.
    var onReset: (@MainActor () -> Void)?
    /// What the row offers besides its values; [onAdjust] opens a slider's value from there.
    var more: RowMore?
    var onAdjust: @MainActor () -> Void = {}
    let onClose: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion
    @Environment(\.duo) private var window
    @Environment(\.streamDuo) private var stream
    /// iPhone Duo: the side of the control it was opened on.
    @State private var hung: CaretSide?
    @State private var appeared = false
    /// The keyboard's top edge in screen points while it is up, and this layer's frame there: the card stays above it.
    @State private var keyboardTop: CGFloat?
    @State private var layerFrame = CGRect.zero

    static func optionID(_ index: Int) -> String { "option-\(index)" }
    static let resetID = "option-reset", adjustID = "option-adjust", allID = "option-all"
    static func placeID(_ index: Int) -> String { "place-\(index)" }

    /// The values the list shows and the current one: a choice's, or a switch's own two with [more].
    private var values: (options: [String], selected: Int?) {
        switch row.value {
        case .choice(_, let options, let selected): (options, selected)
        case .toggle(let on): ([L("common_on"), L("common_off")], on ? 0 : 1)
        default: ([], nil)
        }
    }
    private var adjusts: Bool { more != nil && row.value.isSlider }

    var body: some View {
        GeometryReader { proxy in
            let unit = stage.scale
            let usable = keyboardTop.map { min(proxy.size.height, max($0 - layerFrame.minY, 0)) } ?? proxy.size.height
            let size = CGSize(width: proxy.size.width / unit, height: usable / unit)
            let rowRect = CGRect(x: anchor.minX / unit, y: anchor.minY / unit, width: anchor.width / unit, height: anchor.height / unit)
            // In the content area: clear of the status bar and the hint bar by the rule's gap (RowPicker.kt · PickerSheet)
            let area = ContextMenuLayout.area(stage)
            // With the keyboard up the usable height already ends at the keyboard: the card may use the room up to the safe area
            // (over the status bar) and down to the keyboard, each with the side margin, instead of also reserving the hint bar
            // it covers (inventory G-02: the card was cut to 158 px and its track hung outside it)
            let typing = keyboardTop != nil
            let top = typing ? stage.safe.top + RowPopoverLayout.sideMargin : area.top
            let bottom = typing ? RowPopoverLayout.sideMargin : area.bottom
            let side = RowPopoverLayout.sideMargin + max(stage.safe.leading, stage.safe.trailing)
            let room = size.height - top - bottom
            // The value's field and no more, where the number pad leaves no other room (iPhone Duo's clamshell)
            let brief = window != nil && kind == .slider && RowPopoverLayout.fieldAlone(typing: typing, room: room)
            let layout = layout(row: rowRect, size: size, top: top, bottom: bottom, side: side, field: brief ? room : nil)
            let place = layout.placement
            let caret = stage.px(RowPopoverLayout.caretHeight)
            let vertical = place.vertical
            let shape = RowCardShape(caretY: stage.px(vertical == nil ? place.caretY : place.caretX), flipped: place.flipped, vertical: vertical, unit: stage.px(1))
            let tip = switch vertical {
            case .top: UnitPoint(x: place.caretX / place.card.width, y: 0)
            case .bottom: UnitPoint(x: place.caretX / place.card.width, y: 1)
            case nil: UnitPoint(x: place.flipped ? 1 : 0, y: place.caretY / place.card.height)
            default: UnitPoint.center
            }
            let caretEdge: Edge.Set = switch vertical {
            case .top: .top
            case .bottom: .bottom
            case nil: place.flipped ? .trailing : .leading
            default: []
            }
            let upright = vertical == .top || vertical == .bottom
            ZStack(alignment: .topLeading) {
                Color.clear.onAppear { hung = vertical }
                Color.black.opacity(0.25)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                    .duoBleed()
                ZStack(alignment: .topLeading) {
                    PopoverGlass(shape: shape, blurred: true)
                    content(listHeight: layout.list, field: brief ? RowPopoverLayout.fieldPad(room: room) : nil)
                        .padding(caretEdge, caret)
                }
                .frame(width: stage.px(place.card.width) + (vertical == nil ? caret : 0), height: stage.px(place.card.height) + (upright ? caret : 0), alignment: .topLeading)
                .contentShape(shape)
                // A tap on the card (between its parts) stays on it; a tap beside it reaches the scrim and closes it
                .onTapGesture {}
                .scaleEffect(appeared || reducedMotion ? 1 : 0.86, anchor: tip)
                .opacity(appeared ? 1 : 0)
                .animation(Motion.spring(Motion.popIn), value: appeared)
                // Over a stream its row is in another place only once the page stands in the new pose
                .modifier(DuoReturns(to: stream?.duo.pose))
                .offset(x: stage.px(place.card.minX) - (place.flipped || vertical != nil ? 0 : caret), y: stage.px(place.card.minY) - (vertical == .top ? caret : 0))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(.easeOut(duration: 0.25), value: keyboardTop)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { layerFrame = $0 }
        .onAppear { appeared = true }
        .onChange(of: row.value) { _, now in if let spec = SliderSpec(now) { slider?.follow(spec.value) } }
        .transition(.opacity)
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
                  let screen = note.object as? UIScreen else { return }
            // The notification comes from the screen the keyboard is on (on iPhone Duo the outer or the inner display)
            keyboardTop = frame.minY < screen.bounds.height ? frame.minY : nil
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardTop = nil }
        #endif
    }

    /// [field]: the room for the slider's field alone.
    private func layout(row rowRect: CGRect, size: CGSize, top: Double, bottom: Double, side: Double, field: Double?) -> (placement: RowPopoverPlacement, list: Double) {
        switch kind {
        case .options:
            let count: Int
            count = values.options.count + (onReset == nil ? 0 : 1) + (adjusts ? 1 : 0) + (more?.count ?? 0)
            if stage.duo != nil {
                let place = duo(row: rowRect, height: RowPopoverLayout.chrome + RowPopoverLayout.listHeight(count: count), size: size, top: top, bottom: bottom)
                return (place, place.card.height - RowPopoverLayout.chrome)
            }
            return RowPopoverLayout.options(row: rowRect, count: count, stage: size, top: top, bottom: bottom, side: side,
                                            width: more == nil ? RowPopoverLayout.optionsWidth : RowPopoverLayout.listWidth)
        case .list:
            let count = list?.most ?? 0
            if stage.duo != nil {
                let place = duo(row: rowRect, height: RowPopoverLayout.chrome + RowPopoverLayout.listHeight(count: count), size: size, top: top, bottom: bottom)
                return (place, place.card.height - RowPopoverLayout.chrome)
            }
            return RowPopoverLayout.options(row: rowRect, count: count, stage: size, top: top, bottom: bottom, side: side, width: RowPopoverLayout.listWidth)
        case .slider:
            let height = field.map { RowPopoverLayout.fieldHeight + 2 * RowPopoverLayout.fieldPad(room: $0) } ?? RowPopoverLayout.sliderHeight
            var place = stage.duo != nil ? duo(row: rowRect, height: height, size: size, top: top, bottom: bottom)
                : RowPopoverLayout.slider(row: rowRect, height: height, stage: size, top: top, bottom: bottom, side: side)
            // The number pad covers the row it would point at, and its rounded top reaches higher than the system says: right under the fold, whose
            // own room is air enough
            if field != nil { (place.vertical, place.card.origin.y) = (CaretSide.none, stage.safe.top) }
            return (place, 0)
        }
    }

    private func duo(row: CGRect, height: Double, size: CGSize, top: Double, bottom: Double) -> RowPopoverPlacement {
        let edges = SettingsHeaderLayout.edges(stage)
        return RowPopoverLayout.duo(row: row, height: height, left: edges.left - RowPopoverLayout.duoReach, right: stage.width - edges.right + RowPopoverLayout.duoReach,
                                    top: top, bottom: size.height - bottom, reset: self.row.customLine != nil, hung: hung)
    }

    @ViewBuilder private func content(listHeight: Double, field: Double?) -> some View {
        switch kind {
        case .options:
            OptionsList(
                title: row.label, options: values.options, selected: values.selected, focus: focus, listHeight: listHeight, onPick: onPick,
                onReset: onReset, onAdjust: adjusts ? onAdjust : nil, more: more, onClose: onClose)
        case .list:
            if let list { LiveList(title: row.label, list: list, focus: focus, listHeight: listHeight, onClose: onClose) }
        case .slider:
            if let slider { SliderPopupContent(title: row.label, model: slider, fieldPad: field, onClose: onClose) }
        }
    }
}

/// The options of a choice row (touch; Android issue #92): the title, and the values in a list that scrolls when it is longer than
/// the room, the current one checked and focused. A tap picks a value; with a controller up and down move, A picks.
private struct OptionsList: View {
    let title: String
    let options: [String]
    let selected: Int?
    let focus: FocusModel
    let listHeight: Double
    let onPick: (Int) -> Void
    let onReset: (@MainActor () -> Void)?
    var onAdjust: (@MainActor () -> Void)?
    var more: RowMore?
    let onClose: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    private typealias L = RowPopoverLayout

    var body: some View {
        VStack(alignment: .leading, spacing: stage.px(L.gap)) {
            Text(title)
                .font(DelosFonts.figtree(stage.tpx(21), .semibold))
                .foregroundStyle(colors.text3.color)
                .lineLimit(1)
                // Android RowPicker.kt:259 (`CardTitle`): 36 from the card's sides
                .padding(.horizontal, stage.px(36))
                .frame(height: stage.px(L.title), alignment: .top)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: stage.px(L.optionGap)) {
                        ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                            FocusItem(id: RowPopover.optionID(index), model: focus, action: { onPick(index) }) { focused in
                                optionView(option, current: index == selected, focused: focused)
                            }
                            .id(RowPopover.optionID(index))
                        }
                        if let onReset {
                            FocusItem(id: RowPopover.resetID, model: focus, action: onReset) { focused in
                                optionView(DelosUI.L("settings_game_reset_menu"), icon: Symbols.reset, current: false, focused: focused)
                            }
                            .id(RowPopover.resetID)
                        }
                        if let onAdjust {
                            FocusItem(id: RowPopover.adjustID, model: focus, action: onAdjust) { focused in
                                optionView(DelosUI.L("shell_hint_adjust"), icon: Symbols.tune, current: false, focused: focused)
                            }
                            .id(RowPopover.adjustID)
                        }
                        if let more { places(more) }
                    }
                    // The focused option's ring keeps FocusSpacing.air from the card's sides (RowPicker.kt:278, L13)
                    .padding(.horizontal, stage.px(L.listSide))
                    .padding(.vertical, stage.px(L.listRoom))
                    // The menu's options dissolve in its faded edges as one (``EdgeDissolve``)
                    .edgeDissolveItem(room: EdgeDissolve.focusRoom)
                    .focusDrivenScroll()
                }
                .focusable(false)
                // A long list fades where options go on behind its edges, like a context menu's
                .scrollEdgeFade(.vertical, .menu)
                .frame(height: stage.px(listHeight))
                .onAppear { if let selected { proxy.scrollTo(RowPopover.optionID(selected)) } }
                .onChange(of: focus.focused) { _, now in if let now, !focus.pointerMoved { proxy.scrollTo(now) } }
            }
        }
        .padding(.vertical, stage.px(L.pad))
        .padding(.top, stage.px(L.gap))
    }

    /// The other places under their heading. Those that take nothing stay reachable: a long list scrolls only with the focus.
    @ViewBuilder private func places(_ more: RowMore) -> some View {
        MarqueeLabel(text: more.title, active: true)
            .font(DelosFonts.figtree(stage.tpx(21), .semibold))
            .foregroundStyle(colors.text3.color)
            .padding(.leading, stage.px(24))
            .padding(.trailing, stage.px(22))
            .padding(.bottom, stage.px(8))
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: stage.px(L.option), alignment: .bottomLeading)
        if let all = more.all {
            FocusItem(id: RowPopover.allID, model: focus, action: { onClose(); all.run() }) { focused in
                optionView(all.label, icon: all.icon, current: false, focused: focused)
            }
            .id(RowPopover.allID)
        }
        ForEach(more.places.indices, id: \.self) { index in
            let place = more.places[index]
            FocusItem(id: RowPopover.placeID(index), model: focus, clickCue: place.run == nil ? nil : .select, action: { if let run = place.run { onClose(); run() } }) { focused in
                optionView(place.label, detail: place.detail, current: place.done, focused: focused).opacity(place.run == nil && !place.done ? 0.45 : 1)
            }
            .id(RowPopover.placeID(index))
        }
    }

    /// An option (`.menu-item` of the prototype): the focused one on a tint of the main color with a 3 px ring, the current one
    /// with a check; [icon] leads an item that is an action (the reset).
    private func optionView(_ label: String, icon: String? = nil, detail: String? = nil, current: Bool, focused: Bool) -> some View {
        HStack(spacing: stage.px(18)) {
            if let icon { SymbolView(symbol: icon, size: 30, color: focused ? colors.accentText : colors.text2) }
            // Scrolls while focused when it does not fit (RowPicker.kt:299-302)
            MarqueeLabel(text: label, active: focused)
                .font(DelosFonts.figtree(stage.tpx(25), .semibold))
                .foregroundStyle(colors.text.color)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let detail {
                Text(detail).font(DelosFonts.figtree(stage.tpx(25))).foregroundStyle(colors.text2.color).lineLimit(1).fixedSize()
            }
            if current {
                SymbolView(symbol: Symbols.check, size: 30, color: focused ? colors.accentText : colors.text2)
            }
        }
        .padding(.leading, stage.px(24))
        .padding(.trailing, stage.px(22))
        .frame(height: stage.px(L.option))
        .contentShape(Rectangle())
        .background {
            RoundedRectangle(cornerRadius: stage.px(28))
                .fill(colors.accent.opacity(0.17).color)
                .opacity(focused ? 1 : 0)
                .overlay { FocusBorder(corner: stage.px(28), band: 3, drops: Mercury.option, shown: focused) }
        }
    }
}

/// The slider popover's parts, sized for a finger: the arrows, the value's field and the slider's track are ``RowPopoverLayout/touch``
/// high (44 points at the least), the card about twice a compact card wide.
private struct SliderPopupContent: View {
    let title: String
    let model: SliderPopupModel
    /// The field alone, this far from the card's edges.
    var fieldPad: Double?
    let onClose: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(Layers.self) private var layers: Layers?

    private typealias L = RowPopoverLayout

    var body: some View {
        VStack(alignment: .leading, spacing: stage.px(L.sliderGap)) {
            if fieldPad == nil {
                Text(title)
                    .font(DelosFonts.figtree(stage.tpx(24), .semibold))
                    .foregroundStyle(colors.text3.color)
                    .lineLimit(1)
                    .frame(height: stage.px(L.sliderTitle), alignment: .center)
            }
            ValueField(model: model)
                .frame(height: stage.px(L.fieldHeight))
            if fieldPad == nil {
                HStack(spacing: stage.px(L.controlGap)) {
                    HoldStepButton(model: model, direction: -1)
                    SliderTrackView(model: model)
                    HoldStepButton(model: model, direction: 1)
                }
                .frame(height: stage.px(L.touch))
            }
        }
        .padding(.vertical, stage.px(fieldPad ?? L.sliderPad))
        .padding(.horizontal, stage.px(L.sliderPad))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDisappear { model.commit() }
        .sliderHold(true)
    }
}

/// The value as a large field: the number and its unit; a tap on it opens the system keyboard to type a value, which is validated,
/// snapped to the grid and clamped when the field is left (the check button, Return, a tap elsewhere).
private struct ValueField: View {
    let model: SliderPopupModel
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(Navigator.self) private var navigator
    @Environment(Layers.self) private var layers: Layers?
    @State private var editing = false
    @State private var text = ""
    @State private var invalid = false
    @FocusState private var typing: Bool
    /// The keyboard focus ``begin()`` hands the field once it is in the hierarchy (the next turn of the main actor).
    @State private var focusing: Task<Void, Never>?

    private typealias L = RowPopoverLayout

    var body: some View {
        let spec = model.spec
        HStack(spacing: stage.px(L.controlGap)) {
            ZStack {
                RoundedRectangle(cornerRadius: stage.px(28)).fill(colors.surface2.color)
                RoundedRectangle(cornerRadius: stage.px(28))
                    .strokeBorder(invalid ? colors.accent3.color : editing ? colors.accent.color : colors.line.color, lineWidth: stage.px(editing || invalid ? 3 : 1))
                HStack(spacing: stage.px(12)) {
                    if editing {
                        field(spec)
                    } else {
                        Text(spec.numberText(model.value))
                            .font(DelosFonts.figtree(stage.tpx(L.numberSize), .semibold))
                            .monospacedDigit()
                            .foregroundStyle(colors.text.color)
                    }
                    Text(spec.unit.trimmingCharacters(in: .whitespaces))
                        .font(DelosFonts.figtree(stage.tpx(L.unitSize)))
                        .foregroundStyle(colors.text2.color)
                }
                .padding(.horizontal, stage.px(24))
            }
            .contentShape(Rectangle())
            .onTapGesture { if !editing { begin() } }
            // The field while it is typed in stays reachable; otherwise it is one button that reads the value
            .accessibilityElement(children: editing ? .contain : .ignore)
            .accessibilityLabel(tr("row_slider_enter_value"))
            .accessibilityValue(editing ? "" : spec.label(model.value))
            .accessibilityAddTraits(editing ? [] : .isButton)
            if editing {
                Button(action: commit) {
                    SymbolView(symbol: Symbols.check, size: 40, color: colors.onFill)
                        .frame(width: stage.px(L.touch), height: stage.px(L.touch))
                        .background(Circle().fill(colors.fill.color))
                }
                .pressButton()
                .accessibilityLabel(tr("row_slider_enter_value"))
            }
        }
        #if DEBUG
        // -DelosDemoEditValue YES: the field starts typing as the popover opens (layout screenshots with the number pad)
        .task { if DemoHarness.on, UserDefaults.standard.bool(forKey: "DelosDemoEditValue") { try? await Task.sleep(for: .seconds(1)); begin() } }
        #endif
        .onChange(of: typing) { _, now in if !now, editing { commit() } }
        // B or Escape while typing leaves the field without applying what was typed
        .onChange(of: navigator.isEditingText) { _, now in if !now, editing { stopFocusing(); editing = false; typing = false } }
        .onDisappear {
            stopFocusing()
            if editing { navigator.textEditing(false) }
        }
    }

    private func field(_ spec: SliderSpec) -> some View {
        TextField("", text: $text)
            .font(DelosFonts.figtree(stage.tpx(L.numberSize), .semibold))
            .foregroundStyle(colors.text.color)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .focused($typing)
            .submitLabel(.done)
            .onSubmit(commit)
            #if os(iOS)
            .keyboardType(spec.divisor > 1 ? .decimalPad : .numberPad)
            #endif
            .onChange(of: text) { _, now in
                invalid = false
                if !SliderSpec.typable(now) { text = now.filter { $0.isASCII && $0.isNumber || $0 == "." || $0 == "," } }
            }
            .fixedSize(horizontal: false, vertical: true)
    }

    private func begin() {
        text = model.spec.numberText(model.value)
        invalid = false
        editing = true
        navigator.textEditing(true)
        layers?.feedback?.play(.open)
        focusing?.cancel()
        focusing = Task { @MainActor in
            guard !Task.isCancelled else { return }
            typing = true
        }
    }

    private func stopFocusing() {
        focusing?.cancel()
        focusing = nil
    }

    /// The typed number applies (validated, snapped, clamped); text that is no number is thrown away with the error cue.
    private func commit() {
        guard editing else { return }
        stopFocusing()
        editing = false
        typing = false
        navigator.textEditing(false)
        if let value = model.spec.parse(text) {
            if model.apply(value) { layers?.feedback?.play(.select) }
        } else {
            layers?.feedback?.play(.error)
        }
    }
}

/// ◀ or ▶ of the slider popover: a tap steps once, holding repeats after a pause, faster the longer it is held (the acceleration of
/// a held key). Dimmed at its end of the range.
private struct HoldStepButton: View {
    let model: SliderPopupModel
    let direction: Int
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(Layers.self) private var layers: Layers?
    @State private var holding: Task<Void, Never>?

    private typealias L = RowPopoverLayout

    var body: some View {
        let atEnd = direction < 0 ? model.value <= model.spec.min : model.value >= model.spec.max
        SymbolView(symbol: direction < 0 ? Symbols.chevronLeft : Symbols.chevronRight, size: 44, color: colors.accent2Text)
            .frame(width: stage.px(L.touch), height: stage.px(L.touch))
            .background(Circle().fill(.white.opacity(holding == nil ? 0.10 : 0.22)))
            .opacity(atEnd ? 0.4 : 1)
            .contentShape(Circle())
            .touching(onChanged: { _ in if holding == nil { begin() } }, onEnded: { end() })
            .pressLook(holding != nil)
            .hoverLook(pressed: holding != nil)
            .accessibilityElement()
            .accessibilityLabel(tr(direction < 0 ? "row_slider_decrease" : "row_slider_increase"))
            .accessibilityAddTraits(.isButton)
            // The press-and-hold gesture is a touch's; VoiceOver's activation steps once
            .accessibilityAction { model.step(direction) }
            .onDisappear { end() }
    }

    private func begin() {
        stepOnce(1)
        holding = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(HoldRepeat.firstDelay)) } catch { return }
            var repeats = 0
            while !Task.isCancelled {
                repeats += 1
                stepOnce(HoldRepeat.steps(model.spec, repeatCount: repeats))
                do { try await Task.sleep(for: .seconds(HoldRepeat.interval)) } catch { return }
            }
        }
    }

    private func end() {
        holding?.cancel()
        holding = nil
    }

    private func stepOnce(_ steps: Int) {
        if model.step(direction * steps) { layers?.feedback?.play(.step) }
    }
}

/// The slider's track in the popover: a tap or a drag anywhere on its ``RowPopoverLayout/touch`` high strip sets the value.
private struct SliderTrackView: View {
    let model: SliderPopupModel
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(Layers.self) private var layers: Layers?

    private typealias L = RowPopoverLayout

    var body: some View {
        GeometryReader { proxy in
            let spec = model.spec
            let fraction = spec.fraction(model.value)
            let knob = stage.px(L.knob)
            let usable = Swift.max(proxy.size.width - knob, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(colors.track.color).frame(height: stage.px(16))
                Capsule()
                    .fill(LinearGradient(colors: [colors.fill.color, colors.progress.color], startPoint: .leading, endPoint: .trailing))
                    .frame(width: knob / 2 + usable * fraction, height: stage.px(16))
                Circle().fill(.black.opacity(0.3)).frame(width: knob, height: knob).offset(x: usable * fraction, y: stage.px(3))
                Circle().fill(colors.text.color).frame(width: knob, height: knob).offset(x: usable * fraction)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .touching(onChanged: { location in
                let f = Swift.min(Swift.max((location.x - knob / 2) / usable, 0), 1)
                _ = model.apply(spec.value(at: f), deferred: true)
            }, onEnded: { model.commit() })
        }
        .accessibilityElement()
        .accessibilityLabel(model.spec.label(model.value))
        .accessibilityAdjustableAction { direction in
            model.step(direction == .increment ? 1 : -1)
        }
    }
}

private func tr(_ key: String) -> String { L(key) }

/// The popover that is open on a settings screen: its row, its kind, the options list's focus and the slider's state.
@MainActor
struct RowPopupState {
    let id: String
    let kind: RowPopupKind
    let focus: FocusModel
    let slider: SliderPopupModel?
    var list: RowList?
    var more: RowMore?

    /// The popover [row] opens, nil for a row without one. [onSet]: applies a slider's value. [list]: what a row's own
    /// list holds. [more]: what it offers besides its values.
    static func open(_ row: SettingRow, list: RowList? = nil, more: RowMore? = nil, onSet: @escaping (Int) -> Void) -> RowPopupState? {
        guard let kind = RowPopupKind.of(row, more: more != nil) else { return nil }
        switch kind {
        case .options:
            let first: String
            switch row.value {
            case .choice(_, _, let selected): first = RowPopover.optionID(selected ?? 0)
            case .toggle(let on): first = RowPopover.optionID(on ? 0 : 1)
            default: first = RowPopover.adjustID
            }
            return RowPopupState(id: row.id, kind: kind, focus: FocusModel(initial: first), slider: nil, more: more)
        case .list:
            guard let list else { return nil }
            list.willOpen()
            return RowPopupState(id: row.id, kind: kind, focus: FocusModel(initial: list.begins.map(LiveList.id) ?? ""), slider: nil, list: list)
        case .slider:
            guard let spec = SliderSpec(row.value) else { return nil }
            let live = row.id == AppearanceForm.heroBlur || row.id == AppearanceForm.heroOpacity
            return RowPopupState(id: row.id, kind: kind, focus: FocusModel(), slider: SliderPopupModel(spec: spec, live: live, onSet: onSet))
        }
    }

    /// A command of the controller or the keyboard while the popover is open; nothing reaches the screen behind it. An options
    /// list: up and down move, A picks, B closes. The slider: left and right step (faster the longer held), A and B close. While a
    /// value is typed the keys are the field's, and B leaves the field.
    func capture(_ command: MenuCommand, navigator: Navigator, feedback: Feedback?, close: () -> Void) {
        if navigator.isEditingText {
            if command == .back { navigator.isEditingText = false; feedback?.play(.back) }
            return
        }
        switch (kind, command) {
        case (_, .back):
            close()
        case (.options, .up), (.options, .down), (.list, .up), (.list, .down):
            if focus.handle(command) { feedback?.play(.move) }
        case (.options, .accept), (.list, .accept):
            if focus.handle(.accept) { feedback?.play(.select) }
        case (.slider, .accept):
            close()
        case (.slider, .left), (.slider, .right):
            guard let slider else { return }
            let steps = HoldRepeat.steps(slider.spec, repeatCount: navigator.commandRepeat)
            if slider.step((command == .right ? 1 : -1) * steps) { feedback?.play(.step) }
        default:
            break
        }
    }
}

extension View {
    /// A touch that begins at once and follows the finger ([onChanged] with its location), until it lifts or is taken away ([onEnded]). Nothing on
    /// tvOS, which has no touch.
    @ViewBuilder fileprivate func touching(onChanged: @escaping (CGPoint) -> Void, onEnded: @escaping () -> Void = {}) -> some View {
        #if os(tvOS)
        self
        #else
        sureDrag(minimumDistance: 0, onChanged: { onChanged($0.location) }, onEnded: { _ in onEnded() }, onCancelled: { _ in onEnded() })
        #endif
    }
}

/// While [active] a held Left or Right moves a slider's value and keeps the key repeat's pace (``SliderHold``).
private struct SliderHoldModifier: ViewModifier {
    let active: Bool
    @State private var hold = SliderHold()

    func body(content: Content) -> some View {
        content
            .onAppear { hold.active = active }
            .onChange(of: active) { _, now in hold.active = now }
            .onDisappear { hold.active = false }
    }
}

extension View {
    /// This view is a slider that takes a held Left or Right while [active] (`HoldPace.kt:53 · SliderHold`).
    func sliderHold(_ active: Bool) -> some View { modifier(SliderHoldModifier(active: active)) }
}

import DelosMercury
import DelosInput
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// A dialog in the middle of the screen (`DialogLayer` of DELOS for Android): title, note, its fields and the confirm
/// button with Cancel. The focus stays inside while it is open and starts on the first field (on the confirm button
/// when there is none). A on a field or a tap starts typing; Return in the last field confirms. While the system
/// keyboard is up, the card stands at the top of the content area.
struct DialogLayer: View {
    let layers: Layers
    let spec: DialogSpec
    let navigator: Navigator
    @State private var values: [String]
    /// The field being typed in.
    @State private var typing: Int?
    /// The card's size: its entrance slides up by a 25th of it.
    @State private var cardSize = CGSize.zero
    @State private var keyboardTop: CGFloat?
    /// The layer's bottom edge on the screen (global points), to know how much of the content area the keyboard covers.
    @State private var layerBottom: CGFloat = 0
    /// The card's top edge on the screen (global points): with the keyboard up the card ends a gap above the keyboard's top.
    @State private var cardTop: CGFloat = 0
    /// The card has settled in (it enters from a slight scale and a little lower: `dialogEnter`).
    @State private var entered = false
    @Environment(\.delosColors) private var colors
    @State private var rowWidth = 0.0
    /// The card and what is on it travel between iPhone Duo's layouts.
    @State private var scene = DuoTravelScene()
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.textEntry) private var textEntry

    init(layers: Layers, spec: DialogSpec, navigator: Navigator) {
        self.layers = layers
        self.spec = spec
        self.navigator = navigator
        _values = State(initialValue: spec.fields.map(\.initial))
    }

    static func fieldID(_ index: Int) -> AnyHashable { AnyHashable("dialog-field-\(index)") }
    static let confirmID: AnyHashable = "dialog-confirm"
    static let cancelID: AnyHashable = "dialog-cancel"
    static let alternativeID: AnyHashable = "dialog-alternative"

    /// Where the focus starts: the first field, or the confirm button of a dialog without fields (a question).
    static func firstFocus(_ spec: DialogSpec) -> AnyHashable { spec.fields.isEmpty ? confirmID : fieldID(0) }

    /// The arrangement when typing began, kept until it ends (``DialogLayout/paired(low:fields:held:)``).
    @State private var heldPair: Bool?
    private var pairedFields: Bool { DialogLayout.paired(low: duo?.low == true, fields: spec.fields.count, held: heldPair) }
    private var beingTyped: Bool { typing != nil || textEntry?.session != nil }

    private var dialogFields: some View {
        ForEach(spec.fields.indices, id: \.self) { index in
            let width = pairedFields ? min(DialogLayout.fieldWidth, (width - 2 * padding - DialogLayout.duoFieldGap) / 2 - 16) : DialogLayout.fieldWidth
            Group {
                if duo == nil { dialogField(index, width: width) } else {
                    DuoSized(rest: CGSize(width: stage.px(width), height: stage.px(DialogLayout.fieldHeight))) { dialogField(index, width: $0.width / stage.scale) }
                        .duoTravel("field-\(index)")
                }
            }
            .staggerEntrance(index: index + 2, base: Motion.menuDelay)
        }
    }

    private func dialogField(_ index: Int, width: Double) -> some View {
        DialogFieldView(
            field: spec.fields[index], value: $values[index], index: index, typing: $typing, focus: layers.focus, width: width, title: spec.title
        ) {
            // Return in a field before the last types on in the next one, the keyboard stays up (inventory G-18)
            if index == spec.fields.count - 1 { confirm() } else { layers.focus.focus(Self.fieldID(index + 1)); typing = index + 1 }
        }
    }

    /// The buttons and the alternative at their own widths, unseen: whether they fit one row of the low card.
    @ViewBuilder private var rowProbe: some View {
        if duo?.low == true, let alternative = spec.alternative {
            HStack(spacing: stage.px(DialogLayout.duoButtonGap)) {
                PillButton(label: spec.confirm, icon: Symbols.check, primary: true, focused: false)
                PillButton(label: L("common_cancel"), focused: false)
                PillButton(label: alternative.label, icon: alternative.icon, focused: false)
            }
            .fixedSize()
            .onGeometryChange(for: Double.self) { $0.size.width } action: { rowWidth = $0 / stage.px(1) }
            .hidden()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .environment(\.duoScene, nil)
        }
    }

    /// The alternative as its icon alone, where its text has no room beside the buttons.
    private func alternativeIcon(_ alternative: DialogAlternative, focused: Bool) -> some View {
        SymbolView(symbol: alternative.icon, size: 34, color: colors.text)
            .frame(width: stage.px(77), height: stage.px(77))
            .background { GlassShape(Circle(), tint: colors.surface2).overlay(Circle().strokeBorder(colors.line.color, lineWidth: stage.px(1))) }
            .focusLook(focused, scale: 1.06, ring: 5, glowBlur: 30, glowY: 8)
            .accessibilityLabel(alternative.label)
    }

    private func alternativeItem(_ alternative: DialogAlternative) -> some View {
        FocusItem(id: Self.alternativeID, model: layers.focus, action: {
            layers.close()
            alternative.open()
        }) { focused in
            if duo?.low == true, rowWidth > width - 2 * padding {
                alternativeIcon(alternative, focused: focused)
            } else {
                PillButton(label: alternative.label, icon: alternative.icon, focused: focused, compact: duo?.low != true)
            }
        }
        .duoTravel("alternative", look: duo?.low == true)
    }

    private var width: Double { duo?.low == true ? min(DialogLayout.duoLow, stage.width - stage.safe.leading - stage.safe.trailing - 2 * 48) : DialogLayout.cardWidth(stage) }
    private var padding: Double { duo?.unfolded == true ? 40 : stage.compact ? 36 : 52 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(40), style: .continuous)
        let fields = !spec.fields.isEmpty
        let body = VStack(spacing: stage.px(DialogLayout.stackGap)) {
            Text(spec.title)
                .font(DelosFonts.unbounded(stage.tpx(38)))
                .foregroundStyle(colors.text.color)
                .fixedSize(horizontal: false, vertical: true)
                .duoTravel("title", wraps: true, anchor: .top)
                .staggerEntrance(index: 0, base: Motion.menuDelay)
            Text(spec.note.keepingLines)
                .font(DelosFonts.figtree(stage.tpx(26)))
                // Line height 1.4 em; Figtree's own is 1.2 em
                .lineSpacing(stage.tpx(26) * (1.4 - 1.2))
                .foregroundStyle(colors.text2.color)
                .fixedSize(horizontal: false, vertical: true)
                .duoTravel("note", wraps: true, anchor: .top)
                .staggerEntrance(index: 1, base: Motion.menuDelay)
            if fields {
                Group {
                // The fields breathe apart around the focused one (Android DialogLayer.kt, docs/DESIGN_SYSTEM.md "Breathing row")
                if pairedFields {
                    // iPhone Duo's clamshell and tent: two fields stand side by side
                    FocusRow(gap: DialogLayout.duoFieldGap) { dialogFields }
                } else {
                    FocusColumn(gap: DialogLayout.fields.gap) { dialogFields }
                }
                }
                // Unfolded, iPhone Duo's dialog keeps the focus air between the note and the first field's ring
                .padding(.top, stage.px(duo?.unfolded == true ? FocusSpacing.pillReach() + FocusSpacing.air - DialogLayout.stackGap : 0))
            }
        }
        // The last field's focus ring inside the scroll, which cuts there
        .padding(.bottom, stage.px(fields ? DialogLayout.ringRoom : 0))
        // The buttons and the alternative under them breathe apart too
        let footer = FocusColumn(gap: DialogLayout.alternative.gap) {
            // iPhone Duo's clamshell and tent are low and wide: the alternative stands in the buttons' row
            let low = duo?.low == true
            FocusRow(gap: low ? DialogLayout.duoButtonGap : stage.compact ? Compact.buttonGap : 24) {
                FocusItem(id: Self.confirmID, model: layers.focus, action: confirm) { focused in
                    PillButton(label: spec.confirm, icon: Symbols.check, primary: true, focused: focused).duoTravel("confirm")
                }
                FocusItem(id: Self.cancelID, model: layers.focus, clickCue: .back, action: layers.back) { focused in
                    PillButton(label: L("common_cancel"), focused: focused).duoTravel("cancel")
                }
                if low, let alternative = spec.alternative { alternativeItem(alternative) }
            }
            .staggerEntrance(index: spec.fields.count + 2, base: Motion.menuDelay)
            // While the keyboard is up on a compact stage the alternative steps out: the room above the keyboard is the field's
            // (iPhone landscape: the SteamGridDB key field was cut to a sliver under the title); it is back when typing ends. As iPhone Duo
            // opens the keyboard goes to the other display and is not up for a moment
            if let alternative = spec.alternative, !low, keyboardTop == nil && !(duo != nil && beingTyped) || !stage.compact {
                alternativeItem(alternative)
                    .staggerEntrance(index: spec.fields.count + 3, base: Motion.menuDelay)
            }
        }
        .background { rowProbe }
        .padding(.top, stage.px(DialogLayout.footerTop(fields: fields) + (duo?.unfolded == true ? 4 : 0)))
        // The last field and the buttons breathe apart across the two parts: the footer moves down into the card's padding, the card
        // keeps its size (Android DialogLayer.kt, placement)
        .breathingOffset(DialogLayout.buttons, beforeLit: fields && layers.focus.focused == Self.fieldID(spec.fields.count - 1),
                         afterLit: fields && (layers.focus.focused == Self.confirmID || layers.focus.focused == Self.cancelID))
        // Taller than the content area (a short stage, a large interface), the title, note and fields scroll with faded edges while
        // the buttons stay whole under them (Android DialogLayer.kt, Fable's audit #16)
        // One scroll whether it is needed or not (DialogStack gives it the content's height up to the room): a choice between a
        // plain and a scrolling copy flipped when the focused field grew, made a new text field and lost the keyboard on iPhone
        DialogStack {
            // The plain fade, no dissolve: the dissolve's layerEffect draws the content as a picture, where a text field cannot be
            // drawn (SwiftUI's yellow placeholder) and never takes the keyboard (iPhone, 10700.6)
            // The scroll clips its sides: it reaches out over the card's whole side padding, so the focused field's
            // ring (scaled 1.05 across the field's width) is whole. It ignores the keyboard: the card stands above it itself, the scroll must not also
            // push its content up (the field ended above the screen)
            FocusScroll(axis: .vertical, fades: FadeEdges(DialogLayout.fade), dissolve: false, room: duo == nil ? nil : "card") {
                body.frame(maxWidth: .infinity).padding(.horizontal, stage.px(padding))
            }
                .leavesFocusToItems()
                .scrollClipDisabled(duo != nil)
                .scrollBounceBehavior(.basedOnSize)
                .ignoresSafeArea(.keyboard)
                .padding(.horizontal, -stage.px(padding))
            footer
        }
        .multilineTextAlignment(.center)
        .padding(stage.px(padding))
        .frame(width: stage.px(width))
        // With the keyboard up the card ends a gap above it, measured from its own top (inventory F-04: the padding below the layer
        // alone left a two-field card under the keyboard with its Passwords bar)
        .modifier(DialogHeightCap(height: keyboardTop.flatMap { top in cardTop > 0 ? max(top - cardTop - stage.px(DialogLayout.keyboardGap), 0) : nil }))
        .background {
            DuoSurface {
                GlassShape(shape, tint: colors.surface3, role: .panel)
                    .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                    // A tap on the card stays on it; a tap beside it reaches the scrim
                    .contentShape(shape)
                    .onTapGesture {}
            }
            .duoTravel("surface")
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { cardSize = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { cardTop = $0 }
        // `dialogEnter`: fade (280 ms, ease), scale from .96 and slide up by a 25th of the card (560 ms, ease-out)
        .opacity(entered ? 1 : 0)
        .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: entered)
        .scaleEffect(entered || reduced ? 1 : Motion.dialogFromScale)
        .offset(y: entered || reduced ? 0 : cardSize.height / 25)
        .animation(.timingCurve(0.16, 1, 0.3, 1, duration: Motion.popIn / 1000), value: entered)
        .onAppear { entered = true }
        // While the keyboard is up the card stands at the top of the content area, above the keyboard (Android `moveAboveIme`
        // keeps it at least 48 px under the top). A lift computed from global frames moved it above the screen on iPhone, where
        // the system shifts the whole window for the keyboard
        .animation(.easeOut(duration: 0.25), value: keyboardTop)
        .modifier(TextKeyboardDialogCover(open: textEntry?.isOpen == true))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: keyboardTop == nil ? .center : .top)
        // The card's room ends above the keyboard: the card gets only that height, so its buttons stay whole and the title,
        // note and fields scroll above them with the field being typed in brought into view (the stage itself ignores the
        // keyboard, Stage.swift, so nothing else moves while typing)
        .padding(.bottom, keyboardCover)
        // The layer stays the whole screen: the system's keyboard avoidance shifted it up as well and cut the card's top
        .ignoresSafeArea(.keyboard)
        // Centred in the content area, clear of the status bar and the hint bar (DialogLayer.kt, docs/DESIGN_SYSTEM.md L1–L2).
        // While typing the card may also take the status bar's room (it is under the scrim): on a landscape phone the room
        // above the keyboard is otherwise too short for the field and the buttons (iPhone SE: 90 of 375 pt)
        .contentAreaPadding(keyboardTop == nil ? .statusBar : .edge)
        .duoTravels(scene)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { layerBottom = $0 }
        .onChange(of: typing != nil) { _, now in navigator.textEditing(now) }
        .onChange(of: beingTyped, initial: true) { _, now in heldPair = now ? pairedFields : nil }
        .onChange(of: navigator.isEditingText) { _, now in if !now { typing = nil } }
        .onChange(of: textEntry?.session == nil) { _, ended in
            if ended { typing = nil }
        }
        .onDisappear { if typing != nil { navigator.isEditingText = false } }
        #if os(iOS)
        // While it is up the card keeps above the keyboard's highest top: moving between a PIN field and a secret one, iOS reports the
        // number pad's lower top after the taller keyboard with its Passwords bar is already shown (the card hung under it)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            // Turning iPhone Duo reports the hidden keyboard's place under the screen
            if let screen = note.object as? UIScreen, frame.minY >= screen.bounds.height { return keyboardTop = nil }
            keyboardTop = min(keyboardTop ?? .infinity, frame.minY)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, keyboardTop != nil else { return }
            keyboardTop = min(keyboardTop ?? .infinity, frame.minY)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardTop = nil }
        #endif
    }

    /// How far the keyboard reaches into the content area, with a breathing gap (``DialogLayout/keyboardGap``) above it; 0 without it.
    /// The content area already ends above the hint bar (``contentAreaPadding()``): only the rest of the keyboard counts.
    private var keyboardCover: CGFloat {
        guard let keyboardTop, layerBottom > 0 else { return 0 }
        let covered = layerBottom - keyboardTop + stage.px(DialogLayout.keyboardGap) - stage.px(stage.contentArea(.statusBar, .hintBar).bottom)
        return max(covered, 0)
    }

    /// Save: the dialog closes when its handler accepts the values.
    private func confirm() {
        typing = nil
        navigator.isEditingText = false
        let cleaned = zip(values, spec.fields).map { String($0.prefix($1.maxLength)) }
        if spec.onConfirm(cleaned) { layers.close() }
    }
}

/// The gaps of a ``DialogLayer``'s card, stage pixels (``FocusSpacing``).
enum DialogLayout {
    /// Between the title, the note and the fields.
    static let stackGap = 22.0
    /// Whether the fields stand side by side: two of them in iPhone Duo's [low] clamshell and tent. While one is typed in they stay as they were when
    /// typing began ([held]): the other arrangement is made of new fields, which would close the keyboard when the device is folded.
    static func paired(low: Bool, fields: Int, held: Bool?) -> Bool { held ?? (low && fields == 2) }
    /// A text field's focus look (Android `FIELD_LOOK`): 84 px high, 1.05 with a 4 px ring 4 px out inside its scale.
    static let fieldLook = FocusLook(scale: 1.05, outset: 4, band: 4, drops: Mercury.field)
    static let fieldHeight = 84.0
    /// A text field's width (Android `TextFieldPill`'s 560): centred in the card, its focus edge keeps the focus air from the card's
    /// inner edge on a compact stage too (L13), where a field across the card's whole width came within 10 px of it.
    static let fieldWidth = 560.0

    /// The card's width in iPhone Duo's clamshell: its half is low, so the note takes fewer lines.
    static let duoLow = 1075.0, duoFieldGap = 28.0, duoButtonGap = 22.0
    /// The card's width: 760, on a compact stage at most the stage less 48 px on each side (Android DialogLayer.kt).
    static func cardWidth(_ stage: Stage) -> Double { stage.compact ? min(760, stage.width - 2 * 48) : 760 }

    /// The card's breathing gaps at rest (Android `DIALOG_FIELDS`, `DIALOG_BUTTONS`, `DIALOG_ALTERNATIVE`, ui/DialogLayer.kt;
    /// docs/DESIGN_SYSTEM.md "Breathing row"; their values before the focus air): between its text fields, from the last one
    /// to the buttons, and from the buttons to the alternative under them (a toolbar-size pill).
    static let fields = BreathingPair(before: fieldLook, beforeSize: fieldHeight, after: fieldLook, afterSize: fieldHeight, gap: 30)
    static let buttons = BreathingPair(before: fieldLook, beforeSize: fieldHeight, after: FocusSpacing.pill, afterSize: FocusSpacing.pillHeight, gap: 32)
    static let alternative = BreathingPair(before: FocusSpacing.pill, beforeSize: FocusSpacing.pillHeight, after: FocusSpacing.pill,
                                           afterSize: FocusSpacing.pillCompactHeight, gap: 30)

    /// Between the card and the system keyboard while it is up, stage pixels (L4's block gap).
    static let keyboardGap = 24.0

    /// How far the scrolling body fades at an edge it continues behind (Android `DialogLayout.FADE`).
    static let fade = 24.0

    /// The room under the last field inside the scrolling body for its focus ring (a ``TextPill``'s reach), taken from the gap to
    /// the buttons.
    static let ringRoom = FocusSpacing.reach(size: 84, scale: 1.05, outset: 4, ring: 4, ringScales: true)

    /// The body's most height when the card's content may be [room] tall and its footer is [footer] tall (any one unit).
    static func bodyRoom(_ room: Double, footer: Double) -> Double { max(room - footer, 0) }

    /// The footer's distance under the body at rest: ``buttons`` under the last field (less the ``ringRoom`` the body keeps under
    /// it), ``stackGap`` and 8 under a question's note.
    static func footerTop(fields: Bool) -> Double { fields ? buttons.rest - ringRoom : stackGap + 8 }
}

/// A dialog card's content (Android `DialogLayer`'s Layout): the buttons first, whole; the title, note and fields get the rest
/// (``DialogLayout/bodyRoom(_:footer:)``) and scroll in it when they need more. The problem card's content is one too (Android
/// `OfferCardLayout`, ProblemOfferCard.kt:155-187).
struct DialogStack: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (body, footer) = sizes(proposal, subviews)
        return CGSize(width: proposal.width ?? max(body.width, footer.width), height: body.height + footer.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (body, footer) = sizes(proposal, subviews)
        subviews[0].place(at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top, proposal: ProposedViewSize(width: bounds.width, height: body.height))
        subviews[1].place(at: CGPoint(x: bounds.midX, y: bounds.minY + body.height), anchor: .top,
                          proposal: ProposedViewSize(width: bounds.width, height: footer.height))
    }

    private func sizes(_ proposal: ProposedViewSize, _ subviews: Subviews) -> (CGSize, CGSize) {
        let footer = subviews[1].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let room = proposal.height.map { CGFloat(DialogLayout.bodyRoom(Double($0), footer: Double(footer.height))) }
        // The scroll's ideal height is its content's
        let body = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return (CGSize(width: body.width, height: min(body.height, room ?? .infinity)), footer)
    }
}

/// The card's height limit over the keyboard. A frame with a limit takes all of that height; on iPhone Duo, whose upright inner display has far more room
/// than the card needs, the card keeps its own.
private struct DialogHeightCap: ViewModifier {
    let height: CGFloat?
    @Environment(\.duo) private var duo

    func body(content: Content) -> some View {
        if duo == nil { content.frame(maxHeight: height) } else { CappedHeight(max: height ?? .infinity) { content } }
    }

    private struct CappedHeight: Layout {
        let max: CGFloat

        private func room(_ proposal: ProposedViewSize) -> ProposedViewSize {
            ProposedViewSize(width: proposal.width, height: proposal.height.map { min($0, max) } ?? (max.isFinite ? max : nil))
        }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { subviews[0].sizeThatFits(room(proposal)) }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews[0].place(at: bounds.origin, proposal: room(proposal))
        }
    }
}

/// Android DialogLayer.kt:109–120: ease the card aside without changing its layout or the field's source frame.
private struct TextKeyboardDialogCover: ViewModifier {
    let open: Bool
    @Environment(\.reducedMotion) private var reduced
    @State private var height = 0.0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 }
            .opacity(open ? 0 : 1)
            .scaleEffect(open && !reduced ? Motion.dialogFromScale : 1)
            .offset(y: open && !reduced ? height / 25 : 0)
            .animation(TextKeyboardMotion.cover(open, reduced: reduced), value: open)
    }
}

/// One field of a dialog: the shared text pill, ``DialogLayout/fieldWidth`` wide. A on it starts typing.
private struct DialogFieldView: View {
    let field: DialogField
    @Binding var value: String
    let index: Int
    @Binding var typing: Int?
    let focus: FocusModel
    let width: Double
    let title: String
    let onSubmit: () -> Void
    @FocusState private var editing: Bool
    @State private var activation = 0

    var body: some View {
        #if os(tvOS)
        if ControllerGlyphs.shared.remote == nil && ControllerGlyphs.shared.hasGamepad { item } else { remoteField }
        #else
        item
        #endif
    }

    #if os(tvOS)
    private var remoteField: some View {
        // The text field takes the focus itself and opens the system keyboard when it is selected; a focus item around it
        // would take the select instead
        TextPill(
            label: nil, icon: field.icon, placeholder: field.placeholder, text: $value, editing: $editing, focused: false,
            address: field.address, secret: field.secret, keyboard: field.keyboard, width: width, onSubmit: onSubmit, maxLength: field.maxLength
        )
        .multilineTextAlignment(.leading)
        .onChange(of: editing) { _, now in if now { focus.focus(DialogLayer.fieldID(index)) } }
        // The dialog opens on its first field (Android `DialogLayer`): the system put the focus on the confirm button, and refuses the
        // field until the dialog stands (``FocusItem``)
        .task {
            for _ in 0..<8 where focus.focused == AnyHashable(DialogLayer.fieldID(index)) && !editing {
                editing = true
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .onChange(of: value) { _, now in
            if now.count > field.maxLength { value = String(now.prefix(field.maxLength)) }
        }
    }
    #endif

    private var item: some View {
        FocusItem(id: DialogLayer.fieldID(index), model: focus, action: {
            if typing == index { activation += 1 } else { typing = index }
        }) { focused in
            TextPill(
                label: nil, icon: field.icon, placeholder: field.placeholder, text: $value, editing: $editing, focused: focused,
                address: field.address, secret: field.secret, keyboard: field.keyboard, width: width, onSubmit: onSubmit,
                maxLength: field.maxLength, activation: activation, entryTitle: title
            )
            // The note above is centered; the value reads from the start of the field
            .multilineTextAlignment(.leading)
        }
        .holdingField()
        .onChange(of: typing) { _, now in
            if now == index, !editing { activation += 1 }
            else if now != index { editing = false }
        }
        .onChange(of: editing) { _, now in
            if now {
                focus.focus(DialogLayer.fieldID(index))
                typing = index
            } else if typing == index {
                typing = nil
            }
        }
        .onChange(of: value) { _, now in
            if now.count > field.maxLength { value = String(now.prefix(field.maxLength)) }
        }
    }
}

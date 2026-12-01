import DelosData
import SwiftUI


/// `#scr-create` (`CreateProfileScreen` in DELOS for Android): the sixteen avatars in circles, the name and Create.
/// [editing] changes the current profile ([initial]) instead of creating one.
///
/// The name is shown in a pill that is not an input; "Change name" opens the profile name dialog (the one Rename profile
/// uses), and when it is accepted the focus goes on to Create. Create without a name opens the dialog too.
struct CreateProfileScreen: View {
    let editing: Bool
    let focus: FocusModel
    let actions: ShellActions
    let onDone: (_ name: String, _ avatar: Int) -> Void
    @State private var avatar: Int
    @State private var name: String
    @Environment(\.stage) private var stage

    init(
        editing: Bool, initial: Profile?, focus: FocusModel, actions: ShellActions,
        onDone: @escaping (_ name: String, _ avatar: Int) -> Void
    ) {
        self.editing = editing
        self.focus = focus
        self.actions = actions
        self.onDone = onDone
        _avatar = State(initialValue: Avatar.of(initial?.avatar ?? 0).index)
        _name = State(initialValue: initial?.name ?? L("firstrun_create_default_name"))
    }

    /// The focus id of an avatar's circle.
    static func avatarID(_ index: Int) -> AnyHashable { AnyHashable("avatar-\(index)") }

    /// The focus id of "Change name".
    static let changeNameID = "change-name"

    /// Eight columns: 144 px circles in 184 px cells, 32 px apart (1696 px); a compact stage takes four, and fewer where
    /// the stage is narrower than that (a window or a phone in portrait).
    private var columns: Int { AvatarGridLayout.columns(stage) }

    var body: some View {
        // Change name and Create, one above the other, keep their focus clear of each other on a compact stage too
        CenterColumn(gap: 40, minGap: FocusSpacing.pillLineGap) {
            Heading(
                title: editing ? L("firstrun_create_edit_title") : L("firstrun_create_new_title"),
                sub: editing ? L("firstrun_create_edit_note") : L("firstrun_create_new_note")
            )
            .staggerEntrance(index: 0)
            avatarGrid
            HStack(spacing: stage.px(stage.compact ? 44 : 24)) {
                ValuePill(
                    label: L("firstrun_create_name_label"), value: name, icon: Symbols.badge,
                    placeholder: L("firstrun_create_name_placeholder"))
                FocusItem(id: Self.changeNameID, model: focus, action: askName) { focused in
                    PillButton(label: L("firstrun_create_change_name"), icon: Symbols.edit, focused: focused)
                }
            }
            .tvFocusSection()
            FocusItem(id: "create", model: focus, action: submit) { focused in
                PillButton(
                    label: editing ? L("firstrun_create_save") : L("firstrun_create_create"),
                    icon: Symbols.check, primary: true, focused: focused
                )
            }
            .tvFocusSection()
        }
    }

    /// All avatars in rows. Up and down move to the same column; left at the start of a row and right at its end
    /// continue in the previous and the next row, and wrap from the last avatar to the first.
    private var avatarGrid: some View {
        let all = Avatar.all
        let rows = stride(from: 0, to: all.count, by: columns).map { Array(all[$0..<min($0 + columns, all.count)]) }
        let k = stage.compactScale
        let grid = VStack(spacing: stage.px(stage.compact ? AvatarGridLayout.rowGap(144 * k) : 26)) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(alignment: .top, spacing: stage.px(AvatarGridLayout.columnGap(stage))) {
                    ForEach(rows[row]) { a in
                        FocusItem(id: Self.avatarID(a.index), model: focus, moves: wrap(a.index), action: { pick(a.index) }) { focused in
                            CircleItem(
                                icon: a.icon, label: a.label, big: false, avatar: a, selected: a.index == avatar,
                                diameter: 144 * k, width: 184 * k, labelGap: stage.compact ? AvatarGridLayout.labelGap(144 * k) : nil,
                                focused: focused
                            )
                        }
                        // After the headline, row by row and left to right, as Android composes them
                        .staggerEntrance(index: min(a.index + 1, Motion.staggerCap))
                    }
                }
            }
        }
        // A 2-D grid: Up and Down keep the column
        .onAppear { focus.keepColumn(in: "avatar-grid", items: all.map { Self.avatarID($0.index) }) }
        if stage.compact { return AnyView(grid.glideRingHost(focusScale: 1.16)) }
        // Both rows scroll together (a column stays a column) when the stage is narrower than the eight cells, which keep
        // AVATAR_MARGIN (52) at each end; the focused avatar scrolls into view with the next one peeking in
        let padded = grid.glideRingHost(focusScale: 1.16).padding(.horizontal, stage.px(52))
        return AnyView(ViewThatFits(in: .horizontal) {
            padded
            // The cut edges fade over the end margin where avatars go on behind them (`edge = AVATAR_MARGIN`); the mask reaches
            // over the glow room
            FocusScroll(axis: .horizontal, fades: FadeEdges(52), bleed: 40) { padded }.scrollClipDisabled()
        })
    }

    private func wrap(_ i: Int) -> [FocusDirection: AnyHashable] {
        let n = Avatar.all.count
        var moves: [FocusDirection: AnyHashable] = [:]
        if i % columns == 0 { moves[.left] = Self.avatarID((i - 1 + n) % n) }
        if i % columns == columns - 1 || i == n - 1 { moves[.right] = Self.avatarID((i + 1) % n) }
        return moves
    }

    private func pick(_ index: Int) {
        avatar = index
        // A new profile goes on to its name
        if !editing { focus.focus(Self.changeNameID) }
    }

    /// The profile name dialog; the accepted name is shown and the focus goes on to Create / Save.
    private func askName() {
        actions.openProfileNameDialog(title: L("firstrun_create_name_title"), initial: name) { entered in
            name = entered
            focus.focus("create")
        }
    }

    /// Without a name there is nothing to create: the dialog asks for one.
    private func submit() {
        guard let clean = Profile.cleanName(name) else {
            askName()
            return
        }
        onDone(clean, avatar)
    }
}

/// The avatar picker's grid on a stage of any width (`CircleRowFit` of DELOS for Android): as many columns as fit
/// between the margins, eight at most (four on a compact stage), and on a compact stage the gaps that keep a focused
/// circle's ring clear of its neighbours and of the label under it.
enum AvatarGridLayout {
    static let cell = 184.0, wideGap = 32.0, compactGap = 24.0
    /// A focused circle's growth, its ring (5 px gap and 5 px of ring) and the air kept above the next row.
    static let focusScale = 1.16, ring = 10.0, air = 12.0

    static func columnGap(_ stage: Stage) -> Double { stage.compact ? compactGap : wideGap }

    static func columns(_ stage: Stage) -> Int {
        // A stage that is not compact keeps the eight columns and scrolls sideways when they do not fit (`ScrollRow`)
        guard stage.compact else { return 8 }
        let room = stage.width - 2 * (CenterColumnLayout.margin + max(stage.safe.leading, stage.safe.trailing))
        let gap = columnGap(stage), width = cell * stage.compactScale
        let fit = Int(((room + gap) / (width + gap)).rounded(.down))
        return min(4, max(fit, 2))
    }

    /// How far a focused circle [side] wide reaches beyond its box: half its growth and the ring.
    static func focusReach(_ side: Double) -> Double { side * (focusScale - 1) / 2 + ring * focusScale }
    /// The gap between a circle and its label on a compact stage: the reach and 8 px.
    static func labelGap(_ side: Double) -> Double { focusReach(side) + 8 }
    /// The gap between two rows on a compact stage: the reach and ``air``.
    static func rowGap(_ side: Double) -> Double { focusReach(side) + air }
}

/// A labelled value that looks like a ``TextPill`` but is not an input (`ValuePill` in DELOS for Android): the text is
/// typed in a dialog, the page shows what is there ([value], or [placeholder] in the muted color while it is empty).
struct ValuePill: View {
    let label: String
    let value: String
    let icon: String
    let placeholder: String
    var width = 520.0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(16)) {
            SymbolView(symbol: icon, size: 34, color: colors.text3)
            VStack(alignment: .leading, spacing: 0) {
                Text(label.uppercased(with: .current))
                    .font(DelosFonts.figtree(stage.tpx(17), .semibold))
                    .tracking(stage.tpx(17) * 0.08)
                    .foregroundStyle(colors.text3.color)
                    .lineLimit(1)
                Text(value.isEmpty ? placeholder : value)
                    .font(DelosFonts.figtree(stage.tpx(30), .semibold))
                    .foregroundStyle((value.isEmpty ? colors.text3 : colors.text).color)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, stage.px(28))
        .frame(width: stage.px(width), height: stage.px(84), alignment: .leading)
        .background {
            GlassShape(Capsule(), tint: colors.surface2)
                .overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
    }
}

/// Where the first run goes once its tutorial ends, and where Create goes for a profile added later (`CreateProfileScreen`'s
/// and `TutorialScreen`'s `onDone` in `Shell.kt`).
enum FirstRunLanding: Equatable {
    /// The first run, no PC paired yet: the start screen with the pairing screen above it.
    case pair
    /// The first run with PCs paired already (the last profile was deleted, or the PCs were paired in the classic UI):
    /// the start screen, no pairing needed.
    case start
    /// A profile added from the profile screen: back to it.
    case back

    static func after(fromBoot: Bool, pairedPCs: Bool) -> FirstRunLanding {
        guard fromBoot else { return .back }
        return pairedPCs ? .start : .pair
    }
}

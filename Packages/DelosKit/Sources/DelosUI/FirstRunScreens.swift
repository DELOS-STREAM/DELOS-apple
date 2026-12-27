import DelosData
import SwiftUI


/// `#scr-create` (`CreateProfileScreen` in DELOS for Android): the sixteen avatars in circles, the name and Create.
/// [editing] changes the current profile ([initial]) instead of creating one.
///
/// Its layout is the first of ``CreateProfileFit/Layout`` that fits the content area (owner, 2026-12-15; prototype
/// `build/layout-protos2/a/p3-profile.html`, A): today's rows of avatars where they fit, else all sixteen in one row that scrolls
/// sideways, the name with Change name and Create / Save under it, or all three on one line. The parts are measured as drawn.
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
    /// The avatar the focus last stood on: up from the name row in the one-row layouts goes back to it.
    @State private var lastAvatar: Int
    @State private var measured: [Part: CGSize] = [:]
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors

    init(
        editing: Bool, initial: Profile?, focus: FocusModel, actions: ShellActions,
        onDone: @escaping (_ name: String, _ avatar: Int) -> Void
    ) {
        self.editing = editing
        self.focus = focus
        self.actions = actions
        self.onDone = onDone
        _avatar = State(initialValue: Avatar.of(initial?.avatar ?? 0).index)
        _lastAvatar = State(initialValue: Avatar.of(initial?.avatar ?? 0).index)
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
        // The parts as drawn (measured hidden), the layout that fits the content area (CreateProfileFit, owner 2026-12-15)
        let fit = parts.map { CreateProfileFit.choose($0, fitStage) }
        ZStack {
            switch fit?.layout {
            case .some where duo?.pose == .tall: upright(fit!)
            case .today where !unfolded: today(fit!)
            case .today, .row, .rowLine: oneRow(fit!)
            case nil: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(alignment: .topLeading) { probes.hidden().accessibilityHidden(true).allowsHitTesting(false).environment(\.duoScene, nil) }
        .duoTravels(.shell)
        .onChange(of: avatar, initial: true) { _, now in DuoProfileDraft.shared.show(now) { index in pick(index) } }
        .onChange(of: focus.focused) { _, now in
            if let id = now as? String, id.hasPrefix("avatar-"), let index = Int(id.dropFirst(7)) { lastAvatar = index }
        }
    }

    /// The parts once measured (stage px).
    private var parts: CreateProfileFit.Parts? {
        guard let heading = measured[.heading], let title = measured[.title], let avatar = measured[.avatar], let name = measured[.name],
              let create = measured[.create], let actions = measured[.actions] else { return nil }
        return CreateProfileFit.Parts(heading: heading.height, title: title.height, avatar: avatar.height, name: name.height, nameWidth: name.width,
                                      create: create.height, actions: actions.height, actionsWidth: actions.width)
    }

    private var fitStage: CreateProfileFit.Stage {
        let reach = FocusSpacing.pillReach()
        return CreateProfileFit.Stage(
            compact: stage.compact, compactScale: stage.compactScale,
            compactRowGap: CreateProfileFit.rowGap(CreateProfileFit.avatar * stage.compactScale),
            areaToday: stage.contentArea().height, area: stage.contentArea(reach: reach).height,
            width: stage.duo == nil ? stage.width - 2 * Compact.side - stage.safe.leading - stage.safe.trailing - 2 * reach : stage.width - stage.safe.trailing - 2 * Duo.margin,
            avatar: avatarSide)
    }

    private enum Part: Hashable { case heading, title, avatar, name, create, actions }

    /// The parts as drawn, for measuring only (`CreateSlot.PROBE`): the heading, an avatar with its name, the name row, Create / Save
    /// and the one-line row.
    private var probes: some View {
        let first = Avatar.all[0]
        return ZStack(alignment: .topLeading) {
            measure(.heading) { Heading(title: title, sub: note) }
            measure(.title) { Heading(title: title) }
            measure(.avatar) {
                CircleItem(icon: first.icon, label: first.label, big: false, avatar: first, selected: false, diameter: avatarSide, width: avatarCell,
                           labelGap: CircleRowLayout.labelGap(avatarSide * stage.compactScale), focused: false)
            }
            measure(.name) { nameRow(measuring: true) }
            measure(.create) { createButton(focused: false) }
            measure(.actions) { actionRow(measuring: true) }
        }
    }

    private func measure(_ part: Part, @ViewBuilder _ content: () -> some View) -> some View {
        let k = stage.scale
        return content()
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { CGSize(width: $0.size.width / k, height: $0.size.height / k) } action: {
                measured[part] = $0
            }
    }

    private var title: String { editing ? L("firstrun_create_edit_title") : L("firstrun_create_new_title") }
    private var note: String { editing ? L("firstrun_create_edit_note") : L("firstrun_create_new_note") }
    private var buttonGap: Double { stage.compact ? 44 : 24 }

    private func namePill(_ width: Double = CreateProfileFit.namePill) -> some View {
        ValuePill(label: L("firstrun_create_name_label"), value: name, icon: Symbols.badge, placeholder: L("firstrun_create_name_placeholder"),
                  width: width)
    }

    /// iPhone Duo beside its rail and in the clamshell: Change name beside the name has no room, so the name itself is the button.
    /// The avatars of the one-row layouts; smaller in iPhone Duo's low tent.
    private var avatarSide: Double { duo?.pose == .tent ? 104 : 144 }
    private var avatarCell: Double { duo?.pose == .tent ? 150 : AvatarGridLayout.cell }

    private var nameIsButton: Bool { stage.duo != nil || duo?.low == true || duo?.pose == .tall }

    private func nameButton(_ width: Double, moves: [FocusDirection: AnyHashable]) -> some View {
        let wide = stage.duo == nil ? width : stage.width - stage.safe.trailing - 2 * Duo.margin
        return FocusItem(id: Self.changeNameID, model: focus, moves: moves, action: askName) { focused in
            DuoSized(rest: CGSize(width: stage.px(wide), height: stage.px(ValuePill.height))) { size in
                namePill(size.width / stage.scale)
                    .overlay(alignment: .trailing) { SymbolView(symbol: Symbols.edit, size: 32, color: focused ? colors.accentText : colors.text2).padding(.trailing, stage.px(32)) }
                    .focusLook(focused, scale: 1.03, ring: 5, glowBlur: 30, glowY: 8)
            }
            .duoTravel("name")
        }
        .accessibilityLabel(L("firstrun_create_change_name"))
        .accessibilityValue(name)
    }

    private func changeButton(focused: Bool) -> some View {
        PillButton(label: L("firstrun_create_change_name"), icon: Symbols.edit, focused: focused).duoTravel("rename")
    }

    private func createButton(focused: Bool) -> some View {
        PillButton(label: editing ? L("firstrun_create_save") : L("firstrun_create_create"), icon: Symbols.check, primary: true, focused: focused)
            .duoTravel("create")
    }

    /// The name as it is (not an input) and the button that opens the dialog; D-pad: avatars, Change name, Create / Save.
    @ViewBuilder private func nameRow(measuring: Bool = false, pill: Double = CreateProfileFit.namePill, moves: [FocusDirection: AnyHashable] = [:]) -> some View {
        // A breathing row (Android FirstRunScreens.kt): its gaps rest at the focus air at least and open beside the focused button
        FocusRow(gap: buttonGap) {
            if nameIsButton {
                if measuring { namePill(pill) } else { nameButton(pill, moves: moves) }
            } else {
                namePill(pill)
            }
            if nameIsButton {
            } else if measuring {
                changeButton(focused: false)
            } else {
                FocusItem(id: Self.changeNameID, model: focus, moves: moves, action: askName) { changeButton(focused: $0) }
            }
        }
    }

    /// The name, Change name and Create / Save on one line (a breathing row).
    @ViewBuilder private func actionRow(measuring: Bool = false, pill: Double = CreateProfileFit.namePill, up: AnyHashable? = nil) -> some View {
        FocusRow(gap: buttonGap) {
            if nameIsButton, !measuring {
                nameButton(pill, moves: up.map { [.up: $0] } ?? [:])
            } else {
                namePill(pill)
            }
            if measuring {
                if !nameIsButton { changeButton(focused: false) }
                createButton(focused: false)
            } else {
                if !nameIsButton {
                    FocusItem(id: Self.changeNameID, model: focus, moves: up.map { [.up: $0] } ?? [:], action: askName) { changeButton(focused: $0) }
                }
                FocusItem(id: "create", model: focus, moves: up.map { [.up: $0] } ?? [:], action: submit) { createButton(focused: $0) }
            }
        }
    }

    /// iPhone Duo unfolded: the avatars are all in the panel (``CreateProfileDuoSide``), the column shows the profile as it will look.
    private var unfolded: Bool { duo?.side != nil }

    private var picture: some View {
        let side = duo?.pose == .clamshell ? 200.0 : 340
        return ZStack {
            AvatarBadge(avatar: .of(avatar), size: side, iconSize: side / 2).id(avatar).transition(.opacity)
        }
        .animation(.easeInOut(duration: Motion.fade / 1000), value: avatar)
        .duoTravel("avatar", size: side)
    }

    /// Today's layout (``CreateProfileFit/Layout/today``): the avatars in rows of eight (a compact stage four, its column scrolling),
    /// the name row and Create / Save, centred.
    private func today(_ fit: CreateProfileFit.Fit) -> some View {
        // Change name and Create, one above the other, keep their focus air on a compact stage too; above the avatars a focused
        // avatar's reach and the air from the note (CreateProfileFit.headGap)
        CenterColumn(gap: fit.gap) {
            VStack(spacing: stage.px(fit.headGap)) {
                Heading(title: title, sub: note)
                    .staggerEntrance(index: 0)
                avatarGrid
            }
            nameRow()
                .tvFocusSection()
            FocusItem(id: "create", model: focus, action: submit) { createButton(focused: $0) }
                .tvFocusSection()
        }
    }

    /// iPhone Duo's upright inner display: all sixteen avatars in four rows of four, as large as the heading and the line with the name and Create leave
    /// them.
    private func upright(_ fit: CreateProfileFit.Fit) -> some View {
        let area = stage.contentArea(reach: FocusSpacing.pillReach()), columns = 4, rows = Avatar.all.count / columns
        let width = stage.width - 2 * CenterColumnLayout.side(stage), under = 44.0
        let rest = area.height - (parts?.heading ?? 0) - (parts?.actions ?? 0) - under
        // A circle [side] across with its label (its line 34 high), its reach and the focus air over it, for every row
        var side = 190.0
        while side > 120, Double(rows) * (side + CircleRowLayout.labelGap(side) + 36 + CreateProfileFit.rowGap(side)) > rest { side -= 2 }
        let over = stage.px(CreateProfileFit.rowGap(side))
        return VStack(spacing: over) {
            Heading(title: title, sub: note).staggerEntrance(index: 0)
            ForEach(0..<rows, id: \.self) { row in
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Avatar.all[(row * columns)..<((row + 1) * columns)]) { a in
                        FocusItem(id: Self.avatarID(a.index), model: focus, action: { pick(a.index) }) { focused in
                            CircleItem(icon: a.icon, label: a.label, big: false, avatar: a, selected: a.index == avatar, diameter: side, width: width / Double(columns),
                                       focused: focused)
                        }
                        .staggerEntrance(index: min(a.index + 1, Motion.staggerCap))
                    }
                }
            }
            actionRow(pill: max(CreateProfileFit.namePill - max((parts?.actionsWidth ?? 0) - (width - 2 * FocusSpacing.pillReach()), 0), CreateProfileFit.namePillMin),
                      up: Self.avatarID(lastAvatar))
                .padding(.top, stage.px(under) - over)
        }
        .glideRingHost(focusScale: 1.16)
        .entranceScope()
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentAreaPadding(reach: FocusSpacing.pillReach())
        .onAppear { focus.keepColumn(in: "avatar-grid", items: Avatar.all.map { Self.avatarID($0.index) }) }
    }

    /// The one-row layouts (``CreateProfileFit/Layout/row``, ``CreateProfileFit/Layout/rowLine``; owner, 2026-12-15; `OneRow`): the
    /// heading, all avatars in one row scrolling sideways (the focused one kept in view, the cut edges fading over 52 px; ← → wrap at
    /// the ends), then the name row and Create / Save, or all three on one line; [fit]'s gap between them, centred in the content area
    /// with the buttons' focus reach. Down from an avatar: Change name; up from the name row: the avatar the focus came from.
    private func oneRow(_ fit: CreateProfileFit.Fit) -> some View {
        // Unfolded the avatars stand beside or under the column, where the places say
        let back = unfolded ? nil : Self.avatarID(lastAvatar)
        let column = VStack(spacing: stage.px(fit.gap)) {
            // Where no layout fits with the note, the title stays alone (Android `CreateProfileFit.Fit.note`)
            Heading(title: title, sub: fit.note ? note : nil)
                .duoLines()
                .staggerEntrance(index: 0)
                .padding(.bottom, stage.px(fit.headGap - fit.gap))
            if unfolded {
                picture.transition(.identity)
            } else {
                avatars(fit).transition(.identity)
            }
            if fit.layout == .rowLine {
                actionRow(pill: fit.pill, up: back)
                    .tvFocusSection()
            } else {
                // Right from Change name goes on to Create / Save under it, as down does
                nameRow(pill: fit.pill, moves: back.map { [.up: $0, .right: AnyHashable("create")] } ?? [:])
                    .tvFocusSection()
                FocusItem(id: "create", model: focus, moves: [.up: AnyHashable(Self.changeNameID)], action: submit) { createButton(focused: $0) }
                    .tvFocusSection()
            }
        }
        .entranceScope()
        // Where no layout fits (the Retroid Mini, the Pocket Micro) it scrolls in the area, the last resort (L12), as the device page
        // does: the focused avatar or pill is brought into view with the focus air from the cut edges (L13; FirstRunScreens.kt `OneRow`)
        if fit.scrolls {
            let room = max(CircleRowLayout.reach(144), FocusSpacing.pillReach()) + FocusSpacing.air
            // Its items dissolve each on its own: the column holds the avatars' scroll view, which a layer around it would draw empty
            return AnyView(FocusScroll(axis: .vertical, fades: FadeEdges(DeviceDetailsPage.overflowFade), dissolvesWhole: false) {
                column.padding(.vertical, stage.px(room)).frame(maxWidth: .infinity)
            }
            .leavesFocusToItems()
            .contentAreaPadding())
        }
        // Measured at its full height
        return AnyView(column
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentAreaPadding(reach: FocusSpacing.pillReach()))
    }

    /// All avatars of the one-row layouts.
    private func avatars(_ fit: CreateProfileFit.Fit) -> some View {
        let n = Avatar.all.count
        return avatarRow(side: avatarSide, cell: avatarCell) {
            // iPhone Duo's upright area has the room for two rows, which scroll together
            let rows = twoRows(fit) ? 2 : 1, inRow = n / rows
            VStack(alignment: .leading, spacing: stage.px(CreateProfileFit.rowGap)) {
            ForEach(0..<rows, id: \.self) { row in
            HStack(alignment: .top, spacing: stage.px(stage.compact ? AvatarGridLayout.compactGap : AvatarGridLayout.wideGap)) {
                ForEach(Avatar.all[(row * inRow)..<((row + 1) * inRow)]) { a in
                    var moves: [FocusDirection: AnyHashable] = [.down: row == rows - 1 ? AnyHashable(Self.changeNameID) : Self.avatarID(a.index + inRow)]
                    let _ = {
                        if row > 0 { moves[.up] = Self.avatarID(a.index - inRow) }
                        if a.index == row * inRow { moves[.left] = Self.avatarID(a.index + inRow - 1) }
                        if a.index == (row + 1) * inRow - 1 { moves[.right] = Self.avatarID(row * inRow) }
                    }()
                    FocusItem(id: Self.avatarID(a.index), model: focus, moves: moves, action: { pick(a.index) }) { focused in
                        CircleItem(icon: a.icon, label: a.label, big: false, avatar: a, selected: a.index == avatar, diameter: avatarSide, width: avatarCell,
                                   labelGap: CircleRowLayout.labelGap(avatarSide), focused: focused)
                    }
                    .staggerEntrance(index: min(a.index + 1, Motion.staggerCap))
                }
            }
            }
            }
            .glideRingHost(focusScale: 1.16)
        }
    }

    /// Whether a second row of avatars fits under the first on iPhone Duo.
    private func twoRows(_ fit: CreateProfileFit.Fit) -> Bool {
        guard duo != nil, let parts, fit.layout != .today else { return false }
        return CreateProfileFit.height(fit.layout, parts, gap: fit.gap, headGap: fit.headGap, note: fit.note) + CreateProfileFit.rowGap + parts.avatar
            <= stage.contentArea(reach: FocusSpacing.pillReach()).height
    }

    /// All avatars in rows. Up and down move to the same column; left at the start of a row and right at its end
    /// continue in the previous and the next row, and wrap from the last avatar to the first.
    private var avatarGrid: some View {
        let all = Avatar.all
        let rows = stride(from: 0, to: all.count, by: columns).map { Array(all[$0..<min($0 + columns, all.count)]) }
        let k = stage.compactScale
        // The rows keep a focused avatar's reach and the focus air under the names above (CreateProfileFit.rowGap)
        let grid = VStack(spacing: stage.px(CreateProfileFit.rowGap(CreateProfileFit.avatar * k))) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(alignment: .top, spacing: stage.px(AvatarGridLayout.columnGap(stage))) {
                    ForEach(rows[row]) { a in
                        FocusItem(id: Self.avatarID(a.index), model: focus, moves: wrap(a.index), action: { pick(a.index) }) { focused in
                            CircleItem(
                                icon: a.icon, label: a.label, big: false, avatar: a, selected: a.index == avatar,
                                diameter: 144 * k, width: 184 * k, labelGap: CircleRowLayout.labelGap(144 * k),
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
        // Both rows scroll together (a column stays a column) when the stage is narrower than the eight cells, lined up with
        // the status bar (FirstRunScreens.kt `TodayColumn`: both rows' `AvatarRow` share one scroll state)
        return AnyView(avatarRow(side: CreateProfileFit.avatar * k, cell: AvatarGridLayout.cell * k) { grid.glideRingHost(focusScale: 1.16) })
    }

    /// Avatars lined up with the status bar (``LogoRow``; FirstRunScreens.kt `AvatarRow`, owner 2026-12-15): the focused avatar's
    /// ring at the DELOS logo's left edge, the last one's at the clock's right edge. The [side] px circle stands centred in its
    /// [cell], so its ring reaches that much less past the cell's edge. Its places span the screen's width (no side margins).
    private func avatarRow(side: Double, cell: Double, @ViewBuilder _ row: @escaping () -> some View) -> some View {
        let c = CircleRowLayout.self
        let inset = (max(cell, side) - side) / 2
        return LogoRow(start: c.logoStart(safeLeft: stage.safe.leading, side: side, inset: inset),
                       end: c.clockEnd(safeRight: stage.safe.trailing, overhang: c.reach(side) - inset), row: row)
            .duoBand("avatars", trailing: FadeEdge(solid: stage.px(RowFade.endSolid), clear: stage.px(RowFade.endClear)))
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

    static func columnGap(_ stage: Stage) -> Double { stage.compact ? compactGap : wideGap }

    static func columns(_ stage: Stage) -> Int {
        // A stage that is not compact keeps the eight columns and scrolls sideways when they do not fit (`ScrollRow`)
        guard stage.compact else { return 8 }
        let room = stage.width - 2 * CenterColumnLayout.side(stage)
        let gap = columnGap(stage), width = cell * stage.compactScale
        let fit = Int(((room + gap) / (width + gap)).rounded(.down))
        return min(4, max(fit, 2))
    }
}

/// A labelled value that looks like a ``TextPill`` but is not an input (`ValuePill` in DELOS for Android): the text is
/// typed in a dialog, the page shows what is there ([value], or [placeholder] in the muted color while it is empty).
struct ValuePill: View {
    let label: String
    let value: String
    let icon: String
    let placeholder: String
    var width = 520.0
    static let height = 84.0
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
        .frame(width: stage.px(width), height: stage.px(Self.height), alignment: .leading)
        .background {
            GlassShape(Capsule(), tint: colors.surface2)
                .overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
    }
}


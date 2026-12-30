#if DELOS_XBOX
import DelosInput
import DelosXbox
import SwiftUI

extension Symbols {
    static let person = "\u{E4C2}"
    static let cloud = "\u{E1AA}"
}

/// What the XBOX side of the start screen shows now (`XboxStart.kt · XboxStart`): its [content], the account behind it and the player.
@MainActor
struct XboxStart {
    let content: XboxStartContent
    let account: XboxAccountState
    let cloud: Bool

    init(_ world: XboxWorld) {
        account = world.source.account
        content = XboxStartContent(account, kept: world.source.kept, cloud: world.offersCloud)
        cloud = world.cloud
    }

    /// The side has two halves, the consoles and the cloud: with the cloud and a signed-in player, whatever is known of his Game Pass.
    var halves: Bool { content.cloud && account.signedIn == true }

    var focus: XboxStartFocus { XboxStartFocus(content, halves: halves, cloud: halves && cloud, tv: Self.tv) }

    static var tv: Bool {
        #if os(tvOS)
        true
        #else
        false
        #endif
    }

    var sub: String {
        switch content.phase {
        case .setup: L("xbox_start_setup_note")
        case .loading: L("xbox_start_loading_consoles")
        case .ready: L(content.consoles.isEmpty ? "xbox_start_add" : "xbox_start_choose")
        }
    }

    func items(_ colors: DelosColors) -> [StartItem] {
        let add = StartItem(label: L("xbox_add_console"), meta: L("xbox_add_meta"))
        guard content.phase == .setup else {
            return content.consoles.map { StartItem(label: $0.name, meta: $0.model, status: XboxLine.of($0, account).status(colors)) } + [add]
        }
        #if DELOS_XBOX_CLOUD
        return content.cloud ? [add, StartItem(label: L("xbox_side_cloud"), meta: L("xbox_entry_cloud_meta"))] : [add]
        #else
        return [add]
        #endif
    }
}

/// The XBOX side of the start screen under [title] (`XboxStart.kt · XboxStartContent`): a switch (L2 / R2, a tap) between the consoles in circles and
/// the cloud's account (owner, 2026-12-28, prototype `xbox-row-proto`, B). It stands on the heights of [sides], the PC and PlayStation sides, and
/// never changes them. Without an account, or without the cloud, there is no switch; without an account the circles are the ways to sign in.
struct XboxStartSide: View {
    let xbox: XboxWorld
    let focus: FocusModel
    let title: String
    let sides: [StartSide]
    let actions: ShellActions
    @Environment(ShellSide.self) private var side: ShellSide?
    @Environment(\.scenePhase) private var scene
    @Environment(\.xboxLauncher) private var launcher
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let start = XboxStart(xbox), order = start.focus
        StartColumn(title: title, sides: sides) { plan in
            heading(start, order, plan)
        } circles: { plan in
            let still = reduced || XboxStart.tv
            ZStack(alignment: .top) {
                half(start, order, plan)
                    .id(order.cloud)
                    .transition(.directionalFadeThrough(travel: still ? 0 : order.cloud ? 1 : -1, distance: stage.px(Motion.infoSlide)))
            }
            .animation(InfoFade.animation, value: order.cloud)
            .frame(maxWidth: .infinity)
            .frame(height: XboxRow.height(plan).map { stage.px($0) }, alignment: plan.fit.beside ? .center : .top)
        } pill: { plan in
            StartPill(notice: PlatformSide.xbox.notice, place: min(order.line.count + 1, Motion.staggerCap), plan: plan, follows: sides.first?.notice) {
                FocusItem(id: XboxStartFocus.settings, model: focus,
                          moves: order.fromSettings(xbox.lastInLine, xbox.console).map { [.up: AnyHashable($0)] } ?? [:],
                          action: { go { actions.navigator.push(.xboxSettings) } }) { focused in
                    PillButton(label: L("xbox_settings_title"), icon: Symbols.settings, focused: focused)
                }
            }
        }
        .onChange(of: focus.focused, initial: true) { _, now in
            guard let id = now as? String, id.hasPrefix("xbox-"), !order.waiting else { return }
            if order.circles.contains(id) { xbox.console = id }
            if !order.always.contains(id) { xbox.lastInLine = id }
        }
        // Again only where the focused element is gone from both halves, never for the player's own moves
        .onChange(of: Content(phase: start.content.phase, gone: order.gone(focus.focused as? String))) { _, _ in
            // On the profile's chip or a tab the player has left the side's own elements: a list that has loaded takes the focus from nobody
            guard side?.swipe == nil, focus.focused == nil || StartFocus.owner(focus.focused) != nil else { return }
            focus.focus(order.first(actions.startFocusMemory.lastXbox, xbox.console))
        }
        // Also when the app comes back to the front, from another one or from a stream; behind a stream it asks nobody
        .task(id: Shown(active: side?.active == .xbox && scene != .background, signedIn: start.account.signedIn == true)) {
            if side?.active == .xbox, scene != .background, start.account.signedIn == true { xbox.source.shown() }
        }
        #if DELOS_XBOX_CLOUD
        // The cloud's half says what the account may play, also before its library was ever opened
        .task(id: Shown(active: side?.active == .xbox && scene != .background && xbox.cloud, signedIn: start.account.signedIn == true)) {
            if side?.active == .xbox, scene != .background, xbox.cloud, start.halves, start.account.signedIn == true { xbox.library.glance() }
        }
        .task(id: CloudCounting(ended: xbox.library.uncounted, looks: side?.active == .xbox && scene != .background && xbox.cloud && start.halves)) {
            if side?.active == .xbox, scene != .background, xbox.cloud, start.halves { await xbox.library.awaitCount() }
        }
        #endif
        .task(id: xbox.refreshAsked) { await xbox.sayRefreshed(actions.toasts) }
    }

    private struct Content: Equatable { let phase: XboxStartContent.Phase; let gone: String? }
    private struct Shown: Equatable { let active: Bool; let signedIn: Bool }

    @ViewBuilder private func heading(_ start: XboxStart, _ order: XboxStartFocus, _ plan: StartPlan) -> some View {
        #if DELOS_XBOX_CLOUD
        if start.halves {
            XboxHeading(title: title, plan: plan) { segment in
                XboxHalfSwitch(cloud: order.cloud, segment: segment, focus: focus, order: order) { cloud in
                    actions.feedback?.play(.tab)
                    xbox.pick(cloud, focus)
                }
            }
        } else {
            StartHeading(title: title, sub: start.sub, statusRoom: plan.fit.statusRoom).modifier(HeadingHeight(plan: plan))
        }
        #else
        StartHeading(title: title, sub: start.sub, statusRoom: plan.fit.statusRoom).modifier(HeadingHeight(plan: plan))
        #endif
    }

    @ViewBuilder private func half(_ start: XboxStart, _ order: XboxStartFocus, _ plan: StartPlan) -> some View {
        #if DELOS_XBOX_CLOUD
        if order.cloud {
            XboxAccountCircle(plan: plan, player: xbox.source.player ?? XboxPlayer(start.account), focus: focus, moves: order.moves(XboxStartFocus.card)) {
                XboxHandOver.openLibrary(actions)
            }
        } else {
            consoles(start, order, plan)
        }
        #else
        consoles(start, order, plan)
        #endif
    }

    @ViewBuilder private func consoles(_ start: XboxStart, _ order: XboxStartFocus, _ plan: StartPlan) -> some View {
        let items = start.items(colors)
        let width = plan.item(in: items.count)
        if start.content.phase == .loading {
            HStack(alignment: .top, spacing: stage.px(plan.duo ? plan.duoGap : CircleRowLayout.gap)) {
                ForEach(0..<2, id: \.self) { _ in XboxGhostCircle(side: plan.fit.side, item: width, beside: plan.fit.beside) }
            }
        } else {
            CircleRow(beside: plan.beside, duoGap: plan.duoGap, side: plan.fit.side, item: width) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    let console = start.content.phase == .ready && index < start.content.consoles.count ? start.content.consoles[index] : nil
                    let id = order.circles[index]
                    FocusItem(id: id, model: focus, moves: order.moves(id), menu: { console.map(menu) }, action: { open(id, console, start) }) { focused in
                        CircleItem(icon: icon(id, console), label: item.label, element: id, meta: item.meta, selected: console != nil && index == 0, width: width,
                                   labelGap: CircleRowLayout.labelGap(plan.fit.side), beside: plan.fit.beside, scale: plan.scale, status: item.status,
                                   iconAlpha: console.map { glyphAlpha($0.status) } ?? 1, focused: focused)
                    }
                    .id(id)
                    .staggerEntrance(index: min(index + 1, Motion.staggerCap))
                }
            }
        }
    }

    private func icon(_ id: String, _ console: XboxEntry?) -> String {
        if let console { return xboxIcon(console.console.type) }
        return id == XboxStartFocus.entryCloud ? Symbols.cloud : Symbols.addDevice
    }

    private func open(_ id: String, _ console: XboxEntry?, _ start: XboxStart) {
        if let console { return XboxHandOver.play(console, start.account, xbox, launcher, actions) }
        switch id {
        case XboxStartFocus.add: go { actions.navigator.push(.xbox(.consoles)) }
        #if DELOS_XBOX_CLOUD
        case XboxStartFocus.entryCloud: go { actions.navigator.push(.xbox(.notice(.cloud)), focus: XboxPages.first) }
        #endif
        default: go { actions.navigator.push(.xbox(.notice(.console)), focus: XboxPages.first) }
        }
    }

    /// A console's options: its name in DELOS, a new list, and off the start screen (taken back from the toast).
    private func menu(_ console: XboxEntry) -> ContextMenu {
        ContextMenu(title: console.name, items: [
            MenuItem(icon: Symbols.edit, label: L("devices_menu_rename")) {
                actions.renameConsole(console.name, given: console.console.given) { xbox.source.rename(console.id, to: $0) }
            },
            MenuItem(icon: Symbols.refresh, label: L("xbox_menu_refresh")) { xbox.refresh() },
            MenuItem(icon: Symbols.close, label: L("xbox_menu_remove"), danger: true) {
                let undo = xbox.source.remove(console.id)
                actions.startFocusMemory.lastXbox = nil
                actions.toasts.show(L("xbox_removed", console.name), icon: Symbols.checkCircle, action: ToastAction(label: L("profile_undo")) { undo() })
            },
        ], below: true)
    }
}

/// The heights the other sides' parts have, which this side's keep whatever stands in them (`XboxHalves.kt · XboxRow`), stage px.
enum XboxRow {
    /// The circles with their texts; nil on iPhone Duo, whose column gives the row its height.
    static func height(_ plan: StartPlan) -> Double? {
        guard let parts = plan.parts, !plan.duo else { return nil }
        let side = plan.fit.side
        return plan.fit.beside ? max(side, parts.beside) : side + CircleRowLayout.labelGap(side) + parts.below
    }

    /// The heading with the note and the status line under it.
    static func heading(_ plan: StartPlan) -> Double? { plan.parts.map { $0.heading + StartFit.statusGap + plan.fit.statusRoom } }
}

private struct HeadingHeight: ViewModifier {
    let plan: StartPlan
    @Environment(\.stage) private var stage
    func body(content: Content) -> some View { content.frame(height: XboxRow.heading(plan).map { stage.px($0) }, alignment: .top) }
}

/// A circle's place while the list is on its way: its bone, breathing. No focus (`XboxStart.kt · GhostCircle`).
struct XboxGhostCircle: View {
    let side: Double
    var item: Double?
    var beside = false
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let circle = ZStack {
            GlassShape(Circle(), tint: colors.surface2).overlay(Circle().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
            TimelineView(.ambient(paused: !LightLook.loops(reduced: reduced))) { context in
                // 2.6 s from .55 to 1 and as long back
                let turn = context.date.timeIntervalSinceReferenceDate / 2.6, way = abs(turn.truncatingRemainder(dividingBy: 2) - 1)
                SymbolView(symbol: Symbols.consoleXbox, size: side * 96 / 220, color: colors.text.opacity(0.3))
                    .opacity(LightLook.loops(reduced: reduced) ? 0.55 + 0.45 * (0.5 - 0.5 * cos(way * .pi)) : 1)
            }
        }
        .frame(width: stage.px(side), height: stage.px(side))
        if beside {
            HStack(spacing: stage.px(CircleRowLayout.labelGap(side))) { circle; Color.clear.frame(width: stage.px(180), height: 1) }
        } else {
            circle.frame(width: stage.px(max(item ?? CircleRowLayout.itemWidth, side)))
        }
    }
}

#if DELOS_XBOX_CLOUD
/// Where the switch stands: in the middle between the greeting's letters and a focused circle's reach, with at least [air] on both sides (stage px).
enum XboxSwitchFit {
    /// Its segments: 46 instead of the shared 54, so that the greeting and the circles stay where the other sides have them.
    static let segment = 46.0, air = 20.0
    /// The track around its segments: 5 of padding above and under, and its line.
    static let track = 12.0

    /// The segments' height in [room] stage px, never lower than their [text] with a little air.
    static func segment(_ room: Double, text: Double) -> Double { max(min((room - track - 2 * air).rounded(.down), segment), text + 4) }
}

/// The greeting of the XBOX side, as high as the other sides' whatever stands in it ([plan]'s parts). The halves' switch takes the place of the note;
/// it reaches into the gap over the circles (`XboxHalves.kt · XboxHeading`).
private struct XboxHeading<Switch: View>: View {
    let title: String
    let plan: StartPlan
    @ViewBuilder let halves: (Double) -> Switch
    @State private var letters = 0.0
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo

    var body: some View {
        let k = stage.scale
        if duo?.pose == .clamshell {
            VStack(spacing: stage.px(XboxSwitchFit.air)) {
                Heading(title: title, small: true).staggerEntrance(index: 0)
                halves(XboxSwitchFit.segment)
            }
        } else if let height = XboxRow.heading(plan), let parts = plan.parts {
            let row = plan.fit.beside ? (max(plan.fit.side, parts.beside) - plan.fit.side) / 2 : 0
            let end = height + plan.fit.gapTop + row - CircleRowLayout.reach(plan.fit.side)
            Heading(title: title, small: true).staggerEntrance(index: 0)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: Double.self) { $0.size.height / k } action: { letters = $0 }
                .frame(maxWidth: .infinity)
                .frame(height: stage.px(height), alignment: .top)
                .overlay(alignment: .top) {
                    if letters > 0 {
                        halves(XboxSwitchFit.segment(end - letters, text: stage.textStagePx(22) * 1.2))
                            .fixedSize()
                            .frame(height: stage.px(end - letters))
                            .offset(y: stage.px(letters))
                    }
                }
                .zIndex(1)
        }
    }
}

/// The switch between the halves: L2 and R2 beside it, or on Apple TV, whose remote has neither, segments that take the focus.
private struct XboxHalfSwitch: View {
    let cloud: Bool
    let segment: Double
    let focus: FocusModel
    let order: XboxStartFocus
    let onPick: (Bool) -> Void

    var body: some View {
        SegmentedSwitch(options: [L("xbox_side_consoles"), L("xbox_side_cloud")], selected: cloud ? 1 : 0, onSelect: { onPick($0 == 1) }, segment: segment,
                        badges: XboxStart.tv ? nil : (.leftTrigger, .rightTrigger),
                        focus: XboxStart.tv ? (focus, order.switches) : nil)
            .staggerEntrance(index: 1)
    }
}
#endif
#endif

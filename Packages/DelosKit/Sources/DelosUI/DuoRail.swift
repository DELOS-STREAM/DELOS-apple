import DelosData
import DelosInput
import SwiftUI

/// The rail's places, stage pixels (the prototype's), measured from the top and the bottom of ``Duo/main``, so they are the same closed and
/// open.
enum DuoRailLayout {
    /// A button's side, and the gap to the next one. Back is a little higher than wide (owner, 2026-12-25), and so are the navigation's.
    static let button = 84.0, gap = 20.0, back = 108.0
    /// A button's symbol.
    static let icon = 36.0
    /// The clock's line, the gap under it, and the network, the battery and its charge together.
    static let clock = 28.0, clockGap = 18.0, status = 76.0, statusGap = 28.0
    /// The navigation's buttons in their capsule.
    static let navButton = 72.0, navHeight = 82.0, navGap = 6.0
    /// From the bottom of the area to the last button. The hint row's centre line is that button's.
    static let bottom = 36.0
    /// The top line: DELOS's name with the PC, or which settings these are.
    static let headerTop = 48.0, header = 56.0
    static var headerEnd: Double { headerTop + header }
    /// From a button's trailing edge to the name that shows beside it.
    static let tipX = button + 20

    /// Where Back stands from the top; without it the navigation begins there.
    static var first: Double { Duo.railTop + clock + clockGap + status + statusGap }
    /// The navigation's height with [count] buttons.
    static func nav(_ count: Int) -> Double { StatusBarLayout.navWidth(buttons: count, button: navHeight, gap: navGap) }
    /// The room the row of hints takes at the bottom, stage pixels: ``button`` high on the last button's line.
    static var footer: Double { bottom + button }
}

/// iPhone Duo's rail (docs/ARCHITECTURE.md, "iPhone Duo"): the clock, the network, the battery, Back, the navigation in one capsule and, at the
/// bottom, the screen's own buttons and the side menu's, one above the other at the trailing edge under the camera; DELOS's name with the
/// PC at the top of the column. It takes the place of ``TopBar``, whose values it shows.
///
/// With a controller Back and the buttons at the bottom go, as on every other device: the controller has a button for each and the hint
/// row names it. The navigation stays, the focus reaches it.
struct DuoRail: View {
    let bar: TopBar
    var actions: [DuoRailAction] = []
    /// The screen has the side menu; [onMenu] opens it.
    let menu: Bool
    let onMenu: @MainActor () -> Void
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        if let rail = duo?.rail {
            let touch = ControllerGlyphs.shared.kind != .controller
            ZStack(alignment: .topTrailing) {
                header
                VStack(spacing: 0) {
                    clock
                    DuoRailStatus(wifi: bar.wifi, battery: bar.battery, cellularName: bar.cellularName)
                        .frame(height: stage.px(DuoRailLayout.status))
                        .padding(.top, stage.px(DuoRailLayout.clockGap))
                        .padding(.bottom, stage.px(DuoRailLayout.statusGap))
                    if touch, let back = bar.onBack {
                        DuoRailButton(icon: Symbols.arrowBack, label: L("shell_hint_back"), height: DuoRailLayout.back, action: back)
                            .padding(.bottom, stage.px(DuoRailLayout.gap))
                            .transition(arrival)
                    }
                    if let navigation = bar.navigation {
                        TopNav(buttons: navigation.buttons, focus: navigation.focus, buttonSize: DuoRailLayout.navButton, buttonHeight: DuoRailLayout.navHeight, rail: true)
                            .id(ObjectIdentifier(navigation.focus))
                            .transition(arrival)
                    }
                    Spacer(minLength: 0)
                    VStack(spacing: stage.px(DuoRailLayout.gap)) {
                        if touch {
                            ForEach(actions) { item in
                                DuoRailButton(icon: item.icon, label: item.label, action: item.run).transition(arrival)
                            }
                            if menu {
                                DuoRailButton(icon: Symbols.menu, label: L("shell_hint_menu"), action: onMenu).transition(arrival)
                            }
                        }
                    }
                }
                .padding(.top, stage.px(Duo.railTop))
                .padding(.bottom, stage.px(DuoRailLayout.bottom))
                .frame(width: rail.width)
                .animation(reduced ? .easeOut(duration: Motion.fade / 1000) : Motion.out(Motion.rowIn), value: Shown(
                    touch: touch, back: bar.onBack != nil, navigation: bar.navigation != nil, actions: actions.map(\.id), menu: menu))
            }
        }
    }

    /// What decides which elements the rail has: a change glides.
    private struct Shown: Equatable {
        let touch: Bool, back: Bool, navigation: Bool
        let actions: [String]
        let menu: Bool
    }

    private var arrival: AnyTransition { reduced ? .opacity : .opacity.combined(with: .scale(scale: Motion.popFromScale)) }

    private var header: some View {
        HStack(spacing: stage.px(18)) {
            if bar.brand {
                Brand()
                if let pc = bar.pc { PcPill(name: pc.name, online: pc.online) }
                if let badge = bar.badge { BadgePill(text: badge) }
            }
        }
        .frame(height: stage.px(DuoRailLayout.header))
        .padding(.top, stage.px(DuoRailLayout.headerTop))
        .padding(.leading, stage.px(Duo.margin))
        .padding(.trailing, stage.px(stage.safe.trailing + DuoRailLayout.gap))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var clock: some View {
        TimelineView(.everyMinute) { context in
            Text(verbatim: StatusClock.text(context.date, format: bar.clock, locale: .autoupdatingCurrent))
                .font(DelosFonts.figtree(stage.tpx(DuoRailLayout.clock), .semibold).monospacedDigit())
                .foregroundStyle(colors.text.color)
                .lineLimit(1)
                .fixedSize()
        }
        .frame(height: stage.px(DuoRailLayout.clock))
    }
}

/// The network and the battery side by side, and the charge under them. Without Wi-Fi the mobile network's name stands in the network's
/// place, as in iOS's own bar.
private struct DuoRailStatus: View {
    let wifi: WifiStatus
    let battery: BatteryStatus?
    let cellularName: String?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        VStack(spacing: stage.px(12)) {
            HStack(spacing: stage.px(12)) {
                if wifi == .none, let cellularName {
                    text(cellularName, 22)
                } else {
                    SymbolView(symbol: wifi.icon, size: 32, color: colors.text)
                }
                if let battery { BatteryIndicator(battery: battery) }
            }
            .frame(height: stage.px(32))
            if let battery { text(battery.percent, 21) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .combine)
    }

    private func text(_ text: String, _ size: Double) -> some View {
        Text(verbatim: text)
            .font(DelosFonts.figtree(stage.tpx(size), .semibold).monospacedDigit())
            .foregroundStyle(colors.text.color)
            .lineLimit(1)
            .fixedSize()
    }
}

/// A button of the rail, round or higher than wide. A long press shows its name (``RailName``) and does nothing more.
struct DuoRailButton: View {
    let icon: String
    let label: String
    var height = DuoRailLayout.button
    let action: @MainActor () -> Void
    @State private var named = false
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        Button {
            if !named { action() }
        } label: {
            SymbolView(symbol: icon, size: DuoRailLayout.icon, color: colors.text)
                .frame(width: stage.px(DuoRailLayout.button), height: stage.px(height))
                .background { ChromeGlass(Capsule()) }
                .contentShape(Capsule())
        }
        .pressButton()
        .modifier(RailName(label: label, named: $named))
        .accessibilityLabel(label)
    }
}

/// The rail's elements have only a symbol: a finger held on one shows its name beside it, as the focus does with a controller. [named] is
/// true from then until a moment after the finger lifts, so the lift does not also press the element.
struct RailName: ViewModifier {
    let label: String
    var on = true
    @Binding var named: Bool
    @GestureState private var held = false
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    /// Longer than an element's press takes to act (``Motion/press``).
    private static let lingers = Duration.milliseconds(300)

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .trailing) {
                if named, on {
                    NavTip(label: label)
                        .offset(x: -stage.px(DuoRailLayout.tipX))
                        .transition(NavTip.transition(reduced: reduced, slide: .offset(x: stage.px(Motion.rise))))
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeOut(duration: Motion.exit / 1000), value: named)
            #if !os(tvOS)
            .simultaneousGesture(on ? LongPressGesture(minimumDuration: ItemTouch.menuHold).sequenced(before: DragGesture(minimumDistance: 0))
                .updating($held) { value, held, _ in if case .second = value { held = true } } : nil)
            #endif
            .onChange(of: held) { _, now in
                if now { return named = true }
                Task { @MainActor in
                    try? await Task.sleep(for: Self.lingers)
                    if !held { named = false }
                }
            }
    }
}

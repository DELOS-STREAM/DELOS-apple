import DelosData
import Observation
import SwiftUI

/// The sides of the start screen, from left to right, and everything their looks differ in (`side/PlatformSide.kt`): the tab's logo and label, the
/// notice under the settings pill (a console's is its trademark and non-affiliation notice), the palette, the launch tunnel's colours and the
/// background. What a side's screens hold is its own.
enum PlatformSide: Int, CaseIterable, Sendable {
    /// The PCs, in the palette the player picked.
    case pc
    /// The PlayStation consoles: DELOS in PlayStation blue, in the player's dark or light theme.
    case playStation
    #if DELOS_XBOX
    /// The XBOX consoles: DELOS in XBOX green, in the player's dark or light theme.
    case xbox
    #endif

    /// The sides this app shows now.
    static var shown: [PlatformSide] {
        #if DELOS_XBOX && DEBUG
        // -DelosXbox NO: the two sides of a build without the part
        if DemoFilm.on { return [.pc, .playStation] }
        if UserDefaults.standard.object(forKey: "DelosXbox") != nil, !UserDefaults.standard.bool(forKey: "DelosXbox") { return [.pc, .playStation] }
        #endif
        return allCases
    }

    var logo: String {
        switch self {
        case .pc: Symbols.desktopWindows
        case .playStation: Symbols.playstationMark
        #if DELOS_XBOX
        case .xbox: Symbols.xboxMark
        #endif
        }
    }

    var label: String {
        switch self {
        case .pc: L("ps_mode_pc")
        case .playStation: L("ps_mode_playstation")
        #if DELOS_XBOX
        case .xbox: L("xbox_name")
        #endif
        }
    }

    var notice: String {
        switch self {
        case .pc: L("devices_start_notice")
        case .playStation: L("ps_notice")
        #if DELOS_XBOX_CLOUD
        case .xbox: L("xbox_notice")
        #elseif DELOS_XBOX
        case .xbox: L("xbox_notice_console")
        #endif
        }
    }

    @MainActor func colors(_ appearance: Appearance, dark: Bool) -> DelosColors {
        switch self {
        case .pc:
            var look = appearance
            if dark != appearance.showsDark { look.theme = dark ? .dark : .light }
            return DelosColors(look)
        case .playStation: return .playStation(dark: dark)
        #if DELOS_XBOX
        case .xbox: return .xbox(dark: dark)
        #endif
        }
    }

    /// The side that colours what lies over a stream's video: the stream's own, whichever side the start screen shows; without a stream that one.
    static func overVideo(stream: PlatformSide?, shown: PlatformSide) -> PlatformSide { stream ?? shown }

    /// What the launch tunnel is painted with, where the passage wears [colors] (`tunnelColours`).
    func tunnelColours(_ colors: DelosColors) -> TunnelColours {
        switch self {
        case .pc: TunnelColours(colors)
        case .playStation: .playStation
        #if DELOS_XBOX
        case .xbox: .xbox
        #endif
        }
    }

    /// The scenes between the shell and a stream (its loader, its exit) are dark in the light theme too (docs/DESIGN_SYSTEM.md of DELOS for
    /// Android, C3).
    var darkPassage: Bool { self != .pc }

    /// The side's own background in place of the player's. It fades in over the sides left of it, so it is opaque.
    @MainActor @ViewBuilder func background(dark: Bool) -> some View {
        switch self {
        case .pc: EmptyView()
        case .playStation: PlayStationBackground(dark: dark)
        #if DELOS_XBOX
        case .xbox: XboxBackground(dark: dark)
        #endif
        }
    }
}

/// Which ``PlatformSide`` the start screen shows, and with it the palette and the background of the whole shell (`side/ShellSide.kt`). The switch
/// at the top of the start screen, a swipe and L1 / R1 change it; a console's screens keep theirs on.
@MainActor @Observable
final class ShellSide {
    var active = PlatformSide.pc
    /// Counts the swipes: one that was ended moves and settles nothing any more.
    @ObservationIgnored private var turn = 0
    /// How a let-go swipe glides: the change, then what follows once it has come to rest (a test gives its own).
    @ObservationIgnored var glide: @MainActor (Animation, @escaping @MainActor () -> Void, @escaping @MainActor () -> Void) -> Void = { animation, change, done in
        withAnimation(animation, change, completion: done)
    }
    /// What a let-go swipe does as it comes to rest; nil while none settles.
    @ObservationIgnored private var landing: (@MainActor () -> Void)?
    /// Where a touch swipe between the start screen's pages is, in pages of ``PlatformSide/shown``, while the finger moves it or it settles; nil
    /// otherwise. The backgrounds and the palette follow it.
    var swipe: Double?
    /// The sides' backgrounds: a console's fades in over the ones left of it and out again.
    let fades: SideFades

    init(_ active: PlatformSide = .pc) {
        self.active = active
        fades = SideFades(active)
    }

    /// A finger takes the pages; the number its moves belong to, nil while the swipe before still settles.
    func beginSwipe() -> Int? {
        guard landing == nil else { return nil }
        turn += 1
        swipe = Double(page)
        return turn
    }

    func moveSwipe(_ own: Int, to position: Double) {
        if own == turn, landing == nil, swipe != nil { swipe = position }
    }

    /// The finger is gone: the pages glide to [page], then [land] gets its side and the swipe is over.
    func settleSwipe(_ own: Int, on page: Int, _ animation: Animation, land: @escaping @MainActor (PlatformSide) -> Void) {
        guard own == turn, landing == nil, swipe != nil else { return }
        landing = { [weak self] in
            guard let self else { return }
            land(PlatformSide.shown[WorldSwipe.wrapped(page, PlatformSide.shown.count)])
            endSwipe()
        }
        // Where nothing animates, SwiftUI may say that it is done before it makes the change: that swipe has landed and moves no more
        glide(animation, { [weak self] in if let self, own == turn { swipe = Double(page) } }, { [weak self] in if let self, own == turn { landSwipe() } })
    }

    /// A swipe that settles is at its page now: nothing may wait for an animation nobody sees.
    func landSwipe() {
        let land = landing
        landing = nil
        land?()
    }

    /// The pages stand on the active side, whatever a finger or a settling swipe was about to do.
    func endSwipe() {
        turn += 1
        landing = nil
        if swipe != nil { swipe = nil }
    }

    /// The side whose look shows: the page a swipe is nearest to, else the active one.
    var preview: PlatformSide {
        guard let swipe else { return active }
        let sides = PlatformSide.shown
        return sides[WorldSwipe.page(swipe, count: sides.count)]
    }

    var page: Int { PlatformSide.shown.firstIndex(of: active) ?? 0 }

    /// The side L1 (-1) or R1 (+1) goes to. Two sides end at each other: the shoulder of the side that shows leaves the focus where it is. More of
    /// them go round: past the last one comes the first (owner, 2026-12-27; `DeviceScreens.kt:152`).
    func beside(_ step: Int) -> PlatformSide {
        let sides = PlatformSide.shown, next = page + step
        return sides.count > 2 ? sides[WorldSwipe.page(Double(next), count: sides.count)] : sides[min(max(next, 0), sides.count - 1)]
    }
}

/// How much of each side's background shows while the start screen changes sides (`side/SideFades.kt`). The backgrounds lie over each other in the
/// sides' order and only the topmost one ever fades, over an opaque one: two half-transparent pictures over each other would show the dark base
/// between them. The first side has no layer of its own to fade: it lies under all of them.
@MainActor @Observable
final class SideFades {
    /// The opacity each side's background is at or on its way to.
    private(set) var shade: [PlatformSide: Double]
    /// The backgrounds that have come to rest whole: they hide every side left of them.
    private(set) var whole: Set<PlatformSide>
    /// The backgrounds that fade out: they stay drawn until their fade ends (their ``shade`` is 0 already).
    private(set) var leaving: Set<PlatformSide> = []
    @ObservationIgnored private var target: PlatformSide

    init(_ active: PlatformSide) {
        target = active
        shade = [active: 1]
        whole = active == .pc ? [] : [active]
    }

    func alpha(_ side: PlatformSide) -> Double { side == .pc ? 1 : shade[side] ?? 0 }

    /// Whether an opaque background of a side further right hides [side]'s.
    func covered(_ side: PlatformSide) -> Bool { whole.contains { $0.rawValue > side.rawValue } }

    /// Whether [side]'s background is drawn.
    func shows(_ side: PlatformSide) -> Bool { !covered(side) && (alpha(side) > 0 || leaving.contains(side)) }

    /// Turns to [active], cross-fading with [animation] (nil: at once).
    func turn(to active: PlatformSide, _ animation: Animation?) {
        target = active
        let own = alpha(active)
        // Under an opaque background it is there at once, and that one fades out over it
        let instant = animation == nil || covered(active)
        for upper in PlatformSide.allCases where upper.rawValue > active.rawValue && (alpha(upper) > 0 || whole.contains(upper)) {
            whole.remove(upper)
            guard let animation else { shade[upper] = 0; leaving.remove(upper); continue }
            leaving.insert(upper)
            withAnimation(animation) { shade[upper] = 0 } completion: { [self] in if alpha(upper) == 0 { leaving.remove(upper) } }
        }
        guard active != .pc else { return dropLower() }
        leaving.remove(active)
        guard let animation, !instant, own < 1 else {
            shade[active] = 1
            whole.insert(active)
            return dropLower()
        }
        withAnimation(animation) { shade[active] = 1 } completion: { [self] in
            guard target == active else { return }
            whole.insert(active)
            dropLower()
        }
    }

    /// The backgrounds under the one that came to rest have nothing to show any more.
    private func dropLower() {
        for lower in PlatformSide.allCases where lower != .pc && lower.rawValue < target.rawValue {
            shade[lower] = 0
            whole.remove(lower)
            leaving.remove(lower)
        }
    }

    /// The opacity of the background of page [page] of [count] while a finger holds the pages at [position]: of the two neighbours it stands between
    /// the upper one fades over the lower one, and the first page lies under all.
    nonisolated static func swiped(_ page: Int, position: Double, count: Int) -> Double {
        if page == 0 { return 1 }
        // Two pages end in a rubber band: past an end nothing more fades
        let position = count > 2 ? position : min(max(position, 0), Double(count - 1))
        let floor = position.rounded(.down), share = position - floor
        let before = WorldSwipe.wrapped(Int(floor), count), after = (before + 1) % count
        if share == 0 { return page == before ? 1 : 0 }
        if page == max(before, after) { return page == after ? share : 1 - share }
        return page == min(before, after) ? 1 : 0
    }
}

/// The touch swipe between the start screen's sides: where the pages are for a drag, and which page a let-go drag settles on (`StartWorldSwipe.kt`).
/// Three sides and more go round, so a position there has no bounds; two of them, and the benchmark's slides, end at the first and the last page.
enum WorldSwipe {
    /// The position, in pages, for a drag of [dx] points across pages [width] points wide that started on page [from] of [count]: 1:1 with the
    /// finger, past an end a rubber band of a quarter (the gallery's).
    static func position(from page: Int, dx: Double, width: Double, count: Int) -> Double {
        guard width > 0 else { return Double(page) }
        let raw = Double(page) - dx / width, last = Double(count - 1)
        if count > 2 { return raw }
        if raw < 0 { return raw * 0.25 }
        return raw > last ? last + (raw - last) * 0.25 : raw
    }

    /// Which of [count] pages shows most at [position]: the next one from halfway on.
    static func page(_ position: Double, count: Int) -> Int {
        let nearest = Int((position + 0.5).rounded(.down))
        return count > 2 ? wrapped(nearest, count) : min(max(nearest, 0), count - 1)
    }

    /// Where [page] of [count] stands at [position], in page widths; of pages going round on whichever side it is nearer.
    static func offset(_ page: Int, position: Double, count: Int) -> Double {
        let way = Double(page) - position
        guard count > 2 else { return way }
        let half = Double(count) / 2, turned = (way + half).truncatingRemainder(dividingBy: Double(count))
        return (turned < 0 ? turned + Double(count) : turned) - half
    }

    static func wrapped(_ page: Int, _ count: Int) -> Int { ((page % count) + count) % count }

    /// The place a swipe that began on page [from] and was let go at [position] settles on, one page away at most (`StartWorldSwipe.turn`): a flick
    /// whose coast ([predictedDx], about half a second of motion) covers 0.15 of a page goes its way (Android: 0.3 of a page a second); otherwise a
    /// drag of a fifth of a page turns it and a shorter one goes back (owner, 2026-12-16: half a page was far too much). Of pages going round it may
    /// lie past an end (``wrapped(_:_:)``).
    static func target(from page: Int, position: Double, predictedDx: Double, width: Double, count: Int) -> Int {
        let last = Double(count - 1)
        let position = count > 2 ? position : min(max(position, 0), last)
        let moved = position - Double(page)
        let to: Int = if width > 0, abs(predictedDx) > width * 0.15 {
            predictedDx < 0 ? Int(position.rounded(.down)) + 1 : Int(position.rounded(.up)) - 1
        } else if abs(moved) >= 0.2 - 1e-9 {
            moved > 0 ? page + 1 : page - 1
        } else {
            page
        }
        let near = min(max(to, page - 1), page + 1)
        return count > 2 ? near : min(max(near, 0), count - 1)
    }
}

/// The visible width of the sides' switch (stage px; `SideSwitch.kt · SideSwitchWidth`): the L1 and R1 badges (their 14 px padding, 1 px border and
/// their ``ShoulderLabel/outset`` toward the tabs) and the tabs (5 px outside, 25 px padding, a ``SettingsLayout/tabIcon`` glyph, 14 apart from the
/// label), from the measured label widths.
enum SideSwitchWidth {
    private static func badges(_ shoulder: Double) -> Double { 2 * (2 * 14 + 2 + shoulder) + 2 * ShoulderLabel.outset }
    private static func tab(_ label: Double) -> Double { 2 * 5 + 2 * 25 + SettingsLayout.tabIcon + 14 + label }

    static func row(_ labels: [Double], shoulder: Double) -> Double { badges(shoulder) + labels.reduce(0) { $0 + tab($1) } }

    /// The same with the longest label alone, the others' tabs only their icons (18 at their sides); without a [shoulder] no badges.
    static func icons(_ labels: [Double], shoulder: Double?) -> Double {
        (shoulder.map(badges) ?? 0) + tab(labels.max() ?? 0) + Double(labels.count - 1) * (2 * 5 + 2 * 18 + SettingsLayout.tabIcon)
    }
}

/// What a header with a screen's own tabs on its line gives up, in this order, so that the selected tab's label is never cut (owner, 2026-12-27;
/// `StatusBarFit.kt · HeaderStep`): the labels of the other tabs, the logo's wordmark, the battery's percentage, the tabs' L1 / R1 badges.
enum HeaderStep: Int, CaseIterable, Comparable, Sendable {
    case full, icons, noWordmark, noPercent, noShoulders
    static func < (a: HeaderStep, b: HeaderStep) -> Bool { a.rawValue < b.rawValue }

    /// The first step in which [tabs] fit between the bar's clusters: [room] is what they leave in a step; the last one where none does.
    static func fitting(_ tabs: HeaderTabs, room: (HeaderStep) -> Double) -> HeaderStep {
        allCases.first { step in
            guard step < tabs.last else { return step == tabs.last }
            return tabs.width(step) <= room(step) - 2 * tabs.gap
        } ?? tabs.last
    }
}

/// The widths of a tab row on the bar's line, stage px: with every label ([full]), with the longest one as the selected tab's ([icons], so the step
/// does not change with the selection) and that without the badges ([bare]); [gap]: its air to the bar's clusters; [last]: the furthest the header
/// goes for them (two tabs only lose their labels, as before there was a third).
struct HeaderTabs: Equatable {
    let full, icons, bare, gap: Double
    var last = HeaderStep.noShoulders

    func width(_ step: HeaderStep) -> Double {
        switch step {
        case .full: full
        case .noShoulders: bare
        case .icons, .noWordmark, .noPercent: icons
        }
    }
}

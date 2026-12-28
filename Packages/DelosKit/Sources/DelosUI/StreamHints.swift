import DelosData
import DelosInput
import Observation
import SwiftUI

/// The stream's first-use hints (owner, 2026-12-16; Android `StreamHints.android.kt`, `StreamMenuRoot.kt:506`): a second after the
/// first picture, how the input in hand opens the stream menu (bottom centre, where the menu opens) and, on a PlayStation stream, its
/// PS, touchpad and Create buttons (centred). The menu has its own dock tour; completing it unlocks the Guide hint in the game.
@MainActor
@Observable
final class StreamFirstUseHints {
    /// The stream's hints shown now, the newest last.
    private(set) var shown: [(kind: HintKind, content: HintContent)] = []
    private(set) var tour: TourRun?
    /// The tour never begins (the interface test's preview of the menu).
    @ObservationIgnored var held = false

    var tourStep: StreamMenuTour.Step? {
        guard let tour, !tour.ended, !tour.trying else { return nil }
        return tour.step
    }

    /// The first picture shows: the hints that are due appear (`StreamHints.show`).
    func streamStarted(input: TutorialInput, device: TutorialDevice, side: PlatformSide) {
        var due: [(kind: HintKind, content: HintContent)] = []
        if shows(.stream) { due.append((.stream, FirstUseHintTexts.stream(input, device))) }
        if side == .playStation, shows(.playStation), let content = FirstUseHintTexts.playStation(input, device) { due.append((.playStation, content)) }
        #if DELOS_XBOX
        if side == .xbox, shows(.xbox), let content = FirstUseHintTexts.xbox(input, device) { due.append((.xbox, content)) }
        #endif
        for hint in due where FirstUseHintHost.preview != hint.kind { FirstUseHintStore.shown(hint.kind) }
        shown.append(contentsOf: due)
    }

    /// The hint of how the menu opens, kept while the menu stands there anyway.
    @ObservationIgnored private var withheld: (kind: HintKind, content: HintContent)?

    /// The menu's tiles stay on iPhone Duo's clamshell ([stays]) or do not any more: the hint of how the menu opens waits for a pose where
    /// it does open, without counting as read.
    func menuStands(_ stays: Bool) {
        if stays {
            withheld = shown.first { $0.kind == .stream } ?? withheld
            shown.removeAll { $0.kind == .stream }
        } else if let hint = withheld {
            withheld = nil
            shown.append(hint)
        }
    }

    private func shows(_ kind: HintKind) -> Bool { FirstUseHintHost.preview == kind || FirstUseHintStore.shows(kind) }

    /// [kind] ended: its feature was used, or it was closed.
    func finish(_ kind: HintKind) {
        guard shown.contains(where: { $0.kind == kind }) else { return }
        shown.removeAll { $0.kind == kind }
        if FirstUseHintHost.preview != kind { FirstUseHintStore.finish(kind) }
    }

    /// Guide goes away when the menu returns, without marking it read (Android `StreamHints.android.kt`).
    func menuOpened() {
        finish(.stream)
        shown.removeAll { $0.kind == .guide }
    }

    /// A command of the stream while the menu is closed: B (and the remote's Back where it is not the hint's lesson) closes the newest
    /// hint and goes no further (`StreamHints.onKey`).
    func close(on command: MenuCommand, fromRemote: Bool) -> Bool {
        guard let newest = shown.last else { return false }
        let action = FirstUseHints.key(command, fromRemote: fromRemote, backIsAction: newest.content.backIsAction)
        if action == .act, newest.kind == .guide { finish(.guide) }
        guard action == .close else { return false }
        finish(newest.kind)
        return true
    }

    func beginTour(tiles: [BarItem], focus: FocusModel) {
        let forced = FirstUseHintHost.preview == .streamMenu
        guard tour == nil, !held, forced || !FirstUseHintStore.done(.streamMenu) else { return }
        let run = TourRun(steps: StreamMenuTour.steps(tiles.map { ($0, $0.page != nil) }),
                          start: forced ? 0 : FirstUseHintStore.step(.streamMenu))
        guard !run.ended else { return }
        tour = run
        focus.focus(run.step.item.id)
    }

    /// What has the focus as the menu opens: the tile its tour explains, else [resume].
    func entry(_ resume: String) -> String { tourStep?.item.id ?? resume }

    private func persistTour() {
        guard let tour, FirstUseHintHost.preview != .streamMenu else { return }
        if tour.ended { FirstUseHintStore.finish(.streamMenu) }
        else { FirstUseHintStore.pause(.streamMenu, tour.index) }
    }

    func tourMove(_ key: TourKey, focus: FocusModel) {
        guard tourStep != nil else { return }
        switch key {
        case .next: tour?.next()
        case .back: tour?.back()
        case .end: tour?.end()
        default: return
        }
        persistTour()
        if let step = tourStep { focus.focus(step.item.id) }
    }

    func tourActivate(_ item: BarItem, focus: FocusModel) -> Bool {
        guard let step = tourStep else { return true }
        guard item == step.item else { return false }
        if step.kind == .try { tour?.tried() }
        else { tourMove(.next, focus: focus) }
        return true
    }

    func tourPageClosed(focus: FocusModel) {
        guard tour?.trying == true else { return }
        tour?.pageClosed()
        persistTour()
        if let step = tourStep { focus.focus(step.item.id) }
    }

    func menuClosed() {
        tour?.pageClosed()
        persistTour()
        tour = nil
    }

    func showGuide(input: TutorialInput, device: TutorialDevice, side: PlatformSide) {
        let forced = FirstUseHintHost.preview == .guide
        guard side != .playStation, forced || FirstUseHintStore.done(.streamMenu), shows(.guide),
              shown.isEmpty, let content = FirstUseHintTexts.guideHint(input, device) else { return }
        if !forced { FirstUseHintStore.shown(.guide) }
        shown.append((.guide, content))
    }
}

/// The stream's hints over the picture (`StreamHints.android.kt · HintScrim`), with one even dim under all of them.
struct StreamHintLayers: View {
    let hints: StreamFirstUseHints
    let menuOpen: Bool
    /// iPhone Duo's window: the hints stand on one side of the fold, by the edge they speak of.
    var duo: StreamDuo?
    /// The menu's tiles stay on the clamshell's lower half: the hints stand on the picture's.
    var stays = false
    @Environment(\.reducedMotion) private var reduced
    /// The bottom hint's height (stage px) once placed, and the room a centred hint leaves under it, taken once as both appear so it
    /// never jumps when the other goes (`StreamHints.android.kt · StreamHintLayer`).
    @State private var bottomHeight: Double?
    @State private var centerBelow: Double?

    /// Where a stream's hint of [kind] stands: the stream menu's at the bottom, a console's buttons' centred, above the stream's
    /// hint shown with it; nil while that one's height is not known yet (a frame).
    private func place(_ kind: HintKind) -> HintPlace? {
        guard kind.consoleButtons else { return .bottom }
        return (centerBelow ?? below).map { .center(below: $0) }
    }

    /// The room under a centred hint now: none without the stream's hint, else its height and the gap once placed.
    private var below: Double? {
        HintLayout.stackBelow(bottomShown: hints.shown.contains { $0.kind == .stream }, bottomHeight: bottomHeight)
    }

    var body: some View {
        let part = duo.map { $0.clamshell && !stays ? $0.bottom : $0.single }
        ZStack {
            if !menuOpen {
                ZStack {
                    if !hints.shown.isEmpty {
                        HintLiftLayer(dim: HintSize.dim, lift: nil)
                            .transition(.opacity.animation(reduced ? .easeOut(duration: Motion.fade / 1000) : Motion.out(Motion.fade)))
                    }
                }
                ForEach(hints.shown, id: \.kind) { hint in
                    FirstUseHintLayer(kind: hint.kind, content: hint.content, place: place(hint.kind), header: .edge, footer: .edge, dim: 0,
                                      onPlaced: hint.kind == .stream ? { bottomHeight = $0.height } : nil) { hints.finish(hint.kind) }
                        .streamPart(part, of: duo)
                }
            }
        }
        // The centred hint's room is taken once, as it appears; the next stream's hints take it again
        .onChange(of: below, initial: true) { _, below in
            if centerBelow == nil, hints.shown.contains(where: { $0.kind.consoleButtons }) { centerBelow = below }
        }
        .onChange(of: hints.shown.isEmpty) { _, empty in
            if empty { centerBelow = nil; bottomHeight = nil }
        }
    }
}

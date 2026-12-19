import DelosData
import DelosInput
import Observation
import SwiftUI

/// The stream's first-use hints (owner, 2026-12-16; Android `StreamHints.android.kt`, `StreamMenuRoot.kt:506`): a second after the
/// first picture, how the input in hand opens the stream menu (bottom centre, where the menu opens) and, on a PlayStation stream, its
/// PS, touchpad and Create buttons (centred: they are on the controller, nothing on the screen; owner, 2026-12-19); and the stream
/// menu's own on its first openings (over the Upscaler tile). Each stays until its feature is used
/// (the stream menu opened, the Upscaler page opened) or it is closed: B, Escape, or the remote's Back where Back is not what it teaches,
/// which then never reaches the game.
@MainActor
@Observable
final class StreamFirstUseHints {
    /// The stream's hints shown now, the newest last.
    private(set) var shown: [(kind: HintKind, content: HintContent)] = []
    /// The stream menu's hint while it shows (nil: none, or gone for this opening).
    private(set) var menuHint: HintContent?

    /// The first picture shows: the hints that are due appear (`StreamHints.show`).
    func streamStarted(input: TutorialInput, device: TutorialDevice, playStation: Bool) {
        var due: [(kind: HintKind, content: HintContent)] = []
        if shows(.stream), let content = FirstUseHintTexts.stream(input, device) { due.append((.stream, content)) }
        if playStation, shows(.playStation), let content = FirstUseHintTexts.playStation(input, device) { due.append((.playStation, content)) }
        for hint in due where FirstUseHintHost.preview != hint.kind { FirstUseHintStore.shown(hint.kind) }
        shown.append(contentsOf: due)
    }

    private func shows(_ kind: HintKind) -> Bool { FirstUseHintHost.preview == kind || FirstUseHintStore.shows(kind) }

    /// [kind] ended: its feature was used, or it was closed.
    func finish(_ kind: HintKind) {
        guard shown.contains(where: { $0.kind == kind }) else { return }
        shown.removeAll { $0.kind == kind }
        if FirstUseHintHost.preview != kind { FirstUseHintStore.finish(kind) }
    }

    /// The stream menu opened: the first stream's hint has done its job.
    func menuOpened() { finish(.stream) }

    /// A command of the stream while the menu is closed: B (and the remote's Back where it is not the hint's lesson) closes the newest
    /// hint and goes no further (`StreamHints.onKey`).
    func close(on command: MenuCommand, fromRemote: Bool) -> Bool {
        guard let newest = shown.last,
              FirstUseHints.key(command, fromRemote: fromRemote, backIsAction: newest.content.backIsAction) == .close else { return false }
        finish(newest.kind)
        return true
    }

    /// The menu has opened (400 ms ago): its hint shows if the store lets it, Hold for Guide and DELOS Pearl's verdict.
    func menuShown(input: TutorialInput, device: TutorialDevice, verdict: GpuVerdict?) {
        guard shows(.streamMenu), let content = FirstUseHintTexts.streamMenu(input, device, verdict: verdict) else { return }
        if FirstUseHintHost.preview != .streamMenu { FirstUseHintStore.shown(.streamMenu) }
        menuHint = content
    }

    /// The menu closed: its hint goes for now (it comes back at the next opening, up to ``FirstUseHints/maxShowings`` times).
    func menuClosed() { menuHint = nil }

    /// Upscaler opened or the hint closed (B): it ends for good.
    func endMenuHint() {
        guard menuHint != nil else { return }
        menuHint = nil
        if FirstUseHintHost.preview != .streamMenu { FirstUseHintStore.finish(.streamMenu) }
    }
}

/// The stream's hints over the picture (`StreamHints.Hints`) and the stream menu's over the menu (`StreamMenuRoot`'s
/// `FirstUseHintLayer`). Over the picture the glass blurs the stream itself (Android's own small window with a background blur), over
/// one even dim under all of them (`StreamHints.android.kt · HintScrim`; owner, 2026-12-18: the stream is dimmed as the shell is); over
/// the menu the same dim with the Upscaler tile lifted above it ([lifts]: the dock's ``HintLift``).
struct StreamHintLayers: View {
    let hints: StreamFirstUseHints
    let menuOpen: Bool
    /// The popover or a row's picker is up: the menu's hint waits.
    let menuBusy: Bool
    /// The lifted elements of the stream menu under this layer (``HintLiftKey``).
    var lifts: [HintLiftSlot: HintLiftValue] = [:]
    @Environment(\.reducedMotion) private var reduced
    /// The bottom hint's height (stage px) once placed, and the room a centred hint leaves under it, taken once as both appear so it
    /// never jumps when the other goes (`StreamHints.android.kt · StreamHintLayer`).
    @State private var bottomHeight: Double?
    @State private var centerBelow: Double?

    /// Where a stream's hint of [kind] stands: the stream menu's at the bottom, the PlayStation buttons' centred, above the stream's
    /// hint shown with it; nil while that one's height is not known yet (a frame).
    private func place(_ kind: HintKind) -> HintPlace? {
        guard kind == .playStation else { return .bottom }
        return (centerBelow ?? below).map { .center(below: $0) }
    }

    /// The room under a centred hint now: none without the stream's hint, else its height and the gap once placed.
    private var below: Double? {
        HintLayout.stackBelow(bottomShown: hints.shown.contains { $0.kind == .stream }, bottomHeight: bottomHeight)
    }

    var body: some View {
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
                }
            }
            // Over the Upscaler tile it points at, on every stage (placement by context); the bottom where the tile is not there
            FirstUseHintLayer(kind: .streamMenu, content: menuOpen && !menuBusy ? hints.menuHint : nil,
                              place: lifts[HintLiftSlot(.streamMenu)] != nil ? .above : .bottom, lifts: lifts, header: .edge, footer: .edge) { hints.endMenuHint() }
        }
        // The centred hint's room is taken once, as it appears; the next stream's hints take it again
        .onChange(of: below, initial: true) { _, below in
            if centerBelow == nil, hints.shown.contains(where: { $0.kind == .playStation }) { centerBelow = below }
        }
        .onChange(of: hints.shown.isEmpty) { _, empty in
            if empty { centerBelow = nil; bottomHeight = nil }
        }
    }
}

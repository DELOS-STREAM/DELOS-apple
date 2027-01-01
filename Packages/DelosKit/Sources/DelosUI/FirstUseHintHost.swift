import DelosInput
import Observation
import SwiftUI

/// The first-use hint a screen shows over itself (`FirstUseHintHost.kt · ShellHint`): what it says, where, and what closing it does.
struct ShellHint {
    let kind: HintKind
    let content: HintContent
    let place: HintPlace
    let close: @MainActor () -> Void
}

/// The shell's first-use hint (Android `ShellState.hint`): the root draws it over the screen, under the toast, and B closes it first
/// (``ShellRouter/route(_:repeatCount:fromRemote:)``).
@MainActor
@Observable
final class FirstUseHintHost {
    private(set) var hint: ShellHint?
    /// While true no hint of a screen becomes due, so none is counted as shown (the interface test).
    @ObservationIgnored var held = false

    #if DEBUG
    /// Debug screenshots only (`-DelosHint home`): the hint shown whatever the store says (Android `FirstUseHintPreview`).
    static let preview: HintKind? = UserDefaults.standard.string(forKey: "DelosHint").flatMap(HintKind.init(rawValue:))
    #else
    static let preview: HintKind? = nil
    #endif

    func show(_ hint: ShellHint) { self.hint = hint }

    /// [kind]'s hint goes for now (its screen left, or its anchor is hidden), without ending it.
    func hide(_ kind: HintKind) {
        if hint?.kind == kind { hint = nil }
    }

    /// A command while the hint shows (``FirstUseHints/key(_:fromRemote:backIsAction:)``): true when it closed the hint and must go no
    /// further.
    func close(on command: MenuCommand, fromRemote: Bool) -> Bool {
        guard let hint, FirstUseHints.key(command, fromRemote: fromRemote, backIsAction: hint.content.backIsAction) == .close else { return false }
        hint.close()
        return true
    }
}

/// A screen's first-use hint of one kind (`FirstUseHintHost.kt · FirstUseHint`): [shown] while it is on the screen; ``finish()`` when the
/// player did what it teaches (or closed it).
@MainActor
@Observable
final class FirstUseHintState {
    let kind: HintKind
    private(set) var shown = false
    @ObservationIgnored private var decided = false
    @ObservationIgnored private var waiting: Task<Void, Never>?

    init(_ kind: HintKind) { self.kind = kind }

    /// The screen is ready (its element laid out, its entrance settled): ``Motion/hintDelay`` later (so the bubble's entrance is seen;
    /// owner, 2026-12-19) the hint shows if the store lets it (``FirstUseHints``), counted as one showing.
    func ready() {
        guard !decided, waiting == nil else { return }
        waiting = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(Motion.hintDelay)))
            guard let self, !Task.isCancelled else { return }
            self.waiting = nil
            self.decide()
        }
    }

    /// The screen is no longer ready before the delay ran out: it waits again next time.
    func unready() {
        waiting?.cancel()
        waiting = nil
    }

    /// The screen is covered: on its return the hint is decided anew, as when it opens.
    func rest() {
        unready()
        decided = false
        if shown { shown = false }
    }

    private func decide() {
        guard !decided else { return }
        decided = true
        let forced = FirstUseHintHost.preview == kind
        guard forced || FirstUseHintStore.shows(kind) else { return }
        if !forced { FirstUseHintStore.shown(kind) }
        shown = true
    }

    /// The feature was used (or the hint closed): the hint goes and never comes back.
    func finish() {
        guard shown else { return }
        shown = false
        if FirstUseHintHost.preview != kind { FirstUseHintStore.finish(kind) }
    }
}

extension View {
    /// Shows [state]'s hint through [host] once [ready], with [content] at [place] while both are set (nil hides it for now without
    /// ending it; `rememberFirstUseHint`). It goes with the screen.
    func firstUseHint(_ state: FirstUseHintState, host: FirstUseHintHost, ready: Bool, content: @autoclosure () -> HintContent?,
                      place: HintPlace?) -> some View {
        modifier(FirstUseHintShown(state: state, host: host, ready: ready, hint: state.shown ? content() : nil, place: place))
    }
}

private struct FirstUseHintShown: ViewModifier {
    let state: FirstUseHintState
    let host: FirstUseHintHost
    let ready: Bool
    let hint: HintContent?
    let place: HintPlace?
    @Environment(\.duo) private var duo
    @Environment(\.screenCovered) private var covered

    /// iPhone Duo's panel beside Game info shows already what its hint teaches.
    private var needless: Bool { state.kind == .gameInfo && duo?.side != nil }

    func body(content: Content) -> some View {
        content
            .onScreenCovered { if $0 { state.rest() } }
            .onChange(of: ready && !needless && !covered, initial: true) { _, now in if now, !host.held { state.ready() } else { state.unready() } }
            .onChange(of: FirstUseHintSync(content: needless ? nil : hint, place: place), initial: true) { _, sync in
                if let content = sync.content, let place = sync.place {
                    host.show(ShellHint(kind: state.kind, content: content, place: place) { state.finish() })
                } else {
                    host.hide(state.kind)
                }
            }
            .onDisappear { host.hide(state.kind) }
    }
}

private struct FirstUseHintSync: Equatable {
    let content: HintContent?
    let place: HintPlace?
}

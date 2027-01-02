import DelosInput
import SwiftUI

extension Screen {
    /// The library and Settings stay under this page (``Navigator/mounted``): the pages of the top navigation, a game's settings and artwork,
    /// and what opens from them. Not a stream or what shows its parts, and not what needs the GPU or the memory for itself (the tutorial's
    /// film, the device benchmark), nor what leads to another library (pairing).
    var keepsOthers: Bool {
        switch self {
        case .settings, .profile, .devices, .appSettings, .artwork, .createProfile, .debugInfo, .deviceDetails, .phoneKey, .reportCode: true
        default: false
        }
    }

    /// Its views stay under such a page (``KeptScreen``).
    var isKept: Bool {
        switch self {
        case .home, .settings: true
        default: false
        }
    }

    /// Settings that are closed wait for their next opening with this screen in front.
    var restsSettings: Bool {
        switch self {
        case .home, .start: true
        default: keepsOthers
        }
    }
}

extension Navigator.Entry {
    var id: ObjectIdentifier { ObjectIdentifier(focus) }
}

extension Navigator {
    /// The screens there are views of, from below: the library and Settings under the pages that keep them, the screen shown, and Settings that
    /// were closed (``resting``). Their order among each other never changes.
    var mounted: [Entry] {
        let under = stack.indices.dropLast().filter { index in stack[index].screen.isKept && stack[(index + 1)...].allSatisfy(\.screen.keepsOthers) }
        return under.map { stack[$0] } + stack.suffix(1) + (resting.map { [$0] } ?? [])
    }
}

/// A screen whose views stay while it is not shown, so that it comes back with the transition alone: building it in that moment is what held
/// the display (DELOS-apple#88). [covered]: another screen is shown.
///
/// Covered, it takes no touch, no focus and no command, VoiceOver does not see it, the shell hears nothing of it, and its surroundings
/// (theme, interface size, ...) are held as they were: a change reaches it once, as it comes back. Once it has faded out nothing of it moves
/// by itself (``SwiftUI/EnvironmentValues/covered``). What it did by being made again it does in ``SwiftUI/View/onScreenCovered(_:)`` and
/// ``SwiftUI/View/screenTask(id:_:)``.
///
/// It is in a graph of its own (``ScreenGraph``): unseen it costs the updates of the others nothing, and shown it is not charged for theirs.
///
/// Unseen, its views go after a memory warning, with another pose of iPhone Duo and while the library is [filling] (every picture that arrives
/// would be drawn in covers nobody sees); it is then made again as it comes back. A screen that was never shown has views only if it is built
/// [ahead], one ``AheadPart`` after the other while the player rests (``PlayerRest``).
struct KeptScreen<Content: View>: View, Equatable {
    let covered: Bool
    var filling = false
    var ahead = false
    @ViewBuilder let content: () -> Content
    /// It was shown: there is something to keep.
    @State private var built = false
    /// The parts built ahead.
    @State private var parts = 0
    /// The transition out is over.
    @State private var faded = false
    /// Its views go once it has faded out.
    @State private var dropped = false
    @State private var held = HeldEnvironment()
    @Environment(\.duo) private var duo
    @Environment(Navigator.self) private var navigator: Navigator?

    /// What the root gives a covered screen waits until it is shown.
    nonisolated static func == (a: Self, b: Self) -> Bool { a.covered && b.covered && a.filling == b.filling && a.ahead == b.ahead }

    var body: some View {
        let unseen = covered && (faded || !built)
        ZStack {
            if !covered || (built || ahead) && !(unseen && dropped) {
                ScreenGraph(content: content)
                    .environment(\.screenCovered, covered)
                    .environment(\.covered, unseen)
                    .environment(\.aheadParts, covered && !built ? parts : .max)
                    .wavesStill(under: unseen)
                    #if os(tvOS)
                    .disabled(covered)
                    #endif
                    .transformEnvironment(\.self) { [held] in held.pass(&$0, covered: covered) }
                    .transition(.identity)
            }
        }
        .transformPreference(DuoRailActions.self) { if covered { $0 = DuoRailActions.defaultValue } }
        .transformPreference(HintLiftKey.self) { if covered { $0 = HintLiftKey.defaultValue } }
        .allowsHitTesting(!covered)
        .accessibilityHidden(covered)
        .onChange(of: covered, initial: true) { _, covered in
            if covered { dropped = filling } else { (built, faded, dropped) = (true, false, false) }
        }
        .onChange(of: filling) { _, filling in if covered, filling { dropped = true } }
        .onChange(of: duo) { _, _ in if covered { dropped = true } }
        .onReceive(NotificationCenter.default.publisher(for: MemoryWarning.name)) { _ in if covered { dropped = true } }
        .task(id: covered) {
            guard covered, (try? await Task.sleep(for: .seconds(ScreenMotion.exit))) != nil else { return }
            faded = true
        }
        .task(id: ahead && covered && !built) {
            guard let navigator, ahead, covered, !built else { return }
            while parts < AheadOrder.count, await navigator.playerRest.wait() {
                parts += 1
                try? await Task.sleep(for: PlayerRest.step)
            }
        }
    }
}

/// The surroundings a screen was shown in last, or built ahead in.
@MainActor private final class HeldEnvironment {
    private var values: EnvironmentValues?

    func pass(_ environment: inout EnvironmentValues, covered: Bool) {
        if let values, covered { environment = values } else { values = environment }
    }
}

/// ``ScreenMotion/transition(reduced:)`` for a screen that stays (``KeptScreen``): out as another one covers it, in as it comes back. [covered]
/// nil: the screen is never kept.
struct KeptScreenMotion: ViewModifier {
    let covered: Bool?
    let reduced: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if let covered {
            content
                .animation(covered ? ScreenMotion.fadeOut : ScreenMotion.fadeIn) { $0.opacity(covered ? 0 : 1) }
                .animation(covered ? ScreenMotion.scaleOut : ScreenMotion.scaleIn) { $0.scaleEffect(covered && !reduced ? ScreenMotion.scale : 1) }
        } else {
            content
        }
    }
}

extension EnvironmentValues {
    /// This screen's views are there, but another screen is shown (``KeptScreen``).
    @Entry var screenCovered = false
}

extension View {
    /// Runs [action] as another screen covers this one (true), and as it comes back (false).
    func onScreenCovered(_ action: @escaping (Bool) -> Void) -> some View { modifier(CoveredHook(action: action)) }

    /// Runs [action] once the covered screen is no longer seen.
    func onScreenUnseen(_ action: @escaping () -> Void) -> some View { modifier(UnseenHook(action: action)) }

    /// A task of the screen shown: it ends as another one covers it and runs anew whenever it comes back.
    func screenTask<ID: Equatable>(id: ID, _ action: @escaping @MainActor () async -> Void) -> some View { modifier(ScreenTask(id: id, action: action)) }
}

private struct CoveredHook: ViewModifier {
    let action: (Bool) -> Void
    @Environment(\.screenCovered) private var covered

    func body(content: Content) -> some View { content.onChange(of: covered) { _, now in action(now) } }
}

private struct UnseenHook: ViewModifier {
    let action: () -> Void
    @Environment(\.covered) private var unseen

    func body(content: Content) -> some View { content.onChange(of: unseen) { _, now in if now { action() } } }
}

private struct ScreenTask<ID: Equatable>: ViewModifier {
    let id: ID
    let action: @MainActor () async -> Void
    @Environment(\.screenCovered) private var covered

    private struct Run: Equatable {
        let id: ID
        let covered: Bool
    }

    func body(content: Content) -> some View {
        content.task(id: Run(id: id, covered: covered)) { if !covered { await action() } }
    }
}

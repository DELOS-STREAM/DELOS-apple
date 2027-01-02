import DelosData
import SwiftUI

/// When the player did something last (``Navigator/playerRest``). What is built ahead waits for him to rest, and stops where it is as soon as he does
/// something.
@MainActor
final class PlayerRest {
    /// How long nothing was pressed or touched before anything is built ahead.
    static let needed = Duration.milliseconds(1500)
    /// Between two steps of it: several frames in which the display has the main thread for itself.
    static let step = Duration.milliseconds(60)
    private var last = ContinuousClock.now

    func disturbed(at now: ContinuousClock.Instant = .now) { last = now }

    /// How long he has to rest still, [needed] in all; nil: he does.
    func left(of needed: Duration = needed, now: ContinuousClock.Instant = .now) -> Duration? {
        #if os(iOS)
        // A finger still scrolls
        if RunLoop.main.currentMode == .tracking { disturbed(at: now) }
        #endif
        let left = needed - (now - last)
        return left > .zero ? left : nil
    }

    /// Returns once he rests and a step may be made; false: the task has ended.
    func wait() async -> Bool {
        while !Task.isCancelled {
            guard let left = left() else { return true }
            try? await Task.sleep(for: left)
        }
        return false
    }
}

/// A part of a screen that may be built ahead (``KeptScreen``): there from the first frame in a screen that is opened, in a step of its own in one
/// that is built while nobody sees it. [order]: ``AheadOrder``.
struct AheadPart<Content: View>: View {
    let order: Int
    @ViewBuilder let content: () -> Content
    @Environment(\.aheadParts) private var parts

    var body: some View { if order <= parts { content() } }
}

/// A screen's parts, in the order they are built ahead.
enum AheadOrder {
    static let header = 1, list = 2, help = 3
    static let count = 3
}

extension EnvironmentValues {
    /// How many of a screen's parts are built (``AheadPart``).
    @Entry var aheadParts = Int.max
}

/// Builds Settings while the library rests, so that their first opening only runs the transition too: once the library's own covers are complete and
/// the player has rested for ``PlayerRest/needed``. Not in the light look (an older device with little memory), not after a memory warning.
/// A view of its own, for the root need not be drawn at what this one reads.
struct SettingsAhead: View {
    let router: ShellRouter
    @Environment(\.scenePhase) private var scenePhase
    @State private var short = false

    /// The covers of the library that rests: it is shown with nothing over it, and nothing of it is on its way. Nil: nothing is built ahead now.
    private var covers: Int? {
        let navigator = router.navigator, actions = router.actions
        guard !short, !LightLook.on, navigator.resting == nil, case .home(let hostID) = navigator.current, scenePhase == .active, router.sideMenu == nil,
              !router.layers.isOpen, !navigator.chrome.overview, !navigator.chrome.sheetOpen, !actions.connection.isActive, !actions.interfaceTest.running,
              actions.artwork.progress == nil, actions.metadata.progress == nil else { return nil }
        return actions.hosts.apps[hostID]?.count
    }

    var body: some View {
        let covers = covers
        Color.clear.frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: covers) {
                guard let covers, (try? await Task.sleep(for: .milliseconds(CoverBuild.complete(count: covers)))) != nil,
                      await router.navigator.playerRest.wait() else { return }
                router.navigator.restSettings()
            }
            .onReceive(NotificationCenter.default.publisher(for: MemoryWarning.name)) { _ in
                short = true
                router.navigator.forgetResting()
            }
    }
}

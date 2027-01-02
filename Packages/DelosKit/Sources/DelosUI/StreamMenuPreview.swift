import DelosCore
import DelosInput
import DelosMedia
import Observation
import SwiftUI

/// The stream menu without a stream, for the interface test (``InterfaceTest``): the real ``StreamMenu`` over a synthetic moving
/// picture. Its controller is never started, so there is no PC, no input and nothing to quit; [open] and the Statistics page are set
/// by the test, and what the menu's rows would change is this controller's alone.
@MainActor @Observable
final class StreamMenuPreviewModel {
    let controller: StreamController
    private(set) var open = false

    init() {
        controller = StreamController { Steps() }
        controller.firstUse.held = true
    }

    func setOpen(_ now: Bool) {
        if !now { controller.menu.close() }
        open = now
    }

    func setPage(_ now: Bool) {
        guard now else { return controller.menu.close() }
        guard open else { return }
        controller.menu.open(.overlay, focusing: controller.menuContent(.overlay).ids.first ?? StreamMenuState.backID)
    }

    /// The commands of the menu that move or go back, as the stream screen gives them to it (``StreamScreen/capture(_:controller:focus:fromRemote:feedback:repeatCount:at:hasGamepad:)``);
    /// the rest does nothing here. False: the dock's own focus has it.
    func capture(_ command: MenuCommand) -> Bool {
        guard open else { return true }
        if controller.menu.isOpen {
            switch command {
            case .up, .down: controller.menu.focus.handle(command)
            case .back: setPage(false)
            default: break
            }
            return true
        }
        switch command {
        case .left, .right: return false
        case .back: setOpen(false)
        default: break
        }
        return true
    }

    /// A stream that is never launched.
    private final class Steps: StreamSteps {
        let pcName = "DELOS"
        let appName = "DELOS"
        let events = AsyncStream<StreamEvent> { $0.finish() }
        var input: (any StreamInputSink)? { nil }
        func launch(display: DisplayInfo) async throws(LaunchFailure) {}
        func connect() async throws(StreamError) {}
        func stop() async {}
        func quitApp() async -> Bool { false }
    }
}

struct StreamMenuPreview: View {
    let focus: FocusModel
    let model: StreamMenuPreviewModel
    let navigator: Navigator
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var window
    /// The menu stands in iPhone Duo's window where a stream has it.
    private var duo: StreamDuo? { window.map { StreamDuo($0, aspect: 16.0 / 9, touch: false) } }
    @Environment(\.glassFlat) private var flat
    @State private var start = Date.now
    @State private var tints = BackdropTintClock()
    /// The dock shows while the menu is open and for its exit after it closed, as on the stream screen.
    @State private var mounted = false
    private static let sinkID = "stream-preview-sink"

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
                .preference(key: VideoCoversBackdrop.self, value: true)
            // The picture: a full-screen Metal layer drawn anew at every frame, as the video is
            BackdropLayer(picture: BackdropPicture(bg: .black, scrim: RGBA.black.opacity(0), ambient: AmbientMetalBackground(
                colors: DelosColors(palette: .delos, dark: true), style: .shader("delosPlasma"), gameColors: nil, pending: false,
                heroActive: false, slow: false, start: start, tints: tints)))
                .ignoresSafeArea()
                .softBlur(radius: model.open && !flat ? stage.px(StreamDockLayout.videoBlur) : 0)
                .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: (model.open ? StreamDockLayout.gradientIn : StreamDockLayout.gradientOut) / 1000),
                           value: model.open)
            StreamMenuKeeper(shown: mounted || model.open, settled: true, wait: .milliseconds(200),
                             menu: StreamMenu(focus: focus, controller: model.controller, open: model.open, duo: duo))
                .streamPart(duo?.menu, of: duo)
                .environment(\.streamDuo, duo)
                .overVideoColors()
                .environment(\.glassOverMedia, true)
            #if os(tvOS)
            // Menu reaches the app only through a focused view (as on the stream screen)
            if !model.open {
                FocusItem(id: Self.sinkID, model: focus, action: {}) { _ in Color.clear.frame(width: 2, height: 2) }
                    .onAppear { focus.focus(Self.sinkID) }
                    .accessibilityHidden(true)
            }
            #endif
        }
        .onAppear { navigator.takeInput(model) { [model] command in model.capture(command) } }
        .onDisappear { navigator.releaseInput(model) }
        .task(id: model.open) {
            if model.open {
                mounted = true
            } else if mounted {
                let exit = StreamDockLayout.closeTotal(count: model.controller.tiles.count)
                try? await Task.sleep(for: .milliseconds(Int(exit)))
                if !Task.isCancelled { mounted = false }
            }
        }
    }
}

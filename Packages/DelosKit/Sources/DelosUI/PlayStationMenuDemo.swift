#if DEBUG
import DelosCore
import DelosInput
import SwiftUI

/// An offline simulator scene; no console discovery, connection or input.
struct PlayStationMenuDemo: View {
    let focus: FocusModel
    @State private var controller = StreamController(brightness: PlayStationDemoBrightness()) { PlayStationDemoSteps() }
    var body: some View {
        ZStack {
            LinearGradient(colors: [.indigo, .black, .blue.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
            StreamMenu(focus: focus, controller: controller, open: true)
        }.onAppear { controller.menuVariant = .playStation }
    }
}

@MainActor private final class PlayStationDemoSteps: StreamSteps {
    let pcName = "PlayStation 5"
    let appName = "PlayStation 5"
    let events = AsyncStream<StreamEvent> { $0.finish() }
    var input: (any StreamInputSink)? { nil }
    func launch(display: DisplayInfo) async throws(LaunchFailure) {}
    func connect() async throws(StreamError) {}
    func stop() async {}
    func quitApp() async -> Bool { false }
}

@MainActor private final class PlayStationDemoBrightness: ScreenBrightness {
    private(set) var percent = 60
    func set(_ percent: Int) { self.percent = min(max(percent, 0), 100) }
    func restore() { percent = 60 }
}
#endif

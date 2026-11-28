#if DEBUG
import DelosCore
import DelosInput
import DelosMedia
import SwiftUI

/// An offline simulator scene; no console discovery, connection or input.
struct PlayStationMenuDemo: View {
    let focus: FocusModel
    var variant = StreamMenuVariant.playStation
    @State private var controller = StreamController(brightness: PlayStationDemoBrightness()) { PlayStationDemoSteps() }
    var body: some View {
        ZStack {
            LinearGradient(colors: [.indigo, .black, .blue.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
            StreamMenu(focus: focus, controller: controller, open: true)
        }.onAppear {
            controller.menuVariant = variant
            if variant == .pc {
                let page = UserDefaults.standard.string(forKey: "DelosTidePage")
                if page == "tide" {
                    controller.menu.open(.frameGeneration, focusing: StreamMenuState.rowID(MenuRowID.frameGenerationEnabled.rawValue))
                } else if page == "upscaler" {
                    controller.menu.open(.upscaler, focusing: StreamMenuState.rowID(MenuRowID.upscalerEnabled.rawValue))
                }
            }
        }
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

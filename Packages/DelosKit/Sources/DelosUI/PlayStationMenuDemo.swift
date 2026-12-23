#if DEBUG
import DelosCore
import DelosData
import CoreGraphics
import DelosInput
import DelosMedia
import SwiftUI

/// An offline simulator scene; no console discovery, connection or input.
struct PlayStationMenuDemo: View {
    let focus: FocusModel
    var variant = StreamMenuVariant.playStation
    @State private var controller = StreamController(brightness: PlayStationDemoBrightness(), geranos: PlayStationMenuDemo.geranos) { PlayStationDemoSteps() }
    /// -DelosTidePage touch: the Touch page over DELOS Geranos (iPhone and iPad), -DelosGeranosLayout clean|action|gamepad its layout.
    private static var geranos: GeranosControls {
        var values = StreamSettings()
        values.set(.geranos, .bool(UserDefaults.standard.string(forKey: "DelosTidePage") == "touch"))
        if let layout = UserDefaults.standard.string(forKey: "DelosGeranosLayout") { values.set(.geranosLayout, .text(layout)) }
        return GeranosControls(values: values)
    }
    private var camera: Bool { UserDefaults.standard.bool(forKey: "DelosCameraDemo") }
    private let picture = CameraPreviewPicture.make()
    var body: some View {
        ZStack {
            if camera, let picture {
                GeometryReader { proxy in
                    Image(decorative: picture, scale: 1).resizable().scaledToFit()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .blur(radius: 50 * proxy.size.width / 1920)
                }
            } else {
                LinearGradient(colors: [.indigo, .black, .blue.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            if let geranos = controller.geranos { GeranosCanvas(controls: geranos, palette: .delos) }
            StreamMenu(focus: focus, controller: controller, open: true)
        }
        .onAppear {
            controller.menuVariant = camera ? .pc : variant
            if variant == .pc {
                let page = UserDefaults.standard.string(forKey: "DelosTidePage")
                if page == "tide" {
                    controller.menu.open(.frameGeneration, focusing: StreamMenuState.rowID(MenuRowID.frameGenerationEnabled.rawValue))
                } else if page == "touch" {
                    controller.menu.open(.touch, focusing: StreamMenuState.rowID(SettingKey.geranos.rawValue))
                } else if page == "upscaler" {
                    controller.menu.open(.upscaler, focusing: StreamMenuState.rowID(MenuRowID.upscalerEnabled.rawValue))
                } else if page == "statistics" {
                    // -DelosStatsOverlay full|compact|off and -DelosStatsSize 80...120: the Statistics page's state
                    let overlay = StatisticsOverlay(rawValue: UserDefaults.standard.string(forKey: "DelosStatsOverlay") ?? "full") ?? .full
                    controller.setStatistics(overlay)
                    let size = UserDefaults.standard.integer(forKey: "DelosStatsSize")
                    controller.setStatisticsSize(size == 0 ? StatsSize.defaultPercent : size)
                    controller.menu.open(.overlay, focusing: StreamMenuState.rowID(MenuRowID.statisticsEnabled.rawValue))
                }
            }
        }
        .task {
            guard camera, let picture, let frame = UserDefaults.standard.string(forKey: "DelosCameraFrame"),
                  let progress = Double(frame) else { return }
            try? await Task.sleep(for: .seconds(2))
            focus.focus(StreamScreenshot.focusID)
            controller.screenshot.preview(image: picture, progress: progress)
        }
    }
}

private enum CameraPreviewPicture {
    static func make() -> CGImage? {
        guard let context = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let colors = [CGColor(red: 0.05, green: 0.18, blue: 0.28, alpha: 1),
                      CGColor(red: 0.22, green: 0.42, blue: 0.48, alpha: 1),
                      CGColor(red: 0.7, green: 0.42, blue: 0.2, alpha: 1)] as CFArray
        if let gradient = CGGradient(colorsSpace: context.colorSpace, colors: colors, locations: [0, 0.6, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 1920, y: 1080), options: [])
        }
        for i in 0..<20 {
            let x = CGFloat(i) * 120 - 200
            context.setFillColor(CGColor(red: 0.06, green: 0.14, blue: 0.17, alpha: 0.8))
            context.fill(CGRect(x: x, y: 0, width: 60, height: CGFloat(180 + (i * 137) % 440)))
            context.setFillColor(CGColor(red: 0.9, green: 0.75, blue: 0.4, alpha: 0.7))
            context.fill(CGRect(x: x + 16, y: 100, width: 9, height: 50))
        }
        return context.makeImage()
    }
}

@MainActor private final class PlayStationDemoSteps: StreamSteps {
    let pcName = "PlayStation 5"
    var appName: String { UserDefaults.standard.bool(forKey: "DelosCameraDemo") ? "Game picture preview" : "PlayStation 5" }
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

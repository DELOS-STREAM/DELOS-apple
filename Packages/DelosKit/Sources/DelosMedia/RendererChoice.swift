import Foundation

/// Which ``VideoRenderer`` a stream uses. Automatic is the Metal renderer with its platform's output (owner's decision,
/// 2026-11-17: effects on the live picture, frame pacing with the display link, the way to PyroWave): a Metal layer on
/// iPhone, iPad and Mac, the system's video layer on Apple TV (owner, 2026-12-21, DELOS-apple#103: a Metal layer cannot ask
/// for HDR on tvOS before 26 and costs an A12 too much at 4K). The Debug info screen's renderer row overrides it in every
/// build, so a tester can compare (the `DelosRenderer` default; also a launch argument):
///
///     xcrun devicectl device process launch --device <id> --console io.github.meitoncz.delos.debug -DelosRenderer metal
///
/// `metal` is the Metal renderer with a Metal layer on every device, `layer` the system's display layer alone, which
/// decodes, paces and shows HDR itself but draws no effects (``DisplayLayerRenderer``).
public enum RendererChoice: String, Sendable, CaseIterable {
    case automatic
    case metal
    case layer

    /// The user defaults key of the override (`-DelosRenderer` on the command line).
    public static let defaultsKey = "DelosRenderer"

    /// The choice named by an override value; nil for no or an unknown value.
    public init?(switchValue: String?) {
        guard let switchValue, let choice = Self(rawValue: switchValue.lowercased()) else { return nil }
        self = choice
    }

    /// The renderer of this run: the override, else automatic.
    public static var current: RendererChoice {
        RendererChoice(switchValue: UserDefaults.standard.string(forKey: defaultsKey)) ?? .automatic
    }

    /// Where the Metal renderer of this choice puts its pictures; nil: the display layer alone.
    var output: MetalRenderer.Output? {
        switch self {
        case .automatic: .platformDefault
        case .metal: .metalLayer
        case .layer: nil
        }
    }

    /// A renderer of this choice. The Metal renderer falls back to the display layer where Metal is not available. `test`: the
    /// phase of the stream test that measures it (nil: none).
    @MainActor
    public func makeRenderer(
        pacing: FramePacing, fps: Int, options: VideoRenderOptions = VideoRenderOptions(), test: StreamTestRecorder? = nil
    ) -> any VideoRenderer {
        if let output, let metal = MetalRenderer(pacing: pacing, fps: fps, options: options, output: output, probe: test?.probe) {
            return metal
        }
        return DisplayLayerRenderer(pacing: pacing, fps: fps, options: options, probe: test?.probe)
    }
}

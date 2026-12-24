import DelosCore
import SwiftUI

/// Navy, slow blue ribbons and depth-layered dust. The still frame keeps every light under reduced motion; the light look's has no dust
/// (as on a TV on Android).
struct PlayStationBackground: View {
    @Environment(\.reducedMotion) private var reducedMotion
    private static let epoch = Date.now
    /// The dust follows the Canvas's own size. It used to be made in a task keyed by a size from `onGeometryChange`, which
    /// did not report again when the background came back (the second switch to the PlayStation tab, or after a stream),
    /// so the new view never got its dust.
    @State private var dust = PlayStationDust()
    var body: some View {
        let moves = LightLook.loops(reduced: reducedMotion)
        TimelineView(.ambient(fps: 30, paused: !moves)) { timeline in
            let time = moves ? timeline.date.timeIntervalSince(Self.epoch) : 0
            // A paused timeline still draws again once the dust is made
            let _ = dust.made
            Canvas { context, size in
                let scale = min(size.width / 1920, size.height / 1080)
                let w = size.width / scale, h = size.height / scale
                context.scaleBy(x: scale, y: scale)
                context.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)), with: .linearGradient(
                    Gradient(colors: [Self.lit(hsl(222, 82, 7)), Self.lit(hsl(226, 88, 3))]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
                context.blendMode = .plusLighter
                for lane in 0..<2 {
                    let center = lane == 0
                        ? CGPoint(x: w * (0.62 + 0.14 * sin(time * 0.07)), y: h * (0.42 + 0.12 * cos(time * 0.05)))
                        : CGPoint(x: w * (0.22 + 0.1 * cos(time * 0.06)), y: h * (0.8 + 0.08 * sin(time * 0.08)))
                    let radius = w * (lane == 0 ? 0.55 : 0.42)
                    let color = lane == 0 ? Self.lit(hsl(214, 100, 50), 0.24) : Self.lit(hsl(192, 90, 55), 0.16)
                    context.fill(Path(CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                                 with: .radialGradient(Gradient(colors: [color, .clear]), center: center, startRadius: 0, endRadius: radius))
                }
                for lane in 0..<2 {
                    let y0 = h * (0.58 + Double(lane) * 0.16)
                    let speed = 0.16 + Double(lane) * 0.07
                    var ribbon = Path()
                    ribbon.move(to: CGPoint(x: -80, y: y0))
                    for x in stride(from: -80.0, through: w + 80, by: 32) {
                        ribbon.addLine(to: CGPoint(x: x, y: y0 + sin(x * 0.0026 + time * speed + Double(lane) * 2.1) * 104
                            + sin(x * 0.0055 - time * speed * 1.4) * 32))
                    }
                    let hue = lane == 0 ? 196.0 : 186.0
                    let line = Self.lit(hsl(hue, lane == 0 ? 85 : 80, lane == 0 ? 64 : 60), 0.62)
                    let glow = Self.lit(hsl(hue, lane == 0 ? 85 : 80, lane == 0 ? 60 : 58), 0.1)
                    context.stroke(ribbon, with: .linearGradient(Gradient(colors: [.clear, glow, .clear]),
                        startPoint: .zero, endPoint: CGPoint(x: w, y: 0)), lineWidth: 14)
                    context.stroke(ribbon, with: .linearGradient(Gradient(colors: [.clear, line, .clear]),
                        startPoint: .zero, endPoint: CGPoint(x: w, y: 0)), lineWidth: 2.8)
                }
                if !LightLook.on { dust.draw(in: &context, time: time, width: w, height: h) }
            }
        }
        .ignoresSafeArea().allowsHitTesting(false)
    }
    private static func lit(_ color: RGBA, _ strength: Double = 1) -> Color {
        let gain = -1.35 * 0.82 * strength
        return Color(.sRGB, red: 1 - exp(gain * color.red), green: 1 - exp(gain * color.green), blue: 1 - exp(gain * color.blue))
    }
}

extension PlayStationDustPopulation {
    /// The population of the last picture size, made once for every background that shows it: the background leaves the
    /// view tree under a stream's picture and comes back as a new view, which takes the made population at once instead of
    /// making it again. The making task is not tied to a view, so a view leaving early does not throw its result away.
    @MainActor static func shared(width: Double, height: Double) async -> PlayStationDustPopulation {
        if let made = cached(width: width, height: height) { return made }
        if let making = sharedMaking, making.width == width, making.height == height { return await making.task.value }
        let task = Task.detached(priority: .userInitiated) { PlayStationDustPopulation(width: width, height: height) }
        sharedMaking = (width, height, task)
        let made = await task.value
        if sharedMaking?.width == width, sharedMaking?.height == height {
            sharedPopulation = made
            sharedMaking = nil
            DiagLog.i("Background", "PlayStation dust: \(made.motes.count) motes for \(Int(width))x\(Int(height))")
        }
        return made
    }

    /// The made population of this size, if there is one.
    @MainActor static func cached(width: Double, height: Double) -> PlayStationDustPopulation? {
        guard let made = sharedPopulation, made.width == width, made.height == height else { return nil }
        return made
    }

    @MainActor private static var sharedPopulation: PlayStationDustPopulation?
    @MainActor private static var sharedMaking: (width: Double, height: Double, task: Task<PlayStationDustPopulation, Never>)?
}

/// One background's dust: drawn once the population of the Canvas's picture size is made, which starts from the first
/// drawing at that size (shared by every background, ``PlayStationDustPopulation/shared(width:height:)``).
@MainActor @Observable final class PlayStationDust {
    /// How many populations arrived; reading it makes a still background draw again when one does.
    private(set) var made = 0
    @ObservationIgnored private var renderer: PlayStationDustRenderer?
    @ObservationIgnored private var rendererSize = CGSize.zero
    @ObservationIgnored private var requested = CGSize.zero

    func draw(in context: inout GraphicsContext, time: Double, width: Double, height: Double) {
        let size = CGSize(width: width, height: height)
        if rendererSize != size, let population = PlayStationDustPopulation.cached(width: width, height: height) {
            renderer = PlayStationDustRenderer(population)
            rendererSize = size
        }
        if rendererSize != size, requested != size, width > 0, height > 0 {
            requested = size
            // The next drawing after it is made takes it from the cache
            Task { [weak self] in
                _ = await PlayStationDustPopulation.shared(width: width, height: height)
                self?.made += 1
            }
        }
        guard rendererSize == size else { return }
        renderer?.draw(in: &context, time: time)
    }
}

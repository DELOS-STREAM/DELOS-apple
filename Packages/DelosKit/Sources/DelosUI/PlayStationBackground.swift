import DelosCore
import SwiftUI

/// Navy, slow blue ribbons and depth-layered dust. The still frame keeps every light under reduced motion.
struct PlayStationBackground: View {
    @Environment(\.reducedMotion) private var reducedMotion
    private static let epoch = Date.now
    @State private var dust: PlayStationDustRenderer?
    @State private var pictureSize = CGSize.zero
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reducedMotion)) { timeline in
            let time = reducedMotion ? 0 : timeline.date.timeIntervalSince(Self.epoch)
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
                dust?.draw(in: &context, time: time)
            }
        }
        .onGeometryChange(for: CGSize.self) { geometry in
            let size = geometry.size
            let scale = min(size.width / 1920, size.height / 1080)
            return scale > 0 ? CGSize(width: size.width / scale, height: size.height / scale) : .zero
        } action: { pictureSize = $0 }
        .task(id: pictureSize) {
            guard pictureSize.width > 0, pictureSize.height > 0 else { return }
            let population = await PlayStationDustPopulation.shared(width: pictureSize.width, height: pictureSize.height)
            guard !Task.isCancelled, population.width == pictureSize.width, population.height == pictureSize.height else { return }
            dust = PlayStationDustRenderer(population)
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
        if let made = sharedPopulation, made.width == width, made.height == height { return made }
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

    @MainActor private static var sharedPopulation: PlayStationDustPopulation?
    @MainActor private static var sharedMaking: (width: Double, height: Double, task: Task<PlayStationDustPopulation, Never>)?
}

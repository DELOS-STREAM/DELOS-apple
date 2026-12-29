import DelosCore
import SwiftUI

/// The PlayStation side's own background in the player's theme (`ps/PsBackground.kt · PlayStationBackground`): [dark], navy with slow blue
/// ribbons and depth-layered dust; light, the same places and motion as a pale ``PlayStationVeil``. When the theme changes, the old picture
/// fades out over the new one in the time of the colors (``ThemeFade``).
struct PlayStationBackground: View {
    let dark: Bool
    /// The dust follows the Canvas's own size. It used to be made in a task keyed by a size from `onGeometryChange`, which
    /// did not report again when the background came back (the second switch to the PlayStation tab, or after a stream),
    /// so the new view never got its dust. Both pictures draw the same one: making it for the arriving picture would hold up the first
    /// frames of the cross-fade.
    @State private var dust = PlayStationDust()

    var body: some View {
        Pictures(dark: dark, dust: dust, darkness: dark ? 1 : 0).animation(ThemeFade.animation, value: dark)
    }

    /// How much of the dark picture shows ([darkness]) lies between 0 and 1 only while the theme changes.
    private struct Pictures: View, Animatable {
        let dark: Bool
        let dust: PlayStationDust
        var darkness: Double

        nonisolated var animatableData: Double {
            get { darkness }
            set { darkness = newValue }
        }

        var body: some View {
            let share = min(max(darkness, 0), 1)
            ZStack {
                if dark || share > 0 { PlayStationNavy(dust: dust).opacity(dark ? 1 : share).zIndex(dark ? 0 : 1) }
                if !dark || share < 1 { PlayStationLightPicture(dust: dust).opacity(dark ? 1 - share : 1).zIndex(dark ? 1 : 0) }
            }
            .ignoresSafeArea().allowsHitTesting(false)
        }
    }

    fileprivate static let epoch = Date.now
}

/// The light theme's picture: the veil, the light dust and the shell's vignette. Reduced motion and the light look show one still picture
/// without the dust.
private struct PlayStationLightPicture: View {
    let dust: PlayStationDust
    @Environment(\.reducedMotion) private var reducedMotion

    var body: some View {
        let moves = LightLook.loops(reduced: reducedMotion)
        ZStack {
            TimelineView(.ambient(fps: 30, paused: !moves)) { timeline in
                let time = moves ? timeline.date.timeIntervalSince(PlayStationBackground.epoch) : 0
                ZStack {
                    PlayStationVeil(time: time)
                    if moves {
                        Canvas { context, size in
                            let scale = min(size.width / 1920, size.height / 1080)
                            context.scaleBy(x: scale, y: scale)
                            dust.draw(in: &context, time: time, width: size.width / scale, height: size.height / scale, light: true)
                        }
                    }
                }
            }
            Vignette(scrim: DelosColors.playStation(dark: false).scrim.color)
        }
        .ignoresSafeArea()
        .bakedInLightLook()
    }
}

/// The dark theme's picture. The still frame keeps every light under reduced motion; the light look's has no dust (as on a TV on Android).
private struct PlayStationNavy: View {
    let dust: PlayStationDust
    @Environment(\.reducedMotion) private var reducedMotion
    var body: some View {
        let moves = LightLook.loops(reduced: reducedMotion)
        TimelineView(.ambient(fps: 30, paused: !moves)) { timeline in
            let time = moves ? timeline.date.timeIntervalSince(PlayStationBackground.epoch) : 0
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
                    let glow = lane == 0 ? Self.lit(hsl(196, 85, 60), 0.1) : Self.lit(RGBA(red: 1, green: 0.68, blue: 0.3), 0.12)
                    context.stroke(ribbon, with: .linearGradient(Gradient(colors: [.clear, glow, .clear]),
                        startPoint: .zero, endPoint: CGPoint(x: w, y: 0)), lineWidth: 14)
                    if lane == 0 {
                        context.stroke(ribbon, with: .linearGradient(Gradient(colors: [.clear, Self.lit(hsl(196, 85, 64), 0.62), .clear]),
                            startPoint: .zero, endPoint: CGPoint(x: w, y: 0)), lineWidth: 2.8)
                    } else {
                        // The second line is gold: it covers what is under it, for gold added to the blue turns white
                        context.blendMode = .normal
                        context.stroke(ribbon, with: .linearGradient(Gradient(stops: [
                            .init(color: Self.gold.opacity(0), location: 0), .init(color: Self.gold, location: 0.435),
                            .init(color: Self.gold, location: 0.565), .init(color: Self.gold.opacity(0), location: 1)]),
                            startPoint: .zero, endPoint: CGPoint(x: w, y: 0)), lineWidth: 3.2)
                        context.blendMode = .plusLighter
                        // Its wide soft light, stronger towards the middle of the screen
                        let light = Self.litParts(RGBA(red: 0.97, green: 0.7, blue: 0.3))
                        context.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)), with: .shader(ShaderLibrary.bundle(.module).delosGoldLight(
                            .float(w), .float4(y0, time * speed + Double(lane) * 2.1, time * speed * 1.4, 0.34), .float2(24, 300),
                            .float3(light.red, light.green, light.blue))))
                    }
                }
                if !LightLook.on { dust.draw(in: &context, time: time, width: w, height: h) }
            }
        }
        .ignoresSafeArea().allowsHitTesting(false)
    }
    private static let gold = Color(.sRGB, red: 0.97, green: 0.77, blue: 0.38, opacity: 0.85)
    private static func lit(_ color: RGBA, _ strength: Double = 1) -> Color { litParts(color, strength).color }
    private static func litParts(_ color: RGBA, _ strength: Double = 1) -> RGBA {
        let gain = -1.35 * 0.82 * strength
        return RGBA(red: 1 - exp(gain * color.red), green: 1 - exp(gain * color.green), blue: 1 - exp(gain * color.blue))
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

    /// [light]: over the light theme's veil.
    func draw(in context: inout GraphicsContext, time: Double, width: Double, height: Double, light: Bool = false) {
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
        renderer?.draw(in: &context, time: time, light: light)
    }
}

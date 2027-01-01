import CoreGraphics
import DelosData
import DelosMedia
import SwiftUI

/// The live preview of the Ambient mode rows' help (DELOS-android #174, the approved prototype's `makePreview`): a 16:9 game
/// picture fitted on this screen's shape, with the ambient look in its bars, as the values are now. The picture is the
/// app background's game art (its placeholder without art); Blur shows it enlarged and blurred, Glow lights the bars from
/// its edges with the stream's own Glow math (``AmbientGlow``), drawn like the prototype's canvas.
struct AmbientPreview: View {
    /// The rows whose help shows it.
    static let rows: Set<String> = [
        SettingKey.ambientMode.rawValue, SettingKey.ambientStyle.rawValue, SettingKey.ambientOpacity.rawValue,
        SettingKey.ambientBlur.rawValue, SettingKey.ambientRemoveLetterbox.rawValue,
    ]
    /// The picture's shape: a 16:9 stream.
    static let pictureAspect = 16.0 / 9.0

    let settings: AmbientSettings
    var reducedMotion = false
    @Environment(HomeArt.self) private var homeArt
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.covered) private var covered
    @State private var glow: AmbientPreviewGlow?

    var body: some View {
        let hero = homeArt.hero
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let screen = Self.fitted(aspect: stage.width / max(stage.height, 1), in: proxy.size)
                let picture = Self.fitted(aspect: Self.pictureAspect, in: screen)
                ZStack(alignment: .topLeading) {
                    Color.black
                    if settings.enabled {
                        ambient(hero: hero, screen: screen, picture: picture)
                            .opacity(Double(settings.opacity) / 100)
                    }
                    pictureView(hero)
                        .frame(width: picture.width, height: picture.height)
                        .clipped()
                        .offset(x: (screen.width - picture.width) / 2, y: (screen.height - picture.height) / 2)
                }
                .frame(width: screen.width, height: screen.height)
                .clipShape(RoundedRectangle(cornerRadius: stage.px(10)))
                .overlay(RoundedRectangle(cornerRadius: stage.px(10)).strokeBorder(Color.white.opacity(0.13), lineWidth: stage.px(2)))
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
            .frame(height: stage.px(300))
            Spacer(minLength: 0)
            Text(label)
                .font(DelosFonts.figtree(stage.tpx(20), .semibold))
                .foregroundStyle(colors.text2.color)
        }
        .frame(maxWidth: .infinity)
        .frame(height: stage.px(334))
        .task(id: "\(hero?.id ?? "")/\(hero?.image.map { ObjectIdentifier($0).hashValue } ?? 0)") {
            glow = AmbientPreviewGlow(source: hero.map(Self.source) ?? Self.gradient(hue: 210, hue2: 245))
        }
    }

    private var label: String {
        let style = settings.style == .glow ? L("ambient_style_glow") : L("ambient_style_blur")
        return L("title_ambient_mode") + " · " + (settings.enabled ? style : L("common_off"))
    }

    @ViewBuilder private func pictureView(_ hero: GameArt?) -> some View {
        if let image = hero?.image {
            SmallPicture(image).scaledToFill()
        } else {
            PlaceholderArt(hue: hero?.hue ?? 210, hue2: hero?.hue2 ?? 245, icon: hero?.icon ?? Symbols.sportsEsports, glyphSize: 100)
        }
    }

    @ViewBuilder private func ambient(hero: GameArt?, screen: CGSize, picture: CGSize) -> some View {
        // The prototype's sizes are pixels of a 1920-wide stage
        let scale = max(screen.width, screen.height) / 1920
        let margin = CGFloat(AmbientGlow.margin(blur: settings.blur, scale: Float(scale)))
        switch settings.style {
        case .blur:
            // The picture covers the screen and the margin around it, then blurs (Blur's `saturate(1.15)` included)
            let cover = max((screen.width + 2 * margin) / picture.width, (screen.height + 2 * margin) / picture.height)
            pictureView(hero)
                .frame(width: picture.width * cover, height: picture.height * cover)
                .clipped()
                .frame(width: screen.width, height: screen.height)
                .blur(radius: CGFloat(settings.blur) * scale)
                .saturation(Double(AmbientSettings.blurSaturation))
                .clipped()
        case .glow:
            if let glow {
                let topAndBottom = screen.height - picture.height >= screen.width - picture.width
                let moves = LightLook.loops(reduced: reducedMotion)
                TimelineView(.animation(minimumInterval: AmbientSchedule.interval, paused: !moves || covered)) { timeline in
                    // Held still with Reduce Motion and in the light look: the light as it stands once the smoothing has settled
                    let state = moves ? glow.advance(to: timeline.date, topAndBottom: topAndBottom) : glow.settled(topAndBottom: topAndBottom)
                    Canvas { context, size in
                        Self.drawGlow(state, in: &context, screen: size, picture: picture, margin: Float(margin))
                    }
                }
                .frame(width: screen.width, height: screen.height)
                .blur(radius: CGFloat(AmbientGlow.softness * Float(settings.blur)) * scale)
            }
        }
    }

    /// The light field (the prototype's `renderGlow` steps 5–6): one lobe per slice, additive over black.
    private static func drawGlow(
        _ state: (glow: AmbientGlow, time: Float), in context: inout GraphicsContext, screen: CGSize, picture: CGSize, margin: Float
    ) {
        context.fill(Path(CGRect(origin: .zero, size: screen)), with: .color(.black))
        context.blendMode = .plusLighter
        let origin = CGPoint(x: (screen.width - picture.width) / 2, y: (screen.height - picture.height) / 2)
        let topAndBottom = screen.height - picture.height >= screen.width - picture.width
        let glow = state.glow
        let slice = Float(topAndBottom ? picture.width : picture.height) / Float(glow.slices)
        let bar = Float(topAndBottom ? origin.y : origin.x)
        guard bar > 0 else { return }
        for (e, edge) in glow.edges.enumerated() {
            let seed = e == 0 ? AmbientGlow.seeds.0 : AmbientGlow.seeds.1
            let line = topAndBottom ? (e == 0 ? origin.y : origin.y + picture.height) : (e == 0 ? origin.x : origin.x + picture.width)
            // Each edge lights only its own half of the screen, as `ambientGlowFragment`
            let middle = topAndBottom ? origin.y + picture.height / 2 : origin.x + picture.width / 2
            var edgeContext = context
            edgeContext.clip(to: Path(
                topAndBottom
                    ? CGRect(x: 0, y: e == 0 ? 0 : middle, width: screen.width, height: e == 0 ? middle : screen.height - middle)
                    : CGRect(x: e == 0 ? 0 : middle, y: 0, width: e == 0 ? middle : screen.width - middle, height: screen.height)))
            for i in 0..<glow.slices where edge.envelope[i] >= AmbientGlow.visible {
                let lobe = AmbientGlow.lobe(
                    index: i, strength: edge.envelope[i], flare: edge.flare[i], t: state.time, seed: seed, slice: slice,
                    bar: bar + margin)
                let along = CGFloat(Float(i) + 0.5) * CGFloat(slice) + (topAndBottom ? origin.x : origin.y)
                var lobeContext = edgeContext
                lobeContext.translateBy(x: topAndBottom ? along : line, y: topAndBottom ? line : along)
                lobeContext.rotate(by: .radians(Double(lobe.tilt)))
                let squeeze = CGFloat(lobe.halfWidth / lobe.reach)
                lobeContext.scaleBy(x: topAndBottom ? squeeze : 1, y: topAndBottom ? 1 : squeeze)
                let c = edge.colour[i], a = Double(lobe.intensity)
                let colour = Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z))
                let reach = CGFloat(lobe.reach)
                lobeContext.fill(
                    Path(ellipseIn: CGRect(x: -reach, y: -reach, width: 2 * reach, height: 2 * reach)),
                    with: .radialGradient(
                        Gradient(stops: AmbientGlow.falloffStops.map {
                            .init(color: colour.opacity(a * Double($0.light)), location: CGFloat($0.r))
                        }),
                        center: .zero, startRadius: 0, endRadius: reach))
            }
        }
    }

    /// The largest rectangle of `aspect` that fits `box`.
    static func fitted(aspect: Double, in box: CGSize) -> CGSize {
        guard box.width > 0, box.height > 0, aspect > 0 else { return .zero }
        return box.width / box.height > aspect
            ? CGSize(width: box.height * aspect, height: box.height) : CGSize(width: box.width, height: box.width / aspect)
    }

    /// The game art as the preview's picture: its 16:9 middle, small (four pixels per slice along a long edge).
    static func source(_ art: GameArt) -> AmbientPreviewGlow.Source {
        guard let image = art.image else { return gradient(hue: art.hue, hue2: art.hue2) }
        return AmbientPreviewGlow.Source.render(width: 256, height: 144) { context in
            let fill = max(256 / Double(image.width), 144 / Double(image.height))
            let width = Double(image.width) * fill, height = Double(image.height) * fill
            context.draw(image, in: CGRect(x: (256 - width) / 2, y: (144 - height) / 2, width: width, height: height))
        }
    }

    /// The placeholder's two hues as the preview's picture.
    static func gradient(hue: Double, hue2: Double) -> AmbientPreviewGlow.Source {
        AmbientPreviewGlow.Source.render(width: 256, height: 144) { context in
            let space = CGColorSpaceCreateDeviceRGB()
            func colour(_ hue: Double) -> CGColor {
                let rgb = AmbientPreviewGlow.rgb(hue: hue / 360, saturation: 0.7, value: 0.85)
                return CGColor(colorSpace: space, components: [rgb.0, rgb.1, rgb.2, 1])!
            }
            guard let gradient = CGGradient(colorsSpace: space, colors: [colour(hue), colour(hue2)] as CFArray, locations: [0, 1])
            else { return }
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 256, y: 144), options: [])
        }
    }
}

/// The preview's Glow state: the picture's edge profile and the smoothed slices, stepped by the display's frames.
@MainActor
final class AmbientPreviewGlow {
    /// A small RGBA picture, rows from the top.
    struct Source {
        var width: Int
        var height: Int
        var pixels: [UInt8]

        static func render(width: Int, height: Int, draw: (CGContext) -> Void) -> Source {
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            pixels.withUnsafeMutableBytes { raw in
                guard let context = CGContext(
                    data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return }
                // Rows from the top, as the GPU's textures
                context.translateBy(x: 0, y: CGFloat(height))
                context.scaleBy(x: 1, y: -1)
                draw(context)
            }
            return Source(width: width, height: height, pixels: pixels)
        }

        /// The average colour of each slice of the two edge bands (`ambientBandFragment` on the stream's picture).
        func profiles(slices: Int, topAndBottom: Bool) -> [[SIMD3<Float>]] {
            let along = topAndBottom ? width : height
            let depth = max(1, Int((Float(topAndBottom ? height : width) * AmbientGlow.band).rounded(.up)))
            return (0..<2).map { edge in
                (0..<slices).map { slice in
                    let start = slice * along / slices, end = max(start + 1, (slice + 1) * along / slices)
                    var sum = SIMD3<Float>(0, 0, 0)
                    var count: Float = 0
                    for a in start..<end {
                        for d in 0..<depth {
                            let inward = edge == 0 ? d : (topAndBottom ? height : width) - 1 - d
                            let (x, y) = topAndBottom ? (a, inward) : (inward, a)
                            let o = (y * width + x) * 4
                            sum += SIMD3(Float(pixels[o]), Float(pixels[o + 1]), Float(pixels[o + 2])) / 255
                            count += 1
                        }
                    }
                    return sum / max(count, 1)
                }
            }
        }
    }

    private let source: Source
    private var glow: AmbientGlow?
    private var profiles: [[SIMD3<Float>]] = []
    private var last: Date?
    private var time: Float = 0
    /// The state comes from ``settled(topAndBottom:)`` (Reduce Motion), not the display's frames.
    private var isSettled = false

    init(source: Source) {
        self.source = source
    }

    /// The state at `date`, with the bars `topAndBottom` (a screen narrower than 16:9) or left and right.
    func advance(to date: Date, topAndBottom: Bool) -> (glow: AmbientGlow, time: Float) {
        let slices = AmbientGlow.slices(topAndBottom: topAndBottom)
        if glow?.slices != slices {
            glow = AmbientGlow(slices: slices)
            profiles = source.profiles(slices: slices, topAndBottom: topAndBottom)
            last = nil
        }
        isSettled = false
        let dt = Float(last.map { date.timeIntervalSince($0) } ?? 0)
        last = date
        time += min(AmbientGlow.maximumStep, max(0, dt))
        glow?.step(profiles: profiles, dt: dt)
        return (glow!, time)
    }

    /// The state after three seconds of steps at once (Android's `PreviewGlow.settle`): a single step of a paused timeline would
    /// leave every slice dark.
    func settled(topAndBottom: Bool) -> (glow: AmbientGlow, time: Float) {
        let slices = AmbientGlow.slices(topAndBottom: topAndBottom)
        if glow?.slices != slices || !isSettled {
            glow = AmbientGlow(slices: slices)
            profiles = source.profiles(slices: slices, topAndBottom: topAndBottom)
            last = nil
            for _ in 0..<Int(3 / AmbientGlow.maximumStep) {
                time += AmbientGlow.maximumStep
                glow?.step(profiles: profiles, dt: AmbientGlow.maximumStep)
            }
            isSettled = true
        }
        return (glow!, time)
    }

    nonisolated static func rgb(hue: Double, saturation s: Double, value v: Double) -> (Double, Double, Double) {
        let sector = Int((hue * 6).rounded(.down)), f = hue * 6 - Double(sector)
        let p = v * (1 - s), q = v * (1 - f * s), u = v * (1 - (1 - f) * s)
        switch ((sector % 6) + 6) % 6 {
        case 0: return (v, u, p)
        case 1: return (q, v, p)
        case 2: return (p, v, u)
        case 3: return (p, q, v)
        case 4: return (u, p, v)
        default: return (v, p, q)
        }
    }
}

import SwiftUI

struct ScreenshotEffect: View {
    let controller: StreamController
    var burst = false
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        if !reduced, let started = controller.screenshot.started {
            TimelineView(.animation(paused: controller.screenshot.previewProgress != nil)) { clock in
                let p = controller.screenshot.previewProgress ?? clock.date.timeIntervalSince(started) / 1.3
                if p >= 0, p <= 1 {
                    GeometryReader { proxy in
                        let origin = controller.screenshot.origin
                        let reach = hypot(max(origin.x, proxy.size.width - origin.x), max(origin.y, proxy.size.height - origin.y)) + stage.px(160)
                        let radius = stage.px(48) + (reach - stage.px(48)) * Self.front(p)
                        let fade = pow(1 - p, 1.4)
                        if burst {
                            burstView(size: proxy.size, origin: origin, radius: radius, p: p, fade: fade)
                        } else if let image = controller.screenshot.picture {
                            let rect = pictureRect(image: image, size: proxy.size)
                            let appear = min(1, max(0, clock.date.timeIntervalSince(controller.screenshot.arrived ?? clock.date) / (1.3 * 0.06)))
                            ZStack(alignment: .topLeading) {
                                Image(decorative: image, scale: 1).resizable()
                                    .frame(width: rect.width, height: rect.height)
                                    .offset(x: rect.minX, y: rect.minY)
                            }
                            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                            .clipped()
                            .blur(radius: controller.menu.page.showsVideoSharp ? 0 : stage.px(StreamDockLayout.videoBlur))
                            .layerEffect(ShaderLibrary.bundle(.module).delosScreenshotWave(
                                .float2(origin.x, origin.y), .float(radius), .float(stage.px(60 + 100 * p)),
                                .float(stage.px(22) * fade), .float(0.07 * fade), .float(appear)),
                                maxSampleOffset: CGSize(width: stage.px(22), height: stage.px(22)))
                        }
                    }
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    static func front(_ p: Double) -> Double {
        if p < 0.2 { return 0.38 * p / 0.2 }
        return 0.38 + 0.62 * (1 - pow(1 - (p - 0.2) / 0.8, 2.4))
    }

    private func pictureRect(image: CGImage, size: CGSize) -> CGRect {
        let picture = controller.touchPicture
        let fit = picture?.fit ?? .fit
        let x = size.width / Double(image.width), y = size.height / Double(image.height)
        let scale = fit == .fill ? max(x, y) : min(x, y)
        let width = fit == .stretch ? size.width : Double(image.width) * scale
        let height = fit == .stretch ? size.height : Double(image.height) * scale
        return CGRect(x: (size.width - width) / 2, y: picture?.topAligned == true ? 0 : (size.height - height) / 2,
                      width: width, height: height)
    }

    private func burstView(size: CGSize, origin: CGPoint, radius: Double, p: Double, fade: Double) -> some View {
        Canvas { context, _ in
            let flash = p < 0.03 ? p / 0.03 : pow(1 - (p - 0.03) / 0.97, 3)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.16 * flash)))
            let core = stage.px(240)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                Gradient(stops: [.init(color: Color(red: 1, green: 0.98, blue: 0.92).opacity(0.9 * flash), location: 0),
                                 .init(color: Color(red: 1, green: 0.94, blue: 0.82).opacity(0.45 * flash), location: 70 / 240),
                                 .init(color: .clear, location: 1)]), center: origin, startRadius: 0, endRadius: core))
            var seed = Int64(11 + controller.screenshot.shot)
            func random() -> Double {
                seed = (seed * 16807) % 2147483647
                return Double(seed) / 2147483647
            }
            for _ in 0..<26 {
                let angle = Double.pi * (0.45 + random() * 0.65) + (random() - 0.5) * 0.6
                let reach = 0.35 + random() * 0.75
                let alpha = fade * (0.5 + random() * 0.5) * min(1, p / 0.05)
                let size = 1.2 + random() * 2.8
                let color = random() > 0.35 ? Color(red: 1, green: 0.925, blue: 0.784) : Color(red: 1, green: 0.808, blue: 0.47)
                let distance = stage.px(48) + (radius - stage.px(48)) * reach
                let point = CGPoint(x: origin.x + cos(angle) * distance, y: origin.y + sin(angle) * distance)
                let r = stage.px(size) * (1 - 0.5 * p)
                context.fill(Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)), with: .color(color.opacity(alpha)))
                if size > 2.4 {
                    context.fill(Path(ellipseIn: CGRect(x: point.x - r * 3, y: point.y - r * 3, width: r * 6, height: r * 6)),
                                 with: .color(color.opacity(alpha * 0.25)))
                }
            }
        }
    }
}

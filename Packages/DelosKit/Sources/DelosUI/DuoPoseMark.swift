#if os(macOS)
import AppKit
#else
import UIKit
#endif
import QuartzCore
import SwiftUI

/// iPhone Duo in a pose, as one rounded outline with a few shapes of DELOS on its display (owner, 2026-12-27; prototype `build/duo-marks-proto`,
/// after Apple's own pose icons). The welcome film and the tutorial have the same drawing. No corner of it is sharp, the fold is a soft bend, and what
/// stands on a face leans with it.
///
/// It fits ``DuoMark/box`` into its frame, so every pose has the same scale. [progress] goes from the pose before (``DuoMark``) to the pose and may be
/// animated. ``DuoPoseMarkLoop`` shows the movement by itself.
struct DuoPoseMark: View, Animatable {
    let mark: DuoMark
    var progress: Double
    /// The outline in the main color.
    var lit: Bool
    @Environment(\.delosColors) private var colors

    init(_ pose: DuoPose, progress: Double = 1, lit: Bool = false) {
        // The closed device is where the opening begins
        (mark, self.progress) = pose.outer ? (.open, 0) : (DuoMark(pose), progress)
        self.lit = lit
    }

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let frame = mark.frame(progress), center = mark.center(progress)
        Canvas { context, size in
            let scale = min(size.width / DuoMark.box.width, size.height / DuoMark.box.height)
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -center.x, y: -center.y)
            for part in frame.parts where part.opacity > 0 {
                let path = Path(part.path)
                context.fill(path, with: .color(part.ink.color(colors).opacity(part.opacity).color))
                guard part.ink == .body else { continue }
                context.stroke(path, with: .color((lit ? colors.accent : colors.text).color),
                               style: StrokeStyle(lineWidth: DuoMark.line, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: The drawing

/// A pose of the drawing with the movement that leads to it: opened from closed, bent like a book from open, on the desk from upright. Its units are
/// those of the prototype, about a millimetre of the device; the middle is 0, 0.
enum DuoMark: Equatable, Sendable {
    case open, book, desk

    static let box = CGSize(width: 200, height: 184)
    /// The outline's width.
    static let line = 5.5

    init(_ pose: DuoPose) {
        self = switch pose {
        case .book: .book
        case .clamshell: .desk
        case .closed, .tent, .open, .tall: .open
        }
    }

    /// A point of the outline and how far its rounding reaches.
    struct Knot: Equatable, Sendable {
        var x: Double, y: Double, r: Double

        init(_ x: Double, _ y: Double, _ r: Double) { (self.x, self.y, self.r) = (x, y, r) }

        func mixed(_ to: Knot, _ t: Double) -> Knot { Knot(x + (to.x - x) * t, y + (to.y - y) * t, r + (to.r - r) * t) }
    }

    /// The corner and the soft bend in the fold.
    private static let corner = 15.0, fold = 9.0
    /// Eight points clockwise from the top left; every pose has them, so one turns into the next.
    private static let flat = [Knot(-78, -59, corner), Knot(0, -59, fold), Knot(78, -59, corner), Knot(78, 0, fold),
                               Knot(78, 59, corner), Knot(0, 59, fold), Knot(-78, 59, corner), Knot(-78, 0, fold)]
    private static let bent = [Knot(-74, -64, corner), Knot(0, -50, fold), Knot(74, -64, corner), Knot(74, 0, fold),
                               Knot(74, 54, corner), Knot(0, 68, fold), Knot(-74, 54, corner), Knot(-74, 0, fold)]
    private static let tall = [Knot(-59, -78, corner), Knot(0, -78, fold), Knot(59, -78, corner), Knot(59, 0, fold),
                               Knot(59, 78, corner), Knot(0, 78, fold), Knot(-59, 78, corner), Knot(-59, 0, fold)]
    private static let seated = [Knot(-57, -66, corner), Knot(0, -66, fold), Knot(57, -66, corner), Knot(59, 10, fold),
                                 Knot(74, 62, corner - 3), Knot(0, 62, fold), Knot(-74, 62, corner - 3), Knot(-59, 10, fold)]

    private static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    /// Where the front leaf's outer edge is at [a] of the opening, from the hinge: half a turn towards the eye, larger as it comes closer.
    private static func leaf(_ a: Double) -> (x: Double, y: Double) {
        let angle = a * .pi, near = 330 / (330 - 78 * sin(angle))
        return (78 * cos(angle) * near, 59 * near)
    }

    /// Opening like a book: the back half lies still on the right, the front leaf (the outer display) lifts towards the eye, turns over the hinge at the
    /// left edge and lies down on the left. The whole slides, so both ends are in the middle.
    private static func opening(_ a: Double) -> Frame {
        let (x, y) = leaf(a), dx = lerp(-39, 0, ease(a)), right = Face(Knot(dx, -59, 0), Knot(78 + dx, -59, 0), Knot(78 + dx, 59, 0), Knot(dx, 59, 0))
        let r = min(20, abs(x) / 2), front = [Knot(dx, -59, 14), Knot(dx + x, -y, r), Knot(dx + x, y, r), Knot(dx, 59, 14)]
        guard a >= 0.5 else {
            var back = bends([Knot(dx, -59, 14), Knot(78 + dx, -59, 20), Knot(78 + dx, 0, fold), Knot(78 + dx, 59, 20), Knot(dx, 59, 14)])
            // The leading corners of the open device wait on this half's edge at the hinge
            back = [Bend(repeating: back[0][0], count: 4)] + back + [Bend(repeating: back[4][3], count: 4), Bend(repeating: CGPoint(x: dx, y: 0), count: 4)]
            let leaf = Face(front[0], front[1], front[2], front[3])
            return Frame(outline: path(back), parts: parts(body: path(back), front: path(bends(front)), shown: 1, home: leaf, inner: right, seen: a > 0.02 ? 1 : 0,
                                                           camera: disc(leaf.at(0.8, 0.13), 4 * max(x / 78, 0), 4), lens: 1))
        }
        let w = abs(x), t = min(max((a - 0.5) * 2, 0), 1), near = min(corner, w / 2), hinge = fold * (0.5 + 0.5 * t), far = lerp(20, corner, t)
        let knots = [Knot(dx - w, -y, near), Knot(dx, -59, hinge), Knot(78 + dx, -59, far), Knot(78 + dx, 0, fold),
                     Knot(78 + dx, 59, far), Knot(dx, 59, hinge), Knot(dx - w, y, near), Knot(dx - w, 0, fold)]
        let whole = path(bends(knots))
        // The leaf is a part of the one outline now
        return Frame(outline: whole, parts: parts(body: whole, front: path(bends(front)), shown: 0, home: Face(knots[0], knots[1], knots[5], knots[6]),
                                                  inner: right, seen: 1, camera: disc(CGPoint(x: dx, y: 0), 0, 4), lens: 0))
    }

    /// The device at [progress] of the movement.
    func frame(_ progress: Double) -> Frame {
        let a = min(max(progress, 0), 1)
        func mixed(_ from: [Knot], _ to: [Knot]) -> [Knot] { zip(from, to).map { $0.mixed($1, a) } }
        switch self {
        case .open: return Self.opening(a)
        case .book:
            let p = mixed(Self.flat, Self.bent), body = Self.path(Self.bends(p)), first = Self.Face(p[0], p[1], p[5], p[6])
            return Frame(outline: body, parts: [Part(path: body, ink: .body, opacity: 1)] + Self.inner(Self.Face(p[1], p[2], p[4], p[5])) + Self.home(first))
        case .desk:
            let p = mixed(Self.tall, Self.seated), body = Self.path(Self.bends(p))
            return Frame(outline: body, parts: [Part(path: body, ink: .body, opacity: 1)] + Self.game(p))
        }
    }

    struct Frame {
        /// The device's edge: of the back half while the front leaf stands over it, then of the whole.
        let outline: CGPath
        /// From the back to the front. As many in every frame of a movement, each path with the same curves, so Core Animation can go from one to
        /// the next.
        let parts: [Part]
    }

    struct Part {
        /// [body]: the device itself, which hides what is behind it and has the line around it.
        enum Ink { case body, accent, accent2, text }
        let path: CGPath, ink: Ink, opacity: Double
    }

    /// What the drawing is moved by: both ends of the movement are in the middle by what is seen of them.
    func center(_ progress: Double) -> CGPoint {
        let from = frame(0).outline.boundingBoxOfPath, to = frame(1).outline.boundingBoxOfPath, a = min(max(progress, 0), 1)
        return CGPoint(x: Self.lerp(from.midX, to.midX, a), y: Self.lerp(from.midY, to.midY, a))
    }

    /// The room the whole movement takes around its middle, the line included.
    var extent: CGSize {
        let ends = (center(0), center(1)), steps = 40
        var half = CGSize.zero
        for step in 0...steps {
            let a = Double(step) / Double(steps)
            let box = frame(a).parts.filter { $0.ink == .body && $0.opacity > 0 }.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
            let x = Self.lerp(ends.0.x, ends.1.x, a), y = Self.lerp(ends.0.y, ends.1.y, a)
            half.width = max(half.width, box.maxX - x, x - box.minX)
            half.height = max(half.height, box.maxY - y, y - box.minY)
        }
        return CGSize(width: 2 * half.width + Self.line, height: 2 * half.height + Self.line)
    }

    // MARK: Paths

    /// One rounded knot: the line comes to [0] and the curve goes on over [1], [2] to [3].
    private typealias Bend = [CGPoint]

    private static func bends(_ knots: [Knot]) -> [Bend] {
        knots.indices.map { i in
            let p = knots[i], a = knots[(i + knots.count - 1) % knots.count], b = knots[(i + 1) % knots.count]
            func length(_ to: Knot) -> Double { let d = hypot(to.x - p.x, to.y - p.y); return d == 0 ? 1 : d }
            let before = length(a), after = length(b), r = min(p.r, before / 2, after / 2)
            func toward(_ to: Knot, _ share: Double) -> CGPoint { CGPoint(x: p.x + (to.x - p.x) * share, y: p.y + (to.y - p.y) * share) }
            // The curve's own points lie 45 % of the rounding from the corner
            return [toward(a, r / before), toward(a, r / before * 0.45), toward(b, r / after * 0.45), toward(b, r / after)]
        }
    }

    private static func path(_ bends: [Bend]) -> CGPath {
        let path = CGMutablePath()
        path.move(to: bends[0][0])
        for (i, bend) in bends.enumerated() {
            if i > 0 { path.addLine(to: bend[0]) }
            path.addCurve(to: bend[3], control1: bend[1], control2: bend[2])
        }
        path.closeSubpath()
        return path
    }

    /// The four corners of a face, clockwise from its top left.
    private struct Face {
        let corners: [Knot]

        init(_ corners: Knot...) { self.corners = corners }
        private init(corners: [Knot]) { self.corners = corners }

        /// A place in the face's own square of 0 to 1.
        func at(_ u: Double, _ v: Double) -> CGPoint {
            func side(_ k: KeyPath<Knot, Double>) -> Double {
                lerp(lerp(corners[0][keyPath: k], corners[1][keyPath: k], u), lerp(corners[3][keyPath: k], corners[2][keyPath: k], u), v)
            }
            return CGPoint(x: side(\.x), y: side(\.y))
        }

        func block(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ r: Double) -> CGPath {
            path(bends([(x, y), (x + width, y), (x + width, y + height), (x, y + height)].map { let p = at($0.0, $0.1); return Knot(p.x, p.y, r) }))
        }

        func mixed(_ to: Face, _ t: Double) -> Face { Face(corners: zip(corners, to.corners).map { $0.mixed($1, t) }) }
    }

    private static func disc(_ center: CGPoint, _ x: Double, _ y: Double) -> CGPath {
        CGPath(ellipseIn: CGRect(x: center.x - x, y: center.y - y, width: 2 * x, height: 2 * y), transform: nil)
    }

    /// The opening's parts: the back half or the whole device ([body]), what the inner display's right half shows, over it the front leaf, on it the first
    /// game and the outer display's camera.
    private static func parts(body: CGPath, front: CGPath, shown: Double, home: Face, inner: Face, seen: Double, camera: CGPath, lens: Double) -> [Part] {
        [Part(path: body, ink: .body, opacity: 1)] + Self.inner(inner, seen: seen) + [Part(path: front, ink: .body, opacity: shown)] + Self.home(home)
            + [Part(path: camera, ink: .text, opacity: lens)]
    }

    /// The library's first game and its words, on the outer display and then on the leading face.
    private static func home(_ face: Face) -> [Part] {
        [Part(path: face.block(0.16, 0.17, 0.5, 0.09, 4), ink: .text, opacity: 0.28), Part(path: face.block(0.16, 0.46, 0.66, 0.37, 7), ink: .accent, opacity: 1)]
    }

    /// What the inner display adds. Not [seen]: the leaf lies over it, and it must not shine through while the whole drawing fades in.
    private static func inner(_ face: Face, seen: Double = 1) -> [Part] {
        [Part(path: face.block(0.18, 0.17, 0.64, 0.22, 7), ink: .accent2, opacity: 0.55 * seen), Part(path: face.block(0.18, 0.46, 0.28, 0.37, 6), ink: .accent2, opacity: seen),
         Part(path: face.block(0.54, 0.46, 0.28, 0.37, 6), ink: .accent2, opacity: 0.55 * seen)]
    }

    /// The stream: the game over the fold, a stick and four buttons under it.
    private static func game(_ p: [Knot]) -> [Part] {
        let top = Face(p[0], p[2], p[3], p[7]), low = Face(p[7], p[3], p[4], p[6]), flat = abs(p[6].y - p[7].y) / 78
        return [Part(path: top.block(0.13, 0.17, 0.74, 0.66, 8), ink: .accent, opacity: 1)]
            + [(0.27, 0.48, 11.0), (0.72, 0.3, 4.6), (0.72, 0.66, 4.6), (0.6, 0.48, 4.6), (0.84, 0.48, 4.6)].map {
                Part(path: disc(low.at($0.0, $0.1), $0.2, $0.2 * flat), ink: .accent2, opacity: 1)
            }
    }

    /// Of the time and of the game's way.
    static func ease(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t < 0.5 ? 4 * t * t * t : 1 - pow(2 - 2 * t, 3) / 2
    }
}

extension DuoMark.Part.Ink {
    fileprivate func color(_ colors: DelosColors) -> RGBA {
        switch self {
        case .body: colors.surface.over(colors.bg)
        case .accent: colors.accent
        case .accent2: colors.accent2
        case .text: colors.text
        }
    }
}

// MARK: The movement in time

/// The movement again and again: it rests in the pose before, goes, rests in the pose and goes back the same way.
enum DuoMarkLoop {
    static let period = 5.2
    /// Shares of ``period``: it leaves, it is there, it turns back, it is back.
    static let leaves = 0.12, there = 0.44, returns = 0.7, back = 0.98

    static func progress(at time: Double) -> Double {
        let t = max(time, 0).truncatingRemainder(dividingBy: period) / period
        if t < there { return DuoMark.ease((t - leaves) / (there - leaves)) }
        return 1 - DuoMark.ease((t - returns) / (back - returns))
    }
}

/// A movement as Core Animation gets it, which goes straight from one sample to the next. Where the front leaf stands on its edge, the drawing before it
/// and the one after it follow each other at once: they are the same line there, and anything between them would show as a flicker.
struct DuoMarkSamples {
    static let rate = 60.0
    private(set) var times: [Double] = [], progress: [Double] = []

    init(seconds: Double, _ way: (Double) -> Double) {
        let steps = max(Int(seconds * Self.rate), 1)
        for step in 0...steps {
            let time = seconds * Double(step) / Double(steps), now = way(time)
            if let last = times.last, let before = progress.last, (before < 0.5) != (now < 0.5) {
                var ends = (last, time)
                for _ in 0..<24 {
                    let middle = (ends.0 + ends.1) / 2
                    if (way(middle) < 0.5) == (before < 0.5) { ends.0 = middle } else { ends.1 = middle }
                }
                let edge = [0.5 - 1e-6, 0.5]
                times += [ends.0, ends.1]
                progress += before < 0.5 ? edge : edge.reversed()
            }
            times.append(time)
            progress.append(now)
        }
    }
}

/// From where the movement is to the pose, beginning with the speed it had, so nothing jumps.
struct DuoMarkFinish: Equatable, Sendable {
    let from: Double, speed: Double, seconds: Double

    /// [time]: of the loop.
    init(at time: Double) {
        let step = 0.001
        from = DuoMarkLoop.progress(at: time)
        speed = (DuoMarkLoop.progress(at: time + step) - from) / step
        seconds = from >= 1 && speed == 0 ? 0 : max(1.2 * (1 - from), 0.35)
    }

    func progress(at time: Double) -> Double {
        guard time < seconds else { return 1 }
        let s = max(time, 0) / seconds, s2 = s * s, s3 = s2 * s
        return min(max(from * (2 * s3 - 3 * s2 + 1) + speed * seconds * (s3 - 2 * s2 + s) + 3 * s2 - 2 * s3, 0), 1)
    }
}

/// When a movement began and when it was done. Who shows it keeps the clock, so a page laid out anew goes on from there.
@MainActor final class DuoMarkClock {
    fileprivate let start = CACurrentMediaTime()
    fileprivate var finish: (begins: Double, way: DuoMarkFinish)?
}

/// ``DuoPoseMark`` moving to its pose and back until [done], then it stays in the pose. Core Animation plays it in the render server from keyframes made
/// once, so nothing runs on the main thread, and the animations end with the view or its window. Reduced motion shows the pose alone.
struct DuoPoseMarkLoop: View {
    let mark: DuoMark
    let done: Bool
    let lit: Bool
    let clock: DuoMarkClock
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced

    init(_ pose: DuoPose, done: Bool = false, lit: Bool = false, clock: DuoMarkClock) {
        mark = DuoMark(pose)
        self.done = done
        self.lit = lit
        self.clock = clock
    }

    var body: some View {
        DuoMarkSurface(look: DuoMarkLook(mark: mark, lit: lit, colors: colors), done: done, still: reduced, clock: clock)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct DuoMarkLook: Equatable {
    let mark: DuoMark, lit: Bool, colors: DelosColors
}

@MainActor final class DuoMarkLayers {
    let root = CALayer()
    private let look: DuoMarkLook
    private let drawing = CALayer()
    private var parts: [CAShapeLayer] = []
    private var mode: Mode?

    private enum Mode { case still, loop, finish }

    init(_ look: DuoMarkLook) {
        self.look = look
        root.addSublayer(drawing)
        for part in look.mark.frame(1).parts {
            let layer = CAShapeLayer()
            layer.fillColor = part.ink.color(look.colors).layerColor
            if part.ink == .body {
                layer.strokeColor = (look.lit ? look.colors.accent : look.colors.text).layerColor
                layer.lineWidth = DuoMark.line
                layer.lineJoin = .round
                layer.lineCap = .round
            }
            parts.append(layer)
            drawing.addSublayer(layer)
        }
    }

    /// [scale]: pixels per point. [forced]: the layers have lost their animations.
    func update(size: CGSize, scale: CGFloat, done: Bool, still: Bool, clock: DuoMarkClock, forced: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let k = min(size.width / DuoMark.box.width, size.height / DuoMark.box.height)
        root.position = CGPoint(x: size.width / 2, y: size.height / 2)
        root.transform = CATransform3DMakeScale(k, k, 1)
        for layer in parts where layer.contentsScale != scale * max(k, 1) { layer.contentsScale = scale * max(k, 1) }
        let now = CACurrentMediaTime()
        if done, clock.finish == nil { clock.finish = (now, DuoMarkFinish(at: now - clock.start)) }
        let mode: Mode = still ? .still : done ? .finish : .loop
        guard forced || mode != self.mode else { return }
        self.mode = mode
        stopAnimations()
        show(mode == .loop ? 0 : 1)
        switch mode {
        case .still: break
        case .loop:
            play(seconds: DuoMarkLoop.period, from: clock.start, repeats: .infinity) { DuoMarkLoop.progress(at: $0) }
        case .finish:
            guard let (begins, way) = clock.finish, now < begins + way.seconds else { return }
            play(seconds: way.seconds, from: begins, repeats: 1) { way.progress(at: $0) }
        }
    }

    func stop() {
        stopAnimations()
        mode = nil
    }

    private func stopAnimations() {
        for layer in parts + [drawing] { layer.removeAllAnimations() }
    }

    private func show(_ progress: Double) {
        let frame = look.mark.frame(progress), center = look.mark.center(progress)
        drawing.position = CGPoint(x: -center.x, y: -center.y)
        for (layer, part) in zip(parts, frame.parts) { (layer.path, layer.opacity) = (part.path, Float(part.opacity)) }
    }

    private func play(seconds: Double, from start: Double, repeats: Float, _ progress: (Double) -> Double) {
        let samples = DuoMarkSamples(seconds: seconds, progress), way = samples.progress, times = samples.times.map { NSNumber(value: $0 / seconds) }
        let frames = way.map(look.mark.frame), ends = (look.mark.center(0), look.mark.center(1))
        func add(_ layer: CALayer, _ key: String, _ values: [Any]) {
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = values
            animation.keyTimes = times
            animation.calculationMode = .linear
            animation.duration = seconds
            animation.repeatCount = repeats
            animation.beginTime = layer.convertTime(start, from: nil)
            animation.isRemovedOnCompletion = repeats == 1
            layer.add(animation, forKey: key)
        }
        add(drawing, "position", way.map { a in
            let point = CGPoint(x: -ends.0.x - (ends.1.x - ends.0.x) * a, y: -ends.0.y - (ends.1.y - ends.0.y) * a)
            #if os(macOS)
            return NSValue(point: point)
            #else
            return NSValue(cgPoint: point)
            #endif
        })
        for (i, layer) in parts.enumerated() {
            add(layer, "path", frames.map { $0.parts[i].path })
            add(layer, "opacity", frames.map { $0.parts[i].opacity })
        }
    }
}

private extension RGBA {
    var layerColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

private struct DuoMarkSurface {
    let look: DuoMarkLook
    let done: Bool, still: Bool
    let clock: DuoMarkClock
}

@MainActor private final class DuoMarkDriver {
    private var layers: DuoMarkLayers?
    private var look: DuoMarkLook?

    /// [flipped]: the host's y goes down, as the drawing's.
    func update(_ surface: DuoMarkSurface?, in host: CALayer, size: CGSize, scale: CGFloat, flipped: Bool, visible: Bool, forced: Bool) {
        guard let surface, visible, size.width > 0, size.height > 0 else { layers?.stop(); return }
        if look != surface.look {
            layers?.root.removeFromSuperlayer()
            let new = DuoMarkLayers(surface.look)
            new.root.isGeometryFlipped = !flipped
            host.addSublayer(new.root)
            (layers, look) = (new, surface.look)
        }
        layers?.update(size: size, scale: scale, done: surface.done, still: surface.still, clock: surface.clock, forced: forced)
    }
}

#if os(macOS)
extension DuoMarkSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> DuoMarkView { DuoMarkView() }
    func updateNSView(_ view: DuoMarkView, context: Context) { view.surface = self }
}

private final class DuoMarkView: NSView {
    private let driver = DuoMarkDriver()
    var surface: DuoMarkSurface? { didSet { refresh() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); refresh() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); refresh(forced: true) }

    private func refresh(forced: Bool = false) {
        guard let layer else { return }
        driver.update(surface, in: layer, size: bounds.size, scale: window?.backingScaleFactor ?? 2, flipped: layer.contentsAreFlipped(),
                      visible: window != nil, forced: forced)
    }
}
#else
extension DuoMarkSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> DuoMarkView { DuoMarkView() }
    func updateUIView(_ view: DuoMarkView, context: Context) { view.surface = self }
}

private final class DuoMarkView: UIView {
    private let driver = DuoMarkDriver()
    var surface: DuoMarkSurface? { didSet { refresh() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() { super.layoutSubviews(); refresh() }
    // Core Animation drops a layer's animations when its window goes away
    override func didMoveToWindow() { super.didMoveToWindow(); refresh(forced: true) }

    private func refresh(forced: Bool = false) {
        driver.update(surface, in: layer, size: bounds.size, scale: traitCollection.displayScale, flipped: true, visible: window != nil, forced: forced)
    }
}
#endif

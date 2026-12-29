import SwiftUI

/// A value that is measured while the player looks (`Reading.kt`). [text]: nil while it is on its way; [silent]: it says that no answer came. [widest]: the
/// longest texts it may have; it always takes the room of the longest, so nothing beside it moves.
struct Reading: Equatable {
    var text: String?
    var silent = false
    let widest: [String]
}

/// The orbit, the small loading circle in a line of text, and its change into the value (owner, 2026-12-29): a function of time alone. Lengths in em of the
/// text.
enum Orbit {
    private static let at = 24.0
    static let size = 22 / at, stroke = 1.75 / at, path = 11 / at, dot = 3.6 / at
    static let period = 1_800.0
    /// Where the dot starts, and rests when nothing moves; degrees, clockwise from three o'clock.
    static let rest = -34.0
    /// The change into the value is over, ms.
    static let done = 520.0

    /// [ring], [dot], [text]: how much of each is seen.
    struct Look: Equatable { var angle, scale, ring, dot, text: Double }

    /// [now]: one clock for every circle on the screen, ms. [age]: since the answer came, nil while it is on its way. [calm]: the light look or reduced motion.
    static func look(_ now: Double, _ age: Double?, silent: Bool, calm: Bool) -> Look {
        let angle = calm ? rest : rest + now.truncatingRemainder(dividingBy: period) * 360 / period
        guard let age else { return Look(angle: angle, scale: 1, ring: 1, dot: 1, text: 0) }
        func part(_ delay: Double, _ length: Double) -> Double { Motion.ease(min(max((age - delay) / length, 0), 1)) }
        if calm {
            let left = 1 - part(0, Motion.infoOut)
            return Look(angle: angle, scale: 1, ring: left, dot: left, text: part(Motion.infoInDelay, Motion.fade))
        }
        if silent {
            let left = 1 - part(Motion.infoOut, Motion.infoOut)
            return Look(angle: angle, scale: 1, ring: left, dot: left * (1 - part(0, Motion.infoOut)), text: part(200, Motion.fade))
        }
        let left = 1 - part(40, 140)
        return Look(angle: angle, scale: Motion.lerp(1, 0.6, part(0, 200)), ring: left, dot: left, text: part(130, Motion.fade))
    }
}

/// Draws [reading] at the end of its room: the ``Orbit`` until its text is there, then the text.
struct ReadingView: View {
    let reading: Reading
    /// The text's size, stage px.
    let size: Double
    let weight: Font.Weight
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    /// When the answer came; nil: a value that was there from the start simply stands there, or it is on its way.
    @State private var came: Date?
    @State private var over = true

    private var calm: Bool { reduced || LightLook.on }

    var body: some View {
        ZStack(alignment: .trailing) {
            ForEach(reading.widest, id: \.self) { label($0).hidden() }
            if reading.text != nil, over {
                label(reading.text ?? "")
            } else {
                TimelineView(.ambient(paused: calm && came == nil)) { context in
                    let look = Orbit.look(context.date.timeIntervalSinceReferenceDate * 1000, came.map { context.date.timeIntervalSince($0) * 1000 }, silent: reading.silent, calm: calm)
                    ZStack(alignment: .trailing) {
                        if look.ring > 0 { circle(look) }
                        if let text = reading.text { label(text).opacity(look.text) }
                    }
                }
            }
        }
        .onChange(of: reading.text == nil, initial: true) { was, waits in
            if waits { (came, over) = (nil, false) } else if was { (came, over) = (.now, false) }
        }
        .task(id: came) {
            guard came != nil, (try? await Task.sleep(for: .milliseconds(Orbit.done))) != nil else { return }
            (over, came) = (true, nil)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.text ?? "")
    }

    private func label(_ text: String) -> some View {
        Text(text).font(DelosFonts.figtree(stage.tpx(size), weight)).monospacedDigit().foregroundStyle(colors.text2.color).lineLimit(1).fixedSize()
    }

    private func circle(_ look: Orbit.Look) -> some View {
        let em = stage.tpx(size)
        return Canvas { g, area in
            let centre = CGPoint(x: area.width / 2, y: area.height / 2), stroke = Orbit.stroke * em, radius = (Orbit.size * em - stroke) / 2 * look.scale
            g.stroke(Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius)),
                     with: .color(colors.text2.opacity((colors.dark ? 0.90 : 0.68) * look.ring).color), lineWidth: stroke * look.scale)
            let angle = look.angle * .pi / 180, way = Orbit.path * em * look.scale, dot = Orbit.dot * em * look.scale
            g.fill(Path(ellipseIn: CGRect(x: centre.x + cos(angle) * way - dot, y: centre.y + sin(angle) * way - dot, width: 2 * dot, height: 2 * dot)),
                   with: .color(colors.accent.opacity(look.dot).color))
        }
        // The dot reaches past the ring
        .frame(width: (Orbit.size + 2 * Orbit.dot) * em, height: (Orbit.size + 2 * Orbit.dot) * em)
        .padding(-Orbit.dot * em)
    }
}

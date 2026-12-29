import SwiftUI

/// An option: a secondary yes/no that is not a button (`CheckOption` of DELOS for Android, ui/CheckOption.kt; owner's prototype A,
/// round 2, 2026-12-12). A quiet row with no border or plate: a light checkbox, the label and a quiet [tag] badge ("Optional", in
/// both states); under it, 22 px down, [note] says what the current state means and cross-fades when it changes. Wrap it in a
/// ``FocusItem`` whose action toggles it.
///
/// Focus: a soft accent halo under the row, the box's own accent ring and glow, the label at full strength, the row at 1.04. The
/// box is the switch's: off, a 2 px ring; ticked, the accent fading into the second accent. Ticking pops it (from
/// ``Motion/popFromScale``, a spring over ``Motion/pillPop``), draws the check, and a glow ring bursts out of it (``Motion/ring``);
/// unticking takes the check back (``Motion/exit``). Reduced motion: no pop, no burst, no drawing.
struct CheckOption: View {
    let checked: Bool
    let label: String
    let note: String
    var tag: String? = nil
    let focused: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    /// The note of each state as it was last shown (CheckOption.kt · CheckNote), so the outgoing one fades with its own text.
    @State private var notes: [Bool: String] = [:]

    private var fade: Animation? { reduced ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000) }

    var body: some View {
        VStack(spacing: stage.px(22)) {
            HStack(spacing: stage.px(18)) {
                CheckBox(checked: checked, focused: focused)
                Text(label).font(DelosFonts.figtree(stage.tpx(25), .semibold))
                    .foregroundStyle((focused || checked ? colors.text : colors.text2).color).lineLimit(1).backdropInk()
                if let tag {
                    Text(tag).font(DelosFonts.figtree(stage.tpx(18), .medium)).foregroundStyle(colors.text3.color)
                        .padding(.horizontal, stage.px(12)).padding(.vertical, stage.px(5))
                        .background(Capsule().fill(colors.text3.color.opacity(0.14)))
                }
            }
            .padding(.horizontal, stage.px(22)).padding(.vertical, stage.px(12))
            // The halo: CSS radial-gradient(closest-side, accent 22 %, transparent) over the row and 18 / 6 px around it
            .background {
                GeometryReader { proxy in
                    let w = proxy.size.width + stage.px(36), h = proxy.size.height + stage.px(12)
                    RadialGradient(colors: [colors.accent.color.opacity(0.22), colors.accent.color.opacity(0)], center: .center,
                                   startRadius: 0, endRadius: h / 2)
                        .frame(width: h, height: h).scaleEffect(x: w / h, y: 1)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
                .opacity(focused ? 1 : 0)
                .allowsHitTesting(false)
            }
            .scaleEffect(focused ? 1.04 : 1)
            .animation(reduced ? nil : Motion.spring(Motion.focus), value: focused)
            .animation(fade, value: checked)
            ZStack(alignment: .top) {
                ForEach([false, true], id: \.self) { state in
                    if let text = state == checked ? note : notes[state] {
                        let shown = state == checked
                        Text(text).font(DelosFonts.figtree(stage.tpx(22))).lineSpacing(stage.tpx(22) * 0.4)
                            .foregroundStyle((state ? colors.text2 : colors.onBackdrop.text3).color)
                            .multilineTextAlignment(.center).backdropInk().frame(maxWidth: stage.px(980))
                            .opacity(shown ? 1 : 0)
                            .offset(y: shown ? 0 : stage.px(Motion.rise) * (state ? 1 : -1))
                    }
                }
            }
            .animation(fade, value: checked)
        }
        .onChange(of: note, initial: true) { _, now in notes[checked] = now }
    }
}

/// The box of a ``CheckOption`` (CheckOption.kt · CheckBox): 36 px, corner 10, a 2 px ring; [focused]: the accent ring around it.
struct CheckBox: View {
    let checked: Bool
    let focused: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @State private var drawn = 0.0
    @State private var burst = 1.0
    @State private var pops = 0

    var body: some View {
        let corner = stage.px(10)
        let shape = RoundedRectangle(cornerRadius: corner)
        ZStack {
            let rest = colors.text3.opacity(0.75).mixed(colors.offEdge.opacity(1), colors.offEdge.alpha)
            shape.strokeBorder((focused ? colors.accent : rest).color, lineWidth: stage.px(2)).opacity(checked ? 0 : 1)
            shape.fill(LinearGradient(colors: [colors.fill.color, colors.gradientEnd.color], startPoint: .leading, endPoint: .trailing))
                .opacity(checked ? 1 : 0)
            CheckMark().trim(from: 0, to: drawn)
                .stroke(colors.onAccent2.color, style: StrokeStyle(lineWidth: stage.px(4), lineCap: .round, lineJoin: .round))
                .frame(width: stage.px(24), height: stage.px(24))
        }
        .animation(reduced ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: checked)
        .frame(width: stage.px(36), height: stage.px(36))
        // Focused: a 3 px accent ring (35 %) outside the box, and its glow
        .background {
            RoundedRectangle(cornerRadius: corner + stage.px(1.5))
                .stroke(colors.accent.color.opacity(0.35), lineWidth: stage.px(3)).padding(-stage.px(1.5))
                .softShadow(color: colors.glow.color, radius: stage.px(9))
                .opacity(focused ? 1 : 0)
                .animation(reduced ? nil : Motion.out(Motion.focus), value: focused)
        }
        // The burst: a ring in the accent leaving the box and fading, with the glow under it
        .background {
            let grow = stage.px(20) * burst
            ZStack {
                if !LightLook.on {
                    RoundedRectangle(cornerRadius: corner + grow / 2).fill(colors.glow.color.opacity(1 - burst))
                        .padding(-grow / 2).blur(radius: stage.px(10))
                }
                RoundedRectangle(cornerRadius: corner + grow)
                    .stroke(colors.accent.color.opacity(0.7 * (1 - burst)), lineWidth: stage.px(2 * (1 - burst) + 1))
                    .padding(-grow)
            }
            .opacity(burst < 1 ? 1 : 0)
        }
        .keyframeAnimator(initialValue: 1.0, trigger: pops) { view, scale in
            view.scaleEffect(scale)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(Motion.popFromScale, duration: Motion.pillPop * 0.3 / 1000)
                CubicKeyframe(1, duration: Motion.pillPop * 0.7 / 1000, startVelocity: 4)
            }
        }
        .onAppear { drawn = checked ? 1 : 0 }
        .onChange(of: checked) { _, now in
            if reduced { drawn = now ? 1 : 0; return }
            if now {
                withAnimation(Motion.out(340).delay(0.11)) { drawn = 1 }
                pops += 1
                burst = 0
                withAnimation(Motion.out(Motion.ring)) { burst = 1 }
            } else {
                withAnimation(.timingCurve(0.42, 0, 1, 1, duration: Motion.exit / 1000)) { drawn = 0 }
            }
        }
    }
}

/// The check of a 30-unit square: 6.5,15.5 → 12.5,21.5 → 24,9 (CheckOption.kt).
private struct CheckMark: Shape {
    func path(in rect: CGRect) -> Path {
        let u = rect.width / 30
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + 6.5 * u, y: rect.minY + 15.5 * u))
        p.addLine(to: CGPoint(x: rect.minX + 12.5 * u, y: rect.minY + 21.5 * u))
        p.addLine(to: CGPoint(x: rect.minX + 24 * u, y: rect.minY + 9 * u))
        return p
    }
}

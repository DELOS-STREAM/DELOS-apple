import SwiftUI

/// The dot of an on / off state (Android `ui/StatusDot.kt · StatusDot`): on, online green with its soft glow (the side menu's PC
/// dot draws the same); off, the muted text colour sunk into the background with a shadow under it and no glow. A change
/// cross-fades in `Motion.fade`.
struct StatusDot: View {
    let on: Bool
    /// The diameter in stage pixels (Android `STATUS_DOT`).
    var diameter: Double = 14
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let size = stage.px(diameter)
        ZStack {
            // Off: the dim dot (text3 55 % into the background), its shadow a little below it, a faint light on its upper edge
            Circle().fill(Self.dim(colors).color)
                .shadow(color: .black.opacity(0.6), radius: size * 0.2, y: size * 0.15)
                .overlay {
                    Circle().fill(Color.white.opacity(0.1)).scaleEffect(0.7).offset(y: -size * 0.125)
                }
                .opacity(on ? 0 : 1)
            // On: green with its glow (Android `dotGlow`, reaching 5/6 of the radius beyond the dot)
            Circle().fill(RGBA.onlineGreen.color)
                .shadow(color: RGBA.onlineGreen.color.opacity(0.8), radius: size * 5 / 12)
                .opacity(on ? 1 : 0)
        }
        .frame(width: size, height: size)
        .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: on)
        .accessibilityHidden(true)
    }

    /// The off dot's colour: the muted text colour 55 % of the way into the background (Android `lerp(text3, bg, .55f)`).
    static func dim(_ colors: DelosColors) -> RGBA {
        let a = colors.text3, b = colors.bg, k = 0.55
        return RGBA(red: a.red + (b.red - a.red) * k, green: a.green + (b.green - a.green) * k, blue: a.blue + (b.blue - a.blue) * k)
    }
}

/// A quiet status line (Android `ui/StatusDot.kt · StatusLine`): the ``StatusDot`` of [on], [label], and while off the [note]
/// after it (muted). Display only: not focusable, read as one text. A narrow stage wraps the note under the label.
struct StatusLine: View {
    let on: Bool
    let label: String
    let note: String?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(12)) {
            StatusDot(on: on)
            text
                .font(DelosFonts.figtree(stage.tpx(20)))
                .lineSpacing(stage.tpx(20 * (1.4 - 1.2)))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: stage.px(stage.width - 2 * 72 - 26))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(note.map { "\(label). \($0)" } ?? label)
    }

    private var text: Text {
        let head = Text(label).foregroundStyle(on ? colors.text.color : colors.text2.color)
        guard let note else { return head }
        return Text("\(head)\(Text("  ·  \(note)").foregroundStyle(colors.text3.color))")
    }
}

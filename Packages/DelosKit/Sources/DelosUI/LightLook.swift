import SwiftUI

/// Which of the interface's two looks this device draws (owner, 2026-12-24; docs/ARCHITECTURE.md, "The light look"). The full look is
/// everybody's; the light look is for the Apple TVs with an A12 or older (Apple TV 4K 2nd generation, Apple TV 4K, Apple TV HD), whose GPU
/// is behind at 4K. Both have the same layout, texts, input and behaviour: only what decorates differs. Every costly effect decides here
/// what the light look does about it, and tools/effects/check_effects.py fails for one that has not.
enum LightLook {
    /// This device draws the light look. Decided once, here alone; nothing else asks for the chip.
    /// -DelosLook light or full forces either look in debug builds.
    static let on: Bool = {
        #if DEBUG
        if let look = UserDefaults.standard.string(forKey: "DelosLook") { return look == "light" }
        #endif
        #if os(tvOS)
        return on(appleTVChip: DeviceFacts.chip)
        #else
        return false
        #endif
    }()

    /// Whether an Apple TV with this [chip] ("Apple A12") draws the light look; one with a chip it does not know draws the full look.
    static func on(appleTVChip chip: String) -> Bool {
        guard let name = chip.firstMatch(of: /^Apple A(\d+)/), let generation = Int(name.1) else { return false }
        return generation <= 12
    }

    /// Whether a loop that only decorates runs (a pulse, a bob, a breathing glow; `LocalAmbientMotion` of DELOS for Android): not with
    /// [reduced] motion, not in the light look, where a screen at rest draws no frames.
    static func loops(reduced: Bool, light: Bool = on) -> Bool { !reduced && !light }
}

extension View {
    /// A focus glow or a drop shadow that only decorates: the render server blurs it again at every frame that something in it or
    /// behind it moves, so the light look has none (the focus ring and the scale show the focus).
    @ViewBuilder func softShadow(color: Color, radius: Double, x: Double = 0, y: Double = 0) -> some View {
        if LightLook.on { self } else { shadow(color: color, radius: radius, x: x, y: y) }
    }

    /// The shadow that keeps a text readable over a picture: sharp in the light look, without the blur (`menuTextShadow` of DELOS for
    /// Android), a point or two below the text. [themed]: a text in the theme's colours, dark in the light theme, where a sharp dark
    /// shadow would only smear it: none there.
    func textShadow(color: Color, radius: Double, y: Double = 0, themed: Bool = false) -> some View {
        modifier(TextShadow(color: color, radius: radius, y: y, themed: themed))
    }

    /// A blur of the screen, the video or an element on its way in: none in the light look. What lies over it reads by its own plate
    /// (``GlassDetail/readable``) or by its scrim.
    @ViewBuilder func softBlur(radius: Double, opaque: Bool = false) -> some View {
        if LightLook.on { self } else { blur(radius: radius, opaque: opaque) }
    }

    /// In the light look a still, screen-wide drawing of several passes (a mask, a group's opacity, colour filters) is one texture, drawn
    /// again only when it changes; elsewhere it is drawn as it is.
    @ViewBuilder func bakedInLightLook() -> some View {
        if LightLook.on { drawingGroup() } else { self }
    }
}

private struct TextShadow: ViewModifier {
    let color: Color
    let radius: Double
    let y: Double
    let themed: Bool
    @Environment(\.delosColors) private var colors

    func body(content: Content) -> some View {
        if LightLook.on {
            content.shadow(color: themed && !colors.dark ? .clear : color, radius: 0, y: min(max(y, 1), 2))
        } else {
            content.shadow(color: color, radius: radius, y: y)
        }
    }
}

/// The soft glow of a small state dot with this [radius]; in the light look a sharp, faint halo (`StatusDot.kt` on a TV).
struct DotGlow: ViewModifier {
    let color: Color
    let radius: Double

    func body(content: Content) -> some View {
        if LightLook.on {
            content.background(Circle().fill(color.opacity(0.25)).scaleEffect(1.5))
        } else {
            content.shadow(color: color, radius: radius)
        }
    }
}

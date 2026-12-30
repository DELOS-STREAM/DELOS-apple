import SwiftUI

extension EnvironmentValues {
    /// The game background is shown right behind this view, without glass between them (the status bar on Home).
    @Entry var standsOnHero = false
}

/// Which ink stands over the picture, kept while the next picture is measured.
private final class InkChoice {
    var other = false
    var ink: RGBA?
}

/// Colors for signs that stand on the game background itself, in the stage's rectangle [place] (stage px): where the theme's text would melt into the picture
/// there, texts and icons take the opposite ink in the picture's own hue (``Legibility/otherInk(_:background:dark:)``; owner, 2026-12-30), and glide between
/// the two as the picture changes (`HeroInk.kt · overHero`).
struct HeroInk: ViewModifier {
    let place: CGRect
    @Environment(HomeArt.self) private var art: HomeArt?
    @Environment(\.standsOnHero) private var stands
    @Environment(\.heroLook) private var look
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced
    @State private var choice = InkChoice()

    /// As long as one game background takes to give way to the next, about.
    private static let glide = 0.6

    func body(content: Content) -> some View {
        let ink = ink
        content
            .modifier(InkGlide(ink: ink, colors: colors))
            .animation(reduced || LightLook.on ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Self.glide), value: ink)
    }

    private var ink: RGBA {
        guard stands, let look, let hero = art?.hero else {
            choice.other = false
            return colors.text
        }
        if let luma = art?.heroLumas[hero.id] {
            let at = HeroArea.fractions(of: place, stage: stage)
            let behind = luma.over(left: at.minX, top: at.minY, right: at.maxX, bottom: at.maxY, under: Legibility.luminance(colors.bg), opacity: look.opacity)
            choice.other = Legibility.givesWay(colors.text, background: behind, other: choice.other)
            if choice.other { choice.ink = luma.color(left: at.minX, top: at.minY, right: at.maxX, bottom: at.maxY).map { Legibility.otherInk($0, background: behind, dark: colors.dark) } }
        }
        return choice.other ? choice.ink ?? colors.text : colors.text
    }
}

/// The colors with their texts in [ink] on its way.
private struct InkGlide: ViewModifier, Animatable {
    nonisolated var ink: RGBA
    let colors: DelosColors

    nonisolated var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { .init(ink.red, .init(ink.green, ink.blue)) }
        set { (ink.red, ink.green, ink.blue) = (newValue.first, newValue.second.first, newValue.second.second) }
    }

    func body(content: Content) -> some View {
        var over = colors
        if ink != colors.text { (over.text, over.text2, over.text3) = (ink, ink, ink) }
        return content.environment(\.delosColors, over)
    }
}

extension HeroArea {
    /// Where [place] of the stage (stage px) is in the hero area, which is the stage with a margin round it, centred on it; 0 to 1.
    static func fractions(of place: CGRect, stage: Stage) -> CGRect {
        let area = of(stageWidth: stage.width, stageHeight: stage.height)
        return CGRect(x: (place.minX + (area.width - stage.width) / 2) / area.width, y: (place.minY + (area.height - stage.height) / 2) / area.height,
                      width: place.width / area.width, height: place.height / area.height)
    }
}

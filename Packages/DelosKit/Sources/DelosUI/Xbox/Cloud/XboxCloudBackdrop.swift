#if DELOS_XBOX_CLOUD
import DelosData
import DelosXbox
import Observation
import SwiftUI

/// What the cloud's page asks of the background (`XboxBackground.kt · XboxCloudBackdrop`): the wave lies over the focused game's picture, in the hues of its
/// cover.
@MainActor @Observable final class XboxCloudBackdrop {
    static let shared = XboxCloudBackdrop()

    /// The look of the profile whose page is on the screen; nil: there is none.
    var appearance: Appearance?
    /// The focused game's key among the covers' colours (``GameArt/cloudKey(_:)``).
    var game: String?

    /// How strong the wave is over a picture: it lights a dark one up and tones a light one down, and leaves it readable.
    static func strength(dark: Bool) -> Double { dark ? 0.5 : 0.75 }

    /// The page comes and goes over this time, seconds.
    static let comes = 0.7
}

/// The XBOX side's wave, and under it the focused game's background while the cloud's page is on the screen.
struct XboxCloudGround<Wave: View>: View {
    let dark: Bool
    let moves: Bool
    @ViewBuilder let wave: (_ greens: XboxWave.Greens?) -> Wave
    @Environment(HomeArt.self) private var art: HomeArt?
    @Environment(\.matchGameColors) private var matchGameColors
    /// The look stays under the wave until it covers it again.
    @State private var ground: Appearance?

    var body: some View {
        let backdrop = XboxCloudBackdrop.shared, over = backdrop.appearance != nil
        let hues = over && matchGameColors ? backdrop.game.flatMap { art?.gameColors($0) } : nil
        ZStack {
            // The side's background fills iPhone Duo's window already, so not the shell's own, which would reach out once more
            if let ground { Backdrop(appearance: ground, hero: art?.hero, animate: false, stillHero: LightLook.on, still: LightLook.on, ambient: false) }
            wave(over ? XboxWave.greens(dark: dark).over(dark: dark, hues) : nil)
                .opacity(over ? XboxCloudBackdrop.strength(dark: dark) : 1)
                .animation(moves ? .easeInOut(duration: XboxCloudBackdrop.comes) : nil, value: over)
                .blendMode(ground == nil ? .normal : dark ? .screen : .multiply)
        }
        .onChange(of: backdrop.appearance, initial: true) { _, now in if let now { ground = now } }
        .task(id: over) {
            guard !over else { return }
            if moves { try? await Task.sleep(for: .seconds(XboxCloudBackdrop.comes)) }
            guard !Task.isCancelled else { return }
            ground = nil
            // A PC's library starts with its own game's picture
            if art?.hero?.id.hasPrefix(GameArt.cloudKey("")) == true { art?.hero = nil }
        }
    }
}

/// The background follows the focus once it rests, a TV's too; only then the picture is fetched and decoded (`XboxCloudScreen.kt · CloudHero`).
struct CloudHero: View {
    let library: any XboxLibrary
    let game: CloudGame?
    let appearance: Appearance
    @Environment(HomeArt.self) private var art

    /// The focus rests this long before the background follows it, milliseconds.
    static let rests = 260

    private struct Key: Hashable { let id: String?; let shown: Bool }

    var body: some View {
        Color.clear.frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of: appearance, initial: true) { _, now in XboxCloudBackdrop.shared.appearance = now }
            .task(id: Key(id: game?.id, shown: appearance.heroBackground)) {
                guard let game else { return }
                try? await Task.sleep(for: .milliseconds(Self.rests))
                guard !Task.isCancelled else { return }
                let key = GameArt.cloudKey(game.id)
                var picture: CGImage?
                if appearance.heroBackground, let address = await XboxCloudRecords.shared.load(library, game.id)?.wide {
                    picture = await XboxCloudPictures.load(library, address, .wide, pixels: HomeArt.heroPixels)
                }
                guard !Task.isCancelled else { return }
                art.hero = picture.map { GameArt(id: key, hue: GameArt.cloudHue(game.id), icon: Symbols.cloud, image: $0) }
                XboxCloudBackdrop.shared.game = key
            }
            // The picture of a PC's game is not the cloud's
            .onAppear { if art.hero?.id.hasPrefix(GameArt.cloudKey("")) == false { art.hero = nil } }
            .onDisappear { XboxCloudBackdrop.shared.appearance = nil }
    }
}

/// Over a bright picture the ground comes in behind the head and the tabs, just as much as their words need, in the light theme over a dark one
/// (`CloudHeadShade`).
struct CloudHeadShade: View {
    @Environment(HomeArt.self) private var art
    @Environment(\.delosColors) private var colors
    @Environment(\.heroLook) private var look
    @Environment(\.reducedMotion) private var reduced

    /// How much of the ground the quieter words, of luminance `text`, need for 4.5:1 over a picture of luminance `light`.
    static func need(_ light: Double?, text: Double, dark: Bool) -> Double {
        guard let light else { return 0 }
        return min(max(dark ? 1 - ((text + 0.05) / 4.5 - 0.05) / max(light, 0.001) : 1 - (1 - (4.5 * (text + 0.05) - 0.05)) / max(1 - light, 0.001), 0), 0.8)
    }

    var body: some View {
        let light = look.flatMap { look in
            art.hero.flatMap { art.heroLumas[$0.id] }?.over(left: 0.05, top: 0.1, right: 0.95, bottom: 0.7, under: Legibility.luminance(colors.bg), opacity: look.opacity)
        }
        LinearGradient(stops: [.init(color: colors.bg.color, location: 0), .init(color: colors.bg.color, location: 0.55), .init(color: colors.bg.opacity(0).color, location: 0.75)],
                       startPoint: .top, endPoint: .bottom)
            .opacity(Self.need(light, text: Legibility.luminance(colors.text2), dark: colors.dark))
            .animation(reduced || LightLook.on ? nil : Motion.fastOutSlowIn(900), value: Self.need(light, text: Legibility.luminance(colors.text2), dark: colors.dark))
            .ignoresSafeArea().allowsHitTesting(false)
    }
}
#endif

#if DELOS_XBOX_CLOUD
import DelosData
import DelosXbox
import Observation
import SwiftUI

/// What the Game Pass library and its Game info ask of the background (`XboxBackground.kt · XboxCloudBackdrop`): the focused game's picture over the wave
/// (``XboxCloudTint``).
@MainActor @Observable final class XboxCloudBackdrop {
    static let shared = XboxCloudBackdrop()

    /// The library is on the screen.
    var shown = false
    /// The focused game's picture; nil: the wave alone.
    var picture: CloudTinted?
    /// The stage the background is drawn on, stage px; zero until it is there. Behind a closed iPhone Duo that is the open one's, wider than the page's.
    fileprivate(set) var size = CGSize.zero

    /// It comes and goes with the page over this time, and turns to another game's over that, seconds.
    static let comes = 0.7, turns = 0.9
}

/// The focused game's picture over the wave, and the one before while it leaves (`CloudPictures`). One that stays while Game info opens and closes.
struct CloudPictures: View {
    let dark: Bool
    let moves: Bool
    @Environment(\.stage) private var stage

    var body: some View {
        let backdrop = XboxCloudBackdrop.shared
        // Sized by the screen, never by the picture, which is larger than it
        Color.clear.overlay {
            // One of the other theme waits for its own
            if let picture = backdrop.picture, picture.dark == dark {
                Image(decorative: picture.image, scale: 1).resizable().interpolation(.medium)
                    .frame(width: stage.px(picture.area.width), height: stage.px(picture.area.height))
                    .id(ObjectIdentifier(picture.image))
                    .transition(.opacity)
            }
        }
        .clipped()
        .onChange(of: CGSize(width: stage.width, height: stage.height), initial: true) { _, size in backdrop.size = size }
        .opacity(backdrop.shown ? XboxCloudTint.strength : 0)
        .animation(moves ? .easeInOut(duration: XboxCloudBackdrop.turns) : nil, value: backdrop.picture)
        .animation(moves ? .easeInOut(duration: XboxCloudBackdrop.comes) : nil, value: backdrop.shown)
        .blendMode(dark ? .screen : .multiply)
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The background follows the focus once it rests, a TV's too; only then the picture is fetched, decoded and prepared (`XboxCloudScreen.kt · CloudHero`).
struct CloudHero: View {
    let library: any XboxLibrary
    let game: CloudGame?
    let appearance: Appearance
    @Environment(HomeArt.self) private var art
    @Environment(\.delosColors) private var colors

    /// The focus rests this long before the background follows it, milliseconds.
    static let rests = 260
    /// How long it stays on a game before its Game info is asked for: one that is only passed costs nothing.
    static let restsForInfo = 500

    private struct Key: Hashable { let id: String?; let shown, dark: Bool; let width, height: Double }

    var body: some View {
        let dark = colors.dark, size = XboxCloudBackdrop.shared.size, width = size.width, height = size.height
        Color.clear.frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
            .task(id: Key(id: game?.id, shown: appearance.heroBackground, dark: dark, width: width, height: height)) {
                guard let game, width > 0 else { return }
                try? await Task.sleep(for: .milliseconds(Self.rests))
                guard !Task.isCancelled else { return }
                var tinted: CloudTinted?
                if appearance.heroBackground, let address = await XboxCloudRecords.shared.load(library, game.id)?.wide,
                   // No larger than it is prepared for
                   let picture = await XboxCloudPictures.load(library, address, .wide, pixels: 2 * HeroRender.width) {
                    tinted = await Task.detached(priority: .userInitiated) { XboxCloudTint.prepare(picture, width: width, height: height, dark: dark) }.value
                }
                if !Task.isCancelled { XboxCloudBackdrop.shared.picture = tinted }
            }
            // Game info of the game the player rests on is ready before it is opened: its record, the ratings and the time to beat
            .task(id: game?.id) {
                guard let id = game?.id, (try? await Task.sleep(for: .milliseconds(Self.restsForInfo))) != nil else { return }
                await XboxCloudRecords.shared.load(library, id)
                _ = await library.facts(id)
            }
            .onAppear {
                XboxCloudBackdrop.shared.shown = true
                // The picture of a PC's game is not the library's
                art.hero = nil
            }
            .onDisappear { XboxCloudBackdrop.shared.shown = false }
    }
}
#endif

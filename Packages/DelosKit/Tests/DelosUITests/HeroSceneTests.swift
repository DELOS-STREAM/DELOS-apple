#if os(macOS)
import CoreGraphics
import DelosData
import Foundation
import Testing
@testable import DelosUI

/// Which games' backgrounds the backdrop's pass draws, and how much of each (``HeroScene``).
@MainActor @Suite struct HeroSceneTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1000)
    private func at(_ milliseconds: Double) -> Date { start.addingTimeInterval(milliseconds / 1000) }

    private func picture(_ width: Int = 42) throws -> HeroPicture {
        let image = try #require(Bitmap(width: width, height: 20)?.image())
        return HeroPicture(image: image, texture: try #require(HeroTextures.texture(image)))
    }

    private func shares(_ scene: HeroScene, _ date: Date) -> [String: Double] {
        scene.advance(to: date)
        return Dictionary(uniqueKeysWithValues: scene.games.map { ($0.key, $0.presence.value(at: date)) })
    }

    @Test func theLastGameStaysUntilTheNextOnesPictureIsThere() throws {
        let scene = HeroScene()
        scene.want("a", at: start)
        scene.show("a", try picture(), at: start)
        // The game that was there with the backdrop itself does not fade in
        #expect(shares(scene, start) == ["a": 1])
        scene.want("b", at: at(100))
        #expect(shares(scene, at(2000)) == ["a": 1] && !scene.moves(at: at(2000)))
        scene.show("b", try picture(), at: at(2000))
        let halfway = shares(scene, at(2450))
        #expect(abs((halfway["a"] ?? 0) + (halfway["b"] ?? 0) - 1) < 1e-9 && halfway["b"]! > 0.5)
        #expect(shares(scene, at(2901)) == ["b": 1] && !scene.moves(at: at(2901)))
    }

    @Test func aPictureThatComesTooLateIsNotShown() throws {
        let scene = HeroScene()
        scene.want("a", at: start)
        scene.show("a", try picture(), at: start)
        scene.want("b", at: at(100))
        scene.want("c", at: at(200))
        scene.show("b", try picture(), at: at(300))
        #expect(shares(scene, at(300)) == ["a": 1])
        // A game whose picture cannot be made shows none, not the last game's
        scene.show("c", nil, at: at(400))
        #expect(shares(scene, at(1400)) == ["c": 1] && scene.games[0].still == nil)
    }

    /// Back to a game that still fades out: it turns round where it is, without a jump.
    @Test func aGameThatIsLeavingComesBack() throws {
        let scene = HeroScene()
        scene.want("a", at: start)
        scene.show("a", try picture(), at: start)
        scene.want("b", at: at(0))
        scene.show("b", try picture(), at: at(0))
        let before = shares(scene, at(300))
        scene.want("a", at: at(300))
        scene.show("a", try picture(), at: at(300))
        #expect(shares(scene, at(300)) == before)
        #expect(shares(scene, at(1300)) == ["a": 1])
    }

    @Test func leavingTheLibraryFadesAllOfIt() throws {
        let scene = HeroScene()
        scene.want(nil, at: start)
        scene.want("a", at: at(0))
        scene.show("a", try picture(), at: at(0))
        #expect(scene.presence.value(at: at(0)) == 0 && shares(scene, at(0)) == ["a": 0])
        #expect(scene.presence.value(at: at(801)) == 1)
        scene.want(nil, at: at(1000))
        #expect(scene.shows(at: at(1400)) && !scene.shows(at: at(1801)))
        #expect(shares(scene, at(1901)).isEmpty && !scene.moves(at: at(1901)))
    }

    @Test func neverMoreGamesThanThePassDraws() throws {
        let scene = HeroScene()
        for step in 0..<9 {
            scene.want("\(step)", at: at(Double(step) * 60))
            scene.show("\(step)", try picture(), at: at(Double(step) * 60))
            #expect(scene.games.count <= HeroScene.most && scene.games.last?.key == "\(step)")
        }
    }

    /// The light look: a still background, no tilt. The link runs for a cross-fade and stands again after it.
    @Test func theRendererRestsOnceTheCrossFadeIsOver() throws {
        let colors = DelosColors(palette: .delos, dark: true), renderer = AmbientRenderer()
        var shown = BackdropPicture(bg: colors.bg, scrim: colors.scrim, ambient: AmbientMetalBackground(
            colors: colors, style: .contour, gameColors: nil, pending: false, heroActive: true, slow: false, start: start, tints: BackdropTintClock(), still: true),
            hero: "a", heroOpacity: 0.5, heroSize: CGSize(width: 70, height: 42))
        renderer.inputs = shown
        renderer.scene.show("a", try picture())
        renderer.resize(CGSize(width: 64, height: 36))
        #expect(renderer.idle)
        shown.hero = "b"
        renderer.inputs = shown
        renderer.scene.show("b", try picture())
        #expect(!renderer.idle)
        #expect(!renderer.scene.moves(at: .now.addingTimeInterval(1)))
        // The same with a tilt never rests
        shown.tilts = true
        renderer.inputs = shown
        #expect(!renderer.idle && renderer.scene.tilts(at: .now))
    }
}
#endif

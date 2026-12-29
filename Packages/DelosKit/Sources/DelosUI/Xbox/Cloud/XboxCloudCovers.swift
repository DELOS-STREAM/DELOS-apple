#if DELOS_XBOX_CLOUD
import DelosInput
import DelosXbox
import SwiftUI

/// A game's upright cover, or its name on a colour of its own until the picture is there, and where there is none (`XboxCloudCovers.kt · CloudCoverArt`).
struct CloudCoverArt: View {
    let library: any XboxLibrary
    let game: CloudGame
    /// Stage px.
    let width: Double
    /// The name on a cover without a picture makes way for the chip under it.
    var lifted = false
    @Environment(HomeArt.self) private var art
    @Environment(\.stage) private var stage

    var body: some View {
        let small = width < CloudCover.small, hue = GameArt.cloudHue(game.id)
        CloudPictureView(library: library, address: game.cover, kind: .cover, size: CGSize(width: stage.px(width), height: stage.px(width * XboxCloudLayout.coverRatio)),
                         onImage: { art.analyzeCover(GameArt.cloudKey(game.id), $0) }) {
            PlaceholderArt(hue: hue, hue2: (hue + 40).truncatingRemainder(dividingBy: 360), icon: Symbols.cloud, glyphSize: width * 0.9, glyphRight: -width * 0.1,
                           title: game.name, titleSize: small ? 22 : 24, titleInset: small ? 16 : 22, titleBottom: (lifted ? 60 : 0) + (small ? 16 : 22), titleFit: true)
                .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: lifted)
        }
    }
}

/// A cover of the grid (`CloudCover`). One the account cannot play lies under a veil with the plan's crown, which says so in words while it has the focus.
struct CloudCover: View {
    /// Covers narrower than this say their marks with the icon alone; from ``words`` the info chip has room for its words.
    static let small = 215.0, words = 212.0
    static let corner = 22.0, scale = 1.055

    let library: any XboxLibrary
    let game: CloudGame
    let mark: CloudMark?
    let width: Double
    let height: Double
    let focused: Bool
    /// X opens the game's page from here (``CloudInfoHint``).
    let hint: Bool
    let onInfo: () -> Void
    @Environment(\.stage) private var stage
    @Environment(\.focusRun) private var focusRun

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(Self.corner), style: .continuous), tight = width < Self.small
        ZStack(alignment: .topLeading) {
            CloudCoverArt(library: library, game: game, width: width, lifted: focused && hint)
            if !game.playable {
                Color(.sRGB, red: 6 / 255, green: 10 / 255, blue: 6 / 255).opacity(focused ? 0.2 : 0.54)
                    .animation(.easeOut(duration: Motion.fade / 1000), value: focused)
            }
            WrapLayout(spacing: stage.px(8)) {
                if let mark { CloudCoverPill(icon: mark.icon, label: tight ? nil : mark.label, warns: mark.warns) }
                if !game.playable { CloudCoverPill(icon: Symbols.plan, label: focused && !tight ? L("xbox_cloud_outside") : nil, warns: true) }
            }
            .padding(stage.px(12))
            CloudInfoHint(shown: focused && hint && !focusRun, words: width >= Self.words, onOpen: onInfo)
                .padding(.bottom, stage.px(FocusSpacing.air))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .frame(width: stage.px(width), height: stage.px(height))
        .clipShape(shape)
        .focusLook(focused, scale: Self.scale, ring: 4, glowBlur: 50, glowY: 0, corner: Self.corner, glowSpread: -8, gap: 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([game.name, mark?.label, game.playable ? nil : L("xbox_cloud_outside")].compactMap(\.self).joined(separator: ", "))
    }
}

private struct CloudCoverPill: View {
    let icon: String
    let label: String?
    let warns: Bool
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(7)) {
            SymbolView(symbol: icon, size: 22, color: warns ? StatusColors.warn : RGBA(red: 155 / 255, green: 240 / 255, blue: 11 / 255), filled: true)
            if let label { Text(label).font(DelosFonts.figtree(stage.tpx(22), .semibold)).foregroundStyle(.white).lineLimit(1) }
        }
        .padding(.leading, stage.px(8))
        .padding(.trailing, stage.px(label == nil ? 8 : 13))
        .frame(height: stage.px(38))
        .background(Capsule().fill(Color(.sRGB, red: 6 / 255, green: 10 / 255, blue: 6 / 255, opacity: 0.85)))
    }
}

/// "X Game info" on the focused game (`CloudInfoHint`; owner, 2026-12-28): Home's chip with X's cap, because Down leads to the next row here. It comes once
/// the focus rests, and leaves with it. A finger or a click opens the page with it; where the words have no room the cap stands alone. The Siri Remote has
/// no X: there the chip names the long press that opens the menu with the page in it.
struct CloudInfoHint: View {
    let shown: Bool
    let words: Bool
    var height = 46.0
    let onOpen: () -> Void
    @State private var rested = false
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.delosOverVideoColors) private var overArt

    private static let rests = 240

    /// How the page is opened now: a button's cap, or a symbol for what has none.
    static var held: Bool {
        #if os(tvOS)
        ControllerGlyphs.shared.remote != nil || !ControllerGlyphs.shared.hasGamepad
        #else
        false
        #endif
    }

    /// Its words, and the room they take beside the mark, stage px.
    static func width(_ stage: Stage) -> Double {
        62 + Double(DelosFonts.width(L("overview_game_info"), DelosFonts.figtreeFont(stage.tpx(22), weight: 600))) / stage.scale
    }

    var body: some View {
        let kind = ControllerGlyphs.shared.kind, tappable = kind == .touch || kind == .pointer
        ZStack {
            if rested {
                HStack(spacing: stage.px(8)) {
                    if tappable {
                        SymbolView(symbol: Symbols.info, size: 28, color: overArt.text, filled: true)
                    } else if Self.held {
                        SymbolView(symbol: Symbols.touchApp, size: 28, color: overArt.text, filled: true)
                    } else {
                        GlyphButton(.west, size: height < 46 ? 28 : 32, disc: overArt.text, ink: overArt.bg)
                    }
                    if words { Text(L("overview_game_info")).font(DelosFonts.figtree(stage.tpx(22), .semibold)).foregroundStyle(.white).lineLimit(1).fixedSize() }
                }
                .padding(.leading, stage.px(8))
                .padding(.trailing, stage.px(words ? 18 : 8))
                .frame(height: stage.px(height))
                .background(GlassShape(Capsule(), tint: .overArt(0.55), share: 1))
                .contentShape(Capsule())
                .onTapGesture { if tappable { onOpen() } }
                .allowsHitTesting(tappable)
                .transition(.asymmetric(
                    insertion: LightLook.on ? .identity : AnyTransition.opacity.animation(InfoFade.animation)
                        .combined(with: reduced ? .identity : .offset(y: stage.px(8)).animation(Motion.out(500))),
                    removal: LightLook.on ? .identity : .opacity.animation(InfoFade.ease(Motion.infoOut))))
            }
        }
        .animation(.default, value: rested)
        .accessibilityHidden(true)
        .task(id: shown) {
            if shown { try? await Task.sleep(for: .milliseconds(Self.rests)) }
            if !Task.isCancelled { rested = shown }
        }
    }
}

/// A game played last as a wide picture with its name and when that was (`CloudRecentCard`).
struct CloudRecentCard: View {
    static let scale = 1.03
    /// The chip in the line under the name.
    static let chip = 36.0

    let library: any XboxLibrary
    let game: CloudGame
    /// "yesterday"; "3.5 h".
    let played: String?
    let time: String?
    let width: Double
    let height: Double
    let focused: Bool
    let onInfo: () -> Void
    @Environment(\.stage) private var stage

    /// How wide `text` stands in the line under the name, stage px.
    private func wide(_ text: String) -> Double { Double(DelosFonts.width(text, DelosFonts.figtreeFont(stage.tpx(22)))) / stage.scale }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(CloudCover.corner), style: .continuous), hue = GameArt.cloudHue(game.id)
        let quiet = Color(.sRGB, red: 0xDF / 255, green: 0xE5 / 255, blue: 0xDC / 255)
        // The chip says its words where they leave the day free; on a small card with a long word for the day it keeps the cap alone
        let day = wide(played ?? "")
        // The day is never cut for the time: that goes whole where both have no room
        let timed = 2 * FocusSpacing.air + day + wide(played == nil ? time ?? "" : " · \(time ?? "")") <= width
        let words = 2 * FocusSpacing.air + day + 16 + CloudInfoHint.width(stage) <= width
        ZStack(alignment: .bottomLeading) {
            CloudPictureView(library: library, address: XboxCloudRecords.shared[game.id]?.wide, kind: .wide, size: CGSize(width: stage.px(width), height: stage.px(height))) {
                PlaceholderArt(hue: hue, hue2: (hue + 40).truncatingRemainder(dividingBy: 360), icon: Symbols.cloud, glyphSize: height)
            }
            VStack(alignment: .leading, spacing: stage.px(10)) {
                Text(game.name).font(DelosFonts.figtree(stage.tpx(24), .semibold)).foregroundStyle(.white).lineLimit(1)
                HStack(spacing: 0) {
                    if let played { Text(played).foregroundStyle(quiet) }
                    // The time makes way for the chip; the day stays free beside it
                    if let time, timed || played == nil {
                        Text(played == nil ? time : " · \(time)").foregroundStyle(quiet).opacity(focused ? 0 : 1)
                            .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: focused)
                    }
                }
                .font(DelosFonts.figtree(stage.tpx(22)))
                .lineLimit(1)
                // As high as the chip that comes beside it at the line's end: a clear gap stays under the name
                .frame(height: stage.px(Self.chip))
            }
            .padding(EdgeInsets(top: stage.px(54), leading: stage.px(FocusSpacing.air), bottom: stage.px(FocusSpacing.air), trailing: stage.px(FocusSpacing.air)))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let ink = Color(.sRGB, red: 4 / 255, green: 7 / 255, blue: 4 / 255)
                LinearGradient(stops: [.init(color: ink.opacity(0), location: 0), .init(color: ink.opacity(0.9), location: 0.62), .init(color: ink.opacity(0.9), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            CloudInfoHint(shown: focused, words: words, height: Self.chip, onOpen: onInfo)
                .padding(.trailing, stage.px(FocusSpacing.air))
                .padding(.bottom, stage.px(FocusSpacing.air))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(width: stage.px(width), height: stage.px(height))
        .clipShape(shape)
        .focusLook(focused, scale: Self.scale, ring: 4, glowBlur: 50, glowY: 0, corner: CloudCover.corner, glowSpread: -8, gap: 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([game.name, played, time].compactMap(\.self).joined(separator: ", "))
        .task(id: game.id) { await XboxCloudRecords.shared.load(library, game.id) }
    }
}
#endif

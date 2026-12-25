import SwiftUI

/// One rounded bar of ``SwiftUI/View/heldBlocks(_:_:anchor:)``, stage pixels from the start of its place; [y]: its own middle, from the
/// place's vertical anchor (`ui/HeldBlocks.kt:19 · HeldBar` of DELOS for Android).
struct HeldBar: Equatable {
    let x: Double, y: Double, width: Double, height: Double
    var radius: Double?

    /// How wide it is in a place [room] wide, 0 where nothing of it fits (`HeldBlocks.kt:38`).
    func width(in room: Double) -> Double { max(min(width, room - x), 0) }
}

/// The bars' look (`HeldBlocks.kt:49-51`).
enum HeldLook {
    static let alpha = 0.14
    static let low = 0.55
    static let breath = 700.0
}

/// Home's info block while the focus runs past the games (`HomeScreen.kt:1007 · HeldInfo`): the title, the info row, the description and a
/// tablet's right column.
enum HeldInfo {
    static let title = [HeldBar(x: 0, y: 0, width: titleWidth, height: 72, radius: 20)]
    static let info = [HeldBar(x: 0, y: 0, width: 330, height: 36, radius: 14), HeldBar(x: 370, y: 0, width: 110, height: 36),
                       HeldBar(x: 494, y: 0, width: 190, height: 36), HeldBar(x: 698, y: 0, width: 260, height: 36)]
    /// From the top of the description's place, not its middle: Android's numbers in a place of all three lines (72.5 px to its middle).
    /// A game with a shorter description, or none yet, has a lower place, whose middle would put the first bar on the info row.
    static let about = [HeldBar(x: 0, y: 42.5, width: 1100, height: 22), HeldBar(x: 0, y: 84.5, width: 1020, height: 22),
                        HeldBar(x: 0, y: 126.5, width: 640, height: 22)]
    static let details = [HeldBar(x: 0, y: -110, width: 90, height: 90), HeldBar(x: 120, y: -110, width: 90, height: 90),
                          HeldBar(x: 0, y: 80, width: 560, height: 220, radius: 28)]
    /// The title's place is at least this wide, so a short name or logo does not cut the bar.
    static let titleWidth = 420.0
}

/// Quiet bars over an element's place while the focus runs past it (owner, 2026-12-24; `HeldBlocks.kt:26 · heldBlocks`): the content
/// keeps its place and is not drawn, which its owner does (its opacity belongs to the game it shows, so an old one never comes back on
/// its way out). The bars are cut to the element's width. They breathe in the full look and stand still with reduced motion and in the
/// light look (``LightLook``), where nothing decorative animates.
private struct HeldBlocks: ViewModifier {
    let shown: Bool
    let bars: [HeldBar]
    let anchor: VerticalAlignment

    func body(content: Content) -> some View {
        content.overlay(alignment: Alignment(horizontal: .leading, vertical: anchor)) {
            if shown { HeldBars(bars: bars).transition(.identity) }
        }
    }
}

private struct HeldBars: View {
    let bars: [HeldBar]
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @State private var low = false

    var body: some View {
        let still = !LightLook.loops(reduced: reduced)
        GeometryReader { proxy in
            // An element with no width of its own (nothing known of the game yet) cuts nothing (HeldBlocks.kt:35)
            let room = proxy.size.width <= 1 ? .infinity : Double(proxy.size.width) / stage.scale
            ZStack(alignment: .topLeading) {
                ForEach(bars.indices, id: \.self) { index in
                    let bar = bars[index], width = bar.width(in: room)
                    RoundedRectangle(cornerRadius: stage.px(bar.radius ?? bar.height / 2))
                        .fill(colors.text.color)
                        .frame(width: stage.px(width), height: stage.px(bar.height))
                        .offset(x: stage.px(bar.x), y: stage.px(bar.y - bar.height / 2))
                }
            }
        }
        // The bars are placed from the anchor: no height of their own
        .frame(height: 0)
        .opacity(HeldLook.alpha * (low ? HeldLook.low : 1))
        .onAppear {
            guard !still else { return }
            withAnimation(.linear(duration: HeldLook.breath / 1000).repeatForever(autoreverses: true).atEffectPace()) { low = true }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Draws [bars] over this view's place while [shown] (``HeldBlocks``), measured from its [anchor].
    func heldBlocks(_ shown: Bool, _ bars: [HeldBar], anchor: VerticalAlignment = .center) -> some View {
        modifier(HeldBlocks(shown: shown, bars: bars, anchor: anchor))
    }
}

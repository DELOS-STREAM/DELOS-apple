import Foundation

/// A placeholder cover's title as Home's row sets it (``PlaceholderArt``): its [size], its [inset] from the cover's sides and [bottom]
/// edge (stage pixels) and whether it is [fit] to its longest word. Every placeholder cover in Home's look (Home's row, the tutorial's
/// demo covers) takes it from ``of(_:wide:)``, so a title breaks only between words (Android `shell/ui/CoverTitle.kt`).
struct CoverTitle: Equatable {
    let size: Double, inset: Double, bottom: Double, fit: Bool

    /// The fit's floor: a word never shrinks below 0.4 of the title's size.
    static let minFit = 0.4

    /// The narrowest cover that carries its title, stage pixels: on a smaller one no word fits at a size that can be read (L18).
    static let minCover = 140.0

    /// Whether a cover [width] stage pixels wide shows its title; what is around a smaller one names the game.
    static func shown(_ width: Double) -> Bool { width >= minCover }

    /// The title of a cover at [scale] of Home's full-size cover ([wide]: the wide first cover): a smaller cover sets it smaller
    /// (the wide one at most 40 %, so its name stays on one line clear of the badge, the others at most 20 %) and fits it to its
    /// longest word, with the cover's own inset.
    static func of(_ scale: Double, wide: Bool = false) -> CoverTitle {
        CoverTitle(size: (wide ? 72 : 34) * min(max(scale, wide ? 0.6 : 0.8), 1),
                   inset: (wide ? 44 : 26) * scale, bottom: (wide ? 40 : 26) * scale, fit: scale < 1)
    }

    /// The title's size on iPhone Duo's cover at [scale]: the closed display's (``of(_:wide:)`` at 0.55) grown with the cover, whose row is scaled as a
    /// whole from one pose to another.
    static func whole(_ scale: Double, wide: Bool) -> Double { scale * (wide ? 78 : 49) }

    /// The size of a fit title: [size] shrunk, down to ``minFit`` of it, until its longest word, [widest] wide at [size], fits
    /// [room] (the cover's width minus both insets, same units as [widest]). 3 % of the room stay free: the word laid out at the
    /// smaller size is a pixel or two wider than the measurement scaled down.
    static func fitSize(_ size: Double, room: Double, widest: Double) -> Double {
        size * (widest <= 0 ? 1 : min(max((room * 0.97 - 1) / widest, minFit), 1))
    }
}

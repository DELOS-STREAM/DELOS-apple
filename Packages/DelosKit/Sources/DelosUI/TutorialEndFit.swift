import Foundation

/// The tutorial's end page (Android TutorialLessonFit.kt `endPageFit`; audit P1 #22, prototype `build/audit-protos/tutorial` A with
/// fallback C): ``EndLayout/a`` the check and gaps × the compact scale, the check shrinking down to 100 where the block is too tall;
/// ``EndLayout/c`` the 64 px check in the kicker's row.
enum EndLayout: Equatable, Sendable { case a, c }

/// The end page's layout, its check's size and the factor of its gaps (stage px).
struct EndFit: Equatable, Sendable {
    let layout: EndLayout
    let check: Double
    let gapScale: Double
}

enum EndSize {
    static let check = 200.0
    static let checkMin = 100.0
    static let checkSmall = 64.0
    static let kickerGap = 40.0
    static let titleGap = 20.0
    static let noteGap = 22.0
    static let buttonGap = 60.0
    static let buttonGapMin = 32.0
    static let buttonGapSmall = 40.0
    static let smallRowGap = 14.0
    static let noteMax = 1100.0
    /// The Start button's capsule; on a compact stage its focus reach (``buttonReach``) is the content area's, elsewhere it keeps
    /// today's room round it (``buttonRoom``).
    static let button = 86.0
    static let buttonReach = 9.0
    static let buttonRoom = 44.0
}

/// The end page in a content area [height] high (stage px) at [compactScale] (1 on standard stages), for the measured [kicker],
/// [title] and [note] heights and the button's [buttonRoom] on each side.
func endPageFit(height: Double, compactScale: Double, kicker: Double, title: Double, note: Double, buttonRoom: Double) -> EndFit {
    typealias S = EndSize
    let f = compactScale
    let rest = S.kickerGap * f + kicker + S.titleGap * f + title + S.noteGap * f + note + max(S.buttonGapMin, S.buttonGap * f) + S.button
        + 2 * buttonRoom
    let check = S.check * f
    if check + rest <= height { return EndFit(layout: .a, check: check, gapScale: f) }
    let smaller = max(S.checkMin, height - rest)
    if smaller + rest <= height + 0.5 { return EndFit(layout: .a, check: smaller, gapScale: f) }
    return EndFit(layout: .c, check: S.checkSmall, gapScale: 1)
}

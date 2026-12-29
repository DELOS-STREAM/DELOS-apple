import DelosData
import SwiftUI

/// The texts of the streaming-time block in the current language (`PlaytimeTexts`, `PlaytimeFormat.parts`,
/// `LastStreamed.format` of DELOS for Android).
struct PlaytimeTexts: Equatable {
    struct Parts: Equatable {
        /// Big: "20.4", "45".
        let number: String
        /// Small: "hours", "minutes", or "h", "min" in the short form.
        let unit: String
    }

    let eyebrowTime: String
    let eyebrowLast: String
    let full: Parts
    let short: Parts
    let last: String

    init(_ playtime: Playtime, now: Date = Date(), locale: Locale = .current, calendar: Calendar = .current) {
        // Upper-cased in the locale (a Turkish i becomes İ)
        eyebrowTime = L("playtime_eyebrow_time").uppercased(with: locale)
        eyebrowLast = L("playtime_eyebrow_last").uppercased(with: locale)
        let amount = PlaytimeAmount(seconds: playtime.totalSeconds)
        full = Self.parts(amount, short: false, locale: locale)
        short = Self.parts(amount, short: true, locale: locale)
        last = Self.last(LastStreamed(playtime.lastStreamed, now: now, calendar: calendar), locale: locale)
    }

    static func parts(_ amount: PlaytimeAmount, short: Bool, locale: Locale) -> Parts {
        switch amount {
        case .minutes(let count):
            return Parts(number: count.formatted(.number.locale(locale)),
                         unit: short ? L("playtime_unit_minutes_short") : LPlural("playtime_unit_minutes", count))
        case .tenthsOfHours(let tenths):
            let whole = tenths % 10 == 0
            let number = whole
                ? (tenths / 10).formatted(.number.locale(locale))
                : (Double(tenths) / 10).formatted(.number.locale(locale).precision(.fractionLength(1)))
            let unit = short
                ? L("playtime_unit_hours_short")
                : whole ? LPlural("playtime_unit_hours", tenths / 10) : L("playtime_unit_hours_fraction")
            return Parts(number: number, unit: unit)
        }
    }

    static func last(_ relative: LastStreamed, locale: Locale) -> String {
        switch relative {
        case .never: L("playtime_never")
        case .today: L("playtime_last_today")
        case .yesterday: L("playtime_last_yesterday")
        case .days(let count): LPlural("playtime_last_days", count)
        case .weeks(let count): LPlural("playtime_last_weeks", count)
        case .date(let date): date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
        }
    }
}

/// The info row under the title (`InfoBar` of DELOS for Android): the streaming-time block at its start, then 30 px
/// of air and the badges (the facts, a divider and the tags). The block gives up the last-streamed column, then the long
/// unit, when the row is too narrow; the badges scroll in the room it leaves when they do not fit. On a very narrow
/// compact stage ([above], ``HomeCompact/blockAbove(areaWidth:scale:)``) the block stands above the badges instead, and
/// scrolls when not even its short form fits the row.
struct InfoRow<Facts: View, Tags: View>: View {
    let playtime: Playtime
    /// Stage pixels: the row's height; with the block [above] the badges, the gap and the block's own height are in it.
    let height: Double
    let hasFacts: Bool
    let hasTags: Bool
    var above = false
    /// The game the row shows (Home): when it changes the streaming time and the badges fade through (``Motion/infoOut``,
    /// ``Motion/infoInDelay``, ``Motion/fade``) and the badges glide to their new x on ``geometrySpring``; with reduced motion they only
    /// fade (InfoBar.kt `badgesX`, HomeScreen.kt `ShownInfo`). Nil: the row just shows its content.
    var identity: AnyHashable? = nil
    /// Which way the change slides (``Motion/infoTravel(from:to:slides:)``; 0: the fade alone).
    var travel = 0
    /// What the badges show for the same game changed (its metadata arrived, HomeScreen.kt `infoOf`): they fade in (``FadeThrough``).
    var revision: AnyHashable = 0
    /// The game is not drawn, its row keeps its place: the focus runs past it and quiet bars stand there (``SwiftUI/View/heldBlocks(_:_:anchor:)``).
    var away = false
    @ViewBuilder let facts: () -> Facts
    @ViewBuilder let tags: () -> Tags
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let texts = PlaytimeTexts(playtime)
        let block = above ? HomeCompact.blockHeight : height
        Group {
            if above {
                VStack(alignment: .leading, spacing: stage.px(HomeCompact.blockAboveGap)) {
                    fading(self.stat(texts, height: block, scrolls: true))
                    fading(BadgeStrip(hasFacts: hasFacts, hasTags: hasTags, facts: facts, tags: tags), revision: revision)
                }
            } else {
                HStack(spacing: stage.px(HomeCompact.blockGapX)) {
                    fading(self.stat(texts, height: block, scrolls: false))
                        .layoutPriority(1)
                    fading(BadgeStrip(hasFacts: hasFacts, hasTags: hasTags, facts: facts, tags: tags), revision: revision)
                }
            }
        }
        .frame(height: stage.px(height), alignment: .top)
        // The badges' x follows the stat block's width on the geometry spring; the fades carry their own timing
        .animation(identity == nil || reduced ? nil : geometrySpring, value: identity)
    }

    /// [content] fading through when ``identity`` changes (``FadeThrough``), fading in when only [revision] does.
    @ViewBuilder private func fading<V: View>(_ content: V, revision: AnyHashable = 0) -> some View {
        if let identity {
            FadeThrough(identity: identity, revision: revision, travel: travel, away: away) { content }
        } else {
            content
        }
    }

    /// The widest form of the block that fits; with [scrolls], the short one scrolling when none does (`StreamingTimeBlock`,
    /// PlaytimeBlock.kt:146-150), otherwise the short one whatever its width (InfoBar.kt:84-87).
    @ViewBuilder private func stat(_ texts: PlaytimeTexts, height: Double, scrolls: Bool) -> some View {
        if scrolls {
            ViewThatFits(in: .horizontal) {
                StatRow(texts: texts, fit: .full, height: height)
                StatRow(texts: texts, fit: .statOnly, height: height)
                StatRow(texts: texts, fit: .short, height: height)
                MarqueeContent(key: texts) { StatRow(texts: texts, fit: .short, height: height) }
            }
        } else {
            ViewThatFits(in: .horizontal) {
                StatRow(texts: texts, fit: .full, height: height)
                StatRow(texts: texts, fit: .statOnly, height: height)
                StatRow(texts: texts, fit: .short, height: height)
            }
        }
    }
}

/// How much of the stat block is shown (`PlaytimeFit`).
enum PlaytimeFit {
    /// Streaming time, divider and last streamed.
    case full
    /// Streaming time with the full unit alone.
    case statOnly
    /// Streaming time with the short unit alone.
    case short
}

/// The streaming-time block (`StatRow`): the small-caps eyebrow STREAMING TIME in the main color over the amount (big
/// number, smaller unit), a thin divider, then LAST STREAMED over its day. Not focusable. Shown for an app never
/// streamed too ("0 hours", "Never").
struct StatRow: View {
    let texts: PlaytimeTexts
    let fit: PlaytimeFit
    let height: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    static let gap = 22.0

    /// The widest form of [texts] that fits [width] stage pixels, measured: a row that keeps its views when the width changes (iPhone Duo's poses),
    /// where `ViewThatFits` swaps them.
    @MainActor static func fit(_ texts: PlaytimeTexts, width: Double, stage: Stage) -> PlaytimeFit {
        func measured(_ text: String, _ size: Double, _ weight: Double, tracking: Double = 0) -> Double {
            let size = stage.tpx(size)
            return Double(DelosFonts.width(text, DelosFonts.figtreeFont(size, weight: weight)) + size * tracking * CGFloat(text.count)) / stage.scale
        }
        let time = max(measured(texts.eyebrowTime, 14, 700, tracking: 0.16), measured(texts.full.number, 31, 700) + 8 + measured(texts.full.unit, 21, 600))
        let last = max(measured(texts.eyebrowLast, 14, 700, tracking: 0.16), measured(texts.last, 24, 600))
        // A hair more than measured: the digits' even width and the rounding to whole pixels
        return (time + last) * 1.02 + 2 * gap + 2 <= width ? .full : time * 1.02 <= width ? .statOnly : .short
    }

    var body: some View {
        let parts = fit == .short ? texts.short : texts.full
        HStack(spacing: stage.px(Self.gap)) {
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow(text: texts.eyebrowTime, color: colors.accentText)
                HStack(alignment: .firstTextBaseline, spacing: stage.px(8)) {
                    Text(parts.number)
                        .font(DelosFonts.figtree(stage.tpx(31), .bold).monospacedDigit())
                        .foregroundStyle(colors.text.color)
                    Text(parts.unit)
                        .font(DelosFonts.figtree(stage.tpx(21), .semibold))
                        .foregroundStyle(colors.text2.color)
                }
                .frame(height: stage.tpx(StatLines.value))
            }
            if fit == .full {
                StatDivider()
                VStack(alignment: .leading, spacing: 0) {
                    Eyebrow(text: texts.eyebrowLast, color: colors.text3)
                    Text(texts.last)
                        .font(DelosFonts.figtree(stage.tpx(24), .semibold).monospacedDigit())
                        .foregroundStyle(colors.text2.color)
                        .frame(height: stage.tpx(StatLines.value))
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
        .frame(height: stage.px(height))
        // A soft dark shadow: all the readability the texts get, no plate behind them
        .textShadow(color: .black.opacity(0.6), radius: 4.5, y: 2, themed: true)
    }
}

/// The small-caps label over a stat (STREAMING TIME, LAST STREAMED): 14 px bold, tracked 0.16 em.
struct Eyebrow: View {
    let text: String
    let color: RGBA
    @Environment(\.stage) private var stage

    var body: some View {
        Text(text)
            .font(DelosFonts.figtree(stage.tpx(14), .bold))
            .tracking(stage.tpx(14) * 0.16)
            // In the side menu's card, whose texts may shrink, the line's fixed height made it smaller than the platform's smallest text
            .minimumScaleFactor(1)
            .foregroundStyle(color.color)
            // The line keeps its height, the block's, also where the platform's smallest text raises the capitals: they fill it
            // and rise over it by what their lower half gains, so the air to the value stays the design's (`PlaytimeBlock.kt · Eyebrow`)
            .frame(height: stage.px(StatLines.eyebrow))
            .offset(y: stage.px((14 - stage.textStagePx(14)) * 0.35))
    }
}

/// The bar between the block's columns: 2 px wide, 38 px high (50 in the CJK languages, ``StatLines``), the main color at 70 % fading out
/// over 22 % at both ends.
struct StatDivider: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let solid = colors.accent.opacity(0.7).color
        Capsule()
            .fill(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: solid, location: 0.22),
                                         .init(color: solid, location: 0.78), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: stage.px(2), height: stage.tpx(StatLines.bar))
    }
}

/// The line heights of the stat block (an eyebrow line over a value line) and its divider (`StatLines`, PlaytimeBlock.kt).
/// Korean, Japanese and Chinese glyphs are taller than the Latin ones the lines were made for: in those languages the lines
/// are taller, so nothing is cut off (DELOS for Android #164), and the divider grows with them. Follows the app language.
enum StatLines {
    static var tall: Bool { isTall(Bundle.module.preferredLocalizations.first ?? "en") }
    static var eyebrow: Double { tall ? 20 : 15 }
    static var value: Double { tall ? 40 : 31 }
    /// The block's height (46 in the Latin languages).
    static var row: Double { eyebrow + value }
    static var bar: Double { tall ? 50 : 38 }

    /// Whether [language] (an ISO 639 code, or a localization such as zh-Hans) writes in a script with the taller glyphs.
    static func isTall(_ language: String) -> Bool {
        ["ko", "ja", "zh"].contains(Locale(identifier: language).language.languageCode?.identifier ?? language)
    }
}

/// The fade-through of Home's info row (``Motion/infoOut``, ``Motion/infoInDelay``, ``Motion/fade``, on the CSS ease).
enum InfoFade {
    static let animation = ease(Motion.fade)

    /// The CSS ease over [ms] milliseconds.
    static func ease(_ ms: Double) -> Animation { .timingCurve(0.25, 0.1, 0.25, 1, duration: ms / 1000) }
}

/// Directional fade-through of content tied to the focused game (docs/DESIGN_SYSTEM.md Patterns; Android `ui/MotionKit.kt ·
/// directionalFadeThrough`; Home's info row, a tablet's description and details column): when [identity] (the game) changes the
/// leaving and the arriving content lie on top of each other, the old one fading out against the move, the new one in from the side the
/// focus went to ([travel]); when only [revision] changes (data that arrived for the same game, HomeScreen.kt `TabletDetails`) the
/// new content fades in where it stands, the fade alone (M1: nothing appears in one frame).
struct FadeThrough<Content: View>: View {
    let identity: AnyHashable
    var revision: AnyHashable = 0
    let travel: Int
    /// The content is not drawn and keeps its place. Set on the content itself: what leaves keeps the last value it had, so a game that
    /// was away does not show again on its way out.
    var away = false
    @ViewBuilder let content: () -> Content
    @Environment(\.stage) private var stage

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                content().id(revision).transition(.directionalFadeThrough(travel: 0, distance: 0))
            }
            .animation(InfoFade.animation, value: revision)
            .opacity(away ? 0 : 1)
            .id(identity)
            .transition(.directionalFadeThrough(travel: travel, distance: stage.px(Motion.infoSlide)))
        }
        .animation(InfoFade.animation, value: identity)
    }
}

/// How one sheet of tiles gives way to the same one with other sizes (Android `SheetMove`): the new tiles' size against the old ones', scaled round
/// [leaves] in the old sheet and [comes] in the new one.
struct SheetZoom: Equatable {
    var ratio = 1.0
    var leaves = UnitPoint.center, comes = UnitPoint.center
}

/// One of the two sheets of a zoom (Android `SheetThrough`; docs/DESIGN_SYSTEM.md of DELOS for Android, "Sheet zoom"): the one that [leaves] scales towards the
/// new size as it fades, the new one arrives from the other side of that scale. No tile travels by itself. Each sheet is given its own layout by who shows
/// them: SwiftUI goes on updating a view that a transition removes, so there the old tiles would run to their new places. [zoom] nil: the fade alone
/// (reduced motion, the light look). [arrives] false: it was there before.
struct SheetTurn: ViewModifier {
    let zoom: SheetZoom?
    let leaves, arrives: Bool
    @State private var here = false

    func body(content: Content) -> some View {
        let shown = leaves ? false : here || !arrives, scale = zoom.map { Motion.zoomScale($0.ratio) } ?? 1
        content
            .scaleEffect(shown ? 1 : leaves ? scale : 1 / scale, anchor: (leaves ? zoom?.leaves : zoom?.comes) ?? .center)
            .opacity(shown ? 1 : 0)
            .animation(leaves ? InfoFade.ease(Motion.infoOut) : InfoFade.ease(Motion.fade).delay(Motion.infoInDelay / 1000), value: shown)
            .onAppear { here = true }
    }
}

extension AnyTransition {
    /// Directional fade-through (docs/DESIGN_SYSTEM.md Patterns; Android `ui/MotionKit.kt · directionalFadeThrough`): the old
    /// content fades out in ``Motion/infoOut`` while sliding [distance] points against the move, the new one fades in over
    /// ``Motion/fade`` after ``Motion/infoInDelay`` while arriving from the side the focus went to over ``Motion/titleIn`` on
    /// ``Motion/titleEase``. [travel]: ``Motion/infoTravel(from:to:slides:)``; 0 is the fade alone.
    static func directionalFadeThrough(travel: Int, distance: Double) -> AnyTransition {
        let fadeIn = AnyTransition.opacity.animation(InfoFade.ease(Motion.fade).delay(Motion.infoInDelay / 1000))
        guard travel != 0 else { return .asymmetric(insertion: fadeIn, removal: fadeThroughExit(travel: 0, distance: distance)) }
        let slideIn = AnyTransition.offset(x: distance * Double(travel)).animation(.timingCurve(0.3, 0, 0.2, 1, duration: Motion.titleIn / 1000))
        return .asymmetric(insertion: fadeIn.combined(with: slideIn), removal: fadeThroughExit(travel: travel, distance: distance))
    }

    /// The leaving half of ``directionalFadeThrough(travel:distance:)``: out over ``Motion/infoOut`` on the CSS ease, sliding
    /// [distance] against the move on ``Motion/titleEase`` (Android `Motion.infoLeave`).
    static func fadeThroughExit(travel: Int, distance: Double) -> AnyTransition {
        let fadeOut = AnyTransition.opacity.animation(InfoFade.ease(Motion.infoOut))
        guard travel != 0 else { return fadeOut }
        return fadeOut.combined(with: .offset(x: -distance * Double(travel)).animation(.timingCurve(0.3, 0, 0.2, 1, duration: Motion.infoOut / 1000)))
    }

    /// Home's old title on a game change (M1; HomeScreen.kt `title`): it leaves like the info row's old content
    /// (``fadeThroughExit(travel:distance:)``) over the new one's place and takes no room while it does, so nothing beside it moves;
    /// the new one enters by itself (`TitleEntrance`).
    static func titleLeave(travel: Int, distance: Double) -> AnyTransition {
        .asymmetric(insertion: .identity, removal: fadeThroughExit(travel: travel, distance: distance).combined(with: AnyTransition(LeavesNoRoom())))
    }
}

/// A leaving view stops taking room at once: it is drawn from its leading edge in a frame of no width (``AnyTransition/titleLeave``).
private struct LeavesNoRoom: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.frame(width: phase.isIdentity ? nil : 0, alignment: .leading)
    }
}

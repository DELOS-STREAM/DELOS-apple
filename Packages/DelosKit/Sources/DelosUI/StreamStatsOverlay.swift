import DelosCore
import DelosData
import DelosMedia
import Foundation
import QuartzCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The statistics overlay as approved in `build/stats-proto` (DELOS for Android `StatsOverlay`, StatsOverlay.kt:79-150, #162):
/// Full is the C panel (660 stage px, a 72 % plate of Liquid Glass with an accent wash, the frame-time trace, grouped
/// two-column readings) in the profile's corner (`ui_stats_position`); Compact the F notch (frosted glass, the sign, four
/// pins, then every other reading in one endless swipeable row; owner 2026-12-10) hanging from the top edge. Full's readings
/// have fixed right-aligned JetBrains Mono slots, Compact's their own width; an unavailable one shows "—", and a reading the
/// stream cannot have is left out (``statsApplicable``).
///
/// Light over the running stream (owner, 2026-12-13: the glass stays, its cost goes): the readings change once a second and
/// Full draws only then and while it moves; Compact's row moves at most ``StatsRow/frameRate`` times a second, and a move only
/// shifts the row (``StatsShift``) without building or laying out its readings again.
///
/// [motion] is the panel's appearing and going and Full's roll-up under the open menu (``StatsMotion``); [ticker] is where
/// Compact's row stands.
struct StreamStatsOverlay: View {
    let statistics: StreamStatistics
    let compact: Bool
    var position = StatsPosition.topLeft
    var sentFPS: Double = 0
    let motion: StatsMotion
    var ticker = StatsTicker()
    /// Where they stand on the lower half of iPhone Duo's clamshell; nil over the picture.
    var strip: StreamDuoStrip?
    @Environment(\.streamDuo) private var duo
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reducedMotion

    private typealias M = StreamMenuLayout

    /// How fast Compact's row runs, stage pixels a second (Android `STATS_ROW_SPEED`; owner 2026-12-10: "medium").
    static let rowSpeed = 55.0
    /// How long the row waits after a swipe before it runs on (Android `STATS_ROW_HOLD_NS`).
    static let rowHoldSeconds = 5.0
    /// How far each end of the row fades out, stage pixels (Android `STATS_ROW_FADE`).
    static let rowFade = 64.0

    var body: some View {
        // Formatted once per reading, not per animation frame
        let readings = values
        let labels = names
        let shown = Set(StatsMetric.allCases.filter { statsApplicable($0, statistics, encrypted: statistics.encryption != nil) })
        TimelineView(.animation(paused: !motion.running)) { timeline in
            // Settled, the values are final at any time; running, every frame takes the timeline's
            let now = motion.running ? statsClock(timeline.date) : statsClock()
            if motion.visible(at: now) {
                let panel = !compact && strip == nil
                let text = ZStack {
                    if panel {
                        fullPanel(now: now, readings: readings, labels: labels, shown: shown).transition(swap)
                    } else {
                        ZStack {
                            compactPill(now: now, readings: readings, labels: labels, shown: shown)
                            if let strip, let grid = strip.grid {
                                columns(grid, of: strip, readings: readings, labels: labels)
                                    .opacity(min(max(motion.readings.value(at: now), 0), 1))
                                    .transition(swap)
                            }
                        }
                        .transition(swap)
                    }
                }
                if duo == nil {
                    text
                } else {
                    // One plate for all forms: bending the device it goes from the picture to the lower half and changes on the way
                    text.backgroundPreferenceValue(StatsPlatePlace.self) { places in
                        if let place = places[panel] {
                            GeometryReader { proxy in
                                let rect = proxy[place], grown = motion.pill.value(at: now)
                                ZStack {
                                    fullPlate.opacity(panel ? 1 : 0)
                                    pillPlate(pillShape).opacity(panel ? 0 : 1)
                                }
                                .frame(width: rect.width, height: rect.height)
                                .opacity(panel || motion.fades ? min(max(grown, 0), 1) : grown > 0 ? 1 : 0)
                                .offset(x: rect.minX, y: rect.minY)
                            }
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
        }
        .environment(\.glassOverMedia, true)
    }

    /// What only one form has. On iPhone Duo, whose pose changes the form, it leaves before the other form's comes, so two texts never lie on
    /// each other; elsewhere the forms change at once.
    private var swap: AnyTransition { duo == nil ? .opacity : Self.duoSwap }
    private static let duoSwap = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.14)), removal: .opacity.animation(.easeOut(duration: 0.14)))

    // MARK: Shared

    /// A text size. The overlay keeps its own sizes, but on iPhone Duo no text has less than 11 points.
    private func text(_ size: Double) -> CGFloat { duo == nil ? stage.px(size) : stage.tpx(size) }

    private var locale: Locale { Locale(identifier: Bundle.module.preferredLocalizations.first ?? "en") }

    /// The readings in ``StatsMetric`` order.
    private var values: [String] {
        statsValues(statistics, active: L("stats_overlay_active"), inactive: L("stats_overlay_inactive"),
                    encryption: statistics.encryption.map(statsEncryptionText), spatial: L("stats_overlay_audio_spatial"),
                    locale: locale)
    }

    /// The readings' names; jitter is the standard deviation of frame spacing, its symbol JetBrains Mono's own.
    private var names: [String] {
        StatsMetric.allCases.map { $0 == .jitter ? L(Self.labelKey($0)) + " σ" : L(Self.labelKey($0)) }
    }

    static func labelKey(_ metric: StatsMetric) -> String {
        switch metric {
        case .received: "stats_overlay_received"
        case .decoded: "stats_overlay_decoded"
        case .drawn: "stats_overlay_drawn"
        case .low: "stats_overlay_low"
        case .jitter: "stats_overlay_jitter"
        case .judder: "stats_overlay_judder"
        case .total: "stats_overlay_total"
        case .host: "stats_overlay_host"
        case .decode: "stats_overlay_decode"
        case .queue: "stats_overlay_queue"
        case .wait: "stats_overlay_wait"
        case .handoff: "stats_overlay_handoff"
        case .render: "stats_overlay_render"
        case .upscale: "stats_overlay_upscale"
        case .generation: "stats_overlay_generation"
        case .pyrowave: "stats_overlay_pyrowave"
        case .colour: "stats_overlay_colour"
        case .sharpen: "stats_overlay_sharpen"
        case .rtt: "stats_overlay_rtt"
        case .variation: "stats_overlay_variation"
        case .loss: "stats_overlay_loss"
        case .target: "stats_overlay_target"
        case .receiveRate: "stats_overlay_rate"
        case .repairs: "stats_overlay_repairs"
        case .keyframeWaits: "stats_overlay_keyframe"
        case .resolution: "stats_overlay_resolution"
        case .codec: "stats_overlay_codec"
        case .range: "stats_overlay_range"
        case .decoder: "stats_overlay_decoder"
        case .display: "stats_overlay_display"
        case .vrr: "stats_overlay_vrr"
        case .gameShown: "stats_overlay_game"
        case .encryption: "stats_overlay_encryption"
        case .audio: "stats_overlay_audio"
        case .audioDelay: "stats_overlay_audio_delay"
        }
    }

    /// The tags of Compact's row groups, by ``StatsMetric/pages`` section; the three timing sections share one (Android `pageTag`).
    private func pageTag(_ section: Int) -> String {
        switch section {
        case 0: L("stats_overlay_page_cadence")
        case 1, 2, 3: L("stats_overlay_page_timing")
        case 4: L("stats_overlay_link")
        case 5: L("stats_overlay_recovery")
        case 6: L("stats_overlay_picture")
        default: L("stats_overlay_output")
        }
    }

    /// A reading's colour: its health for the drawn frame rate, the 1 % low, the round trip and the loss (Android
    /// `statsColor`); else the text colour.
    private func color(_ metric: StatsMetric) -> RGBA {
        let health: StatisticsHealth? = switch metric {
        case .drawn: .fps(statistics.renderingFPS, sent: sentFPS)
        case .low: statistics.measurements?.presentedOnePercentLowFPS.map { .low($0, sent: sentFPS) }
        case .rtt: statistics.networkMilliseconds.map { .network($0) }
        case .loss: statistics.lostFramesPercent.map { .loss($0) }
        default: nil
        }
        switch health {
        case .good?: return StatusColors.ok
        case .warning?: return StatusColors.warn
        case .error?: return StatusColors.bad
        case nil: return colors.text
        }
    }

    /// A reading in its fixed slot (Full): [zero] is the width of one digit, points.
    private func value(_ metric: StatsMetric, _ text: String, size: CGFloat, weight: Double, zero: CGFloat) -> some View {
        let unavailable = text == "—"
        return Text(verbatim: text)
            .font(DelosFonts.mono(size, weight: unavailable ? 400 : weight))
            .foregroundStyle((unavailable ? colors.text2 : color(metric)).color)
            .lineLimit(1)
            .fixedSize()
            .frame(width: zero * CGFloat(metric.slots), alignment: .trailing)
    }

    // MARK: Full

    private func fullPanel(now: Double, readings: [String], labels: [String], shown: Set<StatsMetric>) -> some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(18), style: .continuous)
        let bounce = stage.px(Motion.rollBounce)
        let box = motion.box.value(at: now)
        let edge = duo?.statisticsEdge ?? M.statsEdgeInset
        // Past either end the box goes rollBounce at the spring's peak, whatever its height
        func past(_ over: Double) -> CGFloat { CGFloat(min(max(over / Motion.springPeak, 0), 1)) * bounce }
        return StatsShrinkLayout(shrink: past(-box)) {
            VStack(alignment: .leading, spacing: 0) {
                fullHeader
                if motion.bodyDrawn(at: now) {
                    StatsRollLayout(open: box, overshoot: past(box - 1)) { fullBody(now: now, readings: readings, labels: labels, shown: shown) }
                        .clipped()
                }
            }
        }
        .padding(.horizontal, stage.px(16))
        .padding(.vertical, stage.px(12))
        .frame(width: stage.px(M.statsFullWidth))
        .background { if duo == nil { fullPlate } }
        .clipShape(shape)
        .anchorPreference(key: StatsPlatePlace.self, value: .bounds) { [true: $0] }
        .opacity(min(max(motion.pill.value(at: now), 0), 1))
        .padding(.leading, stage.px(edge + stage.safe.leading))
        .padding(.trailing, stage.px(edge + stage.safe.trailing))
        .padding(.top, position.top ? stage.px(edge + stage.safe.top) : 0)
        .padding(.bottom, position.top ? 0 : stage.px(edge + stage.safe.bottom))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.alignment(position))
        .allowsHitTesting(false)
    }

    private var fullPlate: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(18), style: .continuous)
        return ZStack {
            GlassShape(shape, tint: colors.bg.opacity(DelosColors.overVideoPlate), role: .panel)
            shape.fill(LinearGradient(
                stops: [.init(color: colors.accent.opacity(Self.washAlpha).color, location: 0), .init(color: .clear, location: 1)],
                startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0)))
                .mask(alignment: .top) { Rectangle().frame(height: stage.px(58)) }
            shape.strokeBorder(colors.line.color, lineWidth: stage.px(1))
        }
        .clipShape(shape)
    }

    /// Where the full panel sits for [position].
    static func alignment(_ position: StatsPosition) -> Alignment {
        switch position {
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        }
    }

    private func kicker(_ text: String, size: Double, tracking: Double, color: RGBA) -> some View {
        Text(verbatim: text.uppercased(with: locale))
            .font(DelosFonts.mono(self.text(size), weight: 650))
            .tracking(self.text(size) * tracking)
            .foregroundStyle(color.color)
            .lineLimit(1)
    }

    /// The kicker, the total latency and the drawn FPS (Android `FullPanel` header; owner 2026-12-10: the total latency is
    /// the reading that matters most, in plain words).
    private var fullHeader: some View {
        let lead = stage.px(27)
        let drawn = statistics.renderingFPS.flatMap { $0 >= 0 ? String(min(Int($0.rounded()), 999)) : nil } ?? "—"
        let total = statistics.totalLatencyMilliseconds.map { String(min(Int($0.rounded()), 999)) } ?? "—"
        return HStack(spacing: 0) {
            SymbolView(symbol: Symbols.overlay, size: 20, color: colors.accentText)
            Spacer().frame(width: stage.px(10))
            Group {
                let title = kicker(L("stats_overlay_title"), size: 12, tracking: 0.075, color: colors.accentText)
                if duo == nil {
                    title
                } else {
                    // Whole or not at all: the two readings need the header's width
                    ViewThatFits(in: .horizontal) {
                        title.fixedSize()
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .firstTextBaseline, spacing: stage.px(10)) {
                Text(verbatim: total)
                    .font(DelosFonts.mono(lead, weight: 650))
                    .foregroundStyle(colors.text.color)
                    .lineLimit(1)
                    .frame(width: DelosFonts.width("000", DelosFonts.monoFont(lead, weight: 650)), alignment: .trailing)
                Text(L("stats_overlay_ms_latency"))
                    .font(DelosFonts.mono(text(13), weight: 450))
                    .foregroundStyle(colors.text2.color)
                    .lineLimit(1)
            }
            .layoutPriority(duo == nil ? 0 : 1)
            Spacer().frame(width: stage.px(18))
            HStack(alignment: .firstTextBaseline, spacing: stage.px(10)) {
                Text(verbatim: drawn)
                    .font(DelosFonts.mono(lead, weight: 650))
                    .foregroundStyle(colors.text.color)
                    .lineLimit(1)
                    .frame(width: DelosFonts.width("000", DelosFonts.monoFont(lead, weight: 650)), alignment: .trailing)
                Text(L("stats_overlay_fps_drawn"))
                    .font(DelosFonts.mono(text(13), weight: 450))
                    .foregroundStyle(colors.text2.color)
                    .lineLimit(1)
            }
            .layoutPriority(duo == nil ? 0 : 1)
        }
    }

    private func fullBody(now: Double, readings: [String], labels: [String], shown: Set<StatsMetric>) -> some View {
        let base = text(16)
        let zero = DelosFonts.width("0", DelosFonts.monoFont(base))
        let rise = stage.px(Motion.rise)
        func band(_ i: Int) -> (opacity: Double, offset: CGFloat) {
            let risen = motion.bands[i].value(at: now)
            return (min(max(risen, 0), 1), CGFloat(1 - risen) * rise)
        }
        func datum(_ metric: StatsMetric, rule: Bool = false) -> some View {
            HStack(alignment: .lastTextBaseline, spacing: stage.px(8)) {
                Text(verbatim: labels[metric.rawValue])
                    .font(DelosFonts.mono(base))
                    .foregroundStyle(colors.text2.color)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                value(metric, readings[metric.rawValue], size: base, weight: 550, zero: zero)
            }
            .padding(.vertical, stage.px(1))
            .overlay(alignment: .bottom) {
                if rule { Rectangle().fill(colors.line.color).frame(height: stage.px(1)) }
            }
            .shadow(color: colors.bg.color, radius: stage.px(1), y: stage.px(1))
        }
        @ViewBuilder func group(_ title: String, _ metrics: [StatsMetric], rules: Bool = false) -> some View {
            let visible = metrics.filter { shown.contains($0) }
            if !visible.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    kicker(title, size: 12, tracking: 0.08, color: colors.accent2Text).padding(.bottom, stage.px(2))
                    ForEach(visible, id: \.self) { datum($0, rule: rules) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        let intervals = statistics.measurements?.presentIntervalsMilliseconds
        // With DELOS Tide the measured presents are the game's pictures: their target is the game's own interval
        let cadence = (statistics.gameFPS ?? 0) > 0 ? statistics.gameFPS! : sentFPS
        let target = cadence > 0 ? 1000 / cadence : 0
        let small = DelosFonts.mono(text(12))
        let format = (StatsMetric.pages[6] + StatsMetric.pages[7]).filter { shown.contains($0) }
        let cadenceRows = StatsMetric.range(.received, through: .judder), linkRows = StatsMetric.range(.rtt, through: .keyframeWaits)
        let timingRows = StatsMetric.range(.host, through: .sharpen)
        func count(_ metrics: [StatsMetric]) -> Int { metrics.count { shown.contains($0) } }
        // A line of JetBrains Mono is 1.32 of its size, with 1 over and under it
        let parts = duo?.picture == nil ? StreamDuo.FullParts() : duo?.fullParts(
            height: stage.height, line: stage.textStagePx(16) * 1.32 + 2, cadence: count(cadenceRows), link: count(linkRows),
            timing: count(timingRows), format: format.count) ?? StreamDuo.FullParts()
        func rows(_ metrics: [StatsMetric]) -> [StatsMetric] { parts.all ? metrics : metrics.filter { !StatsMetric.leastOfUse.contains($0) } }
        return VStack(alignment: .leading, spacing: 0) {
            // The rule under the header
            Rectangle().fill(colors.line.color).frame(height: stage.px(1)).padding(.top, stage.px(8) - stage.px(1))
            Spacer().frame(height: stage.px(6))
            // Frame time trace: the last 42 real presentation intervals around the target line; nothing drawn without them
            if parts.trace {
                VStack(spacing: stage.px(2)) {
                    HStack {
                        Text(L("stats_overlay_trace")).lineLimit(1)
                        Spacer(minLength: stage.px(8))
                        Text(intervals != nil && target > 0
                             ? L("stats_overlay_chart_target", String(format: "%.1f", locale: locale, target))
                             : L("stats_overlay_unmeasured"))
                            .lineLimit(1)
                    }
                    .font(small)
                    .foregroundStyle(colors.text2.color)
                    StatsTrace(intervals: target > 0 ? intervals : nil, target: target, line: colors.line, stroke: colors.accent2Text,
                               width: stage.px(1.55), dot: stage.px(1))
                        .frame(height: stage.px(30))
                }
                .padding(.top, stage.px(4)).padding(.bottom, stage.px(5))
                .opacity(band(0).opacity).offset(y: band(0).offset)
            }
            HStack(alignment: .top, spacing: stage.px(12)) {
                VStack(spacing: stage.px(6)) {
                    group(L("stats_overlay_cadence"), rows(cadenceRows))
                        .opacity(band(1).opacity).offset(y: band(1).offset)
                    group(L("stats_overlay_link"), rows(linkRows))
                        .opacity(band(2).opacity).offset(y: band(2).offset)
                }
                .frame(maxWidth: .infinity)
                // The total latency leads the header, not this list
                group(L("stats_overlay_timing"), timingRows, rules: true)
                    .opacity(band(1).opacity).offset(y: band(1).offset)
            }
            if parts.format {
                Spacer().frame(height: stage.px(6))
                VStack(alignment: .leading, spacing: 0) {
                    kicker(L("stats_overlay_format"), size: 12, tracking: 0.08, color: colors.accent2Text).padding(.bottom, stage.px(2))
                    HStack(alignment: .top, spacing: stage.px(12)) {
                        ForEach(0..<2, id: \.self) { column in
                            VStack(spacing: 0) {
                                ForEach(format.enumerated().filter { $0.offset % 2 == column }.map(\.element), id: \.self) { datum($0) }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                .opacity(band(3).opacity).offset(y: band(3).offset)
            }
        }
    }

    // MARK: Compact

    /// The F notch at its fixed stage size (Android `CompactStrip`): a 64 px notch, labels 16 px, readings 22 px and the four
    /// pinned readings 24 px, each reading 8 px after its label. Every other reading the stream can have runs in one endless
    /// row (``StatsRow``).
    /// The Compact notch's layout on this stage (``CompactStatsFit``): the notch is the stage less the edge inset and the safe inset
    /// on each side.
    private var compactFit: CompactStatsFit {
        if let strip { return CompactStatsFit(twoLines: strip.lines == 2, shortPins: true) }
        return CompactStatsFit.fit(notchWidth: stage.width - 2 * M.statsEdgeInset - stage.safe.leading - stage.safe.trailing,
                            sign: L("stats_overlay_sign"), labels: StatsMetric.pins.map { L(Self.labelKey($0)) },
                            short: CompactStatsFit.shortLabels)
    }

    /// CompactNotchShape (StatsOverlay.kt): square where it meets the top edge, fully round below; two lines keep their bottom corners at the
    /// fit's radius. The clamshell's strip meets no edge.
    private var pillShape: UnevenRoundedRectangle {
        let round = strip.flatMap { $0.lines == 1 ? stage.px($0.rect.height / $0.scale / 2) : nil } ?? stage.px(compactFit.radius)
        let top = strip == nil ? 0 : round
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: round, bottomTrailingRadius: round, topTrailingRadius: top)
    }

    private func pillPlate(_ shape: UnevenRoundedRectangle) -> some View {
        ZStack {
            // Frosted glass as Android's notch window (owner, 2026-12-06: Liquid Glass did not suit the notch; Full keeps it): the
            // system's blur under Android's 72 % plate; in the light look a denser plate alone, no blur of the video at every frame
            if LightLook.on {
                shape.fill(colors.bg.opacity(GlassDetail.readable).color)
            } else {
                shape.fill(.ultraThinMaterial)
                shape.fill(colors.bg.opacity(DelosColors.overVideoPlate).color)
            }
            shape.fill(LinearGradient(
                stops: [.init(color: colors.accent.opacity(Self.washAlpha).color, location: 0), .init(color: .clear, location: 0.42)],
                startPoint: .leading, endPoint: .trailing))
            // No outline where the notch meets the top edge
            shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)).mask { Rectangle().padding(.top, strip == nil ? stage.px(1) : 0) }
        }
    }

    private func compactPill(now: Double, readings: [String], labels: [String], shown: Set<StatsMetric>) -> some View {
        let px = { (value: Double) in stage.px(value) }
        let strip = strip
        let fit = compactFit
        let short = fit.shortPins ? CompactStatsFit.shortLabels : nil
        // Of the clamshell's half, whose stage is not zoomed
        func own(_ value: Double) -> CGFloat { px(value / (strip?.scale ?? 1)) }
        let shape = pillShape
        let grown = motion.pill.value(at: now)
        let visible = min(max(motion.readings.value(at: now), 0), 1)
        let sign = L("stats_overlay_sign")
        let groups = statsRow { shown.contains($0) }

        func datum(_ metric: StatsMetric, pin: Bool, shortLabel: String? = nil) -> some View {
            // With DELOS Tide the drawn pin reads the game's rate and the shown one, "FPS 60 / 120" (owner, 2026-12-10)
            let game = pin && metric == .drawn ? statistics.gameFPS : nil
            let tide = game != nil && statistics.renderingFPS != nil
            let text = tide
                ? "\(statsNumber(game, decimals: 0, limit: 999, unit: "", locale: locale)) / \(statsNumber(statistics.renderingFPS, decimals: 0, limit: 999, unit: "", locale: locale))"
                : readings[metric.rawValue]
            let unavailable = text == "—"
            return HStack(spacing: px(8)) {
                Text(verbatim: tide ? "FPS" : shortLabel ?? labels[metric.rawValue])
                    .font(DelosFonts.mono(self.text(16)))
                    .foregroundStyle((pin ? colors.accentText : colors.text2).color)
                    .lineLimit(1)
                    .fixedSize()
                // Each reading keeps the widest it has been, right-aligned in it, so a value that changes length each update
                // never jerks the row (StatsTicker.slot)
                StatsSlot(ticker: ticker, key: metric.rawValue, pinned: pin, scale: px(1)) {
                    Text(verbatim: text)
                        .font(DelosFonts.mono(px(pin ? 24 : 22), weight: unavailable ? 400 : 650))
                        .foregroundStyle((unavailable ? colors.text2 : color(metric)).color)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(statsCopySpace)).maxX } action: { end in
                if !pin { ticker.placed(key: metric.rawValue, end: Double(end)) }
            }
        }
        func divider() -> some View { Rectangle().fill(colors.line.color).frame(width: px(1), height: px(28)) }

        // A part of iPhone Duo's window is narrower than any other stage: fewer pinned readings alone, the rest runs with the others
        let pins = strip?.pins ?? (duo != nil && stage.width < 900 ? 3 : 4)
        let bare = strip != nil || pins < 4
        let signAndPins = Group {
            if !bare {
                HStack(spacing: px(10)) {
                    Text(verbatim: Symbols.overlay)
                        .font(DelosFonts.symbol(px(24), filled: false))
                        .foregroundStyle(colors.accentText.color)
                    Text(verbatim: sign)
                        .font(DelosFonts.mono(self.text(15), weight: 650))
                        .tracking(self.text(15) * 0.07)
                        .foregroundStyle(colors.accentText.color)
                        .lineLimit(1)
                        .fixedSize()
                }
                .allowsHitTesting(false)
                .transition(swap)
                divider().transition(swap)
            }
            HStack(spacing: strip == nil ? px(20) : 0) {
                ForEach(Array(StatsMetric.pins.prefix(pins).enumerated()), id: \.element) { i, metric in
                    if strip != nil, i > 0 { Spacer(minLength: px(StreamDuoStrip.tight.gap)) }
                    datum(metric, pin: true, shortLabel: short?[i])
                }
            }
            .frame(maxWidth: strip == nil ? nil : .infinity)
            .allowsHitTesting(false)
        }
        func runningRow(height: Double) -> some View {
            StatsRow(ticker: ticker, speed: reducedMotion ? 0 : px(Self.rowSpeed), hold: Self.rowHoldSeconds, fade: px(Self.rowFade),
                     height: px(height)) {
                HStack(spacing: px(32)) {
                    ForEach(groups, id: \.section) { group in
                        Text(verbatim: pageTag(group.section).uppercased(with: locale))
                            .font(DelosFonts.mono(self.text(13), weight: 650))
                            .tracking(self.text(13) * 0.045)
                            .foregroundStyle(colors.accent2Text.color)
                            .lineLimit(1)
                            .fixedSize()
                        ForEach(group.section == 4 ? StatsMetric.pins.dropFirst(pins) + group.metrics : group.metrics, id: \.self) { datum($0, pin: false) }
                    }
                }
                .padding(.trailing, px(32))
            }
        }
        // Where the running row would keep less than CompactStatsFit.minRun, two lines (audit P1 #24, owner 2026-12-15): 6 above, the
        // sign and the pins on a 52 px line, the running row on the next 52 px line, 4 below (prototype stats-notch B)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: px(20)) {
                signAndPins
                // The clamshell's one line is the pinned readings alone
                if !fit.twoLines, strip == nil {
                    divider()
                    runningRow(height: M.statsCompactHeight)
                }
            }
            .frame(height: fit.twoLines ? px(52) : nil)
            if fit.twoLines { runningRow(height: 52).frame(maxWidth: .infinity).frame(height: px(52)).transition(swap) }
        }
        .padding(.top, fit.twoLines ? px(6) : 0).padding(.bottom, fit.twoLines ? px(4) : 0)
        .opacity(visible)
        .offset(y: motion.fades ? 0 : -(1 - min(motion.readings.value(at: now), 1)) * px(Motion.rise))
        .padding(.horizontal, px(strip?.padding ?? 28))
        .frame(maxWidth: .infinity, minHeight: strip.map { own($0.rect.height) } ?? px(fit.height), alignment: .leading)
        .background { if duo == nil { pillPlate(shape).allowsHitTesting(false) } }
        .clipShape(shape)
        .anchorPreference(key: StatsPlatePlace.self, value: .bounds) { [false: $0] }
        // Appearing, the notch slides down out of the top edge on the popover spring, held at its place (it never leaves the
        // edge), then its readings slide in after it and fade; going, the reverse (StatsOverlay.kt)
        // On the clamshell's lower half there is no edge to come out of: it fades in at its place
        .offset(y: motion.fades ? 0 : -(1 - min(grown, 1)) * px(fit.height))
        .opacity(motion.fades ? min(max(grown, 0), 1) : grown > 0 ? 1 : 0)
        .padding(.leading, strip.map { own($0.rect.minX) } ?? px(M.statsEdgeInset + stage.safe.leading))
        .padding(.trailing, strip.map { px(stage.width) - own($0.rect.maxX) } ?? px(M.statsEdgeInset + stage.safe.trailing))
        .padding(.top, strip.map { own($0.rect.minY) } ?? px(stage.safe.top))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: iPhone Duo's clamshell

    /// Every other reading of Full under the strip, on the half's own dark ground: down three columns, each as wide as its readings need and
    /// the rest shared between them.
    private func columns(_ grid: StreamDuoStrip.Grid, of strip: StreamDuoStrip, readings: [String], labels: [String]) -> some View {
        // Of the clamshell's half, whose stage is not zoomed
        func own(_ value: Double) -> CGFloat { stage.px(value / strip.scale) }
        let size = max(own(grid.text), stage.minimumText), zero = DelosFonts.width("0", DelosFonts.monoFont(size)), gap = own(32)
        let metrics = StreamDuoStrip.gridMetrics(pins: strip.pins, trimmed: grid.trimmed, statistics)
        let rows = (metrics.count + StreamDuoStrip.columns - 1) / StreamDuoStrip.columns
        let columns = stride(from: 0, to: metrics.count, by: max(rows, 1)).map { Array(metrics[$0..<min($0 + rows, metrics.count)]) }
        let needs = columns.map { column in
            column.map { DelosFonts.width(labels[$0.rawValue], DelosFonts.monoFont(size)) + zero * CGFloat(1 + $0.slots) }.max() ?? 0
        }
        let spare = (own(grid.rect.width) - gap * CGFloat(columns.count - 1) - needs.reduce(0, +)) / CGFloat(max(columns.count, 1))
        return HStack(alignment: .top, spacing: gap) {
            ForEach(columns.indices, id: \.self) { i in
                VStack(spacing: 0) {
                    ForEach(columns[i], id: \.self) { metric in
                        HStack(alignment: .lastTextBaseline, spacing: zero) {
                            Text(verbatim: labels[metric.rawValue])
                                .font(DelosFonts.mono(size))
                                .foregroundStyle(colors.text2.color)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(verbatim: readings[metric.rawValue])
                                .font(DelosFonts.mono(size, weight: readings[metric.rawValue] == "—" ? 400 : 550))
                                .foregroundStyle((readings[metric.rawValue] == "—" ? colors.text2 : color(metric)).color)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .frame(height: own(grid.line))
                    }
                }
                .frame(width: max(needs[i] + spare, 0))
            }
        }
        .offset(x: own(grid.rect.minX), y: own(grid.rect.minY))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    /// The accent wash at the start of both plates (StatsOverlay.kt `STATS_WASH_ALPHA`, owner 2026-12-06: was 0.1).
    static let washAlpha = 0.05

}

/// Where the panel or the notch stands, for the one plate of both on iPhone Duo (``StreamStatsOverlay``); true: Full's panel over the picture.
private struct StatsPlatePlace: PreferenceKey {
    static var defaultValue: [Bool: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [Bool: Anchor<CGRect>], nextValue: () -> [Bool: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Compact's endless row (Android `CompactStrip`'s row, owner 2026-12-10): [content] runs left at [speed] points a second,
/// twice end to end so it has no end, faded over [fade] at both ends; a swipe moves it either way and it runs on [hold]
/// seconds after. When everything fits it stays still, once. Only the row takes touches, nothing else of the overlay.
private struct StatsRow<Content: View>: View {
    let ticker: StatsTicker
    let speed: Double
    let hold: Double
    let fade: CGFloat
    let height: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var unit: CGFloat = 0
    @State private var window: CGFloat = 0
    @State private var dragging = false
    @State private var clock = StatsRowClock()
    @Environment(\.edgeBlur) private var edgeBlur
    @Environment(\.stage) private var stage

    /// The most times a second the row moves: a step of about 1.8 stage px at its speed, not every refresh of the display.
    static var frameRate: Double { 30 }

    var body: some View {
        let runs = unit > window && window > 0
        let moving = runs && (speed != 0 || dragging)
        // The copies are built once per update of the readings; a move of the clock only shifts them (StatsShifted), so it
        // neither builds nor lays out the readings again
        let track = StatsTrack {
            content().fixedSize().coordinateSpace(.named(statsCopySpace))
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { unit = $0 }
            if runs { content().fixedSize().coordinateSpace(.named(statsCopySpace)) }
        }
        // The row lies over the slot, so its own width never widens the notch; the slot is what the pins leave
        Color.clear
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .overlay(alignment: .leading) {
                StatsShifted(track: track, clock: clock, ticker: ticker, speed: speed, length: runs ? Double(unit) : 0)
            }
            .onChange(of: moving, initial: true) { _, moving in clock.run(moving, rate: Self.frameRate) }
            .onDisappear { clock.run(false, rate: Self.frameRate) }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { window = $0 }
        .clipped()
        // The running readings dissolve in the faded ends (``EdgeDissolve``; the stats ticker's `edgeFade`, 14f620dbf)
        .edgeDissolve(.fixed(.horizontal, start: FadeEdge(solid: runs ? fade : 0), end: FadeEdge(solid: runs ? fade : 0),
                             edgeBlur: edgeBlur, stage: stage))
        .mask {
            if runs {
                GeometryReader { box in
                    let edge = min(fade / max(box.size.width, 1), 0.5)
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: edge),
                                           .init(color: .black, location: 1 - edge), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                }
            } else {
                Rectangle()
            }
        }
        #if os(tvOS)
        // No touch on Apple TV: the row only runs (DragGesture does not exist there)
        .allowsHitTesting(false)
        #else
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 4)
            .onChanged { value in
                dragging = true
                ticker.drag(to: Double(value.translation.width))
            }
            .onEnded { _ in
                dragging = false
                ticker.release(now: Date().timeIntervalSinceReferenceDate, hold: hold)
            })
        #endif
    }
}

/// The coordinate space of one copy of Compact's row, where its readings say where they end (``StatsTicker/placed(key:end:)``).
private let statsCopySpace = "statsRowCopy"

/// Compact's row moved to [clock]'s time. Only this view's body runs at a move: [track] is the same view as before, so its
/// readings are neither built nor laid out again, and its geometry group keeps the move from going down to each reading.
/// (2026-12-13, StatsOverlayCostBench on the Mac: a timeline anywhere in the row built the whole row again at every tick,
/// 25-30 ms of the main thread each, about 850 ms a second; with this clock about 50.)
private struct StatsShifted<Track: View>: View {
    let track: Track
    let clock: StatsRowClock
    let ticker: StatsTicker
    let speed: Double
    let length: Double

    var body: some View {
        track.geometryGroup().modifier(StatsShift(ticker: ticker, now: clock.now, speed: speed, length: length))
    }
}

/// The clock of Compact's row: a display link at most [run]'s rate a second, so each move lands on a frame of the display.
@MainActor @Observable
private final class StatsRowClock {
    private(set) var now = Date().timeIntervalSinceReferenceDate
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private lazy var target = StatsLinkTarget { [weak self] in
        self?.now = Date().timeIntervalSinceReferenceDate
    }

    /// Starts ([on]) or stops the clock.
    func run(_ on: Bool, rate: Double) {
        guard on else {
            link?.invalidate()
            link = nil
            return
        }
        guard link == nil else { return }
        #if os(macOS)
        guard let link = NSScreen.main?.displayLink(target: target, selector: #selector(StatsLinkTarget.tick)) else { return }
        #else
        let link = CADisplayLink(target: target, selector: #selector(StatsLinkTarget.tick))
        #endif
        link.preferredFrameRateRange = CAFrameRateRange(minimum: Float(rate), maximum: Float(rate), preferred: Float(rate))
        link.add(to: .main, forMode: .common)
        self.link = link
    }
}

/// The display link's target (it keeps its target alive, so not the clock itself).
private final class StatsLinkTarget: NSObject {
    private let action: @MainActor () -> Void

    init(_ action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    @MainActor @objc func tick() { action() }
}

/// Compact's copies of the row end to end; ``StatsShift`` moves them.
private struct StatsTrack: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.reduce(.zero) { size, view in
            let own = view.sizeThatFits(.unspecified)
            return CGSize(width: size.width + own.width, height: max(size.height, own.height))
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for view in subviews {
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: .unspecified)
            x += view.sizeThatFits(.unspecified).width
        }
    }
}

/// Compact's row at the ticker's offset at [now], within one copy of [length] points (0: the row stands, everything fits). A
/// geometry effect: a move of the clock changes only the row's transform, the readings are neither built nor laid out again.
/// The offset is taken once the readings are measured, so a reading that grew in this update moves the row on in the same
/// frame (``StatsTicker/slot(key:width:pinned:scale:)``), never a frame late. SwiftUI applies it on the main actor, where the
/// ticker lives.
private struct StatsShift: GeometryEffect {
    let ticker: StatsTicker
    var now: Double
    let speed: Double
    let length: Double

    var animatableData: EmptyAnimatableData {
        get { EmptyAnimatableData() }
        set {}
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard length > 0 else { return ProjectionTransform() }
        let (ticker, now, speed, length) = (ticker, now, speed, length)
        let offset = MainActor.assumeIsolated { ticker.advance(now: now, speed: speed, length: length) }
        return ProjectionTransform(CGAffineTransform(translationX: -CGFloat(offset), y: 0))
    }
}

/// One of Compact's readings at the widest it has been (Android `Datum`'s layout and `StatsTicker.slot`), right-aligned in
/// it; [scale] is points a stage pixel.
private struct StatsSlot: Layout {
    let ticker: StatsTicker
    let key: Int
    let pinned: Bool
    let scale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let text = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        let (ticker, key, pinned, scale) = (ticker, key, pinned, Double(scale))
        let widest = MainActor.assumeIsolated { ticker.slot(key: key, width: Double(text.width) / scale, pinned: pinned, scale: scale) }
        return CGSize(width: max(text.width, CGFloat(widest * scale)), height: text.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
    }
}

/// Full's frame-time trace (StatsOverlay.kt:201-216): a dashed target line 28/43 of the way down and the intervals around it,
/// 1.48 units per millisecond off the target.
private struct StatsTrace: View {
    let intervals: [Double]?
    let target: Double
    let line: RGBA
    let stroke: RGBA
    let width: CGFloat
    let dot: CGFloat

    var body: some View {
        Canvas { context, size in
            let unit = size.height / 43
            let axis = 28 * unit
            var dashes = Path()
            dashes.move(to: CGPoint(x: 0, y: axis))
            dashes.addLine(to: CGPoint(x: size.width, y: axis))
            context.stroke(dashes, with: .color(line.color), style: StrokeStyle(lineWidth: dot, dash: [3 * unit, 3 * unit]))
            guard let intervals, intervals.count >= 2 else { return }
            let step = size.width / 41
            let first = AbFrames.traceLength - intervals.count
            var path = Path()
            for (i, value) in intervals.enumerated() {
                // Held inside the chart: a long gap must not cross the text above it
                let point = CGPoint(x: CGFloat(first + i) * step, y: min(max(28 - CGFloat(value - target) * 1.48, 1), 42) * unit)
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(path, with: .color(stroke.color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
    }
}

/// Full's body unrolled to [open] of its height (1 whole, 0 nothing), [overshoot] points taller while the box springs past
/// its end (Android `FullPanel`'s body `layout`); drawn from its top, the rest cut off by the caller.
private struct StatsRollLayout: Layout {
    var open: Double
    var overshoot: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let body = subviews.first else { return .zero }
        let size = body.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: max(0, size.height * CGFloat(min(max(open, 0), 1)) + overshoot))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let body = subviews.first else { return }
        let size = body.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        body.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: size.height))
    }
}

/// The panel [shrink] points shorter than its content, which keeps its place (rolling up, the plate springs a little above
/// the header's foot, into its own padding; Android `FullPanel`'s outer `layout`).
private struct StatsShrinkLayout: Layout {
    var shrink: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let panel = subviews.first else { return .zero }
        let size = panel.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: max(0, size.height - shrink))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let panel = subviews.first else { return }
        let size = panel.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        panel.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: size.height))
    }
}

#if DEBUG
/// `-DelosDemo YES -DelosScreen stats -DelosStatsPreview compact|full`: an offline UI fixture, not a stream.
struct StatisticsHealthPreview: View {
    @State private var motion = StatsMotion(shown: true)

    var body: some View {
        ZStack {
            LinearGradient(colors: [.black, Color(red: 0.04, green: 0.12, blue: 0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            StreamStatsOverlay(statistics: .healthPreview, compact: UserDefaults.standard.string(forKey: "DelosStatsPreview") != "full",
                               sentFPS: 60, motion: motion)
                .overVideoColors()
        }
    }
}
#endif

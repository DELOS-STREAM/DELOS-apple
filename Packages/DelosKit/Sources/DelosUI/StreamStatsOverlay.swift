import DelosCore
import DelosData
import DelosMedia
import Foundation
import SwiftUI

/// The statistics overlay as approved in `build/stats-proto` (DELOS for Android `StatsOverlay`, StatsOverlay.kt:79-150, #162):
/// Full is the C panel (660 stage px, a 62 % plate of Liquid Glass with an accent wash, the frame-time trace, grouped
/// two-column readings) in the profile's corner (`ui_stats_position`); Compact the F notch (Liquid Glass, the sign, four
/// pins, one cross-fading page of fixed slots spread over the remaining width, the page marker) hanging from the top edge.
/// Every reading has a fixed right-aligned JetBrains Mono slot; an unavailable one shows "—".
///
/// [motion] is the panel's appearing and going and Full's roll-up under the open menu (``StatsMotion``); [pageEpoch] is when
/// Compact was turned on, its page clock.
struct StreamStatsOverlay: View {
    let statistics: StreamStatistics
    let compact: Bool
    var position = StatsPosition.topLeft
    var sentFPS: Double = 0
    let motion: StatsMotion
    var pageEpoch = Date.distantPast
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reducedMotion

    private typealias M = StreamMenuLayout

    /// How long one Compact page stays before the next one cross-fades in (Android `STATS_PAGE_MS`).
    static let pageSeconds = 5.0

    var body: some View {
        // Formatted once per reading, not per animation frame
        let readings = values
        let labels = names
        TimelineView(.animation(paused: !motion.running)) { timeline in
            // Settled, the values are final at any time; running, every frame takes the timeline's
            let now = motion.running ? statsClock(timeline.date) : statsClock()
            if motion.visible(at: now) {
                if compact {
                    compactPill(now: now, readings: readings, labels: labels)
                } else {
                    fullPanel(now: now, readings: readings, labels: labels)
                }
            }
        }
        .environment(\.glassOverMedia, true)
        .allowsHitTesting(false)
    }

    // MARK: Shared

    private var locale: Locale { Locale(identifier: Bundle.module.preferredLocalizations.first ?? "en") }

    /// The readings in ``StatsMetric`` order.
    private var values: [String] {
        statsValues(statistics, active: L("stats_overlay_active"), inactive: L("stats_overlay_inactive"),
                    encryption: statistics.encryption.map(statsEncryptionText), locale: locale)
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
        case .complete: "stats_overlay_complete"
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
        }
    }

    /// Compact's page tags in ``StatsMetric/pages`` order; the three timing pages are numbered (Android `pageTag`).
    private func pageTag(_ section: Int) -> String {
        switch section {
        case 0: L("stats_overlay_page_cadence")
        case 1, 2, 3: L("stats_overlay_page_timing", section)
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

    /// A reading in its fixed slot: [zero] is the width of one digit, points.
    private func value(_ metric: StatsMetric, _ text: String, size: CGFloat, weight: Double, zero: CGFloat) -> some View {
        let unavailable = text == "—"
        return Text(verbatim: text)
            .font(DelosFonts.mono(size, weight: unavailable ? 400 : weight))
            .foregroundStyle((unavailable ? colors.text2 : color(metric)).color)
            .lineLimit(1)
            .fixedSize()
            .frame(width: zero * CGFloat(metric.slots), alignment: .trailing)
    }

    /// Stage pixels grown with the interface scale, in points: the C panel's geometry belongs to its text, so a larger text
    /// scale enlarges the whole panel (Android `spx`).
    private func spx(_ value: Double) -> CGFloat { stage.px(value * stage.textScale) }

    // MARK: Full

    private func fullPanel(now: Double, readings: [String], labels: [String]) -> some View {
        let shape = RoundedRectangle(cornerRadius: spx(18), style: .continuous)
        let bounce = spx(Motion.rollBounce)
        let box = motion.box.value(at: now)
        // Past either end the box goes rollBounce at the spring's peak, whatever its height
        func past(_ over: Double) -> CGFloat { CGFloat(min(max(over / Motion.springPeak, 0), 1)) * bounce }
        return StatsShrinkLayout(shrink: past(-box)) {
            VStack(alignment: .leading, spacing: 0) {
                fullHeader
                if motion.bodyDrawn(at: now) {
                    StatsRollLayout(open: box, overshoot: past(box - 1)) { fullBody(now: now, readings: readings, labels: labels) }
                        .clipped()
                }
            }
        }
        .padding(.horizontal, spx(16))
        .padding(.vertical, spx(12))
        .frame(width: spx(M.statsFullWidth))
        .background {
            ZStack {
                GlassShape(shape, tint: colors.bg.opacity(0.62), role: .panel)
                shape.fill(LinearGradient(
                    stops: [.init(color: colors.accent.opacity(Self.washAlpha).color, location: 0), .init(color: .clear, location: 1)],
                    startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0)))
                    .mask(alignment: .top) { Rectangle().frame(height: spx(58)) }
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(colors.line.color, lineWidth: spx(1)) }
        .opacity(min(max(motion.pill.value(at: now), 0), 1))
        .padding(.leading, stage.px(M.statsEdgeInset + stage.safe.leading))
        .padding(.trailing, stage.px(M.statsEdgeInset + stage.safe.trailing))
        .padding(.top, position.top ? stage.px(M.statsEdgeInset + stage.safe.top) : 0)
        .padding(.bottom, position.top ? 0 : stage.px(M.statsEdgeInset + stage.safe.bottom))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.alignment(position))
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
            .font(DelosFonts.mono(spx(size), weight: 650))
            .tracking(spx(size) * tracking)
            .foregroundStyle(color.color)
            .lineLimit(1)
    }

    /// The kicker and the drawn FPS.
    private var fullHeader: some View {
        let lead = spx(27)
        let drawn = statistics.renderingFPS.flatMap { $0 >= 0 ? String(min(Int($0.rounded()), 999)) : nil } ?? "—"
        return HStack(spacing: 0) {
            SymbolView(symbol: Symbols.overlay, size: 20, color: colors.accent)
            Spacer().frame(width: spx(10))
            kicker(L("stats_overlay_title"), size: 12, tracking: 0.075, color: colors.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .firstTextBaseline, spacing: spx(10)) {
                Text(verbatim: drawn)
                    .font(DelosFonts.mono(lead, weight: 650))
                    .foregroundStyle(colors.text.color)
                    .lineLimit(1)
                    .frame(width: DelosFonts.width("000", DelosFonts.monoFont(lead, weight: 650)), alignment: .trailing)
                Text(L("stats_overlay_fps_drawn"))
                    .font(DelosFonts.mono(spx(13), weight: 450))
                    .foregroundStyle(colors.text2.color)
                    .lineLimit(1)
            }
        }
    }

    private func fullBody(now: Double, readings: [String], labels: [String]) -> some View {
        let base = spx(16)
        let zero = DelosFonts.width("0", DelosFonts.monoFont(base))
        let rise = spx(Motion.rise)
        func band(_ i: Int) -> (opacity: Double, offset: CGFloat) {
            let risen = motion.bands[i].value(at: now)
            return (min(max(risen, 0), 1), CGFloat(1 - risen) * rise)
        }
        func datum(_ metric: StatsMetric, rule: Bool = false) -> some View {
            HStack(alignment: .lastTextBaseline, spacing: spx(8)) {
                Text(verbatim: labels[metric.rawValue])
                    .font(DelosFonts.mono(base))
                    .foregroundStyle(colors.text2.color)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                value(metric, readings[metric.rawValue], size: base, weight: 550, zero: zero)
            }
            .padding(.vertical, spx(1))
            .overlay(alignment: .bottom) {
                if rule { Rectangle().fill(colors.line.color).frame(height: stage.px(1)) }
            }
            .shadow(color: colors.bg.color, radius: spx(1), y: spx(1))
        }
        func group(_ title: String, _ metrics: [StatsMetric], rules: Bool = false) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                kicker(title, size: 12, tracking: 0.08, color: colors.accent2).padding(.bottom, spx(2))
                ForEach(metrics, id: \.self) { datum($0, rule: rules) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        let intervals = statistics.measurements?.presentIntervalsMilliseconds
        let target = sentFPS > 0 ? 1000 / sentFPS : 0
        let small = DelosFonts.mono(spx(12))
        let format = StatsMetric.pages[6] + StatsMetric.pages[7]
        return VStack(alignment: .leading, spacing: 0) {
            // The rule under the header
            Rectangle().fill(colors.line.color).frame(height: stage.px(1)).padding(.top, spx(8) - stage.px(1))
            Spacer().frame(height: spx(6))
            // Frame time trace: the last 42 real presentation intervals around the target line; nothing drawn without them
            VStack(spacing: spx(2)) {
                HStack {
                    Text(L("stats_overlay_trace")).lineLimit(1)
                    Spacer(minLength: spx(8))
                    Text(intervals != nil && target > 0
                         ? L("stats_overlay_chart_target", String(format: "%.1f", locale: locale, target))
                         : L("stats_overlay_unmeasured"))
                        .lineLimit(1)
                }
                .font(small)
                .foregroundStyle(colors.text2.color)
                StatsTrace(intervals: target > 0 ? intervals : nil, target: target, line: colors.line, stroke: colors.accent2,
                           width: spx(1.55), dot: stage.px(1))
                    .frame(height: spx(30))
            }
            .padding(.top, spx(4)).padding(.bottom, spx(5))
            .opacity(band(0).opacity).offset(y: band(0).offset)
            HStack(alignment: .top, spacing: spx(12)) {
                VStack(spacing: spx(6)) {
                    group(L("stats_overlay_cadence"), StatsMetric.range(.received, through: .judder))
                        .opacity(band(1).opacity).offset(y: band(1).offset)
                    group(L("stats_overlay_link"), StatsMetric.range(.rtt, through: .keyframeWaits))
                        .opacity(band(2).opacity).offset(y: band(2).offset)
                }
                .frame(maxWidth: .infinity)
                group(L("stats_overlay_timing"), StatsMetric.range(.complete, through: .sharpen), rules: true)
                    .opacity(band(1).opacity).offset(y: band(1).offset)
            }
            Spacer().frame(height: spx(6))
            VStack(alignment: .leading, spacing: 0) {
                kicker(L("stats_overlay_format"), size: 12, tracking: 0.08, color: colors.accent2).padding(.bottom, spx(2))
                HStack(alignment: .top, spacing: spx(12)) {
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

    // MARK: Compact

    /// The F notch at its fixed stage size (Android `CompactStrip`, StatsOverlay.kt:268-337): a 64 px notch, labels 16 px,
    /// readings 22 px and the four pinned readings 24 px; at most ``StreamMenuLayout/statsCompactPageSlots`` readings per
    /// page, spread over the width between the pins and the page marker. It does not grow with the interface scale.
    private func compactPill(now: Double, readings: [String], labels: [String]) -> some View {
        let px = { (value: Double) in stage.px(value) }
        // CompactNotchShape (StatsOverlay.kt): square where it meets the top edge, fully round below
        let round = px(M.statsCompactHeight) / 2
        let shape = UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: round, bottomTrailingRadius: round, topTrailingRadius: 0)
        let grown = motion.pill.value(at: now)
        let shown = min(max(motion.readings.value(at: now), 0), 1)
        let labelFont = DelosFonts.monoFont(px(16))
        let zero = DelosFonts.width("0", DelosFonts.monoFont(px(22), weight: 650))
        let pinZero = DelosFonts.width("0", DelosFonts.monoFont(px(24), weight: 650))
        let labelWidths = labels.map { DelosFonts.width($0, labelFont) }
        let datumGap = px(8)
        let sizes = StatsMetric.allCases.map { labelWidths[$0.rawValue] + datumGap + zero * CGFloat($0.slots) }
        let sign = L("stats_overlay_sign")
        let tags = (0..<StatsMetric.pages.count).map { pageTag($0).uppercased(with: locale) }
        let tagFont = DelosFonts.monoFont(px(13), weight: 650)
        let tagWidth = tags.map { DelosFonts.width($0, tagFont) + px(13) * 0.045 * CGFloat($0.count) }.max() ?? 0
        let signWidth = DelosFonts.width(sign, DelosFonts.monoFont(px(15), weight: 650)) + px(15) * 0.07 * CGFloat(sign.count)
        let pinWidths = StatsMetric.pins.reduce(0) { $0 + labelWidths[$1.rawValue] + datumGap + pinZero * CGFloat($1.slots) }
        let inner = M.statsEdgeInset * 2 + stage.safe.leading + stage.safe.trailing + 2 * 28
        let available = px(stage.width - inner)
        let fixed = px(24 + 10 + 4 * 20 + 2 * 20 + 1 * 2 + 70 + 20)
        let pageWidth = available - signWidth - pinWidths - fixed - tagWidth
        let pages = statsPages(width: pageWidth, gap: px(32), maxPerPage: M.statsCompactPageSlots) { sizes[$0.rawValue] }

        func datum(_ metric: StatsMetric, pin: Bool) -> some View {
            HStack(spacing: px(8)) {
                Text(verbatim: labels[metric.rawValue])
                    .font(DelosFonts.mono(px(16)))
                    .foregroundStyle((pin ? colors.accent : colors.text2).color)
                    .lineLimit(1)
                    .fixedSize()
                value(metric, readings[metric.rawValue], size: px(pin ? 24 : 22), weight: 650, zero: pin ? pinZero : zero)
            }
        }
        func divider() -> some View { Rectangle().fill(colors.line.color).frame(width: px(1), height: px(28)) }

        return HStack(spacing: px(20)) {
            HStack(spacing: px(10)) {
                Text(verbatim: Symbols.overlay)
                    .font(DelosFonts.symbol(px(24), filled: false))
                    .foregroundStyle(colors.accent.color)
                Text(verbatim: sign)
                    .font(DelosFonts.mono(px(15), weight: 650))
                    .tracking(px(15) * 0.07)
                    .foregroundStyle(colors.accent.color)
                    .lineLimit(1)
                    .fixedSize()
            }
            divider()
            HStack(spacing: px(20)) {
                ForEach(StatsMetric.pins, id: \.self) { datum($0, pin: true) }
            }
            divider()
            // The page follows one clock from [pageEpoch] (Compact turned on), so every view that draws the capsule shows
            // the same page
            TimelineView(.periodic(from: pageEpoch, by: Self.pageSeconds)) { clock in
                let page = Self.page(at: clock.date, epoch: pageEpoch, count: pages.count)
                HStack(spacing: px(20)) {
                    ZStack {
                        let (section, metrics) = pages[min(page, pages.count - 1)]
                        HStack(spacing: 0) {
                            Text(verbatim: tags[section])
                                .font(DelosFonts.mono(px(13), weight: 650))
                                .tracking(px(13) * 0.045)
                                .foregroundStyle(colors.accent2.color)
                                .lineLimit(1)
                                .fixedSize()
                                .frame(width: tagWidth, alignment: .leading)
                            ForEach(metrics, id: \.self) { metric in
                                Spacer(minLength: 0)
                                datum(metric, pin: false)
                            }
                        }
                        .id(page)
                        .transition(.opacity)
                    }
                    .frame(maxWidth: .infinity)
                    .animation(reducedMotion ? nil : Motion.fastOutSlowIn(290), value: page)
                    Text(verbatim: "\(page + 1) / \(pages.count)")
                        .font(DelosFonts.mono(px(14)))
                        .foregroundStyle(colors.text2.color)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(minWidth: px(70), alignment: .trailing)
                }
            }
        }
        .opacity(shown)
        .offset(y: -(1 - min(motion.readings.value(at: now), 1)) * px(Motion.rise))
        .padding(.horizontal, px(28))
        .frame(maxWidth: .infinity, minHeight: px(M.statsCompactHeight), alignment: .leading)
        .background {
            ZStack {
                // Frosted glass as Android's notch window (owner, 2026-12-06: Liquid Glass did not suit the notch; Full keeps it): the
                // system's blur under Android's 72 % plate
                shape.fill(.ultraThinMaterial)
                shape.fill(colors.bg.opacity(0.72).color)
                shape.fill(LinearGradient(
                    stops: [.init(color: colors.accent.opacity(Self.washAlpha).color, location: 0), .init(color: .clear, location: 0.42)],
                    startPoint: .leading, endPoint: .trailing))
            }
        }
        .clipShape(shape)
        // No outline where the notch meets the top edge
        .overlay { shape.strokeBorder(colors.line.color, lineWidth: px(1)).mask { Rectangle().padding(.top, px(1)) } }
        // Appearing, the notch slides down out of the top edge on the popover spring, held at its place (it never leaves the
        // edge), then its readings slide in after it and fade; going, the reverse (StatsOverlay.kt)
        .offset(y: -(1 - min(grown, 1)) * px(M.statsCompactHeight))
        .opacity(grown > 0 ? 1 : 0)
        .padding(.leading, px(M.statsEdgeInset + stage.safe.leading))
        .padding(.trailing, px(M.statsEdgeInset + stage.safe.trailing))
        .padding(.top, px(stage.safe.top))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// The accent wash at the start of both plates (StatsOverlay.kt `STATS_WASH_ALPHA`, owner 2026-12-06: was 0.1).
    static let washAlpha = 0.05

    /// The Compact page shown at [date] on the clock that started at [epoch] (Android `pageNow`).
    static func page(at date: Date, epoch: Date, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return Int(max(0, date.timeIntervalSince(epoch)) / pageSeconds) % count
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
                let point = CGPoint(x: CGFloat(first + i) * step, y: (28 - CGFloat(value - target) * 1.48) * unit)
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
                               sentFPS: 60, motion: motion, pageEpoch: Date())
        }
    }
}
#endif

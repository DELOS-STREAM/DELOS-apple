import DelosData
import DelosHost
import DelosInput
import SwiftUI

/// Game info on iPhone Duo (docs/ARCHITECTURE.md, "iPhone Duo"; prototype `build/duo-proto`). The first page is the closed display's: the cover
/// beside the title, Play and App settings, the streaming time, the ratings and About, and what follows begins under its end. Unfolded, it is
/// the leading half, a little wider, and what the panel beside it has leaves the page (``OverviewDuoPlan``).
extension GameOverview {
    /// The header and About as one block; beside the rail at least a page high.
    func duoFirstPage(_ content: OverviewContent?) -> some View {
        typealias S = OverviewDuoSize
        let fit = layout, rail = fit.duo == .rail, tall = fit.duo == .tall, data = metadata.data(for: session.app)
        // Under the cover where they have no room beside it with both labels
        let beside = rail ? nil : OverviewDuoMeasure.buttons(width: fit.column, rings: true, beside: true, stage: stage), under = rail || beside == nil
        let widths = under ? OverviewDuoMeasure.buttons(width: pageWidth, rings: fit.unfolded, stage: stage) : beside
        let title = OverviewDuoMeasure.title(session.app.title, width: fit.column, shape: fit.duo, stage: stage)
        let texts = PlaytimeTexts(actions.playtime(hostID: session.hostID, appID: session.app.id))
        let completion = data?.completionSeconds.map(CompletionLength.init(seconds:))
        // HowLongToBeat stands in the stat row, or where the language's words leave no room there, among the tags
        let stats = OverviewDuoMeasure.stats(texts, completion: completion, width: pageWidth, stage: stage)
        let chip = stats == nil ? completion : nil
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: stage.px(S.coverGap(fit.duo))) {
                OverviewCover(session: session)
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        // Unfolded the facts, which say the same, are in sight
                        if let eyebrow = content?.eyebrow, !fit.unfolded || content?.facts.isEmpty != false {
                            Text(eyebrow.uppercased())
                                .font(DelosFonts.figtree(stage.tpx(17), .bold)).tracking(stage.tpx(17) * 0.08)
                                .foregroundStyle(headerColors.accentText.color)
                                .lineLimit(fit.duo == .clamshell ? 1 : 2)
                                .padding(.bottom, stage.px(12))
                                .modifier(Rise(index: 0, delay: OverviewMotion.headerDelay, shown: session.shown))
                                .transition(.duoFade(in: .easeOut(duration: Motion.exit / 1000), out: .easeOut(duration: Motion.exit / 1000)))
                        }
                        OverviewTitle(session: session, logo: art.cachedLogo(hostID: session.hostID, app: session.app),
                                      box: CGSize(width: fit.column, height: S.logo(fit.duo)), size: title, width: .infinity)
                            .lineLimit(fit.duo == .clamshell ? 2 : nil)
                    }
                    .modifier(DuoFinalText(width: fit.column))
                    Spacer(minLength: stage.px(16))
                    // They keep to the foot of the cover while it grows
                    tags(data, popping: true, limit: tagLimit(data, completion: chip), completion: chip)
                        .modifier(Rise(index: 1, delay: OverviewMotion.headerDelay, shown: session.shown))
                        .modifier(DuoFinalText(width: fit.column))
                        // Other tags in other rows: the ones before fade, instead of crossing each other
                        .modifier(KeepsWidth(width: stage.px(fit.column)))
                        .id(fit.column)
                        .transition(.duoFade(in: rail ? DuoMotion.side : Self.unseen, out: .easeOut(duration: 0.12)))
                    if !under {
                        buttons(round: false, widths: beside.map { ($0.play, $0.settings) }).padding(.top, stage.px(S.row(fit)))
                    }
                }
                .frame(width: stage.px(fit.column), alignment: .leading)
                .frame(minHeight: stage.px(fit.coverHeight), alignment: .topLeading)
            }
            // As high as the cover or its texts, not as the page: before About is there the column took all of the page's room
            .fixedSize(horizontal: false, vertical: true)
            if under {
                // The two share the row's width
                let reach = fit.unfolded ? OverviewSpacing.buttonLook.reach(pageWidth) : 0
                buttons(round: widths == nil, widths: widths.map { ($0.play, $0.settings) }
                    ?? (pageWidth - 2 * reach - Breathing.rest(OverviewSpacing.buttonsGap) - OverviewSize.roundSettings, 0))
                    .padding(.leading, stage.px(widths?.start ?? reach))
                    .padding(.top, stage.px(S.row(fit)))
            }
            VStack(alignment: .leading, spacing: stage.px(24)) {
                OverviewDuoStats(texts: texts, completion: stats == nil ? nil : completion, look: stats ?? .init(name: "", gap: 36), level: fit.unfolded)
                // Upright it says all there is about the streaming, so the page has no section of it
                if tall { duoStreamed(texts, seconds: data?.completionSeconds) }
            }
                .environment(\.delosColors, headerColors)
                .modifier(DuoFinalText(width: pageWidth))
                .modifier(Rise(index: 4, delay: OverviewMotion.headerDelay, shown: session.shown))
                .padding(.top, stage.px(S.statRow(fit)))
            ratings(content)
                // In another row of theirs the old ones fade too
                .modifier(KeepsWidth(width: stage.px(pageWidth)))
                .id(content.map { OverviewDuoMeasure.ratingRow($0, width: pageWidth, stage: stage) })
                .transition(.duoFade(in: rail ? DuoMotion.clear : Self.unseen, out: .easeOut(duration: 0.12)))
                .modifier(DuoFinalText(width: pageWidth))
                .modifier(Rise(index: 2, delay: OverviewMotion.headerDelay, shown: session.shown))
                .padding(.top, stage.px(S.ratingRow(fit)))
            if let content, content.details.summary != nil || content.details.storyline != nil {
                sectionFrame(.about) { sectionView(.about, content: content).modifier(DuoFinalText(width: pageWidth)) }
                    // Game info's first-use hint points at About's heading: there is no cue on this page
                    .onAppear { cueShown = true }
                    .onDisappear { cueShown = false }
                    // It belongs to the first page, so it comes in with it, after the ratings
                    .modifier(Rise(index: 5, delay: OverviewMotion.headerDelay, shown: session.shown))
                    // Not a trace of it in the fade under the clamshell's first page
                    .padding(.top, stage.px(rail ? S.about(fit) : S.section(fit.duo)))
            }
            if let content, session.duoMemo.factsFirst, session.belowFold {
                factsCard(content)
                    .padding(.top, stage.px(S.row(fit)))
                    .transition(.duoFade(in: Motion.fastOutSlowIn(Motion.fade), out: Motion.fastOutSlowIn(Motion.fade)))
                    .modifier(PageLeave(shown: session.shown))
            }
        }
        .padding(.top, stage.px(stage.contentArea().top))
        // Unfolded what follows is right under it
        .frame(maxWidth: .infinity, minHeight: rail && duo?.side == nil ? stage.px(stage.height - S.section(.rail)) : nil, alignment: .topLeading)
    }

    /// Upright and in the clamshell the whole page comes in at once (``OverviewDuoStill``): nothing of it has a time of its own.
    private static let unseen = Animation.linear(duration: 0.01)

    /// The share of the game's length that is streamed, and the PC it runs on.
    @ViewBuilder private func duoStreamed(_ texts: PlaytimeTexts, seconds: Int64?) -> some View {
        let share = OverviewContent.completionShare(streamedSeconds: actions.playtime(hostID: session.hostID, appID: session.app.id).totalSeconds, completionSeconds: seconds)
        if share != nil || runningOn != nil {
            VStack(alignment: .leading, spacing: stage.px(14)) {
                // How long it was streamed stands right above
                if let share {
                    HStack(spacing: stage.px(20)) {
                        FillBar(value: share, active: session.ratingsOn)
                        Text(share.formatted(.percent)).font(DelosFonts.figtree(stage.tpx(21), .semibold)).monospacedDigit().foregroundStyle(headerColors.text2.color)
                    }
                }
                if let runningOn { Text(L("overview_running_on", runningOn)).font(DelosFonts.figtree(stage.tpx(21))).foregroundStyle(headerColors.text3.color) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The details' groups on the page: upright without what its header shows already.
    func duoGroups(_ content: OverviewContent) -> [OverviewContent.DetailGroup] {
        guard layout.duo == .tall else { return content.duoGroups }
        let data = metadata.data(for: session.app), shown = tagLimit(data, completion: nil)
        return content.duoGroups.filter {
            switch $0.kind {
            case .genres: GameTags.rankedGenres(data?.candidate?.genres ?? []).count > shown.genres
            case .themes: GameTags.rankedThemes(data?.candidate?.themes ?? []).count > shown.themes
            case .ageRatings: content.ageRatings.count > 1
            default: true
            }
        }
    }

    /// The sections of the page, but for those on the panel ([side]) and what the header says already.
    func duoSections(_ content: OverviewContent, side: OverviewDuoPlan?) -> [OverviewContent.Section] {
        OverviewContent.pageSections(content.sections, banded: true).filter { section in
            if side?.sections.contains(section) == true { return false }
            return layout.duo != .tall || section != .streaming && (section != .details || !duoGroups(content).isEmpty)
        }
    }

    /// The tags the column has room for beside the cover.
    private func tagLimit(_ data: GameMetadata?, completion: CompletionLength?) -> (genres: Int, themes: Int) {
        let title = OverviewDuoMeasure.title(session.app.title, width: layout.column, shape: layout.duo, stage: stage)
        // Upright all of them, so the details need not name them again
        let most = layout.duo == .tall ? 4 : 2
        let genres = GameTags.topGenres(data?.candidate?.genres.filter { !$0.name.isEmpty } ?? [], steamTags: data?.steamTags ?? [], limit: most).map(TagLook.genreName)
        let themes = GameTags.topThemes(data?.candidate?.themes.filter { !$0.name.isEmpty } ?? [], steamTags: data?.steamTags ?? [], limit: most).map(TagLook.themeName)
        let font = DelosFonts.unboundedFont(stage.tpx(title), weight: 700)
        let name = Double(DelosFonts.height(session.app.title, font, width: stage.px(layout.column))) / stage.scale
        // Under the eyebrow's one line and the title or the logo, over the buttons where they stand beside the cover
        let room = layout.coverHeight - 24 - 12 - max(name, OverviewDuoSize.logo(layout.duo)) - 16
            - (layout.duo == .rail ? 0 : OverviewSpacing.buttonHeight + OverviewDuoSize.row(layout))
        let rows = max(Int((room + OverviewSpacing.tagGap) / (40 + OverviewSpacing.tagGap)), 1)
        return OverviewDuoMeasure.tags(genres: genres, themes: themes, chips: (data?.hdrBadge == nil ? [] : [124])
            + (completion.map { [OverviewDuoMeasure.chip(L("home_chip_hltb", TagLook.completionText($0)), stage: stage)] } ?? []), column: layout.column, rows: rows, stage: stage)
    }

    /// The facts as a block of the page of their own, under the first page's end.
    @ViewBuilder func duoFacts(_ content: OverviewContent) -> some View {
        if !content.facts.isEmpty {
            factsCard(content)
                .padding(.horizontal, stage.px(layout.indent))
                .modifier(DuoFinalText(width: pageWidth))
                // Upright they end About, as every other device's do
                .padding(.top, stage.px(layout.duo == .tall ? OverviewSize.aboutGap : OverviewDuoSize.section(layout.duo)))
                // With the gap above it, as the sections' frames are
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OverviewRing.space)) } action: {
                    session.sectionFrames[OverviewNavigation.facts] = $0
                }
                .onDisappear { session.sectionFrames[OverviewNavigation.facts] = nil }
                .transition(.asymmetric(insertion: .duoFade(in: Motion.fastOutSlowIn(Motion.fade), out: Motion.fastOutSlowIn(Motion.fade)), removal: .identity))
                .modifier(PageLeave(shown: session.shown))
        }
    }

    private func factsCard(_ content: OverviewContent) -> some View {
        OverviewFocusable(id: OverviewNavigation.facts, focus: session.focus, corner: 34, pad: 8, scale: 1) {
            FactsCard(content: content).background(OverviewCard())
        } action: {}
    }
}

/// The streaming time, when it was last played and HowLongToBeat in one row, as [look] fits them.
private struct OverviewDuoStats: View {
    let texts: PlaytimeTexts
    let completion: CompletionLength?
    let look: OverviewDuoMeasure.Stats
    /// The values stand on one line.
    let level: Bool
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row
            VStack(alignment: .leading, spacing: stage.px(18)) { parts(divided: false) }
        }
        .textShadow(color: .black.opacity(0.6), radius: stage.px(4), y: stage.px(2), themed: true)
    }

    private var row: some View { HStack(spacing: stage.px(look.gap)) { parts(divided: true) } }

    @ViewBuilder private func parts(divided: Bool) -> some View {
        column(texts.eyebrowTime, accent: true) {
            HStack(alignment: .firstTextBaseline, spacing: stage.px(8)) {
                Text(texts.full.number).font(DelosFonts.figtree(stage.tpx(31), .bold)).monospacedDigit().foregroundStyle(colors.text.color)
                Text(texts.full.unit).font(DelosFonts.figtree(stage.tpx(21), .semibold)).foregroundStyle(colors.text2.color)
            }
        }
        if divided { divider(colors.accent.opacity(0.7)) }
        column(texts.eyebrowLast) { value(texts.last) }
        if let completion {
            Group {
                if divided { divider(colors.text3.opacity(0.4)) }
                column(look.name) { value(TagLook.completionText(completion)) }
            }
            // The unfolded page has room for it: it comes once it is clear of the rail
            .transition(.asymmetric(insertion: .duoFade(in: DuoMotion.side, out: DuoMotion.side), removal: .identity))
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).font(DelosFonts.figtree(stage.tpx(25), .semibold)).foregroundStyle(colors.text2.color)
    }

    private func divider(_ color: RGBA) -> some View { Rectangle().fill(color.color).frame(width: stage.px(2), height: stage.px(44)) }

    private func column(_ name: String, accent: Bool = false, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: stage.px(4)) {
            Text(name).font(DelosFonts.figtree(stage.tpx(17), .bold)).tracking(stage.tpx(17) * 0.08)
                .foregroundStyle((accent ? colors.accentText : colors.text3).color)
            // The large number and the plain values share a line's height, so the row has one baseline
            ZStack(alignment: .leadingFirstTextBaseline) {
                // The large number's line under every value; closed, where a point between them is approved, nothing of it counts
                Text(" ").font(DelosFonts.figtree(stage.tpx(level ? 31 : 1), .bold)).hidden().accessibilityHidden(true)
                value()
            }
            .frame(height: stage.px(38), alignment: .bottomLeading)
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// The ratings beside iPhone Duo's rail: both rings with their texts and the age rating in one row, the age rating with its texts where they
/// fit.
struct OverviewDuoRatings: View {
    let content: OverviewContent
    let active: Bool
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.duo) private var duo

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(gap: 30, lines: 1, bare: false)
            row(gap: 30, lines: 1, bare: true)
            row(gap: 30, lines: 2, bare: true, note: 200)
            row(gap: 20, lines: 2, bare: true)
        }
    }

    private func row(gap: Double, lines: Int, bare: Bool, note: Double = 136) -> some View {
        HStack(spacing: stage.px(gap)) {
            rating(content.critics, label: L("overview_critics"), color: colors.accent, delay: 0, sub: OverviewHeaderMeasure.criticsSub(content), lines: lines, note: note)
            rating(content.players, label: L("overview_players"), color: colors.accent2, delay: OverviewMotion.ratingStagger,
                   sub: OverviewHeaderMeasure.playersSub(content), lines: lines, note: note)
            AgeBadge(rating: content.ageRatings.first, bare: bare)
                .modifier(ChipPop(active: active, delay: OverviewMotion.ratingStagger * 2))
        }
    }

    /// [lines]: 1, the texts as wide as they are; 2, the note wraps in the room beside the ring, [note] wide.
    private func rating(_ rating: OverviewContent.Rating, label: String, color: RGBA, delay: Double, sub: String, lines: Int, note: Double) -> some View {
        HStack(spacing: stage.px(14)) {
            RatingRing(value: rating.value, size: 84, color: color, active: active, delay: delay)
            VStack(alignment: .leading, spacing: stage.px(3)) {
                Text(label).font(DelosFonts.figtree(stage.tpx(23), .bold)).foregroundStyle(colors.text.color).lineLimit(1)
                // Unfolded no line ends with the dot between its parts
                Text(lines > 1 && duo?.unfolded == true ? sub.replacingOccurrences(of: " · ", with: "\n") : sub).font(DelosFonts.figtree(stage.tpx(20))).foregroundStyle(colors.text3.color).lineLimit(lines)
            }
            .fixedSize(horizontal: lines == 1, vertical: true)
            .frame(width: lines == 1 ? nil : stage.px(note), alignment: .leading)
        }
    }
}

/// Texts have their final width ([width], stage pixels) at once while the picture unfolds, so no line wraps anew on the way: only their place
/// glides. No change on any other device.
struct DuoFinalText: ViewModifier {
    let width: Double
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    /// The same views on every device, so the first report of a window builds nothing anew.
    func body(content: Content) -> some View {
        FinalWidth(width: duo == nil ? nil : stage.px(width)) { content }
            // The words of the new lines are there at once too, instead of flying to them one by one
            .transformEnvironment(\.contentTransition) { if duo != nil { $0 = .identity } }
    }

    /// A frame whose width SwiftUI does not animate: a layout without animatable data has the new one from the first frame on. Nil: the
    /// content is laid out as without it.
    private struct FinalWidth: Layout {
        let width: CGFloat?

        private func offered(_ proposal: ProposedViewSize) -> ProposedViewSize {
            ProposedViewSize(width: width ?? proposal.width, height: proposal.height)
        }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let size = subviews.first?.sizeThatFits(offered(proposal)) ?? .zero
            return CGSize(width: width ?? size.width, height: size.height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: offered(proposal))
        }
    }
}

// MARK: The panel

/// Game info's panel on the unfolded device, beside the page or under the clamshell's fold: the facts, the pictures and videos and the similar
/// games, which have left the page for it. All of it fits; the last picture says how many more the viewer has. The focus crosses between the
/// two by Left and Right, across the clamshell's fold by Up and Down (``OverviewDuoOpening``). A game nothing is known of shows its art and
/// the cards about it (``HomeDuoArt``, ``HomeDuoCards``).
struct OverviewDuoSide: View {
    let session: OverviewSession
    let content: OverviewContent?
    let plan: OverviewDuoPlan?
    let actions: ShellActions
    let onJump: (HostApp) -> Void
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let content, let plan, !plan.frames.isEmpty {
                panel(content, plan).transition(.opacity)
            } else {
                unknown.transition(.opacity)
            }
        }
        .animation(Motion.fastOutSlowIn(Motion.fade), value: plan?.frames.isEmpty ?? true)
        // The button hints come and go under it
        .animation(DuoMotion.animation(reduced: reduced), value: plan)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overviewRingHost(session.sideRing, hidden: session.viewer != nil || !session.shown)
        // The backdrop under it is blurred already (``GameOverview``)
        .environment(\.glassFlat, true)
        // Under the viewer, which has the whole window
        .opacity(session.viewer == nil ? 1 : 0)
        .animation(.easeOut(duration: Motion.fade / 1000), value: session.viewer == nil)
        .allowsHitTesting(session.viewer == nil && session.phase != .closing)
        .accessibilityHidden(session.viewer != nil)
    }

    private var unknown: some View {
        typealias P = HomeDuoPanelLayout
        return VStack(spacing: stage.px(P.gap)) {
            HomeDuoArt(hostID: session.hostID, app: session.app)
            HomeDuoCards(hostID: session.hostID, app: session.app, playtime: actions.playtime(hostID: session.hostID, appID: session.app.id))
                .frame(height: stage.px(P.cards))
        }
        .padding(.horizontal, stage.px(OverviewDuoSize.side(stage)))
        .padding(.top, stage.px(stage.duo == nil ? OverviewDuoSize.lowerTop : P.top))
        .padding(.bottom, stage.px(stage.contentArea().bottom))
        .modifier(rise(0))
    }

    @ViewBuilder private func panel(_ content: OverviewContent, _ plan: OverviewDuoPlan) -> some View {
        if let frame = plan.facts {
            OverviewFocusable(id: OverviewNavigation.facts, focus: session.focus, corner: 34, pad: 8, scale: 1) {
                FactsCard(content: content, columns: plan.factColumns, pad: plan.factPad).frame(height: stage.px(frame.height)).background(OverviewCard())
            } action: {}
            .placed(frame, stage)
            .modifier(rise(0))
        }
        if let frame = OverviewDuoPlan.heading(over: plan.media) {
            heading(L("overview_section_media"), Symbols.overviewMedia, count: content.media.count).placed(frame, stage).modifier(rise(1))
        }
        ForEach(Array(plan.media.enumerated()), id: \.offset) { index, frame in
            tile(content.media, index, frame, more: index == plan.media.count - 1 ? content.media.count - plan.media.count : 0)
                .placed(frame, stage)
                .modifier(rise(1 + min(index, 3)))
        }
        if let frame = plan.details {
            OverviewDetails(session: session, groups: content.duoGroups, ageRatings: content.ageRatings, columns: 2, gap: OverviewSize.compactCoverGap)
                .placed(frame, stage)
                .modifier(rise(3))
        }
        if let frame = OverviewDuoPlan.heading(over: plan.similar) {
            heading(L("overview_section_similar"), Symbols.overviewSimilar).placed(frame, stage).modifier(rise(4))
        }
        ForEach(Array(plan.similar.enumerated()), id: \.offset) { index, frame in
            similar(content.similar[index], index, frame, card: plan.cards)
                .placed(frame, stage)
                .modifier(rise(4 + min(index, 3)))
        }
    }

    private func rise(_ index: Int) -> Rise { Rise(index: index, delay: OverviewMotion.headerDelay, shown: session.shown) }

    private func heading(_ text: String, _ icon: String, count: Int? = nil) -> some View {
        HStack(spacing: stage.px(14)) {
            SymbolView(symbol: icon, size: 32, color: colors.accent2Text)
            Text(text).font(DelosFonts.unbounded(stage.tpx(28), .semibold)).foregroundStyle(colors.text.color).lineLimit(1).minimumScaleFactor(0.8)
            if let count { Text("\(count)").font(DelosFonts.figtree(stage.tpx(20), .bold)).foregroundStyle(colors.text3.color) }
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// A picture or video; [more]: how many the viewer has beyond the tiles, said on the last one.
    private func tile(_ media: [OverviewContent.Media], _ index: Int, _ frame: CGRect, more: Int) -> some View {
        let item = media[index], id = OverviewNavigation.media(index)
        return OverviewFocusable(id: id, focus: session.focus, corner: 22, pad: 0, scale: OverviewSpacing.mediaScale) {
            MediaThumb(item: item, tall: frame.width > 400, focused: session.viewer == nil && session.focus.focused == AnyHashable(id), reduced: reduced, size: frame.size, bare: more > 0)
                .overlay {
                    if more > 0 {
                        ZStack {
                            Color.black.opacity(0.5)
                            Text("+\(more)").font(DelosFonts.unbounded(stage.tpx(40), .bold)).foregroundStyle(.white)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: stage.px(22), style: .continuous))
                    }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { session.thumbFrames[item.id] = $0 }
        } action: {
            session.viewerMedia = media
            session.viewerFromBand = false
            session.viewer = index
        }
    }

    /// A similar game: its cover, or a [card] with its name beside it.
    private func similar(_ game: OverviewContent.Similar, _ index: Int, _ frame: CGRect, card: Bool) -> some View {
        OverviewFocusable(id: OverviewNavigation.similar(index), focus: session.focus, corner: SimilarCover.corner, pad: 0, scale: OverviewSpacing.similarScale) {
            if card {
                let pad = 16.0, cover = CGSize(width: (frame.height - 2 * pad) / 1.5, height: frame.height - 2 * pad)
                HStack(spacing: stage.px(20)) {
                    SimilarCover(hostID: session.hostID, game: game, size: cover, corner: 14, label: false)
                    VStack(alignment: .leading, spacing: stage.px(8)) {
                        Text(game.name).font(DelosFonts.figtree(stage.tpx(25), .bold)).foregroundStyle(colors.text.color).lineLimit(3)
                        if game.app != nil {
                            Text(L("overview_in_library")).font(DelosFonts.figtree(stage.tpx(20), .semibold)).foregroundStyle(colors.accentText.color).lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(stage.px(pad))
                .frame(width: stage.px(frame.width), height: stage.px(frame.height))
                .background(OverviewCard(corner: SimilarCover.corner))
            } else {
                SimilarCover(hostID: session.hostID, game: game, size: frame.size)
            }
        } action: {
            if let app = game.app { onJump(app) } else { actions.toasts.show(L("overview_not_in_library", game.name), icon: Symbols.info) }
        }
    }
}

private extension View {
    /// At [frame] (stage px) of a container whose content starts at its top left.
    func placed(_ frame: CGRect, _ stage: Stage) -> some View {
        self.frame(width: stage.px(frame.width), height: stage.px(frame.height), alignment: .leading)
            .padding(.leading, stage.px(frame.minX))
            .padding(.top, stage.px(frame.minY))
    }
}

extension DuoMotion {
    /// What has a new width on the unfolded page comes back when the column has left the rail behind it.
    static let clear = Animation.easeOut(duration: 0.3).delay(0.2)
}

/// What of the page is shown while it is laid out anew at once (``OverviewDuoStill``).
@MainActor @Observable final class OverviewDuoVeilState {
    fileprivate(set) var veiled = false
    /// The pose the page was last drawn in.
    @ObservationIgnored var shown: Duo?

    /// Whether [now] lays the page out so anew that nothing of it glides: a scrolled page that unfolds, whose new width passes the rail on the way,
    /// and the upright page and the clamshell's, whose rows cross each other.
    func swaps(to now: Duo?, scroll: Double) -> Bool {
        guard let old = shown, let now, old != now, old.window == now.window, DuoMotion.current != nil else { return false }
        if old.rail != nil { return now.rail != nil && !old.unfolded && now.unfolded && scroll > 1 }
        return old.pose != now.pose && now.rail == nil && old.pose != .tent && now.pose != .tent
    }
}

/// The page is hidden for the moment of a swap.
struct OverviewDuoVeil: ViewModifier {
    let veil: OverviewDuoVeilState

    func body(content: Content) -> some View { content.opacity(veil.veiled ? 0 : 1) }
}

/// A page that is laid out anew at once: the picture of the old one stands where it was and fades out as the glide begins, then the new one comes
/// in, clear of the rail.
struct OverviewDuoStill: View {
    let session: OverviewSession
    let veil: OverviewDuoVeilState
    @Environment(\.duo) private var duo
    @State private var camera = DuoCamera()
    @State private var picture: DuoPicture?
    @State private var fades = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            DuoCameraView(camera: camera).frame(width: 1, height: 1)
            if let picture {
                DuoPictureView(picture: picture)
                    .frame(width: picture.rect.width, height: picture.rect.height)
                    .duoPinned(picture.rect)
                    .opacity(fades ? 0 : 1)
                    .id(picture.id)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { veil.shown = duo }
        .onChange(of: duo) { _, now in
            let old = veil.shown, swaps = veil.swaps(to: now, scroll: session.scroll)
            veil.shown = now
            guard swaps, session.viewer == nil, let old, let picture = camera.picture(of: Self.page(old)) else { return veil.veiled = false }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                (veil.veiled, self.picture, fades) = (true, picture, false)
            }
            Task { @MainActor in
                // Once the picture is on the screen
                try? await Task.sleep(for: .milliseconds(20))
                withAnimation(.easeOut(duration: 0.18)) { fades = true }
                withAnimation(now?.rail == nil ? .easeOut(duration: 0.25).delay(0.14) : DuoMotion.clear) { veil.veiled = false }
                try? await Task.sleep(for: .milliseconds(400))
                if self.picture?.id == picture.id { self.picture = nil }
            }
        }
    }

    /// What the page showed of itself, points of the window: under the header, over the hints, beside the rail.
    private static func page(_ duo: Duo) -> CGRect {
        let stage = duo.stage(in: duo.column), top = stage.px(ScreenInsets.headerContent(.statusBar, safeTop: stage.safe.top))
        let bottom = stage.duo == nil ? (stage.footerless ? 0 : ScreenInsets.footerContent(.hintBar, safeBottom: stage.safe.bottom))
            : OverviewDuoSize.pageFade(stage, unfolded: duo.unfolded, hints: true).clear
        let width = duo.column.width - stage.px(stage.safe.trailing)
        return CGRect(x: duo.column.minX, y: duo.column.minY + top, width: width, height: duo.column.height - top - stage.px(bottom))
    }
}

/// Keeps the page and the focus right while iPhone Duo unfolds, bends, turns and closes with Game info on: Up and Down stay in the half the
/// focus is in (over the clamshell's fold they cross it at the end of either), Left from the panel returns to the item of the page it came
/// from, a page that is scrolled stays at what is read, and an item that is nowhere any more gives the focus to its nearest relative.
struct OverviewDuoOpening: ViewModifier {
    let session: OverviewSession
    let side: OverviewDuoPlan?
    /// Shows the focused item of the page where a move of the focus would.
    let settle: (AnyHashable?) -> Void
    @Environment(\.duo) private var duo
    @State private var place = Place()

    /// What is read on the page, kept over a change of the pose. The system reports one opening in several steps, so it is noted at the first
    /// and holds until the parts have come to rest.
    @MainActor private final class Place {
        var duo: Duo?
        /// The scroll, where the content began, the sections' frames and those that were not on the page before it was laid out anew.
        var before: (scroll: Double, line: Double, frames: [String: CGRect], away: Set<String>)?
        var steps = 0
        /// The section the focus came back to the page with, which shows it.
        var reveal: String?
        /// The panel's items and the blocks that are not on the page, as last drawn.
        var ids: Set<String> = []
        var away: Set<String> = []
        /// ``OverviewDuoOpening/settle`` of the last drawing: a pose may change again before the parts have come to rest.
        var settle: (AnyHashable?) -> Void = { _ in }

        /// Asked while the page is drawn: once it is laid out the frames are the new ones.
        func note(_ now: Duo?, _ opening: OverviewDuoOpening) {
            let session = opening.session, ids = Set(opening.side?.ids ?? []), away = opening.away
            defer { (self.duo, self.ids, self.away, self.settle) = (now, ids, away, opening.settle) }
            guard let duo, let now, now != duo else { return }
            if before == nil { before = (session.scroll, OverviewDuoOpening.line(duo), session.sectionFrames, self.away) }
            guard let focused = session.focus.focused as? String, ControllerGlyphs.shared.kind != .touch else { return }
            if ids.contains(focused) { reveal = nil } else if self.ids.contains(focused) { reveal = OverviewDuoOpening.section(of: focused) }
        }
    }

    func body(content: Content) -> some View {
        place.note(duo, self)
        return content
            .onChange(of: Rule(ids: side?.ids, below: duo?.lower != nil), initial: true) { old, now in
                let focus = session.focus
                // The focused item moves between the page and the panel: its old place gives up the ring at once
                if let focused = focus.focused as? String, case let was = old.ids?.contains(focused) == true, was != (now.ids?.contains(focused) == true) {
                    (was ? session.sideRing : session.ring).hide(animated: false)
                }
                guard let ids = now.ids else {
                    focus.nextRow = nil
                    // The page alone has no fold to cross: the group would send the focus from a former item of the panel to Play
                    return focus.restoreFocus(in: Self.group, items: [])
                }
                let panel = Set(ids.map { AnyHashable($0) }), below = now.below
                focus.nextRow = { [weak focus] id, direction in focus.flatMap { Self.next(id, direction, focus: $0, panel: panel, below: below) } }
                // Crossing the fold back to the page, the item the focus left from has it again
                focus.restoreFocus(in: Self.group, items: Self.page.map { AnyHashable($0) }.filter { !panel.contains($0) })
                guard let focused = focus.focused as? String, let heir = Self.heir(of: focused, on: ids) else { return }
                focus.focus(heir)
            }
            .onChange(of: duo) { old, now in
                guard old != nil, let now else { return }
                // Upright the streaming time is a part of the header
                if now.pose == .tall, session.focus.focused == AnyHashable(OverviewNavigation.streaming) { session.focus.focus(OverviewNavigation.play) }
                keep()
            }
    }

    /// The restoring focus group of the page's items beside the panel.
    private static let group = "overview-page"

    /// Longer than the longest motion of a pose, in frames.
    private static let steps = 75

    /// What was read before the change stays at its place under the page's top while the parts glide to theirs.
    private func keep() {
        let place = place, running = place.steps > 0
        place.steps = Self.steps
        // The new frames are here already, so the first frame drawn is right
        adjust()
        guard !running else { return }
        Task { @MainActor in
            while place.steps > 0, session.phase == .open {
                place.steps -= 1
                try? await Task.sleep(for: .milliseconds(16))
                adjust()
            }
            (place.steps, place.before, place.reveal) = (0, nil, nil)
            if session.phase == .open, session.viewer == nil { place.settle(session.focus.focused) }
        }
    }

    private func adjust() {
        guard let before = place.before, let duo = place.duo, before.scroll > 1 || place.reveal != nil else { return }
        guard let point = OverviewDuoPlan.scroll(before.scroll, line: before.line, old: before.frames, new: session.sectionFrames,
                                                 away: (before.away, place.away)) else { return }
        let target = max(place.reveal.flatMap { session.sectionFrames[$0]?.minY } ?? point + before.line, Self.line(duo)) - Self.line(duo)
        if abs(target - session.scroll) > 0.5 { session.position.scrollTo(y: target) }
    }

    /// The key of the block that has the panel's item [id].
    private static func section(of id: String) -> String {
        if id == OverviewNavigation.facts { return id }
        return (id.hasPrefix("ov-media-") ? OverviewContent.Section.media : id.hasPrefix("ov-similar-") ? .similar : .details).rawValue
    }

    /// The keys of the blocks that are not on the page (``OverviewSession/sectionFrames``): those on the panel, and upright the streaming, which
    /// is a part of the header there.
    private var away: Set<String> {
        var keys = Set((side?.sections ?? []).map(\.rawValue))
        if side?.facts != nil { keys.insert(OverviewNavigation.facts) }
        if duo?.pose == .tall { keys.insert(OverviewContent.Section.streaming.rawValue) }
        return keys
    }

    private struct Rule: Equatable {
        let ids: [String]?
        let below: Bool
    }

    /// Where the page's content begins under its top, points.
    private static func line(_ duo: Duo) -> Double {
        let stage = duo.stage(in: duo.column)
        return stage.px(stage.contentArea().top)
    }

    /// The ids of everything that can stand on the page.
    private static let page = [OverviewNavigation.play, OverviewNavigation.settings, OverviewNavigation.summary, OverviewNavigation.story, OverviewNavigation.facts,
                               OverviewNavigation.details, OverviewNavigation.streaming]
        + (0..<40).flatMap { [OverviewNavigation.media($0), OverviewNavigation.link($0), OverviewNavigation.similar($0)] }

    /// The panel's last picture or game for one it has no room for; nil: [id] is still there.
    static func heir(of id: String, on ids: [String]) -> String? {
        guard !ids.contains(id), let kind = ["ov-media-", "ov-similar-"].first(where: { id.hasPrefix($0) }) else { return nil }
        return ids.last { $0.hasPrefix(kind) }
    }

    /// Where Up and Down lead from [id]: in the part it is in ([panel]: the panel's items), or nowhere; nil: not this rule's concern. With the
    /// panel [below] the page Left and Right stay in their part too, Down from the page's last item goes to the panel's first and Up from its
    /// top back to the page.
    static func next(_ id: AnyHashable, _ direction: FocusDirection, focus: FocusModel, panel: Set<AnyHashable>, below: Bool) -> AnyHashable? {
        let vertical = direction == .up || direction == .down
        guard vertical || below, let frame = focus.frameNow(id) else { return nil }
        let here = panel.contains(id), all = focus.reachableFrames
        if let next = FocusGeometry.next(from: frame, direction: direction, candidates: all.filter { panel.contains($0.key) == here },
                                         clips: focus.registeredClips, grids: panel) { return next }
        guard below, vertical, here == (direction == .up) else { return id }
        let there = all.filter { panel.contains($0.key) != here }
        return FocusGeometry.fallback(near: nil, candidates: there).map { here ? focus.restored($0, from: id) : $0 } ?? id
    }
}

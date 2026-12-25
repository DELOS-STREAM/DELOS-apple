import DelosData
import DelosHost
import DelosInput
import SwiftUI

/// Game info on iPhone Duo (docs/ARCHITECTURE.md, "iPhone Duo"; prototype `build/duo-proto`). The first page is the closed display's: the cover
/// beside the title, Play and App settings, the streaming time, the ratings and About, and what follows begins under its end. So opening the
/// device moves nothing of it: only what lies below goes to the left half (``OverviewDuoPlan``).
extension GameOverview {
    /// The header and About as one block; beside the rail at least a page high.
    func duoFirstPage(_ content: OverviewContent?) -> some View {
        typealias S = OverviewDuoSize
        let fit = layout, rail = fit.duo == .rail, data = metadata.data(for: session.app)
        let widths = rail ? OverviewDuoMeasure.buttons(width: pageWidth, stage: stage) : OverviewDuoMeasure.buttons(width: fit.column, stage: stage)
        let title = OverviewDuoMeasure.title(session.app.title, width: fit.column, shape: fit.duo, stage: stage)
        let texts = PlaytimeTexts(actions.playtime(hostID: session.hostID, appID: session.app.id))
        let completion = data?.completionSeconds.map(CompletionLength.init(seconds:))
        // HowLongToBeat stands in the stat row, or where the language's words leave no room there, among the tags
        let stats = OverviewDuoMeasure.stats(texts, completion: completion, width: pageWidth, stage: stage)
        let chip = stats == nil ? completion : nil
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: stage.px(S.coverGap)) {
                OverviewCover(session: session)
                VStack(alignment: .leading, spacing: 0) {
                    if let eyebrow = content?.eyebrow {
                        Text(eyebrow.uppercased())
                            .font(DelosFonts.figtree(stage.tpx(17), .bold)).tracking(stage.tpx(17) * 0.08)
                            .foregroundStyle(headerColors.accentText.color)
                            .lineLimit(fit.duo == .clamshell ? 1 : 2)
                            .padding(.bottom, stage.px(12))
                            .modifier(Rise(index: 0, delay: OverviewMotion.headerDelay, shown: session.shown))
                    }
                    OverviewTitle(session: session, logo: art.cachedLogo(hostID: session.hostID, app: session.app),
                                  box: CGSize(width: fit.column, height: S.logo(fit.duo)), size: title, width: fit.column)
                        .lineLimit(fit.duo == .clamshell ? 2 : nil)
                    Spacer(minLength: stage.px(16))
                    tags(data, popping: true, limit: tagLimit(data, title: title, completion: chip), completion: chip)
                        .modifier(Rise(index: 1, delay: OverviewMotion.headerDelay, shown: session.shown))
                    if !rail {
                        buttons(round: widths == nil).padding(.top, stage.px(S.row - 8))
                    }
                }
                .frame(width: stage.px(fit.column), alignment: .leading)
                .frame(minHeight: stage.px(fit.coverHeight), alignment: .topLeading)
            }
            // As high as the cover or its texts, not as the page: before About is there the column took all of the page's room
            .fixedSize(horizontal: false, vertical: true)
            if rail {
                // The two share the row's width
                buttons(round: widths == nil, widths: widths ?? (pageWidth - Breathing.rest(OverviewSpacing.buttonsGap) - OverviewSize.roundSettings, 0))
                    .padding(.top, stage.px(S.row))
            }
            OverviewDuoStats(texts: texts, completion: stats == nil ? nil : completion, look: stats ?? .init(name: "", gap: 36))
                .environment(\.delosColors, headerColors)
                .modifier(Rise(index: 4, delay: OverviewMotion.headerDelay, shown: session.shown))
                .padding(.top, stage.px(S.statRow(fit.duo)))
            ratings(content)
                .modifier(Rise(index: 2, delay: OverviewMotion.headerDelay, shown: session.shown))
                .padding(.top, stage.px(S.statRow(fit.duo)))
            if let content, content.details.summary != nil || content.details.storyline != nil {
                sectionFrame(.about) { sectionView(.about, content: content) }
                    // Game info's first-use hint points at About's heading: there is no cue on this page
                    .onAppear { cueShown = true }
                    .onDisappear { cueShown = false }
                    // It belongs to the first page, so it comes in with it, after the ratings
                    .modifier(Rise(index: 5, delay: OverviewMotion.headerDelay, shown: session.shown))
                    // Not a trace of it in the fade under the clamshell's first page
                    .padding(.top, stage.px(fit.duo == .clamshell ? S.section : S.row + 8))
            }
            if let content, session.duoMemo.factsFirst, session.belowFold {
                factsCard(content)
                    .padding(.top, stage.px(S.row))
                    .transition(.opacity.animation(Motion.fastOutSlowIn(Motion.fade)))
                    .modifier(PageLeave(shown: session.shown))
            }
        }
        .padding(.top, stage.px(stage.contentArea().top))
        .frame(maxWidth: .infinity, minHeight: rail ? stage.px(stage.height - S.section) : nil, alignment: .topLeading)
    }

    /// The tags the column has room for beside the cover.
    private func tagLimit(_ data: GameMetadata?, title: Double, completion: CompletionLength?) -> (genres: Int, themes: Int) {
        let genres = GameTags.topGenres(data?.candidate?.genres.filter { !$0.name.isEmpty } ?? [], steamTags: data?.steamTags ?? []).prefix(2).map(TagLook.genreName)
        let themes = GameTags.topThemes(data?.candidate?.themes.filter { !$0.name.isEmpty } ?? [], steamTags: data?.steamTags ?? []).prefix(2).map(TagLook.themeName)
        let font = DelosFonts.unboundedFont(stage.tpx(title), weight: 700)
        let name = Double(DelosFonts.height(session.app.title, font, width: stage.px(layout.column))) / stage.scale
        // Under the eyebrow's one line and the title or the logo, over the buttons where they stand beside the cover
        let room = layout.coverHeight - 24 - 12 - max(name, OverviewDuoSize.logo(layout.duo)) - 16
            - (layout.duo == .rail ? 0 : OverviewSpacing.buttonHeight + OverviewDuoSize.row - 8)
        let rows = max(Int((room + OverviewSpacing.tagGap) / (40 + OverviewSpacing.tagGap)), 1)
        return OverviewDuoMeasure.tags(genres: Array(genres), themes: Array(themes), chips: (data?.hdrBadge == nil ? [] : [124])
            + (completion.map { [OverviewDuoMeasure.chip(L("home_chip_hltb", TagLook.completionText($0)), stage: stage)] } ?? []), column: layout.column, rows: rows, stage: stage)
    }

    /// The facts as a block of the page of their own, under the first page's end.
    @ViewBuilder func duoFacts(_ content: OverviewContent) -> some View {
        if !content.facts.isEmpty {
            factsCard(content)
                .padding(.top, stage.px(OverviewDuoSize.section))
                // With the gap above it, as the sections' frames are
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OverviewRing.space)) } action: {
                    session.sectionFrames[OverviewNavigation.facts] = $0
                }
                .transition(.opacity.animation(Motion.fastOutSlowIn(Motion.fade)))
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
            if divided { divider(colors.text3.opacity(0.4)) }
            column(look.name) { value(TagLook.completionText(completion)) }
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
            value().frame(height: stage.px(38), alignment: .bottomLeading)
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

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(gap: 30, lines: 1, bare: false)
            row(gap: 30, lines: 1, bare: true)
            row(gap: 20, lines: 2, bare: true)
        }
    }

    private func row(gap: Double, lines: Int, bare: Bool) -> some View {
        HStack(spacing: stage.px(gap)) {
            rating(content.critics, label: L("overview_critics"), color: colors.accent, delay: 0, sub: OverviewHeaderMeasure.criticsSub(content), lines: lines)
            rating(content.players, label: L("overview_players"), color: colors.accent2, delay: OverviewMotion.ratingStagger,
                   sub: OverviewHeaderMeasure.playersSub(content), lines: lines)
            AgeBadge(rating: content.ageRatings.first, bare: bare)
                .modifier(ChipPop(active: active, delay: OverviewMotion.ratingStagger * 2))
        }
    }

    /// [lines]: 1, the texts as wide as they are; 2, the note wraps in the room beside the ring.
    private func rating(_ rating: OverviewContent.Rating, label: String, color: RGBA, delay: Double, sub: String, lines: Int) -> some View {
        HStack(spacing: stage.px(14)) {
            RatingRing(value: rating.value, size: 84, color: color, active: active, delay: delay)
            VStack(alignment: .leading, spacing: stage.px(3)) {
                Text(label).font(DelosFonts.figtree(stage.tpx(23), .bold)).foregroundStyle(colors.text.color).lineLimit(1)
                Text(sub).font(DelosFonts.figtree(stage.tpx(20))).foregroundStyle(colors.text3.color).lineLimit(lines)
            }
            .fixedSize(horizontal: lines == 1, vertical: true)
            .frame(width: lines == 1 ? nil : stage.px(136), alignment: .leading)
        }
    }
}

// MARK: The left half

/// Game info on the left half of the opened device: the facts, the pictures and videos and the similar games, which have left the page on
/// the right for it. All of it fits the half; the last picture says how many more the viewer has. The focus crosses between the halves by
/// Left and Right; Up and Down stay in the half they are in (``OverviewDuoOpening``). A game nothing is known of keeps Home's picture and
/// cards in their places (``HomeDuoSide``).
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
        .padding(.horizontal, stage.px(P.side))
        .padding(.top, stage.px(P.top))
        .padding(.bottom, stage.px(stage.safe.bottom))
        .modifier(rise(0))
    }

    @ViewBuilder private func panel(_ content: OverviewContent, _ plan: OverviewDuoPlan) -> some View {
        let width = stage.width - 2 * Duo.margin
        if let frame = plan.facts {
            OverviewFocusable(id: OverviewNavigation.facts, focus: session.focus, corner: 34, pad: 8, scale: 1) {
                FactsCard(content: content).frame(height: stage.px(frame.height)).background(OverviewCard())
            } action: {}
            .placed(frame, stage)
            .modifier(rise(0))
        }
        if let frame = OverviewDuoPlan.heading(over: plan.media, width: width) {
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
        if let frame = OverviewDuoPlan.heading(over: plan.similar, width: width) {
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
            MediaThumb(item: item, tall: frame.width > 400, focused: session.viewer == nil && session.focus.focused == AnyHashable(id), reduced: reduced, size: frame.size)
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
                .onDisappear { session.thumbFrames[item.id] = nil }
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

/// Keeps the page and the focus right while iPhone Duo opens and closes with Game info on: Up and Down stay in the half the focus is in, Right
/// from the left half returns to the item of the page it came from, and a page that is scrolled stays at what is read when sections leave for
/// the left half or come back.
struct OverviewDuoOpening: ViewModifier {
    let session: OverviewSession
    let side: OverviewDuoPlan?
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        content
            .onChange(of: side?.ids, initial: true) { _, ids in
                let focus = session.focus
                guard let ids else { return focus.nextRow = nil }
                let left = Set(ids.map { AnyHashable($0) })
                focus.nextRow = { [weak focus] id, direction in focus.flatMap { Self.next(id, direction, focus: $0, left: left) } }
                // Left and Right cross the fold: back on the page, the item the focus left from has it again
                focus.restoreFocus(in: "overview-page", items: Self.page.map { AnyHashable($0) } + (0..<20).map { AnyHashable(OverviewNavigation.link($0)) })
            }
            .onChange(of: moved) { old, now in
                guard session.scroll > 1 else { return }
                let line = stage.px(Duo.contentTop)
                let left = now.subtracting(old).compactMap { session.sectionFrames[$0] }
                if !left.isEmpty { session.position.scrollTo(y: OverviewDuoPlan.scroll(session.scroll, leaving: left, line: line)) }
                let back = old.subtracting(now)
                guard !back.isEmpty else { return }
                // Once they are laid out again
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(16))
                    session.position.scrollTo(y: OverviewDuoPlan.scroll(session.scroll, returning: back.compactMap { session.sectionFrames[$0] }, line: line))
                }
            }
    }

    /// The page's items that never stand on the left half.
    private static let page = [OverviewNavigation.play, OverviewNavigation.settings, OverviewNavigation.summary, OverviewNavigation.story,
                               OverviewNavigation.streaming]

    /// Where Up and Down lead from [id]: in the half it is in ([left]: the left one's items), or nowhere; nil: not this rule's concern.
    static func next(_ id: AnyHashable, _ direction: FocusDirection, focus: FocusModel, left: Set<AnyHashable>) -> AnyHashable? {
        guard direction == .up || direction == .down, let frame = focus.frameNow(id) else { return nil }
        let here = focus.reachableFrames.filter { left.contains($0.key) == left.contains(id) }
        return FocusGeometry.next(from: frame, direction: direction, candidates: here, clips: focus.registeredClips, grids: left) ?? id
    }

    /// The keys of the page's blocks that stand on the left half (``OverviewSession/sectionFrames``).
    private var moved: Set<String> {
        guard let side else { return [] }
        return Set(side.sections.map(\.rawValue)).union(side.facts == nil ? [] : [OverviewNavigation.facts])
    }
}

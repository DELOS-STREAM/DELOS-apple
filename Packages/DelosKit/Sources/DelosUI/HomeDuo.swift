import DelosData
import DelosHost
import DelosInput
import SwiftUI

/// What Home shows of a game besides its name, its streaming time and its badges, as far as it is known.
struct HomeDuoParts: Hashable {
    var about = false
    var ratings = false
    var badges = true

    static let full = HomeDuoParts(about: true, ratings: true)

    /// [app]'s information is still being looked up, or its details are.
    @MainActor static func pending(_ app: HostApp, _ metadata: GameMetadataModel) -> Bool {
        guard metadata.offers(app) else { return false }
        guard let state = metadata.states[GameMetadataModel.key(app.title)] else { return true }
        guard let data = state.data, data.candidate != nil else { return !state.resolved || state.loading }
        return data.details == nil && data.detailsFailedAt == 0
    }

    /// Those of [app]; all of them while it is ``pending(_:_:)``, so nothing moves when they come.
    @MainActor static func of(_ app: HostApp, _ metadata: GameMetadataModel, badges: Bool = true) -> HomeDuoParts {
        if pending(app, metadata) { return .full }
        let details = metadata.details(for: app)
        return HomeDuoParts(about: HomeDuoText.about(app, metadata) != nil,
                            ratings: details.map { $0.criticRating != nil || $0.rating != nil || !$0.ageRatings.isEmpty } ?? false,
                            badges: badges)
    }
}

@MainActor
enum HomeDuoText {
    /// The game's description; DELOS's own for the Desktop.
    static func about(_ app: HostApp, _ metadata: GameMetadataModel) -> String? {
        if BundledArtwork.kind(app) == .desktop { return L("home_desktop_about") }
        let data = metadata.data(for: app)
        return [data?.details?.summary, data?.candidate?.summary].compactMap { $0 }.first { !$0.isEmpty }
    }
}

/// Where Home's parts stand on iPhone Duo (docs/ARCHITECTURE.md, "iPhone Duo"), stage pixels: one column beside the rail (closed, and the same
/// picture on the trailing half when open), the whole upright display, or the half above the fold. The row of covers stands still for the
/// whole library; what one game lacks goes to its title (``block(_:)``), so nothing but the text changes while browsing.
struct HomeDuoLayout: Equatable {
    enum Shape: Equatable { case column, tall, clamshell }

    let shape: Shape
    /// The content's sides, and the band above the covers from ``top`` to ``bottom``.
    let side: Double, width: Double, top: Double, bottom: Double
    let coverHeight: Double, coverTop: Double, wide: Double
    /// Where the row's first cover starts at rest.
    let rowStart: Double
    /// The row's edge fades: whole again before the focused cover's ring, and solid until the next cover shows.
    let fadeStart: Double, fadeEnd: Double
    /// Nothing of the row shows this near the leading edge: beside the rail that is the fold's place when open, and what of the cover before
    /// the focused one is left there would be a streak.
    let fadeStartClear: Double
    /// The row ends this far from the stage's trailing edge: at the rail.
    let rowInset: Double

    static let titleMost = 240.0, titleMostTall = 300.0
    static let pills = 37.0
    static let aboutSize = 25.0, aboutLine = 35.5, aboutLines = 3
    static var about: Double { aboutLine * Double(aboutLines) }
    /// The least and the most room between two parts, and between the last one and the focused cover's ring.
    static let gap = 18.0, gapMost = 40.0, ringGap = 22.0
    /// The focused first cover's ring ends here from the content's side; the text begins between it and the other covers' rings.
    static let rowIndent = 22.0
    static let rise = 6.0
    static let ringColumn = 80.0, ringTall = 104.0
    /// Facts and a picture on the upright display, or what the game has instead of them (``HomeDuoCards``).
    static let extras = 244.0
    /// The same with facts of two lines.
    static let extrasMost = 296.0
    /// The widest title beside the streaming time above the fold.
    static let titleBeside = 420.0

    /// - Parameter rich: the library has games with a description or ratings; without any the covers are larger.
    init(stage: Stage, shape: Shape, rich: Bool) {
        self.shape = shape
        let reach = { (h: Double) in HomeCompact.ringReach(h) }
        // The bars' own side, which BarZoom zooms
        side = shape == .column ? Duo.margin : Compact.side * BarZoom.factor
        rowStart = side + Self.rowIndent
        rowInset = shape == .column ? stage.safe.trailing : 0
        // Two upright covers are whole beside the rail. The ring of an upright cover, whose growth is at most 10 on a side
        fadeStart = side + Self.rowIndent - 10 - HomeCompact.ring * HomeCompact.focusScale - 4
        fadeStartClear = shape == .column ? 20 : 0
        fadeEnd = shape == .column ? 34 : HomeCompact.fadeSolid
        width = stage.width - rowInset - 2 * side
        let ringBottom: Double
        switch shape {
        case .column:
            let area = stage.contentArea()
            top = area.top
            // The ring may end where the row of hints begins: its text is lower
            ringBottom = stage.height - area.bottom + 8
            coverHeight = rich ? 400 : 480
            // Beside it the next cover shows at the rail
            wide = 476
        case .tall:
            let area = stage.contentArea()
            top = area.top
            ringBottom = stage.height - area.bottom
            let need = 130 + StatLines.row + Self.about + Self.ringTall + Self.extrasMost + 5 * 24
            coverHeight = min(max((ringBottom - top - Self.ringGap - (rich ? need : 200 + StatLines.row + Self.about + Self.extras + 4 * 24) - 2 * HomeCompact.ring * HomeCompact.focusScale)
                / HomeCompact.focusScale, 380), rich ? 560 : 640).rounded(.down)
            // The next cover beside it is whole, before the row's fade
            let gap = HomeCompact.coverGap(coverHeight / CoverGeometry.prototypeHeight)
            wide = stage.width - rowStart - gap - coverHeight * 2 / 3 - fadeEnd
        case .clamshell:
            // 48 from both bars (L1), which this low half needs
            top = ScreenInsets.headerContent(.statusBar, safeTop: stage.safe.top) + 48
            ringBottom = stage.height - ScreenInsets.footerContent(.hintBar, safeBottom: stage.safe.bottom) - 48
            let room = ringBottom - top - HomeCompact.infoHeight(above: true) - Self.ringGap
            coverHeight = ((room - 2 * HomeCompact.ring * HomeCompact.focusScale) / HomeCompact.focusScale).rounded(.down)
            wide = coverHeight * 1.6
        }
        coverTop = ringBottom - reach(coverHeight) - coverHeight
        bottom = coverTop - reach(coverHeight) - Self.ringGap
    }

    /// Nil where Home has another device's layout: no iPhone Duo, or its outer display on its side.
    init?(stage: Stage, duo: Duo?, rich: Bool) {
        switch duo?.pose {
        case nil, .tent: return nil
        case .closed, .open, .book: self.init(stage: stage, shape: .column, rich: rich)
        case .tall: self.init(stage: stage, shape: .tall, rich: rich)
        case .clamshell: self.init(stage: stage, shape: .clamshell, rich: rich)
        }
    }

    var covers: CoverGeometry {
        CoverGeometry(scale: coverHeight / CoverGeometry.prototypeHeight, start: rowStart, wideWidth: wide, roomy: true)
    }

    /// The parts of one game in the band, from the stage's top; nil: the game has none.
    struct Block: Equatable {
        var title = 0.0, titleBox = 0.0
        /// The streaming time; beside it (the tall display) or under it the badges.
        var stats = 0.0, pills = 0.0
        var about: Double?
        var ratings: Double?
        var extras: Double?
        var end = 0.0
    }

    func block(_ parts: HomeDuoParts, extras: Double = HomeDuoLayout.extras) -> Block {
        var block = Block()
        guard shape != .clamshell else {
            // The title beside the streaming time and the badges (Home's B+)
            block.title = top
            block.titleBox = HomeCompact.infoHeight(above: true)
            block.stats = top
            block.pills = top + StatLines.row + HomeCompact.blockAboveGap
            block.end = top + block.titleBox
            return block
        }
        var heights = [StatLines.row]
        if shape == .column, parts.badges { heights.append(Self.pills) }
        if parts.about { heights.append(Self.about) }
        if parts.ratings { heights.append(shape == .column ? Self.ringColumn : Self.ringTall) }
        if shape == .tall { heights.append(extras) }
        let room = bottom - top - heights.reduce(0, +)
            // The capitals over the streaming time rise over their line (``Eyebrow``)
            - Self.rise
        let gaps = Double(heights.count)
        // The title takes what the others leave, then the gaps do; what is left even then stands above and below the block
        block.titleBox = min(room - gaps * Self.gap, shape == .tall ? Self.titleMostTall : Self.titleMost)
        let gap = min((room - block.titleBox) / gaps, Self.gapMost)
        var y = top + (room - block.titleBox - gaps * gap) / 2
        block.title = y
        y += block.titleBox + gap + Self.rise
        block.stats = y
        block.pills = y
        y += StatLines.row
        if shape == .column, parts.badges {
            block.pills = y + gap
            y = block.pills + Self.pills
        }
        if parts.about { y += gap; block.about = y; y += Self.about }
        if parts.ratings { y += gap; block.ratings = y; y += shape == .column ? Self.ringColumn : Self.ringTall }
        if shape == .tall { y += gap; block.extras = y; y += extras }
        block.end = y
        return block
    }

    /// The quiet bars in place of [block] while the focus runs past games (``HeldInfo``), from ``top``.
    func bars(_ block: Block) -> [HeldBar] {
        let start = shape == .clamshell ? Self.titleBeside + HomeLayout.besideGap : 0
        func bar(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> HeldBar { HeldBar(x: x, y: y - top, width: width, height: height) }
        var bars = [bar(start, block.stats + StatLines.row / 2, 330, 36)]
        let pills = shape == .tall ? 370.0 : start
        let y = block.pills + (shape == .tall ? StatLines.row : Self.pills) / 2
        bars += [bar(pills, y, 170, 36), bar(pills + 184, y, 230, 36)]
        if let about = block.about {
            for (line, share) in [1.0, 0.94, 0.6].enumerated() { bars.append(bar(0, about + Self.aboutLine * (Double(line) + 0.5), width * share, 20)) }
        }
        if let ratings = block.ratings {
            let ring = shape == .column ? Self.ringColumn : Self.ringTall
            bars += [bar(0, ratings + ring / 2, ring, ring), bar(ring * 2.6, ratings + ring / 2, ring, ring)]
        }
        if let extras = block.extras { bars.append(HeldBar(x: 0, y: (extras + block.end) / 2 - top, width: width, height: block.end - extras, radius: 34)) }
        return bars
    }
}

/// The size of a game's name in Home's title box on iPhone Duo: one line as large as the box and the width allow; a name that would be small
/// in one line stands in two.
enum HomeDuoTitle {
    static let most = 96.0, least = 32.0
    /// Under this one line gives way to two.
    static let oneLine = 46.0
    static let line = 1.12

    /// [measure]: the width of a text at size 100.
    static func fit(_ name: String, width: Double, box: Double, measure: (String) -> Double) -> (size: Double, lines: [String]) {
        let one = min(width / max(measure(name), 1) * 100, box / line, most)
        let words = name.split(separator: " ").map(String.init)
        guard one < oneLine, words.count > 1 else { return (max(one, least), [name]) }
        // The break that leaves the shorter longest line
        let breaks = (1..<words.count).map { [words[..<$0].joined(separator: " "), words[$0...].joined(separator: " ")] }
        func widest(_ lines: [String]) -> Double { lines.map(measure).max() ?? 1 }
        let lines = breaks.min { widest($0) < widest($1) } ?? [name]
        let two = min(width / max(widest(lines), 1) * 100, box / 2 / line, most)
        return two > one ? (max(two, least), lines) : (max(one, least), [name])
    }

    @MainActor static func fit(_ name: String, width: Double, box: Double) -> (size: Double, lines: [String]) {
        let font = DelosFonts.unboundedFont(100, weight: 700)
        // A hair under the width: the tracking and the rounding to whole pixels
        return fit(name, width: width * 0.99, box: box) { Double(DelosFonts.width($0, font)) }
    }
}

/// The Game info chip on iPhone Duo's covers.
enum HomeDuoHint {
    /// The chip for [kind] on a cover [width] stage pixels wide: where the words of the swipe do not fit it, it is the button of a pointer.
    @MainActor static func kind(_ kind: InputKind, width: Double, stage: Stage) -> InputKind {
        guard kind == .touch else { return kind }
        let words = Double(DelosFonts.width(L("overview_swipe_up_game_info"), DelosFonts.figtreeFont(stage.tpx(20), weight: 600))) / stage.scale
        // The glyph, the chip's own padding and its distance from the cover's sides
        return words + 60 + 32 + 2 * 22 > width ? .pointer : .touch
    }
}

/// The badges of a game's info row: its facts, and its genres and themes.
struct GameBadges {
    let running: String?
    let hdr: NativeHDR?
    let completion: CompletionLength?
    let virtualDisplay: Bool
    let genres: [GameGenre]
    let themes: [GameGenre]
    let gameColors: GameColors?

    var hasFacts: Bool { running != nil || hdr != nil || completion != nil || virtualDisplay }
    var hasTags: Bool { !genres.isEmpty || !themes.isEmpty }

    @MainActor @ViewBuilder var facts: some View {
        if let running { InfoChip(icon: Symbols.running, label: L("home_chip_running_on", running)) }
        switch hdr {
        case .hdr: NativeHDRChip()
        case .sdr: InfoChip(icon: Symbols.sdr, label: "SDR")
        case .unknown: InfoChip(icon: Symbols.hdrUnknown, label: L("metadata_hdr_unverified"))
        case nil: EmptyView()
        }
        if let completion {
            InfoChip(icon: Symbols.completionTime, label: L("home_chip_hltb", TagLook.completionText(completion)))
        }
        if virtualDisplay { InfoChip(icon: Symbols.screenShare, label: L("home_chip_virtual_display")) }
    }

    @MainActor @ViewBuilder var tags: some View {
        if !genres.isEmpty { GenrePill(genres: genres, gameColors: gameColors) }
        if !themes.isEmpty { ThemePill(themes: themes, gameColors: gameColors) }
    }
}

// MARK: The block above the covers

/// The focused game above the covers on iPhone Duo (``HomeDuoLayout``): its logo or name, the streaming time, the badges, the description, the
/// ratings and, on the upright display, facts and a picture. The next game fades through as a whole, so each may stand differently.
struct HomeDuoInfo: View {
    let hostID: String
    let app: HostApp
    let playtime: Playtime
    let badges: GameBadges
    let metrics: HomeMetrics
    let layout: HomeDuoLayout
    let focus: FocusModel
    let titleAway: Bool
    var travel = 0
    var passing = false
    @Environment(GameMetadataModel.self) private var metadata
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.delosColors) private var colors

    var body: some View {
        let key = GameArt.key(hostID, app.id)
        let parts = HomeDuoParts.of(app, metadata, badges: badges.hasFacts || badges.hasTags)
        let details = metadata.details(for: app)
        let content = details.map { OverviewContent(details: $0, library: [], region: Locale.current.region?.identifier) }
        let block = layout.block(parts, extras: layout.shape == .tall ? HomeDuoExtras.height(content, undescribed: content == nil && !HomeDuoParts.pending(app, metadata),
                                                                                                                width: layout.width, stage: stage) : 0)
        let width = layout.shape == .clamshell ? HomeDuoLayout.titleBeside : layout.width
        // Above the fold the time and the badges follow the name's own width, as in Home's B+
        let row = layout.shape == .clamshell ? AnyLayout(HStackLayout(alignment: .top, spacing: stage.px(HomeLayout.besideGap))) : AnyLayout(ZStackLayout(alignment: .topLeading))
        row {
            ZStack(alignment: .topLeading) {
                GameTitle(hostID: hostID, app: app, metrics: metrics, width: width, box: block.titleBox, travel: travel)
                    .padding(.top, stage.px(block.title - layout.top))
                    .opacity(passing ? 0 : 1)
                    .id(key)
                    .transition(.titleLeave(travel: travel, distance: stage.px(Motion.infoSlide)))
            }
            .animation(InfoFade.animation, value: key)
            .animation(reduced ? nil : geometrySpring, value: block.titleBox)
            .modifier(TitleCrossfade(shown: titleAway, here: false))
            .frame(minWidth: stage.px(min(HeldInfo.titleWidth, width)), alignment: .leading)
            .heldBlocks(passing, HeldInfo.title.map { HeldBar(x: $0.x, y: block.title - layout.top + block.titleBox / 2, width: $0.width, height: $0.height, radius: $0.radius) },
                        anchor: .top)
            FadeThrough(identity: key, revision: Revision(parts: parts, details: details != nil), travel: travel, away: passing) {
                rest(block, content: content)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .heldBlocks(passing, layout.shape == .clamshell ? layout.bars(block).map { HeldBar(x: $0.x - HomeDuoLayout.titleBeside - HomeLayout.besideGap, y: $0.y, width: $0.width, height: $0.height, radius: $0.radius) } : layout.bars(block), anchor: .top)
            .staggerEntrance(index: 0)
        }
        .animation(reduced || layout.shape != .clamshell ? nil : geometrySpring, value: key)
        .frame(width: stage.px(layout.width), height: stage.px(layout.bottom - layout.top), alignment: .topLeading)
    }

    private struct Revision: Hashable {
        let parts: HomeDuoParts
        let details: Bool
    }

    private func rest(_ block: HomeDuoLayout.Block, content: OverviewContent?) -> some View {
        let text = HomeDuoText.about(app, metadata)
        return ZStack(alignment: .topLeading) {
            switch layout.shape {
            case .column:
                InfoRow(playtime: playtime, height: StatLines.row, hasFacts: false, hasTags: false, above: true) { EmptyView() } tags: { EmptyView() }
                    .modifier(Place(y: block.stats - layout.top))
                if badges.hasFacts || badges.hasTags {
                    BadgeStrip(hasFacts: badges.hasFacts, hasTags: badges.hasTags, facts: { badges.facts }, tags: { badges.tags })
                        .frame(height: stage.px(HomeDuoLayout.pills))
                        .modifier(Place(y: block.pills - layout.top))
                }
            case .tall, .clamshell:
                InfoRow(playtime: playtime, height: layout.shape == .tall ? StatLines.row : HomeCompact.infoHeight(above: true),
                        hasFacts: badges.hasFacts, hasTags: badges.hasTags, above: layout.shape == .clamshell) { badges.facts } tags: { badges.tags }
                    .modifier(Place(y: block.stats - layout.top))
            }
            if let y = block.about, let text {
                Text(text)
                    .font(DelosFonts.figtree(stage.tpx(HomeDuoLayout.aboutSize)))
                    .lineSpacing(stage.px(HomeDuoLayout.aboutLine) - stage.tpx(HomeDuoLayout.aboutSize) * FactTile.line)
                    .lineLimit(HomeDuoLayout.aboutLines)
                    .foregroundStyle(colors.text.color)
                    .textShadow(color: .black.opacity(0.55), radius: stage.px(4), y: stage.px(2), themed: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(Place(y: y - layout.top))
            }
            if let y = block.ratings, let content {
                HomeDuoRatings(content: content, ring: layout.shape == .column ? HomeDuoLayout.ringColumn : HomeDuoLayout.ringTall,
                               descriptors: layout.shape == .tall)
                    .frame(width: stage.px(layout.width), alignment: .leading)
                    .modifier(Place(y: y - layout.top))
            }
            if let y = block.extras {
                HomeDuoExtras(hostID: hostID, app: app, playtime: playtime, content: content, width: layout.width, focus: focus)
                    .modifier(Place(y: y - layout.top))
            }
        }
    }

    private struct Place: ViewModifier {
        let y: Double
        @Environment(\.stage) private var stage

        func body(content: Content) -> some View { content.padding(.top, stage.px(y)) }
    }
}

/// The ratings in one line on iPhone Duo: the critics' and the players' rings with their names and how many rated, and the age rating's badge. A
/// ring nobody rated yet is left out. Where the counts' words do not fit the numbers stand alone.
struct HomeDuoRatings: View {
    let content: OverviewContent
    let ring: Double
    /// The age rating with its organization and descriptors.
    var descriptors = false
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @State private var active = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(words: true)
            row(words: false)
        }
        .onAppear { active = true }
    }

    private func row(words: Bool) -> some View {
        HStack(spacing: stage.px(descriptors ? OverviewRatingsFit.gap : 26)) {
            if content.critics.value != nil {
                rating(content.critics, L("overview_critics"), colors.accent, words ? OverviewHeaderMeasure.criticsSub(content) : content.critics.count.formatted(), 0)
            }
            if content.players.value != nil {
                rating(content.players, L("overview_players"), colors.accent2, words ? OverviewHeaderMeasure.playersSub(content) : content.players.count.formatted(),
                       OverviewMotion.ratingStagger)
            }
            if let age = content.ageRatings.first {
                Group {
                    if descriptors { AgeBadge(rating: age) } else { HomeDuoAge(rating: age) }
                }
                .modifier(ChipPop(active: active, delay: OverviewMotion.ratingStagger * 2))
            }
        }
        .frame(height: stage.px(ring))
    }

    private func rating(_ rating: OverviewContent.Rating, _ label: String, _ color: RGBA, _ sub: String, _ delay: Double) -> some View {
        HStack(spacing: stage.px(ring > 90 ? 18 : 14)) {
            RatingRing(value: rating.value, size: ring, color: color, active: active, delay: delay)
            VStack(alignment: .leading, spacing: stage.px(2)) {
                Text(label).font(DelosFonts.figtree(stage.tpx(23), .bold)).foregroundStyle(colors.text.color)
                Text(sub).font(DelosFonts.figtree(stage.tpx(20))).foregroundStyle(colors.text2.color)
            }
            .lineLimit(1)
            .textShadow(color: .black.opacity(0.55), radius: stage.px(4), y: stage.px(2), themed: true)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// An age rating's badge alone, in ``AgeBadge``'s look, whose texts need the room of a line.
struct HomeDuoAge: View {
    let rating: GameDetails.AgeRating
    @Environment(\.stage) private var stage

    private var fill: Color {
        guard rating.organization == "PEGI" else { return .white }
        return switch rating.rating {
        case "3", "7": Color(.sRGB, red: 0x74 / 255, green: 0xB7 / 255, blue: 0x2E / 255)
        case "12", "16": Color(.sRGB, red: 0xF3 / 255, green: 0x92 / 255, blue: 0)
        default: Color(.sRGB, red: 0xE0 / 255, green: 0x32 / 255, blue: 0x2B / 255)
        }
    }

    var body: some View {
        let pegi = rating.organization == "PEGI"
        Text(rating.rating)
            .font(DelosFonts.unbounded(stage.tpx(24), .bold))
            .foregroundStyle(pegi ? .white : Color(white: 0.07))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, stage.px(10))
            .frame(minWidth: stage.px(62), minHeight: stage.px(62))
            .background(RoundedRectangle(cornerRadius: stage.px(pegi ? 14 : 8)).fill(fill))
            .accessibilityLabel("\(rating.organization) \(rating.rating)")
    }
}

// MARK: What Home tells its left half

/// What Home shows, for its panel on the left half (``HomeDuoSide``), which stands apart from it in the window, and the pictures the panel opens
/// over the whole of it. Written on iPhone Duo alone.
@MainActor @Observable
final class HomeDuoLink {
    static let shared = HomeDuoLink()

    /// The game of the block above the covers, as it changes there (``HomeFollow``).
    struct Game: Equatable {
        let hostID: String
        let app: HostApp
        var travel = 0
        var passing = false

        var key: String { GameArt.key(hostID, app.id) }
        var cover: AnyHashable { AnyHashable(GameLibrary.id(app)) }
    }

    /// The library that wrote ``game``: one that leaves clears its own alone, not what another wrote meanwhile.
    @ObservationIgnored private weak var owner: AnyObject?

    func show(_ game: Game, from library: AnyObject) {
        owner = library
        self.game = game
    }

    func leave(_ library: AnyObject) {
        guard owner === library else { return }
        game = nil
    }

    /// Nil: the library shows no games (it loads, is empty, the PC is offline or the filter lets none through).
    private(set) var game: Game?
    /// The row's first cover, from which Left leads to the panel.
    var first: AnyHashable?
    /// The open Game info, which has a panel of its own.
    var overview: OverviewSession?
    /// The viewer of a picture opened here: a session without a page.
    private(set) var pictures: OverviewSession?
    /// The library's filter is open: the panel blurs with the library.
    var sheetOpen = false
    /// Where each picture shows, global points: the viewer's picture flies from there and back.
    @ObservationIgnored private var frames: [String: CGRect] = [:]

    func place(_ id: String, _ frame: CGRect) {
        frames[id] = frame
        pictures?.thumbFrames[id] = frame
    }

    func open(_ index: Int, of media: [OverviewContent.Media], hostID: String, app: HostApp) {
        guard pictures == nil, media.indices.contains(index) else { return }
        let session = OverviewSession(hostID: hostID, app: app, coverID: AnyHashable(GameLibrary.id(app)), source: .zero, details: nil)
        session.viewerMedia = media
        session.thumbFrames = frames
        session.viewer = index
        pictures = session
    }

    func closed() { pictures = nil }
}

// MARK: Pictures

/// A trailer or a screenshot of the focused game: A or a tap opens Game info's viewer.
struct HomeDuoPicture: View {
    let hostID: String
    let app: HostApp
    let media: [OverviewContent.Media]
    let index: Int
    /// Stage pixels.
    let size: CGSize
    let focus: FocusModel
    /// Right and Down lead back to the game's cover where nothing else is that way.
    var moves: [FocusDirection: AnyHashable] = [:]
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    static func id(_ index: Int) -> String { "duo-media-\(index)" }
    nonisolated static func holds(_ id: String?) -> Bool { id?.hasPrefix("duo-media-") ?? false }

    /// The pictures leave with the pose: one that has the focus gives it back to its game's cover, before the nearest cover takes it.
    static func handBack(_ focus: FocusModel, to app: HostApp) {
        if holds(focus.focused as? String) { focus.focus(GameLibrary.id(app)) }
    }

    /// The viewer's name of [item].
    private func name(_ item: OverviewContent.Media) -> String {
        switch item.kind {
        case .video: item.name ?? L("overview_video")
        case .screenshot: L("overview_screenshot", (media.filter { $0.kind == .screenshot }.firstIndex(of: item) ?? 0) + 1)
        }
    }

    static let look = FocusLook(scale: 1.03, outset: 4, band: 4)

    var body: some View {
        let item = media[index]
        FocusItem(id: Self.id(index), model: focus, moves: moves, clickCue: .open) {
            HomeDuoLink.shared.open(index, of: media, hostID: hostID, app: app)
        } content: { focused in
            MediaThumb(item: item, tall: true, focused: focused, reduced: reduced, size: size)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { HomeDuoLink.shared.place(item.id, $0) }
                .focusLook(focused, scale: Self.look.scale, ring: Self.look.band, glowBlur: 60, glowY: 20, corner: 22, sweep: true, glowSpread: -14, gap: Self.look.outset)
        }
        .accessibilityLabel(L("home_meta_join", name(item), L("shell_progress_count", index + 1, media.count)))
    }
}

/// How the panel's pictures stand, stage pixels: a large one and two beside it, two side by side, or one as wide as the panel; every one 16:9, but a
/// lone one that is only as high as the large one with two beside it (``strip``).
enum HomeDuoGallery: Equatable {
    case none, strip, hero, pair, mosaic, heroAndRow

    static let gap = 20.0

    /// The frames in a gallery [width] wide; one [taller] than its pictures' own shape crops them at the sides.
    func frames(_ width: Double, taller: Double = 0) -> [CGRect] {
        let g = Self.gap
        guard taller == 0 else {
            return frames(width).enumerated().map { index, frame in
                var frame = frame
                switch (self, index) {
                case (.mosaic, 1...): frame.size.height += taller / 2; frame.origin.y += index == 2 ? taller / 2 : 0
                case (.heroAndRow, 1...): frame.origin.y += taller
                default: frame.size.height += taller
                }
                return frame
            }
        }
        func box(_ x: Double, _ y: Double, _ w: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: w * 9 / 16) }
        switch self {
        case .none: return []
        case .strip: return [CGRect(x: 0, y: 0, width: width, height: HomeDuoGallery.mosaic.height(width))]
        case .hero: return [box(0, 0, width)]
        case .pair:
            let w = (width - g) / 2
            return [box(0, 0, w), box(w + g, 0, w)]
        case .mosaic:
            // The two on the right with the gap between them are as high as the large one
            let small = (width - g - g * 16 / 9) / 3, large = width - g - small
            return [box(0, 0, large), box(large + g, 0, small), box(large + g, small * 9 / 16 + g, small)]
        case .heroAndRow:
            let w = (width - 2 * g) / 3, y = width * 9 / 16 + g
            return [box(0, 0, width)] + (0..<3).map { box(Double($0) * (w + g), y, w) }
        }
    }

    func height(_ width: Double) -> Double { frames(width).map { Double($0.maxY) }.max() ?? 0 }

    /// The largest one for [count] pictures that is at most [room] high; ``none`` where not even the lowest fits.
    static func of(count: Int, width: Double, room: Double) -> HomeDuoGallery {
        let choices: [HomeDuoGallery] = switch count {
        case 0: []
        case 1: [.hero, .strip]
        case 2: [.hero, .pair]
        case 3: [.hero, .mosaic]
        default: [.heroAndRow, .hero, .mosaic]
        }
        return choices.first { $0.height(width) <= room } ?? .none
    }
}

/// ``HomeDuoGallery`` with its pictures.
struct HomeDuoGalleryView: View {
    let hostID: String
    let app: HostApp
    let media: [OverviewContent.Media]
    let gallery: HomeDuoGallery
    let width: Double
    var taller = 0.0
    let focus: FocusModel
    @Environment(\.stage) private var stage

    var body: some View {
        let cover = AnyHashable(GameLibrary.id(app)), frames = gallery.frames(width, taller: taller), height = gallery.height(width) + taller
        ZStack(alignment: .topLeading) {
            ForEach(Array(frames.enumerated()), id: \.offset) { index, frame in
                HomeDuoPicture(hostID: hostID, app: app, media: media, index: index, size: frame.size, focus: focus,
                               moves: moves(frame, cover: cover, height: height))
                    .offset(x: stage.px(frame.minX), y: stage.px(frame.minY))
            }
        }
        .frame(width: stage.px(width), height: stage.px(height), alignment: .topLeading)
    }

    private func moves(_ frame: CGRect, cover: AnyHashable, height: Double) -> [FocusDirection: AnyHashable] {
        var moves: [FocusDirection: AnyHashable] = [:]
        if frame.maxX > width - 1 { moves[.right] = cover }
        if frame.maxY > height - 1 { moves[.down] = cover }
        return moves
    }
}

/// ``FactsCard``'s size, stage pixels, before it is laid out.
@MainActor
enum HomeDuoFacts {
    /// The narrowest card with two tiles in a row that breaks no label of [facts].
    static func least(_ facts: some Collection<OverviewContent.Fact>, stage: Stage) -> Double {
        let size = stage.tpx(FactTile.label), font = DelosFonts.figtreeFont(size, weight: 700)
        let label = facts.map { Double(DelosFonts.width($0.label.uppercased(), font) + size * 0.16 * CGFloat($0.label.count)) / stage.scale }.max() ?? 0
        return 2 * FactTile.cardPad + FactTile.gap + 2 * (2 * FactTile.padH + FactTile.disc + FactTile.iconGap + label.rounded(.up) + 2)
    }

    /// With [rows] rows of [facts] in a card [width] wide: a value too long for its tile takes another line.
    static func height(_ facts: [OverviewContent.Fact], rows: Int, width: Double, stage: Stage) -> Double {
        let font = DelosFonts.figtreeFont(stage.tpx(FactTile.value), weight: 500)
        let one = Double(DelosFonts.height("A", font, width: .greatestFiniteMagnitude))
        let line = stage.textStagePx(FactTile.value) * FactTile.line, label = stage.textStagePx(FactTile.label) * FactTile.line
        let tiles = (0..<min(rows, FactTile.rows(facts.count))).map { row -> Double in
            let pair = facts[(row * 2)..<min(row * 2 + 2, facts.count)]
            let tile = (width - 2 * FactTile.cardPad - (pair.count == 2 ? FactTile.gap : 0)) / Double(pair.count)
            let text = tile - 2 * FactTile.padH - FactTile.disc - FactTile.iconGap
            let value = pair.map { fact in
                let value = fact.note.map { L("home_meta_join", fact.value, $0) } ?? fact.value
                return (Double(DelosFonts.height(value, font, width: stage.px(text))) / one).rounded() * line
            }.max() ?? line
            return max(FactTile.disc, label + FactTile.valueTop + value) + 2 * FactTile.padV
        }
        return 2 * FactTile.cardPad + tiles.reduce(0, +) + Double(max(tiles.count - 1, 0)) * FactTile.gap
    }
}

/// The upright display's row under the ratings: the facts and a picture as high as they are; without facts two pictures; for an app nobody
/// describes what DELOS knows itself.
struct HomeDuoExtras: View {
    let hostID: String
    let app: HostApp
    let playtime: Playtime
    let content: OverviewContent?
    let width: Double
    let focus: FocusModel
    @Environment(GameMetadataModel.self) private var metadata
    @Environment(\.stage) private var stage

    private static let gap = 24.0, pictureMost = 430.0, cards = 388.0

    /// Its height for a game with [content], stage pixels. [undescribed]: nobody describes it, so its art stands beside the two cards; a
    /// described game without facts and pictures has the cards alone, its description and ratings need the room.
    static func height(_ content: OverviewContent?, undescribed: Bool, width: Double, stage: Stage) -> Double {
        if undescribed { return 2 * HomeDuoPanelLayout.cards + gap }
        guard let content else { return HomeDuoLayout.extras }
        if content.facts.isEmpty { return content.media.isEmpty ? HomeDuoPanelLayout.cards : HomeDuoLayout.extras }
        return min(HomeDuoFacts.height(content.facts, rows: 2, width: facts(content, width, stage), stage: stage), HomeDuoLayout.extrasMost)
    }

    /// The facts' width: the picture beside them is narrower where a language's labels need the room.
    private static func facts(_ content: OverviewContent, _ width: Double, _ stage: Stage) -> Double {
        guard !content.media.isEmpty else { return width }
        return max(HomeDuoFacts.least(content.facts.prefix(4), stage: stage), width - gap - pictureMost)
    }

    var body: some View {
        let undescribed = content == nil && !HomeDuoParts.pending(app, metadata)
        let height = Self.height(content, undescribed: undescribed, width: width, stage: stage)
        parts(content, undescribed: undescribed, height: height)
            .onDisappear { HomeDuoPicture.handBack(focus, to: app) }
    }

    @ViewBuilder private func parts(_ content: OverviewContent?, undescribed: Bool, height: Double) -> some View {
        let gap = Self.gap
        if let content, !content.facts.isEmpty {
            let facts = Self.facts(content, width, stage)
            HStack(alignment: .top, spacing: stage.px(gap)) {
                FactsCard(content: content, rows: 2)
                    .frame(width: stage.px(facts), height: stage.px(height))
                    .background(OverviewCard())
                if !content.media.isEmpty {
                    HomeDuoPicture(hostID: hostID, app: app, media: content.media, index: 0, size: CGSize(width: width - gap - facts, height: height), focus: focus)
                }
            }
        } else if let content, !content.media.isEmpty {
            // Two pictures, or one across the width
            let count = min(content.media.count, 2), each = (width - gap * Double(count - 1)) / Double(count)
            HStack(spacing: stage.px(gap)) {
                ForEach(0..<count, id: \.self) { index in
                    HomeDuoPicture(hostID: hostID, app: app, media: content.media, index: index, size: CGSize(width: each, height: height), focus: focus)
                }
            }
        } else if content != nil {
            HomeDuoCards(hostID: hostID, app: app, playtime: playtime).frame(width: stage.px(width), height: stage.px(height))
        } else if undescribed {
            HStack(spacing: stage.px(gap)) {
                HomeDuoArt(hostID: hostID, app: app)
                HomeDuoCards(hostID: hostID, app: app, playtime: playtime, stacked: true).frame(width: stage.px(Self.cards))
            }
            .frame(width: stage.px(width), height: stage.px(height))
        }
    }
}

// MARK: The left half

/// What the panel shows of a described game and how high each part is, stage pixels: the pictures at the top, the facts, how long the game is
/// beside its genres and themes, and the story. The pictures are as large as the rest leaves room for.
struct HomeDuoPanelLayout: Equatable {
    /// The panel's content, from the stage's edges.
    static let side = Duo.margin, top = 48.0
    static let gap = 24.0
    static let cards = 184.0, cardPad = 26.0
    static let storySize = 24.0, storyLine = 34.0, storyPad = 28.0, storyHeading = 46.0, storyLeast = 4.0

    var gallery = HomeDuoGallery.none
    /// What the other parts leave over: the pictures are that much higher than their own shape.
    var taller = 0.0
    /// Rows of the facts card, 0 without it.
    var rows = 0
    /// The two cards side by side.
    var cards = 0.0
    var story = 0.0

    /// [facts]: the height of the facts card with so many rows; [factRows]: how many the game has; [storyLines]: how many lines its text has;
    /// [pictures]: how many pictures; [height]: the panel's.
    init(width: Double, height: Double, pictures: Int, factRows: Int, facts: (Int) -> Double, hasCards: Bool, storyLines: Int) {
        // A long story leaves the facts two rows
        rows = min(factRows, storyLines > 0 ? 2 : 3)
        let chrome = 2 * Self.storyPad + Self.storyHeading
        let storyNeed = storyLines > 0 ? chrome + Double(storyLines) * Self.storyLine : 0
        let storyLeast = storyLines > 0 ? chrome + min(Double(storyLines), Self.storyLeast) * Self.storyLine : 0
        cards = hasCards ? Self.cards : 0
        func left(_ gallery: Double) -> Double {
            let parts = [gallery, rows > 0 ? facts(rows) : 0, cards].filter { $0 > 0 }
            // The story's gap too
            return height - parts.reduce(0, +) - Double(parts.count - (storyLines > 0 ? 0 : 1)) * Self.gap
        }
        gallery = .of(count: pictures, width: width, room: left(1) + 1 - storyLeast)
        // Without pictures the game's art has their place, as high as a lone one is at least
        let rest = left(gallery == .none ? HomeDuoGallery.strip.height(width) : gallery.height(width))
        // Whole lines only
        story = storyLines > 0 ? min(storyNeed, chrome + ((rest - chrome) / Self.storyLine).rounded(.down) * Self.storyLine) : 0
        taller = max(rest - story, 0)
    }
}

/// Home on the left half of the opened iPhone Duo: the focused game's trailer and screenshots, its facts, how long it is, its genres and themes
/// and its story; for an app nobody describes (the Desktop, a tool) its art, the streaming time and the PC. It follows the block above the
/// covers with the same fade-through.
struct HomeDuoSide: View {
    let hostID: String
    let focus: FocusModel
    let actions: ShellActions
    @Environment(GameMetadataModel.self) private var metadata
    @Environment(\.stage) private var stage
    private let link = HomeDuoLink.shared

    var body: some View {
        Group {
            if let game = link.game, game.hostID == hostID {
                panel(game).transition(.opacity)
            } else {
                DuoSideRest().transition(.opacity)
            }
        }
        .animation(InfoFade.animation, value: link.game == nil)
        // Game info has a panel of its own (OverviewDuoSide) while it is open
        .opacity(link.overview?.shown == true ? 0 : 1)
        .allowsHitTesting(link.overview == nil)
        .animation(InfoFade.animation, value: link.overview?.shown)
        .modifier(LayerBackdropBlur(active: link.sheetOpen))
        .onChange(of: Exit(first: link.first, open: hasPictures), initial: true) { old, now in
            if let first = old.first { focus.link(first, .left, to: nil) }
            if let first = now.first, now.open { focus.link(first, .left, to: HomeDuoPicture.id(0)) }
        }
        .onDisappear {
            if let first = link.first { focus.link(first, .left, to: nil) }
            // The device closes while a picture has the focus: the game's cover gets it back
            if let app = link.game?.app { HomeDuoPicture.handBack(focus, to: app) }
        }
    }

    /// Left on the row's first cover leads to the pictures while there are any.
    private struct Exit: Equatable {
        let first: AnyHashable?
        let open: Bool
    }

    private var hasPictures: Bool {
        guard let game = link.game, let details = metadata.details(for: game.app) else { return false }
        return !OverviewContent.media(details).isEmpty
    }

    private func panel(_ game: HomeDuoLink.Game) -> some View {
        let width = stage.width - 2 * HomeDuoPanelLayout.side
        let height = stage.height - HomeDuoPanelLayout.top - stage.safe.bottom
        let details = metadata.details(for: game.app), pending = HomeDuoParts.pending(game.app, metadata)
        return FadeThrough(identity: game.key, revision: [details != nil, pending], travel: game.travel, away: game.passing) {
            Group {
                if let details {
                    HomeDuoGamePanel(hostID: hostID, app: game.app, content: OverviewContent(details: details, library: [], region: Locale.current.region?.identifier),
                                     playtime: actions.playtime(hostID: hostID, appID: game.app.id), width: width, height: height, focus: focus)
                } else if !pending {
                    VStack(spacing: stage.px(HomeDuoPanelLayout.gap)) {
                        HomeDuoArt(hostID: hostID, app: game.app)
                        HomeDuoCards(hostID: hostID, app: game.app, playtime: actions.playtime(hostID: hostID, appID: game.app.id))
                            .frame(height: stage.px(HomeDuoPanelLayout.cards))
                    }
                }
            }
            .frame(width: stage.px(width), height: stage.px(height), alignment: .top)
        }
        .frame(width: stage.px(width), height: stage.px(height), alignment: .top)
        .heldBlocks(game.passing || pending, Self.bars(width: width, height: height), anchor: .top)
        .padding(.top, stage.px(HomeDuoPanelLayout.top))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// The quiet bars of the pictures and the cards.
    static func bars(width: Double, height: Double) -> [HeldBar] {
        let pictures = HomeDuoGallery.mosaic, gap = HomeDuoPanelLayout.gap
        var bars = pictures.frames(width).map { HeldBar(x: $0.minX, y: $0.midY, width: $0.width, height: $0.height, radius: 22) }
        let facts = pictures.height(width) + gap, half = (width - gap) / 2
        let cards = facts + HomeDuoLayout.extras + gap, story = cards + HomeDuoPanelLayout.cards + gap
        bars.append(HeldBar(x: 0, y: facts + HomeDuoLayout.extras / 2, width: width, height: HomeDuoLayout.extras, radius: 34))
        for x in [0, half + gap] { bars.append(HeldBar(x: x, y: cards + HomeDuoPanelLayout.cards / 2, width: half, height: HomeDuoPanelLayout.cards, radius: 34)) }
        bars.append(HeldBar(x: 0, y: (story + height) / 2, width: width, height: height - story, radius: 34))
        return bars
    }
}

/// The panel of a described game (``HomeDuoPanelLayout``).
private struct HomeDuoGamePanel: View {
    let hostID: String
    let app: HostApp
    let content: OverviewContent
    let playtime: Playtime
    let width: Double
    let height: Double
    let focus: FocusModel
    @Environment(GameMetadataModel.self) private var metadata
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @State private var active = false

    var body: some View {
        let data = metadata.data(for: app)
        let story = story, completion = data?.completionSeconds
        let genres = data?.candidate?.genres.filter { !$0.name.isEmpty } ?? [], themes = data?.candidate?.themes.filter { !$0.name.isEmpty } ?? []
        let tags = genres.map { Tag(icon: TagLook.genreIcon($0.id), label: TagLook.genreName($0), genre: true) }
            + themes.map { Tag(icon: TagLook.themeIcon($0.id), label: TagLook.themeName($0), genre: false) }
            + content.details.modes.map { Tag(icon: $0.lowercased().hasPrefix("single") ? Symbols.modeSingle : Symbols.modeMulti, label: OverviewContent.modeName($0), genre: false) }
            + content.details.perspectives.map { Tag(icon: Symbols.perspective, label: $0, genre: false) }
        let layout = HomeDuoPanelLayout(width: width, height: height, pictures: content.media.count, factRows: FactTile.rows(content.facts.count),
                                        facts: { HomeDuoFacts.height(content.facts, rows: $0, width: width, stage: stage) }, hasCards: completion != nil || !tags.isEmpty, storyLines: story.map(lines) ?? 0)
        VStack(spacing: stage.px(HomeDuoPanelLayout.gap)) {
            if layout.gallery != .none {
                HomeDuoGalleryView(hostID: hostID, app: app, media: content.media, gallery: layout.gallery, width: width, taller: layout.taller, focus: focus)
            } else {
                HomeDuoArt(hostID: hostID, app: app)
            }
            if layout.rows > 0 {
                FactsCard(content: content, rows: layout.rows).frame(maxWidth: .infinity, alignment: .leading).background(OverviewCard())
            }
            if layout.cards > 0 {
                HStack(spacing: stage.px(HomeDuoPanelLayout.gap)) {
                    if let completion { length(completion).frame(width: tags.isEmpty ? nil : stage.px(Self.lengthWidth)) }
                    if !tags.isEmpty { tagCard(tags, width: completion == nil ? width : width - HomeDuoPanelLayout.gap - Self.lengthWidth) }
                }
                .frame(height: stage.px(layout.cards))
            }
            if layout.story > 0, let story {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: stage.px(14)) {
                        SymbolView(symbol: Symbols.overviewAbout, size: 28, color: colors.accent2Text)
                        Text(L("overview_section_about")).font(DelosFonts.unbounded(stage.tpx(26), .semibold)).foregroundStyle(colors.text.color).lineLimit(1)
                    }
                    .frame(height: stage.px(HomeDuoPanelLayout.storyHeading), alignment: .top)
                    Text(story)
                        .font(DelosFonts.figtree(stage.tpx(HomeDuoPanelLayout.storySize)))
                        .lineSpacing(stage.px(HomeDuoPanelLayout.storyLine) - stage.tpx(HomeDuoPanelLayout.storySize) * FactTile.line)
                        .foregroundStyle(colors.text2.color)
                        .lineLimit(Int(((layout.story - 2 * HomeDuoPanelLayout.storyPad - HomeDuoPanelLayout.storyHeading) / HomeDuoPanelLayout.storyLine).rounded()))
                }
                .padding(.horizontal, stage.px(HomeDuoPanelLayout.cardPad))
                .padding(.top, stage.px(HomeDuoPanelLayout.storyPad))
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(height: stage.px(layout.story), alignment: .top)
                .background(OverviewCard())
            }
        }
        .onAppear { active = true }
    }

    /// What the block above the covers does not show: the story, else the whole description where it is cut there.
    private var story: String? {
        if let story = content.details.storyline, !story.isEmpty { return story }
        guard let summary = content.details.summary else { return nil }
        let shown = DelosFonts.height(summary, DelosFonts.figtreeFont(stage.tpx(HomeDuoLayout.aboutSize)), width: stage.px(Self.mainWidth))
        return shown > stage.tpx(HomeDuoLayout.aboutSize) * FactTile.line * (Double(HomeDuoLayout.aboutLines) + 0.5) ? summary : nil
    }

    /// How long the game is, beside its genres and themes, which need more room.
    private static let lengthWidth = 304.0

    /// The width of the text on the other half.
    private static let mainWidth = Duo.mainSize.width * Duo.pixelsPerPoint - Duo.railWidth - 2 * Duo.margin

    private func lines(_ text: String) -> Int {
        let size = stage.tpx(HomeDuoPanelLayout.storySize)
        let height = DelosFonts.height(text, DelosFonts.figtreeFont(size), width: stage.px(width - 2 * HomeDuoPanelLayout.cardPad))
        return max(Int((height / (size * 1.2)).rounded()), 1)
    }

    private func length(_ seconds: Int64) -> some View {
        let texts = PlaytimeTexts(playtime)
        let share = OverviewContent.completionShare(streamedSeconds: playtime.totalSeconds, completionSeconds: seconds)
        return HomeDuoCard(eyebrow: "HowLongToBeat") {
            Text(TagLook.completionText(CompletionLength(seconds: seconds)))
                .font(DelosFonts.unbounded(stage.tpx(36), .bold)).foregroundStyle(colors.text.color).lineLimit(1)
            if let share {
                FillBar(value: share, active: active)
                    .padding(.top, stage.px(14))
                Text(L("home_meta_join", "\(texts.full.number) \(texts.full.unit)", (Double(share) / 100).formatted(.percent.precision(.fractionLength(0)))))
                    .font(DelosFonts.figtree(stage.tpx(20))).foregroundStyle(colors.text2.color).lineLimit(1)
                    .padding(.top, stage.px(12))
            }
        }
    }

    private struct Tag { let icon: String, label: String, genre: Bool }

    private func tagCard(_ tags: [Tag], width: Double) -> some View {
        let font = DelosFonts.figtreeFont(stage.tpx(20)), gap = OverviewSpacing.tagGap
        let widths = tags.map { Double(DelosFonts.width($0.label, font)) / stage.scale + 23 + 8 + 2 * 16 + 2 }
        let count = HomeDuoCard<EmptyView>.fit(widths, width: width - 2 * HomeDuoCard<EmptyView>.pad, rows: 2, gap: gap)
        return HomeDuoCard(eyebrow: L("home_meta_join", L("overview_detail_genres"), L("overview_detail_themes"))) {
            WrapLayout(spacing: stage.px(gap)) {
                ForEach(0..<count, id: \.self) { OverviewTag(icon: tags[$0].icon, label: tags[$0].label, genre: tags[$0].genre, onCard: true) }
            }
            .padding(.top, stage.px(6))
        }
    }
}

/// A small glass card of the panel: a label in small capitals over its content.
struct HomeDuoCard<Content: View>: View {
    let eyebrow: String
    /// A green dot before the label.
    var dot: Bool?
    @ViewBuilder let content: () -> Content
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    static var pad: Double { HomeDuoPanelLayout.cardPad }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: stage.px(10)) {
                if let dot { StatusDot(on: dot) }
                Text(eyebrow.uppercased()).font(DelosFonts.figtree(stage.tpx(15), .bold)).tracking(stage.tpx(15) * 0.1)
                    .foregroundStyle(colors.text3.color).lineLimit(1)
            }
            .padding(.bottom, stage.px(10))
            content()
        }
        .padding(.horizontal, stage.px(Self.pad))
        // The capitals of two cards side by side stand on one line
        .padding(.top, stage.px(Self.pad))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(OverviewCard())
        .accessibilityElement(children: .combine)
    }

    /// How many items of [widths] fill at most [rows] rows of a ``WrapLayout`` [width] wide.
    static func fit(_ widths: [Double], width: Double, rows: Int, gap: Double) -> Int {
        var row = 1, x = 0.0
        for (index, item) in widths.enumerated() {
            if x > 0, x + item > width { row += 1; x = 0 }
            if row > rows { return index }
            x += item + gap
        }
        return widths.count
    }
}

/// What DELOS knows of an app nobody describes: how long it was streamed, and the PC it is on.
struct HomeDuoCards: View {
    let hostID: String
    let app: HostApp
    let playtime: Playtime
    /// One above the other, else side by side.
    var stacked = false
    @Environment(HostStore.self) private var hosts
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        let texts = PlaytimeTexts(playtime), host = hosts.host(hostID)
        let gap = stage.px(HomeDuoPanelLayout.gap)
        let row = stacked ? AnyLayout(VStackLayout(spacing: gap)) : AnyLayout(HStackLayout(spacing: gap))
        row {
            HomeDuoCard(eyebrow: L("playtime_eyebrow_time")) {
                HStack(alignment: .firstTextBaseline, spacing: stage.px(10)) {
                    Text(texts.full.number).font(DelosFonts.unbounded(stage.tpx(50), .bold)).foregroundStyle(colors.text.color)
                    Text(texts.full.unit).font(DelosFonts.figtree(stage.tpx(25), .semibold)).foregroundStyle(colors.text2.color)
                }
                .lineLimit(1)
                note(L("overview_streaming_note"))
            }
            if let host {
                HomeDuoCard(eyebrow: L(host.reachability == .online ? "devices_status_online" : "devices_status_offline"), dot: host.reachability == .online) {
                    Text(host.name).font(DelosFonts.unbounded(stage.tpx(32), .bold)).foregroundStyle(colors.text.color).lineLimit(1)
                        .frame(height: stage.px(62))
                    note(host.runningAppID == app.id ? L("overview_running_on", host.name)
                         : host.virtualDisplay?.capable == true ? L("home_chip_virtual_display") : " ")
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(DelosFonts.figtree(stage.tpx(20))).foregroundStyle(colors.text2.color).lineLimit(1).padding(.top, stage.px(8))
    }
}

/// The large picture of an app without pictures of its own, as large as its place: DELOS's own art for its entries; a game's cover whole, over the
/// same cover blurred; the placeholder art without one.
struct HomeDuoArt: View {
    let hostID: String
    let app: HostApp
    @Environment(HomeArt.self) private var art
    @Environment(HostStore.self) private var hosts
    @Environment(\.stage) private var stage
    @State private var image: CGImage?

    private var builtIn: Bool { BundledArtwork.kind(app) != nil }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(34), style: .continuous)
        let shown = image ?? (builtIn ? art.cachedImage(hostID: hostID, app: app, kind: .hero) : art.cachedCard(hostID: hostID, app: app, wide: false))
        GeometryReader { proxy in
            ZStack {
                if let shown, builtIn {
                    // Its subject is at the picture's right
                    Image(decorative: shown, scale: 1).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .trailing)
                } else if let shown {
                    Image(decorative: shown, scale: 1).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .softBlur(radius: stage.px(48), opaque: true)
                        .overlay(Color.black.opacity(0.35))
                    let poster = min(proxy.size.height - stage.px(96), (proxy.size.width - stage.px(96)) * 1.5)
                    let card = RoundedRectangle(cornerRadius: stage.px(26), style: .continuous)
                    Image(decorative: shown, scale: 1).resizable().scaledToFill()
                        .frame(width: poster * 2 / 3, height: poster)
                        .clipShape(card)
                        .overlay(card.strokeBorder(Color.white.opacity(0.14), lineWidth: stage.px(1)))
                        .softShadow(color: .black.opacity(0.6), radius: stage.px(40), y: stage.px(24))
                } else {
                    let look = GameArt(hostID: hostID, app: app)
                    PlaceholderArt(hue: look.hue, hue2: look.hue2, icon: look.icon, glyphSize: 520, glyphRight: -40, glyphTop: 0.2,
                                   title: "", titleSize: 44, titleInset: 40, titleBottom: 40, titleFit: false)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.1), lineWidth: stage.px(1)))
        .animation(Motion.fastOutSlowIn(400), value: shown.map(ObjectIdentifier.init))
        .task(id: "\(GameArt.key(hostID, app.id))#\(art.artwork.revision(hostID: hostID, appID: app.id))") {
            var loaded = builtIn || art.artwork.enabled ? await art.image(hostID: hostID, app: app, kind: builtIn ? .hero : .cover) : nil
            if loaded == nil, !builtIn { loaded = await art.boxArt(hostID: hostID, appID: app.id, hosts: hosts) }
            guard !Task.isCancelled else { return }
            image = loaded
        }
        .accessibilityHidden(true)
    }
}

// MARK: Over the whole window

/// The viewer has the whole window of iPhone Duo, not the part its screen stands in: its frame there, from the part's top trailing corner.
/// No change on any other device.
struct DuoWholeWindow: ViewModifier {
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        content
            .environment(\.stage, duo.map { $0.stage(in: $0.window) } ?? stage)
            .frame(width: duo?.window.width, height: duo?.window.height)
            .frame(width: duo?.main.width, height: duo?.main.height, alignment: .topTrailing)
    }
}

extension View {
    /// Centred content of iPhone Duo's main area stands beside the rail, not under it. No change on any other device.
    func duoClearOfRail() -> some View { modifier(DuoClearOfRail()) }
}

private struct DuoClearOfRail: ViewModifier {
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View { content.padding(.trailing, stage.duo == nil ? 0 : stage.px(stage.safe.trailing)) }
}

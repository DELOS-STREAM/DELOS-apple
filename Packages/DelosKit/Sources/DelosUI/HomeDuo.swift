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

/// Where Home's parts stand on iPhone Duo (docs/ARCHITECTURE.md, "iPhone Duo"), stage pixels: one column beside the rail (closed, and while the
/// device opens); unfolded a dashboard, the words left of the fold, the boxes right of it and one row of covers under both; upright the words
/// above the fold and the covers under it, flat and bent alike, so bending moves nothing. Every cover has its own ratio in every pose
/// (``CoverGeometry``): where the wide first one does not fit at the row's height, the whole row is lower. The row stands still for the whole
/// library; what one game lacks goes to its title (``block(_:aboutLines:)``), so nothing but the text changes while browsing.
struct HomeDuoLayout: Equatable {
    enum Shape: Equatable { case column, open, tall }

    let shape: Shape
    /// The boxes right of the fold: from here to the content's end; nil without them.
    let boxes: (x: Double, width: Double)?
    /// The content's sides, the words' width, and the band above the covers from ``top`` to ``bottom``.
    let side: Double, width: Double, top: Double, bottom: Double
    let coverTop: Double
    let covers: CoverGeometry
    /// The row's edge fades: whole again before the focused cover's ring, and solid until the next cover shows.
    let fadeStart: Double, fadeEnd: Double
    /// Nothing of the row shows this near the leading edge: beside the rail that is the fold's place when open, and what of the cover before
    /// the focused one is left there would be a streak.
    let fadeStartClear: Double
    /// The row ends this far from the stage's trailing edge: at the rail.
    let rowInset: Double

    static let titleMost = 240.0, titleMostHigh = 300.0
    static let pills = 37.0
    static let aboutSize = 25.0, aboutLine = 35.5
    /// The description's lines, and the most where the band beside the rail has the room (``Shape/column``).
    static let aboutLines = 3, aboutMost = 6
    /// The name and its logo keep this much before the description gets another line.
    static let titleKept = 140.0
    /// The least and the most room between two parts, and between the last one and the focused cover's ring.
    static let gap = 24.0, gapMost = 40.0, gapMostHigh = 48.0, ringGap = 24.0, ringGapClosed = 22.0
    static let rise = 6.0
    static let ringColumn = 80.0, ringTall = 104.0
    /// The covers' height where the width does not limit it: flat open, without a description in the whole library.
    static let coverMost = 420.0
    /// What must stay clear of the fold's band ends this far from it.
    static let foldAir = 12.0

    static func == (a: Self, b: Self) -> Bool {
        a.shape == b.shape && a.boxes?.x == b.boxes?.x && a.boxes?.width == b.boxes?.width && a.side == b.side && a.width == b.width && a.top == b.top
            && a.bottom == b.bottom && a.coverTop == b.coverTop && a.covers == b.covers && a.rowInset == b.rowInset
    }

    /// The height of a row whose focused wide cover is [width] wide with its ring.
    static func coverHeight(width: Double) -> Double {
        ((width - 2 * HomeCompact.ring * HomeCompact.focusScale) / HomeCompact.focusScale * CoverGeometry.prototypeHeight / HomeCompact.wide).rounded(.down)
    }

    /// - Parameters:
    ///   - rich: the library has games with a description or ratings; without any the flat open device's covers are larger.
    ///   - fold: the fold's band in [stage], from its leading or top edge; needed unfolded.
    ///   - bent: the fold is active: open, no cover of the row rests on it.
    init(stage: Stage, shape: Shape, rich: Bool, fold: ClosedRange<Double> = 0...0, bent: Bool = false) {
        self.shape = shape
        let area = stage.contentArea()
        // The bars' own side, which BarZoom zooms
        let side = shape == .tall ? stage.duoSide ?? Compact.side * BarZoom.factor : Duo.margin
        self.side = side
        rowInset = shape == .tall ? 0 : stage.safe.trailing
        fadeStart = side - 4
        fadeStartClear = shape == .tall ? 0 : 20
        fadeEnd = shape == .tall ? HomeCompact.fadeSolid : 34
        top = area.top
        // Closed the ring may end where the row of hints begins: its text is lower
        let ringBottom = stage.height - area.bottom + (shape == .column ? 8 : 0), end = stage.width - rowInset - side
        width = shape == .open ? fold.lowerBound - 2 * side : end - side
        boxes = shape == .open ? (fold.upperBound, end - fold.upperBound) : nil
        let height: Double
        switch shape {
        case .column:
            height = Self.coverHeight(width: width)
        case .open:
            // Before the fold: the same flat and bent, so the words over the row do not move with it
            let clear = Self.coverHeight(width: fold.lowerBound - Self.foldAir - side)
            height = rich || bent ? clear : Self.coverMost
        case .tall:
            height = Self.coverHeight(width: width)
        }
        let reach = HomeCompact.ringReach(height)
        // Every focused cover's ring ends at the content's side: the first one grows to the left alone, the others evenly
        let scale = height / CoverGeometry.prototypeHeight, grown = HomeCompact.focusScale - 1
        let rowStart = side + HomeCompact.ring * HomeCompact.focusScale + HomeCompact.wide * scale * grown
        var covers = CoverGeometry(scale: scale, start: rowStart, roomy: true, restShift: (HomeCompact.wide - HomeCompact.tile / 2) * scale * grown)
        if bent, shape == .open {
            // A focused cover's ring keeps clear of the band on both sides
            let clear = Self.foldAir + HomeCompact.sideReach(scale)
            covers.fold = fold.lowerBound - clear...fold.upperBound + clear
        }
        self.covers = covers
        if shape == .tall {
            // In the middle of the half under the fold
            let from = fold.upperBound + Self.foldAir
            coverTop = from + (ringBottom - from - height) / 2
            bottom = fold.lowerBound - Self.foldAir
        } else {
            coverTop = ringBottom - reach - height
            bottom = coverTop - reach - (shape == .column ? Self.ringGapClosed : Self.ringGap)
        }
    }

    /// Nil where Home has another device's layout: no iPhone Duo, or its outer display on its side. [stage]: ``Duo/main``'s.
    init?(stage: Stage, duo: Duo?, rich: Bool) {
        guard let duo, duo.pose != .tent else { return nil }
        guard duo.rail == nil || duo.unfolded else {
            self.init(stage: stage, shape: .column, rich: rich)
            return
        }
        if let side = duo.side, duo.rail != nil {
            self.init(stage: stage, shape: .open, rich: rich, fold: duo.column.maxX / duo.unit...(side.minX / duo.unit + Duo.margin), bent: duo.fold != nil)
            return
        }
        // Flat the fold is where it is when it bends
        let half = Self.foldHeight / 2
        self.init(stage: stage, shape: .tall, rich: rich,
                  fold: duo.lower.map { duo.column.maxY / duo.unit...($0.minY / duo.unit) } ?? stage.height / 2 - half...stage.height / 2 + half)
    }

    /// The fold's band across the upright display, stage pixels (40 points).
    static let foldHeight = 40 * Duo.pixelsPerPoint

    /// The parts of one game in the band, from the stage's top; nil: the game has none.
    struct Block: Equatable {
        var title = 0.0, titleBox = 0.0
        /// The streaming time; beside it (the tall display) or under it the badges.
        var stats = 0.0, pills = 0.0
        var about: Double?
        var aboutLines = 0
        var ratings: Double?
        var end = 0.0
    }

    /// [aboutLines]: how many the game's description needs (``aboutLines(_:stage:)``).
    func block(_ parts: HomeDuoParts, aboutLines: Int = Self.aboutMost) -> Block {
        var block = Block()
        let ring = shape == .tall ? Self.ringTall : Self.ringColumn
        var heights = [StatLines.row]
        if parts.badges { heights.append(Self.pills) }
        if parts.ratings { heights.append(ring) }
        // The capitals over the streaming time rise over their line (``Eyebrow``)
        var room = bottom - top - heights.reduce(0, +) - Self.rise
        let gaps = Double(heights.count + (parts.about ? 1 : 0))
        if parts.about {
            block.aboutLines = shape == .column
                ? min(max(Int((room - gaps * Self.gap - Self.titleKept) / Self.aboutLine), Self.aboutLines), aboutLines) : Self.aboutLines
            room -= Double(block.aboutLines) * Self.aboutLine
        }
        // The title takes what the others leave, then the gaps do; what is left even then stands above and below the block
        let gapMost = shape == .open ? Self.gapMost : Self.gapMostHigh
        block.titleBox = shape == .tall ? min(max(room - gaps * gapMost, 160), Self.titleMostHigh)
            : min(room - gaps * Self.gap, shape == .open ? Self.titleMost : Self.titleMostHigh)
        let gap = min((room - block.titleBox) / gaps, gapMost)
        var y = top + (room - block.titleBox - gaps * gap) / 2
        block.title = y
        y += block.titleBox + gap + Self.rise
        block.stats = y
        block.pills = y
        y += StatLines.row
        if parts.badges {
            block.pills = y + gap
            y = block.pills + Self.pills
        }
        if parts.about { y += gap; block.about = y; y += Double(block.aboutLines) * Self.aboutLine }
        if parts.ratings { y += gap; block.ratings = y; y += ring }
        block.end = y
        return block
    }

    /// How many lines [text] needs as a description, at most ``aboutMost``; only the column's place depends on it.
    @MainActor func aboutLines(_ text: String?) -> Int {
        guard shape == .column, let text else { return Self.aboutMost }
        return min(Self.lines(text, width: width), Self.aboutMost)
    }

    /// The lines of a description [width] stage pixels wide.
    @MainActor static func lines(_ text: String, width: Double) -> Int {
        let font = DelosFonts.figtreeFont(100)
        // A hair under the width, as the name (``HomeDuoTitle``)
        let height = DelosFonts.height(text, font, width: width * 0.99 / aboutSize * 100)
        return Int((height / DelosFonts.height("A", font, width: 1000)).rounded())
    }

    /// The quiet bars in place of [block] while the focus runs past games (``HeldInfo``), from ``top``.
    func bars(_ block: Block) -> [HeldBar] {
        func bar(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> HeldBar { HeldBar(x: x, y: y - top, width: width, height: height) }
        var bars = [bar(0, block.stats + StatLines.row / 2, 330, 36)]
        let y = block.pills + Self.pills / 2
        bars += [bar(0, y, 170, 36), bar(184, y, 230, 36)]
        if let about = block.about {
            for line in 0..<block.aboutLines {
                let share = line > 0 && line == block.aboutLines - 1 ? 0.6 : line.isMultiple(of: 2) ? 1 : 0.94
                bars.append(bar(0, about + Self.aboutLine * (Double(line) + 0.5), width * share, 20))
            }
        }
        if let ratings = block.ratings {
            let ring = shape == .tall ? Self.ringTall : Self.ringColumn
            bars += [bar(0, ratings + ring / 2, ring, ring), bar(ring * 2.6, ratings + ring / 2, ring, ring)]
        }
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

    /// The size [logo] has in [box].
    static func fit(_ logo: CGImage, box: CGSize) -> CGSize {
        let width = CGFloat(logo.width), height = CGFloat(max(logo.height, 1)), scale = min(box.width / max(width, 1), box.height / height)
        return CGSize(width: width * scale, height: height * scale)
    }

    @MainActor static func fit(_ name: String, width: Double, box: Double) -> (size: Double, lines: [String]) {
        let font = DelosFonts.unboundedFont(100, weight: 700)
        // A hair under the width: the tracking and the rounding to whole pixels
        return fit(name, width: width * 0.99, box: box) { Double(DelosFonts.width($0, font)) }
    }
}

/// What the chips on iPhone Duo's covers say on a cover [width] stage pixels wide.
enum HomeDuoChips {
    /// The Game info chip for [kind]: where the words of the swipe do not fit it is the button of a pointer, and where that one's do not either,
    /// the glyph of [kind] alone.
    @MainActor static func hint(_ kind: InputKind, width: Double, stage: Stage) -> (kind: InputKind, words: Bool) {
        // The glyph, the chip's own padding and its distance from the cover's sides
        func fits(_ key: String, glyph: Double) -> Bool { words(L(key), 20, stage) + glyph + 32 + 2 * 14 <= width }
        if kind == .touch, fits("overview_swipe_up_game_info", glyph: 60) { return (.touch, true) }
        return fits("overview_game_info", glyph: 42) ? (kind == .touch ? .pointer : kind, true) : (kind, false)
    }

    /// The badge has the room for [label] beside its icon.
    @MainActor static func fits(badge label: String, width: Double, stage: Stage) -> Bool { words(label, 18, stage) + 30 + 28 + 2 * 18 <= width }

    @MainActor private static func words(_ text: String, _ size: Double, _ stage: Stage) -> Double {
        Double(DelosFonts.width(text, DelosFonts.figtreeFont(stage.tpx(size), weight: 600))) / stage.scale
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

    var withoutCompletion: GameBadges {
        GameBadges(running: running, hdr: hdr, completion: nil, virtualDisplay: virtualDisplay, genres: genres, themes: themes, gameColors: gameColors)
    }

    var hasFacts: Bool { running != nil || hdr != nil || completion != nil || virtualDisplay }
    var hasTags: Bool { !genres.isEmpty || !themes.isEmpty }

    @MainActor var facts: some View { Group { factChips }.environment(\.tagGround, .home) }
    @MainActor var tags: some View { Group { tagPills }.environment(\.tagGround, .home) }

    @MainActor @ViewBuilder private var factChips: some View {
        if let running { InfoChip(icon: Symbols.running, label: L("home_chip_running_on", running)).modifier(DuoWhole()) }
        switch hdr {
        case .hdr: NativeHDRChip().modifier(DuoWhole())
        case .sdr: InfoChip(icon: Symbols.sdr, label: "SDR").modifier(DuoWhole())
        case .unknown: InfoChip(icon: Symbols.hdrUnknown, label: L("metadata_hdr_unverified")).modifier(DuoWhole())
        case nil: EmptyView()
        }
        if let completion {
            InfoChip(icon: Symbols.completionTime, label: L("home_chip_hltb", TagLook.completionText(completion)))
                .modifier(DuoWhole())
                .modifier(DuoBadge())
        }
        if virtualDisplay { InfoChip(icon: Symbols.screenShare, label: L("home_chip_virtual_display")).modifier(DuoWhole()) }
    }

    @MainActor @ViewBuilder private var tagPills: some View {
        if !genres.isEmpty { GenrePill(genres: genres, gameColors: gameColors).modifier(DuoWhole()) }
        if !themes.isEmpty { ThemePill(themes: themes, gameColors: gameColors).modifier(DuoWhole()) }
    }
}

// MARK: The block above the covers

/// The focused game above the covers on iPhone Duo (``HomeDuoLayout``): its logo or name, the streaming time, the badges, the description, the
/// ratings and, unfolded, the boxes beside them (``HomeDuoBoxes``). The next game fades through as a whole, so each may stand differently.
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
        // The boxes say how long the game is
        let badges = layout.boxes == nil ? badges : badges.withoutCompletion
        let parts = HomeDuoParts.of(app, metadata, badges: badges.hasFacts || badges.hasTags)
        let details = metadata.details(for: app)
        let content = details.map { OverviewContent(details: $0, library: [], region: Locale.current.region?.identifier) }
        let text = HomeDuoText.about(app, metadata)
        let block = layout.block(parts, aboutLines: layout.aboutLines(text))
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                GameTitle(hostID: hostID, app: app, metrics: metrics, width: layout.width, box: block.titleBox, travel: travel)
                    .padding(.top, stage.px(block.title - layout.top))
                    .opacity(passing ? 0 : 1)
                    .id(key)
                    .transition(.titleLeave(travel: travel, distance: stage.px(Motion.infoSlide)))
            }
            .animation(InfoFade.animation, value: key)
            // Another pose moves the name with everything else, or at once
            .animation(reduced ? nil : DuoDevice.shared.settling ? DuoMotion.current : geometrySpring, value: block.titleBox)
            .modifier(TitleCrossfade(shown: titleAway, here: false))
            .frame(minWidth: stage.px(min(HeldInfo.titleWidth, layout.width)), alignment: .leading)
            .heldBlocks(passing, HeldInfo.title.map { HeldBar(x: $0.x, y: block.title - layout.top + block.titleBox / 2, width: $0.width, height: $0.height, radius: $0.radius) },
                        anchor: .top)
            FadeThrough(identity: key, revision: Revision(parts: parts, details: details != nil), travel: travel, away: passing) {
                rest(block, text: text, content: content, badges: badges)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .heldBlocks(passing, layout.bars(block), anchor: .top)
            .staggerEntrance(index: 0)
        }
        .frame(width: stage.px(layout.width), height: stage.px(layout.bottom - layout.top), alignment: .topLeading)
    }

    private struct Revision: Hashable {
        let parts: HomeDuoParts
        let details: Bool
    }

    private func rest(_ block: HomeDuoLayout.Block, text: String?, content: OverviewContent?, badges: GameBadges) -> some View {
        let stats = PlaytimeTexts(playtime)
        // A description whose lines are the closed display's in the wider column too travels there; another one breaks its lines anew
        let keeps = layout.shape != .tall && text.map { HomeDuoLayout.lines($0, width: Duo.closedWidth) <= HomeDuoLayout.aboutLines } ?? false
        return ZStack(alignment: .topLeading) {
            // What the narrower column has no room for comes and goes beside the streaming time, which stays
            StatRow(texts: stats, fit: StatRow.fit(stats, width: layout.width, stage: stage), height: StatLines.row)
                .geometryGroup()
                .modifier(Place(y: block.stats - layout.top))
            if badges.hasFacts || badges.hasTags {
                BadgeStrip(hasFacts: badges.hasFacts, hasTags: badges.hasTags, facts: { badges.facts }, tags: { badges.tags })
                    .frame(width: stage.px(layout.width), height: stage.px(HomeDuoLayout.pills), alignment: .leading)
                    .geometryGroup()
                    .modifier(Place(y: block.pills - layout.top))
            }
            if let y = block.about, let text {
                Text(text)
                    .font(DelosFonts.figtree(stage.tpx(HomeDuoLayout.aboutSize)))
                    .lineSpacing(stage.px(HomeDuoLayout.aboutLine) - stage.tpx(HomeDuoLayout.aboutSize) * FactTile.line)
                    .foregroundStyle(colors.text.color)
                    .textShadow(color: .black.opacity(0.55), radius: stage.px(4), y: stage.px(2), themed: true)
                    // Lines that break anew in another pose cross-fade on the way, no word travels
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(DuoReflow(shape: keeps ? nil : layout.shape, width: stage.px(keeps ? Duo.closedWidth : layout.width), lines: block.aboutLines))
                    .geometryGroup()
                    .modifier(Place(y: y - layout.top))
            }
            if let y = block.ratings, let content {
                HomeDuoRatings(content: content, ring: layout.shape == .tall ? HomeDuoLayout.ringTall : HomeDuoLayout.ringColumn,
                               descriptors: layout.shape == .tall)
                    .frame(width: stage.px(layout.width), alignment: .leading)
                    .geometryGroup()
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

/// The game's name or logo in another pose of iPhone Duo: laid out at its new [size] (a font's or a height) at once and scaled there from the old
/// one, its top leading corner on its way with the rest. A text whose font changes would jump to it, cut to the box that still grows, and an animated
/// logo's layer would leave its still. No change elsewhere ([size] nil).
struct HomeDuoNameGlide: ViewModifier {
    let size: Double?
    @State private var turn = CoverTurn()

    /// For a name in other lines than before.
    static var lines: AnyTransition { .duoFade(in: .easeOut(duration: 0.3).delay(0.22), out: .easeOut(duration: 0.18)) }

    @ViewBuilder func body(content: Content) -> some View {
        if let size {
            content.transaction(value: size) { $0.animation = nil }
                .modifier(ChipSize(turn: turn, anchor: .topLeading))
                .geometryGroup()
                .onChange(of: size) { old, now in
                    guard DuoDevice.shared.settling, let motion = DuoMotion.current else { return }
                    turn.start(from: old / now)
                    withAnimation(motion) { turn.settle() }
                }
        } else {
            content
        }
    }
}

/// A placeholder title [lift]ed clear of its cover's chip (``CoverChipClear``), as far from the chip in the scaled row as at rest (``CoverTurn``).
struct ChipLift: ViewModifier, Animatable {
    var lift: Double
    var turn: CoverTurn

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(lift, turn.animatableData) }
        set { (lift, turn.animatableData) = (newValue.first, newValue.second) }
    }

    func body(content: Content) -> some View { content.offset(y: -lift * turn.scale) }
}

/// A strip of badges that bounced goes back to its start with iPhone Duo's pose, not in one frame.
struct DuoStripReturn: ViewModifier {
    /// What the bounce runs by: another overflow moves the strip before it starts anew.
    struct Run: Equatable {
        let started: Date
        let overflow: Double
    }

    let run: Run
    @Environment(\.duo) private var duo

    @ViewBuilder func body(content: Content) -> some View {
        if duo == nil { content } else { content.animation(DuoDevice.shared.settling ? DuoMotion.current : nil, value: run) }
    }
}

/// Moves as one on iPhone Duo: the badges close up in another pose, and a badge's icon and text would each take a way of their own.
private struct DuoWhole: ViewModifier {
    @Environment(\.duo) private var duo

    @ViewBuilder func body(content: Content) -> some View {
        if duo == nil { content } else { content.geometryGroup() }
    }
}

/// A badge that iPhone Duo's boxes say in one pose and the strip in another: gone before the others close up, there once they have made room.
private struct DuoBadge: ViewModifier {
    @Environment(\.duo) private var duo

    func body(content: Content) -> some View {
        content.transition(duo == nil ? .opacity : .duoFade(in: .easeOut(duration: 0.3).delay(0.3), out: .easeOut(duration: 0.12)))
    }
}

/// What stands in other lines in another pose: the old one fades out as the glide begins, the new one in on the way. [shape] nil: it has the same ones.
private struct DuoReflow: ViewModifier {
    let shape: HomeDuoLayout.Shape?
    let width: CGFloat
    var lines: Int?

    func body(content: Content) -> some View {
        content.modifier(KeepsLines(lines: lines)).modifier(KeepsWidth(width: width)).id(shape)
            .transition(.duoFade(in: .easeOut(duration: 0.3).delay(0.22), out: .easeOut(duration: 0.18)))
    }
}

/// The line limit the text came in with, as ``KeepsWidth``: what fades out would lose lines to the new layout.
private struct KeepsLines: ViewModifier {
    let lines: Int?
    @State private var own: Int?

    func body(content: Content) -> some View {
        content.lineLimit(own ?? lines).onAppear { own = lines }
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

// MARK: The pictures' viewer

/// The viewer of a picture opened in Home's boxes. Written on iPhone Duo alone.
@MainActor @Observable
final class HomeDuoLink {
    static let shared = HomeDuoLink()

    /// The viewer of a picture opened here: a session without a page.
    private(set) var pictures: OverviewSession?
    /// Where each picture shows, global points: the viewer's picture flies from there and back.
    @ObservationIgnored private var frames: [String: CGRect] = [:]

    /// Nil: it is gone, so the viewer does not fly back to it.
    func place(_ id: String, _ frame: CGRect?) {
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
                .onDisappear { HomeDuoLink.shared.place(item.id, nil) }
                .focusLook(focused, scale: Self.look.scale, ring: Self.look.band, glowBlur: 60, glowY: 20, corner: 22, sweep: true, glowSpread: -14, gap: Self.look.outset)
        }
        .accessibilityLabel(L("home_meta_join", name(item), L("shell_progress_count", index + 1, media.count)))
    }
}

// MARK: The boxes

/// Measures the boxes and the panels of iPhone Duo share.
enum HomeDuoPanelLayout {
    static let side = Duo.margin, top = 48.0
    static let gap = 24.0
    static let cards = 184.0, cardPad = 26.0
}

/// The boxes right of the fold on the unfolded iPhone Duo, as high as the words beside them: the focused game's trailer and pictures over how long
/// it is and when it came out; for an app nobody describes (the Desktop, a tool) its art, the streaming time and the PC. They follow the words
/// with the same fade-through and say nothing the words say.
struct HomeDuoBoxes: View {
    let hostID: String
    let app: HostApp
    let playtime: Playtime
    /// Stage pixels.
    let width: Double
    let height: Double
    let travel: Int
    let passing: Bool
    let focus: FocusModel
    @Environment(GameMetadataModel.self) private var metadata
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        let content = metadata.details(for: app).map { OverviewContent(details: $0, library: [], region: Locale.current.region?.identifier) }
        let pending = content == nil && HomeDuoParts.pending(app, metadata)
        FadeThrough(identity: GameArt.key(hostID, app.id), revision: [content != nil, pending], travel: travel, away: passing) {
            Group {
                if let content {
                    described(content)
                } else if !pending {
                    VStack(spacing: stage.px(HomeDuoPanelLayout.gap)) {
                        HomeDuoArt(hostID: hostID, app: app)
                        HomeDuoCards(hostID: hostID, app: app, playtime: playtime).frame(height: stage.px(HomeDuoPanelLayout.cards))
                    }
                }
            }
            .frame(width: stage.px(width), height: stage.px(height), alignment: .top)
        }
        .frame(width: stage.px(width), height: stage.px(height), alignment: .top)
        .heldBlocks(passing || pending, Self.bars(width: width, height: height), anchor: .top)
        .onDisappear { HomeDuoPicture.handBack(focus, to: app) }
    }

    /// The quiet bars of the picture and the cards.
    static func bars(width: Double, height: Double) -> [HeldBar] {
        let gap = HomeDuoPanelLayout.gap, cards = HomeDuoPanelLayout.cards, half = (width - gap) / 2, picture = height - gap - cards
        return [HeldBar(x: 0, y: picture / 2, width: width, height: picture, radius: 22)]
            + [0, half + gap].map { HeldBar(x: $0, y: height - cards / 2, width: half, height: cards, radius: 34) }
    }

    @ViewBuilder private func described(_ content: OverviewContent) -> some View {
        let completion = metadata.data(for: app)?.completionSeconds, released = content.details.firstReleaseDate
        let cards = completion != nil || released != nil, gap = HomeDuoPanelLayout.gap
        let picture = height - (cards ? gap + HomeDuoPanelLayout.cards : 0)
        VStack(spacing: stage.px(gap)) {
            if content.media.isEmpty {
                HomeDuoArt(hostID: hostID, app: app)
            } else {
                HomeDuoPicture(hostID: hostID, app: app, media: content.media, index: 0, size: CGSize(width: width, height: picture), focus: focus,
                               moves: [.up: "nav-settings", .right: "nav-settings", .down: AnyHashable(GameLibrary.id(app)), .left: AnyHashable(GameLibrary.id(app))])
            }
            if cards {
                HStack(spacing: stage.px(gap)) {
                    if let completion { length(completion) }
                    if let released { release(released, content) }
                }
                .frame(height: stage.px(HomeDuoPanelLayout.cards))
            }
        }
    }

    private func length(_ seconds: Int64) -> some View {
        let share = OverviewContent.completionShare(streamedSeconds: playtime.totalSeconds, completionSeconds: seconds)
        return HomeDuoCard(eyebrow: "HowLongToBeat") {
            value(TagLook.completionText(CompletionLength(seconds: seconds)))
            if let share {
                FillBar(value: share, active: true).padding(.top, stage.px(14))
                // The time itself stands beside, over the words
                note((Double(share) / 100).formatted(.percent.precision(.fractionLength(0))))
            }
        }
    }

    private func release(_ seconds: Int64, _ content: OverviewContent) -> some View {
        HomeDuoCard(eyebrow: L("overview_fact_released")) {
            value(Date(timeIntervalSince1970: Double(seconds)).formatted(.dateTime.year()))
            if let studio = content.details.developers.first ?? content.details.publishers.first { note(studio) }
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).font(DelosFonts.unbounded(stage.tpx(36), .bold)).foregroundStyle(colors.text.color).lineLimit(1).minimumScaleFactor(0.7)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(DelosFonts.figtree(stage.tpx(20))).foregroundStyle(colors.text2.color).lineLimit(1).padding(.top, stage.px(12))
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
                    .foregroundStyle(colors.text2.color).lineLimit(1)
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
}

/// What DELOS knows of an app nobody describes: how long it was streamed, and the PC it is on.
struct HomeDuoCards: View {
    let hostID: String
    let app: HostApp
    let playtime: Playtime
    @Environment(HostStore.self) private var hosts
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        let texts = PlaytimeTexts(playtime), host = hosts.host(hostID)
        HStack(spacing: stage.px(HomeDuoPanelLayout.gap)) {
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
                    SmallPicture(shown).scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .trailing)
                } else if let shown {
                    Image(decorative: shown, scale: 1).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .softBlur(radius: stage.px(48), opaque: true)
                        .overlay(Color.black.opacity(0.35))
                    let poster = min(proxy.size.height - stage.px(96), (proxy.size.width - stage.px(96)) * 1.5)
                    let card = RoundedRectangle(cornerRadius: stage.px(26), style: .continuous)
                    SmallPicture(shown).scaledToFill()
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

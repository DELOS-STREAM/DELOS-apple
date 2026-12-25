import DelosCore
import DelosData
import DelosMedia
import SwiftUI

/// How a stream divides iPhone Duo's window (docs/ARCHITECTURE.md, "iPhone Duo"), points of the window. It has the whole window
/// (``Duo/window``); nil for every other device, whose stream is as before.
///
/// | Pose | Picture | Touch controls |
/// |---|---|---|
/// | closed, tall | whole, at the full width, under the camera | under the picture, never over it |
/// | open, book, tent | over the whole window, by the player's scale mode | over the picture, as on every device |
/// | clamshell | whole, in the half above the fold | DELOS Geranos on the half below it; without touch controls the stream menu stands there |
struct StreamDuo: Equatable {
    let duo: Duo
    /// Where the whole picture stands; nil where the player's scale mode places it over the window.
    let picture: CGRect?
    /// The video view's frame: the renderer puts the picture in its middle and fills the bars around it, so it reaches as far above the
    /// picture's middle as the window does below it.
    let surface: CGRect
    /// Where the touch controls stand; nil: over the picture.
    let controls: CGRect?

    /// The room the touch controls keep under the picture, points: a lower one would make them too small for a thumb.
    static let leastControls = 200.0

    /// [aspect]: the stream's width by its height. [touch]: touch controls are up. [topAligned]: the player's picture stands at the top of
    /// its view (`checkbox_enable_view_top_center`). [beside]: the picture keeps beside the camera, which is at the tent's side
    /// (``CameraCutout``). [camera]: how far down the camera reaches (``DuoWindow/cameraBottom``).
    init(_ duo: Duo, aspect: Double, touch: Bool, topAligned: Bool = false, beside: Bool = false, camera: Double = 0) {
        self.duo = duo
        let window = duo.window, aspect = aspect.isFinite && aspect > 0 ? aspect : 16.0 / 9
        func fit(_ room: CGSize) -> CGSize {
            let width = min(room.width, room.height * aspect)
            return CGSize(width: width, height: width / aspect)
        }
        switch duo.pose {
        case .open, .book:
            (picture, surface, controls) = (nil, window, nil)
        case .tent:
            let sides = beside ? (duo.safe.leading, duo.safe.trailing) : (0, 0)
            (picture, controls) = (nil, nil)
            surface = CGRect(x: sides.0, y: 0, width: window.width - sides.0 - sides.1, height: window.height)
        case .clamshell:
            let size = fit(duo.column.size)
            picture = CGRect(x: (window.width - size.width) / 2, y: topAligned ? 0 : (duo.column.height - size.height) / 2, width: size.width, height: size.height)
            surface = duo.column
            controls = duo.lower.map { CGRect(x: 0, y: $0.minY, width: $0.width, height: $0.height - duo.safe.bottom) }
        case .closed, .tall:
            let band = max(Duo.contentTop * duo.unit, camera)
            let size = fit(CGSize(width: window.width, height: window.height - (touch ? band + Self.leastControls + duo.safe.bottom : 0)))
            let y = touch ? band : topAligned ? min(band, window.height - size.height) : (window.height - size.height) / 2
            let place = CGRect(x: (window.width - size.width) / 2, y: y, width: size.width, height: size.height)
            picture = place
            if size.width < window.width - 0.5 {
                // As high as its room: the bars are at its sides
                surface = CGRect(x: 0, y: place.minY, width: window.width, height: place.height)
            } else if topAligned {
                surface = CGRect(x: 0, y: place.minY, width: window.width, height: window.height - place.minY)
            } else {
                let half = max(place.midY, window.height - place.midY)
                surface = CGRect(x: 0, y: place.midY - half, width: window.width, height: 2 * half)
            }
            controls = touch ? CGRect(x: 0, y: place.maxY, width: window.width, height: window.height - place.maxY - duo.safe.bottom) : nil
        }
    }

    var clamshell: Bool { duo.pose == .clamshell }

    /// Where the touch controls are drawn: ``controls``, or on the video view that keeps beside the camera; nil: over the whole window.
    var canvas: CGRect? { controls ?? (duo.pose == .tent && surface != duo.window ? surface : nil) }

    /// The fingers of the touch controls: ``controls`` down to the window's edge, where the stream menu's swipe starts.
    var touches: CGRect? {
        controls.map { CGRect(x: $0.minX, y: $0.minY, width: $0.width, height: duo.window.height - $0.minY) }
    }

    /// Where a finger of the picture may swipe the stream menu up: not at the fold, only at the window's own edge.
    var pictureSwipes: Bool { surface.maxY >= duo.window.maxY }

    /// The stream menu, the full keyboard and what speaks of the window's bottom edge.
    var bottom: CGRect { duo.lower ?? duo.window }

    /// Where the statistics lie over the picture: Compact hangs from its top edge, Full stands in its corner, both on one side of the fold.
    func statistics(compact: Bool, position: StatsPosition) -> CGRect {
        if duo.pose == .book { return half(left: !compact && position.leading) }
        return picture.map { CGRect(x: 0, y: $0.minY, width: duo.window.width, height: $0.height) } ?? duo.window
    }

    /// The least width of the Compact notch with its margins, stage pixels: three pinned readings side by side.
    static let compactWidth = 660.0
    /// The statistics are this much larger than on other devices: with it their readings have 11 points.
    static let statisticsZoom = 1.2

    /// Full's distance to the edges, stage pixels: a part of the window is hardly larger than the panel.
    var statisticsEdge: Double { picture == nil && duo.pose != .book ? StreamMenuLayout.statsEdgeInset : 20 }

    /// The statistics' size for the player's [scale], as far as they fit [width] stage pixels. Under 100 % the text would be smaller than
    /// 11 points, so they stay at 100 %.
    func statisticsScale(_ scale: Double, compact: Bool, width: Double) -> Double {
        min(max(scale, 1) * Self.statisticsZoom, width / (compact ? Self.compactWidth : StreamMenuLayout.statsFullWidth + 2 * statisticsEdge))
    }

    /// What Full shows besides its readings, and whether all of them.
    struct FullParts: Equatable {
        var trace = true, format = true, all = true
    }

    /// What fits a part of the window [height] stage pixels high, with a [line]'s height and the lines of each group: the trace leaves
    /// first, then the format, then the readings of least use, so the panel never reaches the touch controls under the picture.
    func fullParts(height: Double, line: Double, cadence: Int, link: Int, timing: Int, format: Int) -> FullParts {
        func group(_ count: Int) -> Int { count > 0 ? count + 1 : 0 }
        // The panel's paddings, its header and rules
        let readings = 80 + 2 * statisticsEdge + Double(max(group(cadence) + group(link), group(timing))) * line
        let formats = format > 0 ? 6 + Double(group((format + 1) / 2)) * line : 0
        return FullParts(trace: height >= readings + formats + 41 + line, format: height >= readings + formats, all: height >= readings)
    }

    /// The loader's words, under the tunnel's ring in the window's middle.
    var words: CGRect { clamshell ? bottom : single }

    /// Where a thing that stands alone in the middle (the result, the portal, the volume dial) is whole.
    var single: CGRect { Self.single(duo) }

    static func single(_ duo: Duo) -> CGRect {
        switch duo.pose {
        case .closed, .open, .tall, .tent: duo.window
        // Upright, the fold is in the window's middle: the half under the hand
        case .book: CGRect(x: duo.fold?.maxX ?? duo.column.minX, y: 0, width: duo.window.width - (duo.fold?.maxX ?? duo.column.minX), height: duo.window.height)
        case .clamshell: duo.column
        }
    }

    /// The half of the window [left] or right of an upright fold; the whole window without one.
    func half(left: Bool) -> CGRect {
        guard let fold = foldX else { return duo.window }
        return left ? CGRect(x: 0, y: 0, width: fold.lowerBound, height: duo.window.height)
            : CGRect(x: fold.upperBound, y: 0, width: duo.window.width - fold.upperBound, height: duo.window.height)
    }

    /// The room of an upright fold, also while the device is flat, so bending it moves nothing; nil in the other poses.
    var foldX: ClosedRange<CGFloat>? {
        guard duo.pose == .open || duo.pose == .book else { return nil }
        if let fold = duo.fold { return fold.minX...fold.maxX }
        guard duo.unfolded, duo.column.maxX < duo.window.midX else { return nil }
        return duo.column.maxX...(duo.window.width - duo.column.maxX)
    }

    /// The stage of [rect]: an ordinary compact one. The rail and its room are the shell's, a stream has none.
    func stage(in rect: CGRect) -> Stage {
        if duo.pose == .tent { return duo.stage(in: rect) }
        return Stage(duo: nil, size: rect.size, unit: duo.unit,
                     safe: EdgeInsets(top: 0, leading: 0, bottom: rect.maxY >= duo.window.maxY - 0.5 ? duo.safe.bottom / duo.unit : 0, trailing: 0))
    }
}

extension EnvironmentValues {
    /// How the stream around this view divides iPhone Duo's window; nil in the shell and on every other device.
    @Entry var streamDuo: StreamDuo?
}

extension View {
    /// Puts the view at [rect] of iPhone Duo's window, with its stage. The same view with and without a [rect], so a fold builds nothing
    /// anew; no change on any other device.
    func streamPart(_ rect: CGRect?, of duo: StreamDuo?) -> some View { modifier(StreamPart(duo: duo, rect: rect)) }
}

private struct StreamPart: ViewModifier {
    let duo: StreamDuo?
    let rect: CGRect?
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        let rect = duo == nil ? nil : rect
        content
            .environment(\.stage, duo.flatMap { duo in rect.map { duo.stage(in: $0) } } ?? stage)
            .frame(width: rect?.width, height: rect?.height)
            .offset(x: rect?.minX ?? 0, y: rect?.minY ?? 0)
            .frame(minWidth: rect == nil ? nil : 0, maxWidth: rect == nil ? nil : .infinity, minHeight: rect == nil ? nil : 0,
                   maxHeight: rect == nil ? nil : .infinity, alignment: .topLeading)
    }
}

/// The stream menu's tiles on iPhone Duo, stage pixels of its area (the window, in the clamshell the half below the fold): the dock in
/// rows, the Screenshot button as its last tile. All gaps in a row are equal; in the open device they are as wide as the fold needs, so
/// no tile is ever in it and bending the device moves none.
struct StreamMenuGrid: Equatable {
    /// Each tile's top left corner.
    let tiles: [CGPoint]
    let columns: Int
    let gap: Double
    /// The game's name over the help of the focused tile, on one side of the fold.
    let head: CGRect
    /// Where a page's card may stand: the whole area, or each side of the fold.
    let pages: [CGRect]
    /// The area's size.
    let size: CGSize
    /// A tile with its label at rest.
    let row: Double

    private typealias D = StreamDockLayout
    /// Under a row's labels: the focused label slides 18 down, the next row's state pill stands 14 above its tile.
    static let rowAir = 48.0
    /// Between a tile and the fold: the ring and the clearance to it.
    static let foldAir = 26.0
    /// The room between the last labels and the home indicator, between the head and the first tiles, and around a page.
    static let bottomGap = 24.0, headGap = 44.0, headTop = 28.0, pageMargin = 24.0
    static let titleHeight = 44.0

    static func columns(_ pose: DuoPose, count: Int) -> Int {
        switch pose {
        case .closed: 3
        case .tall: 4
        // Even, so the fold is between two of them
        case .open, .book: count > 6 ? 6 : max(count + count % 2, 2)
        case .clamshell, .tent: 6
        }
    }

    /// The gap between two columns on a stage [width] wide; [fold]: the upright fold's width, 0 without one.
    static func gap(_ pose: DuoPose, columns: Int, width: Double, fold: Double) -> Double {
        if pose == .open || pose == .book { return fold + 2 * foldAir }
        return (width - Double(columns) * D.tile) / Double(columns + 1)
    }

    /// [count] tiles with the Screenshot button; [labelHeight]: the labels' height with the lines they need.
    init(_ duo: StreamDuo, stage: Stage, count: Int, labelHeight: Double) {
        let pose = duo.duo.pose, fold = duo.foldX.map { ($0.lowerBound / stage.scale, $0.upperBound / stage.scale) }
        let columns = Self.columns(pose, count: count)
        let gap = Self.gap(pose, columns: columns, width: stage.width, fold: fold.map { $0.1 - $0.0 } ?? 0)
        let rows = (count + columns - 1) / columns
        let floor = stage.height - stage.safe.bottom - Self.bottomGap
        let row = D.tile + D.labelGap + labelHeight
        self.row = row
        // Four rows with labels on two lines leave the closed display less air; the name keeps its line
        // The clamshell's half is low: a little less air there leaves the help its two lines
        let headGap = pose == .clamshell ? 36 : Self.headGap
        let spare = floor - Self.headTop - Self.titleHeight - headGap - Double(rows) * row
        let air = rows > 1 ? min(pose == .clamshell ? 40 : Self.rowAir, spare / Double(rows - 1)) : Self.rowAir
        let pitch = row + air
        let top = floor - Double(rows) * pitch + air
        let left = (stage.width - Double(columns) * D.tile - Double(columns - 1) * gap) / 2
        tiles = (0..<count).map { CGPoint(x: left + Double($0 % columns) * (D.tile + gap), y: top + Double($0 / columns) * pitch) }
        self.columns = columns
        self.gap = gap
        size = CGSize(width: stage.width, height: stage.height)
        // Up to the camera at the top trailing corner of the closed display, else to the last column or the fold
        let right = pose == .closed ? stage.width - Duo.railWidth - Duo.margin : fold.map { $0.0 - Self.foldAir } ?? stage.width - left
        let start = left
        let room = top - headGap - Self.headTop
        if pose == .clamshell {
            head = CGRect(x: start, y: Self.headTop, width: stage.width - 2 * start, height: room)
        } else {
            let height = min(room, 190)
            head = CGRect(x: start, y: top - headGap - height, width: right - start, height: height)
        }
        let margin = Self.pageMargin, pageTop = pose == .closed || pose == .tall ? Duo.contentTop : margin
        func page(_ x: Double, _ end: Double) -> CGRect { CGRect(x: x + margin, y: pageTop, width: end - x - 2 * margin, height: floor - pageTop) }
        pages = fold.map { [page(0, $0.0), page($0.1, stage.width)] } ?? [page(0, stage.width)]
    }

    /// The lines the labels take are found with this distance between two tiles.
    var pitch: Double { D.tile + gap }

    /// The page of tile [index]: on the other side of the fold, so the tile stays in view; without a fold over the tiles.
    func pageSide(of index: Int) -> Int { pages.count == 1 ? 0 : tiles[index].x < size.width / 2 ? 1 : 0 }

    /// The card with [natural] width and [height] on its side: at the bottom, by the thumb.
    func card(for index: Int, width natural: Double, height: Double) -> CGRect {
        let room = pages[pageSide(of: index)]
        let width = min(natural, room.width), height = min(height, room.height)
        return CGRect(x: room.midX - width / 2, y: room.maxY - height, width: width, height: height)
    }

    /// The height a hint of the tour has at most, with the air of its content area over and under it.
    static let hintHeight = 480.0

    /// Where the tour's hint of tile [index] stands: nil where it may stand on its tile, from above; for the other rows above all tiles;
    /// where the tiles reach too high, in the larger room above or below the tile's row, whose tiles make way (``covered(_:under:)``).
    func hintRoom(for index: Int) -> CGRect? {
        let air = HintSize.anchorGap, free = tiles[0].y - air
        if free >= Self.hintHeight {
            return index < columns ? nil : CGRect(x: 0, y: free - Self.hintHeight, width: size.width, height: Self.hintHeight)
        }
        let above = tiles[index].y - air, below = tiles[index].y + row + D.labelFocusShift + air, floor = pages[0].maxY
        if above >= floor - below {
            let height = min(above, Self.hintHeight)
            return CGRect(x: 0, y: above - height, width: size.width, height: height)
        }
        return CGRect(x: 0, y: below, width: size.width, height: min(floor - below, Self.hintHeight))
    }

    /// Tile [index] with its label lies in [room].
    func covered(_ index: Int, under room: CGRect) -> Bool {
        CGRect(x: tiles[index].x, y: tiles[index].y, width: D.tile, height: row).intersects(room)
    }

    /// Tile [index] lies under the open page of tile [opener].
    func covered(_ index: Int, by opener: Int) -> Bool {
        pages.count == 1 || (tiles[index].x < size.width / 2) == (pageSide(of: opener) == 0)
    }

    /// Where a direction leads from tile [index]: sideways on through the rows and around, as the dock does; up and down within the column.
    func moves(from index: Int) -> [FocusDirection: Int] {
        let count = tiles.count, below = index + columns
        var moves: [FocusDirection: Int] = [
            .left: StreamMenuNavigation.wrapped(index, count: count, step: -1), .right: StreamMenuNavigation.wrapped(index, count: count, step: 1),
            .up: max(index - columns, index % columns), .down: index,
        ]
        if below < count { moves[.down] = below } else if index / columns < (count - 1) / columns { moves[.down] = count - 1 }
        return moves
    }
}

/// The small button of the stream menu: at the top left of the controls' half in the clamshell, in the band above the picture upright.
struct StreamMenuButton: View {
    let action: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    static let size = 84.0

    var body: some View {
        Button(action: action) {
            SymbolView(symbol: Symbols.tune, size: 38, color: colors.text)
                .frame(width: stage.px(Self.size), height: stage.px(Self.size))
                .background { GlassShape(Circle(), tint: colors.surface2) }
                .overlay { Circle().strokeBorder(colors.line.color, lineWidth: stage.px(1)) }
                .contentShape(Circle())
        }
        .pressButton()
        .accessibilityLabel(L("settings_native_section_stream_menu"))
    }

    /// Its left edge on a controls' area with [layout], stage pixels: the margin, or right of the controls that stand there (the fixed
    /// layout's left trigger). [mm]: millimetres per stage pixel.
    static func left(beside layout: GeranosLayout?, mm: Double) -> Double {
        guard let layout, mm > 0 else { return Duo.margin }
        let air = 8.0
        var x = Duo.margin
        // The controls near its row from the left on, each pushes it to its own right edge
        for control in layout.controls.sorted(by: { $0.x < $1.x }) {
            let cx = Double(control.x) / mm, cy = Double(control.y) / mm, reach = Double(control.radius) / mm + size / 2 + air
            let middle = CGPoint(x: x + size / 2, y: top + size / 2)
            if hypot(cx - middle.x, cy - middle.y) < reach { x = cx + Double(control.radius) / mm + air }
        }
        return x
    }

    /// Its top edge under the fold.
    static let top = 24.0
}

/// The clamshell's readings over the stream menu's tiles, large enough for a device that stands on a table.
struct StreamDuoReadings: View {
    let statistics: StreamStatistics?
    var sentFPS: Double = 0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    struct Reading: Equatable, Identifiable {
        let id: Int
        let value: String
        let unit: String
        let label: String
        let color: RGBA?
    }

    /// The four readings Compact pins, and what the stream takes from the network.
    static func readings(_ s: StreamStatistics?, sentFPS: Double, locale: Locale) -> [Reading] {
        func number(_ value: Double?, decimals: Int, limit: Int) -> String { statsNumber(value, decimals: decimals, limit: limit, unit: "", locale: locale) }
        func color(_ health: StatisticsHealth?) -> RGBA? {
            switch health {
            case .good?: StatusColors.ok
            case .warning?: StatusColors.warn
            case .error?: StatusColors.bad
            case nil: nil
            }
        }
        let labels = CompactStatsFit.shortLabels
        return [
            Reading(id: 0, value: number(s?.renderingFPS, decimals: 0, limit: 999), unit: "", label: labels[0],
                    color: color(s.flatMap { s in s.renderingFPS.map { StatisticsHealth.fps($0, sent: sentFPS) } })),
            Reading(id: 1, value: number(s?.networkMilliseconds, decimals: 1, limit: 999), unit: "ms", label: labels[1],
                    color: color(s?.networkMilliseconds.map { .network($0) })),
            Reading(id: 2, value: number(s?.totalLatencyMilliseconds, decimals: 1, limit: 999), unit: "ms", label: labels[2], color: nil),
            Reading(id: 3, value: number(s?.lostFramesPercent, decimals: 2, limit: 100), unit: "%", label: labels[3],
                    color: color(s?.lostFramesPercent.map { .loss($0) })),
            Reading(id: 4, value: number(s?.receiveMbps, decimals: 0, limit: 9999), unit: "Mb/s", label: L("stream_menu_tile_bitrate"), color: nil),
        ]
    }

    var body: some View {
        let locale = Locale(identifier: Bundle.module.preferredLocalizations.first ?? "en")
        HStack(spacing: 0) {
            ForEach(Self.readings(statistics, sentFPS: sentFPS, locale: locale)) { reading in
                VStack(spacing: stage.px(2)) {
                    HStack(alignment: .firstTextBaseline, spacing: stage.px(8)) {
                        Text(verbatim: reading.value)
                            .font(DelosFonts.mono(stage.tpx(46), weight: 650))
                            .foregroundStyle((reading.color ?? colors.text).color)
                        if !reading.unit.isEmpty, reading.value != "—" {
                            Text(verbatim: reading.unit).font(DelosFonts.figtree(stage.tpx(22), .medium)).foregroundStyle(colors.text2.color)
                        }
                    }
                    Text(reading.label).font(DelosFonts.figtree(stage.tpx(22), .medium)).foregroundStyle(colors.text2.color)
                }
                .lineLimit(1)
                .fixedSize()
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

#if os(iOS)
import UIKit

/// The fingers of the touch controls where they have a part of iPhone Duo's window of their own: none of them reaches the picture
/// (``StreamController/controlTouches(_:_:scale:height:time:)``).
struct StreamControlsSurface: UIViewRepresentable {
    let controller: StreamController

    func makeUIView(context: Context) -> SurfaceView {
        let view = SurfaceView()
        view.controller = controller
        return view
    }

    func updateUIView(_ view: SurfaceView, context: Context) { view.controller = controller }

    final class SurfaceView: UIView {
        weak var controller: StreamController?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isMultipleTouchEnabled = true
            backgroundColor = .clear
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { report(touches, .began) }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { report(touches, .moved) }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { report(touches, .ended) }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { report(touches, .cancelled) }

        private func report(_ touches: Set<UITouch>, _ phase: StreamController.TouchPhase) {
            for touch in touches where touch.type == .direct {
                controller?.controlTouch(ObjectIdentifier(touch).hashValue, phase, at: touch.location(in: self), height: bounds.height,
                                         scale: traitCollection.displayScale, time: touch.timestamp)
            }
        }
    }
}
#endif

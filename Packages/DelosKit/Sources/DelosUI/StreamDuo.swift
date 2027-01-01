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
///
/// The menu is the row of tiles every device has, in ``menu``; the clamshell's statistics are in ``StreamDuoStrip``.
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
            let half = Self.upperHalf(duo), size = fit(half.size)
            picture = CGRect(x: (window.width - size.width) / 2, y: topAligned ? 0 : (half.height - size.height) / 2, width: size.width, height: size.height)
            surface = half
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

    /// The clamshell's upper half, down to the middle of the fold: the picture fills it, as the system's own player does. Only what is
    /// touched or read keeps clear of the fold.
    static func upperHalf(_ duo: Duo) -> CGRect {
        CGRect(x: 0, y: 0, width: duo.window.width, height: duo.fold?.midY ?? duo.column.maxY)
    }

    /// Where the touch controls are drawn: ``controls``, or on the video view that keeps beside the camera; nil: over the whole window.
    var canvas: CGRect? { controls ?? (duo.pose == .tent && surface != duo.window ? surface : nil) }

    /// The touch controls lie on the picture: the display is open wide or half folded like a book.
    var controlsOnPicture: Bool { duo.pose == .open || duo.pose == .book }

    /// What the statistics keep clear of there, pixels of the window's [stage]: the touch controls at [places], points, and an active fold.
    func taken(_ places: [CGRect], stage: Stage) -> [CGRect] {
        (places + (duo.fold.map { [$0] } ?? [])).map {
            CGRect(x: $0.minX / stage.scale, y: $0.minY / stage.scale, width: $0.width / stage.scale, height: $0.height / stage.scale)
        }
    }

    /// The fingers of the touch controls: ``controls`` down to the window's edge, where the stream menu's swipe starts.
    var touches: CGRect? {
        controls.map { CGRect(x: $0.minX, y: $0.minY, width: $0.width, height: duo.window.height - $0.minY) }
    }

    /// Where a finger of the picture may swipe the stream menu up: not at the fold, only at the window's own edge.
    var pictureSwipes: Bool { surface.maxY >= duo.window.maxY }

    /// The full keyboard and what speaks of the window's bottom edge.
    var bottom: CGRect { duo.lower ?? duo.window }

    /// The stream menu: whole on one side of an active fold.
    var menu: CGRect { duo.pose == .book ? single : bottom }

    /// What the menu may dim: the window, but never the clamshell's picture, which lies on the other half.
    var dims: CGRect { clamshell ? menu : duo.window }

    /// How far ``dims`` reaches past the menu's part, for a dim inside it; nil where [stage] is another part's.
    func reach(from stage: Stage) -> EdgeInsets? {
        guard duo.fold != nil, abs(stage.width * stage.scale - menu.width) < 0.5, abs(stage.height * stage.scale - menu.height) < 0.5 else { return nil }
        return EdgeInsets(top: menu.minY - dims.minY, leading: menu.minX - dims.minX, bottom: dims.maxY - menu.maxY, trailing: dims.maxX - menu.maxX)
    }

    /// What the Screenshot's flash lies on: the video view, whose middle the picture is; in the clamshell the window.
    var shot: CGRect { clamshell ? duo.window : surface }

    /// The lines the help under the tiles has on the menu's [stage]: a narrow part of the window breaks it more often.
    func captionLines(_ stage: Stage) -> Int { stage.width < 900 ? 4 : StreamMenuLayout.captionLines }

    /// The lines the dock keeps clear of the home indicator's area. In the clamshell's low half the readings need the room: the third line of the
    /// few longest helps stands in that area, over the indicator itself.
    func captionReserve(_ stage: Stage) -> Int { clamshell ? 2 : captionLines(stage) }

    /// Where the statistics lie: in the clamshell on the lower half (``StreamDuoStrip``), else over the picture: Compact hangs from its top edge, Full stands in its corner, both on one side of the fold.
    func statistics(compact: Bool, position: StatsPosition) -> CGRect {
        if clamshell { return bottom }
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

    /// Where a thing that stands alone in the middle (the portal, the volume dial, the result without an active fold) is whole.
    var single: CGRect { Self.single(duo) }

    static func single(_ duo: Duo) -> CGRect {
        switch duo.pose {
        case .closed, .open, .tall, .tent: duo.window
        // Upright, the fold is in the window's middle: the half under the hand
        case .book: CGRect(x: duo.fold?.maxX ?? duo.column.minX, y: 0, width: duo.window.width - (duo.fold?.maxX ?? duo.column.minX), height: duo.window.height)
        case .clamshell: duo.column
        }
    }

    /// Both sides of an active fold, for what is spread over them (the result, an input-only stream's message; design system, D14); nil without one.
    var halves: (first: CGRect, second: CGRect)? {
        guard duo.fold != nil else { return nil }
        return clamshell ? (duo.column, bottom) : (half(left: true), half(left: false))
    }

    /// In the book an input-only stream's message has both halves, while no touch controls stand there; in the clamshell the other one is the menu's
    /// or the controls'.
    func messageHalves(touch: Bool) -> (first: CGRect, second: CGRect)? { duo.pose == .book && !touch ? halves : nil }

    /// The book's stream menu has the right half alone (``menu``), so what an input-only stream's message has on the left one stays beside it; everywhere
    /// else the message makes way for the open menu.
    var messageStaysBesideMenu: Bool { duo.pose == .book }

    /// Where an input-only stream's message stands (``InputOnlyMessage``): where the picture would, clear of the camera and of the touch controls
    /// under it, and whole on one side of an active fold; with touch controls over the window ([touch]) on the side with fewer of them. Without them
    /// it is spread in the book (``messageHalves(touch:)``).
    func message(touch: Bool) -> CGRect {
        if !clamshell, let picture, let controls {
            return CGRect(x: 0, y: picture.minY, width: duo.window.width, height: controls.minY - picture.minY)
        }
        return duo.pose == .book && touch ? half(left: true) : single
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

    /// Inside the stream menu's part (``StreamDuo/menu``): puts the view at [rect] of the window, which may reach out of that part.
    func streamWindow(_ rect: CGRect?, of duo: StreamDuo?) -> some View {
        streamPart(duo.flatMap { duo in rect?.offsetBy(dx: -duo.menu.minX, dy: -duo.menu.minY) }, of: duo)
    }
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

/// The small button of the stream menu: at the top left of the clamshell's lower half (``StreamDuoStrip/button(beside:row:)``), in the band above the
/// picture upright.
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

    /// Its top edge under the fold.
    static let top = 24.0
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

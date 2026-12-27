import SwiftUI

extension Duo {
    /// Where what lies over the interface stands (a dialog, a toast, the problem card, a progress pill): beside the rail the closed display's
    /// area, so an open one stays where it is while the picture unfolds under it, and nothing of it is in the fold; in the clamshell the half
    /// above the fold.
    var layer: CGRect {
        guard rail != nil else { return column }
        let width = min(Self.mainSize.width, window.width)
        return CGRect(x: window.maxX - width, y: 0, width: width, height: main.height)
    }

    /// A settings list stands alone, its focused row with its controls (``DuoSettingRow``): its help is in that row while the device is closed, unfolded
    /// in the panel. Upright the list has its dock.
    var listAlone: Bool { pose != .tall }

    /// How much the fold takes of the upright inner display, points; while it is flat only what may choose its place keeps off it.
    static let foldRoom = 40.0

    /// Where the side menu stands: at the leading edge of ``main``, with an active fold before it.
    var menu: CGRect { unfolded && fold != nil ? column : main }

    /// Where a context menu opens: over the whole of ``main``, with an active fold on the half its element ([anchor], points of the window) is on.
    func menuRoom(anchor: CGRect?) -> CGRect {
        guard let fold else { return main }
        guard let anchor else { return layer }
        if let lower { return anchor.midY < fold.midY ? column : lower }
        return anchor.midX < fold.midX ? column : layer
    }

    /// Where a context menu with [rows] rows opens: on its element's half (``menuRoom(anchor:)``), on the other one where it would lie over the element.
    func menuRoom(anchor: CGRect?, rows: Int) -> CGRect {
        let own = menuRoom(anchor: anchor)
        guard unfolded, fold != nil, let anchor else { return own }
        let k = unit, area = menuArea(own), at = CGRect(x: (anchor.minX - own.minX) / k, y: (anchor.minY - own.minY) / k, width: anchor.width / k, height: anchor.height / k)
        let card = CGSize(width: min(620, area.width), height: DuoMenuPlacement.height(rows: rows))
        guard DuoMenuPlacement.sides(at, size: card, area: area, below: false, underOnly: false).isEmpty else { return own }
        return lower.map { own == $0 ? column : $0 } ?? (own == layer ? column : layer)
    }

    /// What a menu may use of [room], in its stage's pixels: clear of the bars and the rail, which are not under the clamshell's fold.
    func menuArea(_ room: CGRect) -> CGRect {
        let stage = stage(in: room), area = room == lower ? stage.contentArea(.edge, .hintBar) : ContextMenuLayout.area(stage), side = ContextMenuLayout.duoMargin
        return CGRect(x: side, y: area.top, width: stage.width - stage.safe.trailing - 2 * side, height: stage.height - area.top - area.bottom)
    }

    /// The part of the welcome film's words: the middle of the whole picture, with an active fold the middle of one half.
    var filmRoom: CGRect {
        guard let fold else { return main }
        return lower == nil ? CGRect(x: fold.maxX, y: 0, width: window.maxX - fold.maxX, height: main.height) : column
    }

    /// Where the first-use hint stands: the screen's column; on the upright inner display the half of the element it points at ([anchor], points of
    /// the window), without one the upper one.
    func hintRoom(anchor: CGRect?) -> CGRect {
        guard rail == nil else { return column }
        switch pose {
        case .clamshell:
            if let lower, let anchor, anchor.midY > lower.minY { return lower }
            return column
        case .tall:
            let half = CGSize(width: window.width, height: window.midY - Self.foldRoom / 2)
            return CGRect(origin: CGPoint(x: 0, y: (anchor?.midY ?? 0) > window.midY ? window.maxY - half.height : 0), size: half)
        default:
            return column
        }
    }
}

extension Stage {
    /// The margin of a compact stage's centred page: iPhone Duo's own upright and in the clamshell.
    var compactMargin: Double { duoSide ?? Compact.margin }
}

extension DuoMotion {
    /// Until the longest of its animations has ended, seconds.
    static let longest = 1.1

    /// The picture has just unfolded or turned: a layout built for the other pose is the same screen, which does not enter anew.
    @MainActor static var rebuilds: Bool { current != nil && DuoDevice.shared.settling }

    /// [change] of a measured place, which is the final one at once: while the picture unfolds or turns it glides there with it.
    @MainActor static func glide(_ change: () -> Void) {
        if DuoDevice.shared.settling, let current { withAnimation(current, change) } else { change() }
    }
}

extension AnyTransition {
    /// What stands in other places once iPhone Duo's picture has unfolded: it leaves as the glide begins and comes back near its end, so nothing
    /// crosses anything else on the way.
    static var duoReflow: AnyTransition { .duoFade(in: .easeOut(duration: 0.3).delay(0.45), out: .easeOut(duration: 0.12)) }

    /// A fade by its own times. Where a pose comes at once (closing, reduced motion's change in the dark) it is there and gone at once too.
    static func duoFade(in arriving: Animation, out leaving: Animation) -> AnyTransition { AnyTransition(DuoFade(arriving: arriving, leaving: leaving)) }
}

/// The room the content came in with: what fades out is still told the new layout's, and would break its lines anew while it goes. Nil: no change.
struct KeepsWidth: ViewModifier {
    let width: CGFloat?
    @State private var own: CGFloat?
    func body(content: Content) -> some View {
        content.frame(width: own ?? width, alignment: .leading)
            .onAppear { own = width }
    }
}

extension DuoMotion {
    /// A panel leaves before what takes its place comes.
    static let sideOut = Animation.easeOut(duration: 0.14)
    /// The pose has changed at once: nothing that comes or goes with it may take its time.
    @MainActor static var still: Bool { DuoDevice.shared.settling && current == nil }
    /// The pose changes at once in this moment (the outer display turns, reduced motion's change in the dark): the whole stream is laid out anew
    /// in one frame, and what turns is one picture.
    @MainActor static var cuts: Bool { DuoDevice.shared.changing && current == nil }
}

extension View {
    /// Stands at [rect] of the window (points) while what it is laid out in glides: a view that comes in on the way is placed in the final layout,
    /// whose own place is still moving.
    func duoPinned(_ rect: CGRect) -> some View {
        self.visualEffect { effect, proxy in
            let now = proxy.frame(in: .global)
            return effect.offset(x: rect.minX - now.minX, y: rect.minY - now.minY)
        }
    }
}

extension View {
    /// A settings list, and what stands under it, in the arrangement of one pose. In the other pose the leaving one is hidden at once, for its rows take
    /// the new one's sizes and would lie over each other, and the new one fades in.
    func duoSwap() -> some View { modifier(DuoSwap()) }
}

private struct DuoSwap: ViewModifier {
    @Environment(\.duo) private var duo
    /// The arrangement it was made for (``Duo/listAlone``).
    @State private var alone: Bool?

    func body(content: Content) -> some View {
        let gone = alone != nil && alone != duo?.listAlone
        content.opacity(gone ? 0 : 1)
            .transaction(value: gone) { $0.animation = nil }
            // Not as it appears: the first frame of the app does not know the device yet
            .onChange(of: duo?.listAlone, initial: true) { _, now in if alone == nil { alone = now } }
            .transition(duo == nil ? .opacity : .duoFade(in: .easeOut(duration: 0.25), out: .linear(duration: 0.05)))
    }
}

/// An element of which there is one, in other places or with other lines in iPhone Duo's layouts ([to]): it does not cross the picture as that turns but
/// is gone at once and comes back in its place.
struct DuoReturns<Value: Equatable>: ViewModifier {
    let to: Value
    init(to: Value) { self.to = to }
    @Environment(\.duo) private var duo
    @State private var shown = true

    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0)
            .onChange(of: to) {
                guard duo != nil, DuoMotion.rebuilds else { return }
                var hide = Transaction()
                hide.disablesAnimations = true
                withTransaction(hide) { shown = false }
                withAnimation(.easeOut(duration: 0.25).delay(0.4)) { shown = true }
            }
    }
}

private struct DuoFade: Transition {
    let arriving: Animation
    let leaving: Animation

    func body(content: Content, phase: TransitionPhase) -> some View {
        content.opacity(phase.isIdentity ? 1 : 0)
            .animation(DuoMotion.still ? nil : phase == .didDisappear ? leaving : arriving, value: phase.isIdentity)
    }
}

extension Duo {
    /// The content's width beside the rail of the closed device, stage pixels. A text of the unfolded column keeps it, so it does not wrap anew as
    /// the picture unfolds.
    static let closedWidth = mainSize.width * pixelsPerPoint - railWidth - 2 * margin
}

extension View {
    /// A text over iPhone Duo's column keeps its lines when the device opens (``Duo/closedWidth``). No change without the rail.
    func duoLines() -> some View { modifier(DuoLines()) }
}

private struct DuoLines: ViewModifier {
    @Environment(\.stage) private var stage
    func body(content: Content) -> some View { content.frame(maxWidth: stage.duo == nil ? nil : stage.px(Duo.closedWidth)) }
}

extension View {
    /// What lies over iPhone Duo's interface stands whole in [area] of the window, ``Duo/layer`` by default, with its stage. No change on any other
    /// device.
    func duoLayer(_ area: @escaping (Duo) -> CGRect = \.layer) -> some View { modifier(DuoLayer(area: area)) }
}

extension View {
    /// Inside ``duoFilm()``: this part stands in ``Duo/filmRoom``.
    func duoFilmRoom() -> some View { modifier(DuoFilmRoom()) }
}

private struct DuoFilmRoom: ViewModifier {
    @Environment(\.duo) private var duo

    func body(content: Content) -> some View {
        let room = duo?.filmRoom ?? .zero, window = duo?.window ?? .zero
        content.padding(EdgeInsets(top: room.minY, leading: room.minX, bottom: window.maxY - room.maxY, trailing: window.maxX - room.maxX))
    }
}

/// The same views on every device and in every pose, so a dialog keeps its fields when the device opens.
private struct DuoLayer: ViewModifier {
    let area: (Duo) -> CGRect
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        let rect = duo.map(area)
        content
            .environment(\.stage, duo.flatMap { duo in rect.map { duo.stage(in: $0) } } ?? stage)
            .frame(width: rect?.width, height: rect?.height)
            .padding(.trailing, duo.flatMap { duo in rect.map { duo.main.maxX - $0.maxX } } ?? 0)
            .padding(.top, rect?.minY ?? 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: rect == nil ? .center : .topTrailing)
    }
}

/// A line of parts joined by dots ("Automatic · 1280 × 900"). Where it has no room it breaks at them, and no line begins or ends with a dot; also before
/// a bracket ("Native (2852 × 2006)").
struct DotLines: View {
    private let text: String
    init(_ text: String) { self.text = text }

    static func broken(_ text: String) -> String { text.replacingOccurrences(of: " · ", with: "\n").replacingOccurrences(of: " (", with: "\n(") }

    var body: some View {
        if Self.broken(text) != text {
            ViewThatFits(in: .horizontal) {
                Text(text).lineLimit(1)
                Text(Self.broken(text))
            }
        } else {
            Text(text)
        }
    }
}

import DelosCore
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// How iPhone Duo is held (docs/ARCHITECTURE.md, "iPhone Duo").
public enum DuoPose: Sendable, Equatable {
    /// The outer display, upright.
    case closed
    /// The outer display on its side: the phone stands like a tent on a table, for a stream with a controller. DELOS as on any other iPhone.
    case tent
    /// The inner display, flat and wide.
    case open
    /// Partly open with the fold upright: ``open`` with nothing in the fold.
    case book
    /// Partly open with the fold across: DELOS or the stream above it, the touch controls below.
    case clamshell
    /// The inner display flat and upright.
    case tall
}

/// The fold in the window's points. It is there on the inner display also while flat; iOS makes it [active] once the hinge rests partly
/// open, not while it passes through (measured, iOS 27.2), so DELOS has no timer of its own.
public struct DuoFold: Equatable, Sendable {
    public var rect: CGRect
    public var active: Bool

    public init(rect: CGRect, active: Bool) {
        self.rect = rect
        self.active = active
    }

    public var across: Bool { rect.width > rect.height }
}

/// What the system reports about iPhone Duo's window.
public struct DuoWindow: Equatable, Sendable {
    public var size: CGSize
    public var safe: EdgeInsets
    public var fold: DuoFold?
    /// How far down the camera's region reaches at the trailing edge; 0 without one.
    public var cameraBottom: Double

    public init(size: CGSize, safe: EdgeInsets = EdgeInsets(), fold: DuoFold? = nil, cameraBottom: Double = 0) {
        self.size = size
        self.safe = safe
        self.fold = fold
        self.cameraBottom = cameraBottom
    }

    public var pose: DuoPose {
        // Also a narrow window of Split View on the inner display
        if min(size.width, size.height) < Stage.largeWindowSide { return size.width > size.height ? .tent : .closed }
        if let fold, fold.active { return fold.across ? .clamshell : .book }
        return size.width >= size.height ? .open : .tall
    }

    /// The window is iPhone Duo's: a phone's, and larger than any other iPhone's (``OrientationRule/largestPhoneSide``). Known from
    /// the first layout on, before the hinge has said anything.
    public static func isDuo(phone: Bool, size: CGSize) -> Bool {
        phone && min(size.width, size.height) > OrientationRule.largestPhoneSide
    }
}

/// iPhone Duo's window as the system reports it, written by ``DuoProbe`` and read by `DelosRoot` alone; nil on every other device.
@MainActor @Observable public final class DuoDevice {
    public static let shared = DuoDevice()
    public private(set) var window: DuoWindow?
    @ObservationIgnored private var reported: DuoWindow?
    @ObservationIgnored private var pending: DuoWindow?
    @ObservationIgnored private var flush: Task<Void, Never>?

    func clear() {
        pending = nil
        reported = nil
        if window != nil { window = nil }
    }

    /// The size, the safe area and the fold come in callbacks of their own: the last report of a turn of the run loop counts, so no
    /// pose between two of them is laid out. The first one counts at once.
    func report(_ now: DuoWindow) {
        guard now != reported else { return }
        reported = now
        DiagLog.i("Duo", "\(now.pose) \(Int(now.size.width)) x \(Int(now.size.height)), fold \(now.fold.map { "at \(Int($0.rect.midX)), \(Int($0.rect.midY)) \($0.active ? "active" : "flat")" } ?? "none"), camera \(Int(now.cameraBottom))")
        guard window != nil else { return window = now }
        pending = now
        guard flush == nil else { return }
        flush = Task { [weak self] in
            await Task.yield()
            guard let self else { return }
            flush = nil
            if let pending, pending != window { window = pending }
            pending = nil
        }
    }
}

/// Where things stand in one pose, in points of the window.
///
/// What the closed device shows stays exactly where it is when it opens (owner, 2026-12-24; Apple's Home Screen does the same): the moving half
/// swings away to the left, so ``main``, the closed display's area, is the trailing half of the open one, with the same size, the same
/// stage and the rail at the same place. The room that opens on the left is ``side``, which the screen fills with more of its content. The
/// inner display held upright has room for a bar of its own (Apple's guidelines), so there DELOS has its ordinary top bar and layouts, and so
/// it has in the tent.
public struct Duo: Equatable, Sendable {
    /// Stage pixels per point, the same in every pose, so nothing changes its size when the device opens (the prototype's).
    public static let pixelsPerPoint = 1.75
    /// The rail's width and the content's margin, stage pixels.
    public static let railWidth = 147.0, margin = 36.0
    /// Where a screen's content starts from the top, and what it leaves free at the bottom above the safe area (the library's count or the
    /// button hints), stage pixels.
    public static let contentTop = 150.0, contentBottom = 68.0
    /// Where the rail's first item stands, stage pixels: under the outer display's camera (82 points), and there when open too.
    public static let railTop = 152.0
    /// The closed display's area, points; ``main``. The inner display is 9 points lower than the outer one, so the lower height counts.
    public static let mainSize = CGSize(width: 466, height: 669)

    public let pose: DuoPose
    public let window: CGRect
    /// Points per stage pixel.
    public let unit: Double
    /// Where every screen of DELOS stands, the rail included.
    public let main: CGRect
    /// The rail at the trailing edge of ``main``: the clock, Back, the navigation and the screen's actions. Nil where the top bar is.
    public let rail: CGRect?
    /// Left of ``main`` and of the fold when open: more of the screen's content.
    public let side: CGRect?
    /// The clamshell's half below the fold, down to the window's bottom.
    public let lower: CGRect?
    /// What must stay empty: the active fold.
    public let fold: CGRect?
    let safe: EdgeInsets

    /// The interface scale (`Appearance.stageSize`) does not count here: the parts are measured for both displays, and any other scale would
    /// move the picture as the device opens.
    public init(_ now: DuoWindow) {
        pose = now.pose
        window = CGRect(origin: .zero, size: now.size)
        unit = 1 / Self.pixelsPerPoint
        safe = now.safe
        let folded = now.fold?.rect
        fold = now.fold?.active == true ? folded : nil
        switch pose {
        case .closed, .open, .book:
            // A narrower window (Split View) is the main area alone
            let width = min(Self.mainSize.width, window.width)
            main = CGRect(x: window.width - width, y: 0, width: width, height: min(Self.mainSize.height, window.height))
            let railWidth = max(Self.railWidth * unit, pose == .closed ? now.safe.trailing : 0)
            rail = CGRect(x: window.width - railWidth, y: 0, width: railWidth, height: main.height)
            let end = min(folded?.minX ?? main.minX, main.minX)
            side = pose == .closed ? nil : CGRect(x: 0, y: 0, width: end, height: main.height)
            lower = nil
        case .tall, .tent:
            (main, rail, side, lower) = (window, nil, nil, nil)
        case .clamshell:
            let folded = folded ?? CGRect(x: 0, y: window.midY, width: window.width, height: 0)
            main = CGRect(x: 0, y: 0, width: window.width, height: folded.minY)
            lower = CGRect(x: 0, y: folded.maxY, width: window.width, height: window.height - folded.maxY)
            (rail, side) = (nil, nil)
        }
    }

    /// The stage of [rect] of the window at the constant unit. In ``main`` and ``side`` beside the rail it has a Duo screen's insets; elsewhere it
    /// is an ordinary compact stage with DELOS's bars.
    public func stage(in rect: CGRect) -> Stage {
        let bottom = rect.maxY > window.maxY - 20 ? safe.bottom / unit : 0
        return Stage(
            duo: rail == nil ? nil : DuoInsets(top: Self.contentTop, bottom: Self.contentBottom), size: rect.size, unit: unit,
            safe: EdgeInsets(top: 0, leading: pose == .tent ? safe.leading / unit : 0, bottom: bottom,
                             trailing: rail.map { rect.intersects($0) ? $0.width / unit : 0 } ?? (pose == .tent ? safe.trailing / unit : 0)))
    }
}

/// The free room above and below a Duo screen's content, stage pixels: its header is one line, its status is in the rail.
public struct DuoInsets: Equatable, Sendable {
    public var top: Double
    public var bottom: Double
}

/// The device opens or closes. The picture of that moment is the system's: iOS keeps what was on the closed display in place, blurs the moving half
/// and sharpens it with the hinge. DELOS adds no blur; ``Duo/main`` does not move, and what is new in ``Duo/side`` is simply there. This
/// animation is for the clamshell and for turning the open device, where the parts do move.
public enum DuoMotion {
    public static let turn = Animation.timingCurve(0.3, 0, 0.1, 1, duration: 0.4)
    /// Nothing between the two displays and while the open device bends: the parts that stay must not glide, not even by a point.
    public static func animation(from old: DuoPose, to now: DuoPose, reduced: Bool) -> Animation? {
        let railed: Set<DuoPose> = [.closed, .open, .book]
        if railed.contains(old), railed.contains(now) { return nil }
        return animation(reduced: reduced)
    }

    static func animation(reduced: Bool) -> Animation { reduced ? .easeOut(duration: Motion.fade / 1000) : turn }
}

extension EnvironmentValues {
    /// iPhone Duo's layout; nil on every other device.
    @Entry public var duo: Duo?
}

extension View {
    /// Puts the view at [rect] of the window, measured from its trailing edge: that edge stays in the hand when the device opens, so the change
    /// of the window moves nothing.
    func duoPlaced(_ rect: CGRect, in duo: Duo, alignment: Alignment = .topLeading) -> some View {
        frame(width: max(rect.width, 0), height: max(rect.height, 0), alignment: alignment)
            .padding(.trailing, duo.window.width - rect.maxX)
            .padding(.top, rect.minY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    /// DELOS's screens on iPhone Duo stand in [area] of the window, with its stage. No change on any other device.
    func duoArea(_ duo: Duo?, _ area: CGRect?) -> some View { modifier(DuoArea(duo: duo, area: area)) }

    /// The buttons this screen puts into the rail, under the navigation (the library's Filter, Settings' search).
    func duoRailActions(_ actions: [DuoRailAction]) -> some View { preference(key: DuoRailActions.self, value: actions) }
}

/// The same views on every device, so the first report of a window builds nothing anew.
private struct DuoArea: ViewModifier {
    let duo: Duo?
    let area: CGRect?
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        content
            .environment(\.duo, duo)
            .environment(\.stage, duo.map { $0.stage(in: area ?? $0.main) } ?? stage)
            .frame(width: area?.width, height: area?.height)
            .padding(.top, area?.minY ?? 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: area == nil ? .center : .topTrailing)
    }
}

/// A button of the shown screen in the rail.
struct DuoRailAction: Identifiable, Equatable {
    let id: String
    let icon: String
    let label: String
    let run: @MainActor () -> Void

    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.icon == b.icon && a.label == b.label }
}

struct DuoRailActions: PreferenceKey {
    static let defaultValue: [DuoRailAction] = []
    static func reduce(value: inout [DuoRailAction], nextValue: () -> [DuoRailAction]) { value += nextValue() }
}

#if os(iOS)
/// Reports iPhone Duo's window to ``DuoDevice``: its size, safe area, fold and camera. It stands behind the whole interface.
struct DuoProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> ProbeView { ProbeView() }
    func updateUIView(_ view: ProbeView, context: Context) {}

    final class ProbeView: UIView {
        /// The system says this device has no hinge: a large window (iPhone Mirroring, a monitor) does not make it iPhone Duo.
        private var hingeless = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            if #available(iOS 27.1, *) {
                // The angle itself is not used: iOS says with it when the fold becomes active or inactive
                addInteraction(UIHingeInteraction { [weak self] _, update in
                    guard let self else { return }
                    // Out of a window there is no hinge either, which says nothing about the device
                    hingeless = update.hinge == nil && window != nil
                    // Through the layout pass: the system lays a view out again only for the regions it read there
                    setNeedsLayout()
                })
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            report()
        }

        private func report() {
            // Between two windows there is nothing to say; the next one reports
            guard let window else { return }
            // On a monitor (``ExternalDisplays``) any iPhone's window is large: that is no iPhone Duo, and back on the phone nothing of it stays
            guard !hingeless, window.windowScene?.session.role == .windowApplication,
                  DuoWindow.isDuo(phone: traitCollection.userInterfaceIdiom == .phone, size: bounds.size)
            else { return DuoDevice.shared.clear() }
            // The first iOS of iPhone Duo; without its regions a large window says nothing
            guard #available(iOS 27.1, *) else { return DuoDevice.shared.clear() }
            var now = DuoWindow(size: bounds.size, safe: EdgeInsets(
                top: safeAreaInsets.top, leading: safeAreaInsets.left, bottom: safeAreaInsets.bottom, trailing: safeAreaInsets.right))
            now.fold = reservedRegions(kind: .division, options: .includeInactive).first.map { DuoFold(rect: $0.frame, active: $0.isActive) }
            now.cameraBottom = reservedRegions(kind: .occlusion, options: .includeInactive)
                .filter { $0.frame.maxX > bounds.midX }.map { Double($0.frame.maxY) }.max() ?? 0
            DuoDevice.shared.report(now)
        }
    }
}
#endif

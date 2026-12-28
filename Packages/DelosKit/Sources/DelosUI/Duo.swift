import DelosCore
import DelosMedia
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// How iPhone Duo is held (docs/ARCHITECTURE.md, "iPhone Duo").
public enum DuoPose: Sendable, Equatable {
    /// The outer display: closed, or standing as a tent.
    var outer: Bool { self == .closed || self == .tent }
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
    /// The inner display's layout may take its place (``DuoUnfold``).
    public var unfolded: Bool

    public init(size: CGSize, safe: EdgeInsets = EdgeInsets(), fold: DuoFold? = nil, cameraBottom: Double = 0, unfolded: Bool = true) {
        self.unfolded = unfolded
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

    /// The same display was turned on its side or back.
    public func turned(from old: DuoWindow) -> Bool {
        pose.outer == old.pose.outer && (size.width > size.height) != (old.size.width > old.size.height)
    }

    /// The window is iPhone Duo's: a phone's, and larger than any other iPhone's (``OrientationRule/largestPhoneSide``). Known from
    /// the first layout on, before the hinge has said anything.
    public static func isDuo(phone: Bool, size: CGSize) -> Bool {
        phone && min(size.width, size.height) > OrientationRule.largestPhoneSide
    }
}

/// What the interface does with a report of iPhone Duo's window (`DelosRoot`).
enum DuoChange: Equatable {
    /// The layout is there at once.
    case set(Duo?)
    /// It comes in by the movement between the two (``DuoMotion/path(from:to:)``).
    case glide(Duo)
    /// The closed picture stands on the open display first ([first] when it is not the one shown), then it unfolds.
    case hold(first: Duo?)

    /// [shown]: the layout on the display; [started]: a window was reported before; [shellInFront]: no stream; [holding]: the closed picture stands
    /// on the open display now.
    static func plan(shown: Duo?, reported: DuoWindow?, started: Bool, shellInFront: Bool, holding: Bool) -> DuoChange {
        let next = reported.map { window in
            var window = window
            if !shellInFront { window.unfolded = true }
            return Duo(window)
        }
        guard let shown, let next, started else { return .set(next) }
        // A stream has the whole window at once: its controls are laid out anew one time only
        guard !shown.unfolded, next.unfolded, next.rail != nil, shellInFront else {
            // The held picture and an upright layout, or a stream's, have nothing in common to glide
            return holding && (next.rail == nil || !shellInFront) ? .set(next) : .glide(next)
        }
        guard shown.window != next.window, var held = reported else { return .hold(first: nil) }
        held.unfolded = false
        return .hold(first: Duo(held))
    }
}

/// When the closed display's picture may unfold over the inner display. The window changes while the device still opens (measured, iOS 27.2:
/// between 90 and 164 degrees, and with a slow hand there and back), and until it is flat iOS blurs the moving half itself. So the picture stays on
/// the trailing half until the hinge is fully open or rests partly open, which the active fold says. From then on it stays unfolded, also while
/// the device closes, until the app is on the outer display again. No angle of DELOS's own, and one timer only as a safety: a hinge that rests
/// for ``patience`` without iOS calling it open or bent (a real one a degree short, or a status missed in the background) counts as open.
struct DuoUnfold {
    static let patience = Duration.milliseconds(1500)
    private(set) var unfolded = false
    /// The hinge's own status; nil before it said anything, at the launch on the open device.
    private var fullyOpen: Bool?

    /// An update of the hinge; one without a hinge (nil: the view is between two windows) says nothing and keeps the last status.
    mutating func hinge(fullyOpen now: Bool?) { if let now { fullyOpen = now } }

    /// The hinge has rested for ``patience``.
    mutating func rested() { fullyOpen = true }

    mutating func step(_ window: DuoWindow) -> Bool {
        if window.pose.outer { unfolded = false }
        else if fullyOpen ?? true || window.fold?.active == true { unfolded = true }
        return unfolded
    }
}

/// iPhone Duo's window as the system reports it, written by ``DuoProbe`` and read by `DelosRoot` alone; nil on every other device.
@MainActor @Observable public final class DuoDevice {
    public static let shared = DuoDevice()
    public private(set) var window: DuoWindow? {
        didSet { MetalRenderer.keepsShape = window != nil }
    }
    @ObservationIgnored private var reported: DuoWindow?
    @ObservationIgnored private var pending: DuoWindow?
    @ObservationIgnored private var flush: Task<Void, Never>?
    /// A stream is in front.
    @ObservationIgnored var stream = false
    /// When the pose changed last.
    @ObservationIgnored private(set) var changed: ContinuousClock.Instant?

    /// The pose has just changed (the hold and the glide included): an item that is gone may come back in the other layout.
    var settling: Bool { changed.map { .now - $0 < .milliseconds(1500) } ?? false }
    /// As long as the system turns the display's picture.
    var changing: Bool { changed.map { .now - $0 < .milliseconds(500) } ?? false }

    /// Another screen comes in: it enters as always, whatever the pose did a moment ago. What glides already goes on.
    func screenChanged() {
        changed = nil
        DuoMotion.current = nil
    }

    /// The display was turned, and all of the interface has its new layout at once: on the outer display, and in a stream. DELOS's own screens on the
    /// inner one turn as they are, and what is on them travels then (``DuoTravel``).
    func turnsWhole(to now: DuoWindow) -> Bool { window.map { now.turned(from: $0) && (now.pose.outer || stream) } ?? false }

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
        DiagLog.i("Duo", "\(now.pose) \(Int(now.size.width)) x \(Int(now.size.height)), fold \(now.fold.map { "at \(Int($0.rect.midX)), \(Int($0.rect.midY)) \($0.active ? "active" : "flat")" } ?? "none"), camera \(Int(now.cameraBottom)), \(now.unfolded ? "unfolded" : "held")")
        // Another display's layout counts at once: the old one would stand in the new window for a frame. So does what turns
        // whole: UIKit commits the turned window with this layout pass, and what a later turn of the run loop lays out comes after it
        guard let window, window.pose.outer == now.pose.outer, !turnsWhole(to: now) else {
            pending = nil
            changed = .now
            return self.window = now
        }
        if window.pose != now.pose || window.unfolded != now.unfolded { changed = .now }
        pending = now
        guard flush == nil else { return }
        flush = Task { [weak self] in
            await Task.yield()
            guard let self else { return }
            flush = nil
            if let pending, pending != self.window { self.window = pending }
            pending = nil
        }
    }
}

/// Where things stand in one pose, in points of the window.
///
/// While the device opens, what the closed display shows stays where it is: on the trailing half of the inner one, with the same size and the
/// rail at the same place, as Apple's Home Screen does. Once it is open (``DuoUnfold``) the picture unfolds over the whole display (owner,
/// 2026-12-25): the ``column`` glides to the leading half, ``side`` appears beside it with more of the screen's content, and the library has the
/// whole of ``main``. The rail never moves. The inner display held upright has DELOS's ordinary top bar and layouts, and so has the tent.
public struct Duo: Equatable, Sendable {
    /// Stage pixels per point, the same in every pose, so nothing changes its size when the device opens (the prototype's).
    public static let pixelsPerPoint = 1.75
    /// The rail's width and the content's margin, stage pixels.
    public static let railWidth = 147.0, margin = 36.0
    /// Where a screen's content starts from the top, and what it leaves free at the bottom above the safe area (the library's count or the
    /// button hints), stage pixels.
    public static let contentTop = 150.0, contentBottom = 68.0
    /// The same unfolded, by DELOS's own rule for every screen (docs/DESIGN_SYSTEM.md of DELOS for Android, L1): 64 under the header's visible
    /// end (104) and 56 over the hints' glyphs, which reach 100 up from the display's bottom. The closed display's closer ones are approved.
    static let openTop = Compact.statusBar + ScreenInsets.gapTop, openBottom = 100.0 + ScreenInsets.gapBottom
    /// Where the rail's first item stands, stage pixels: under the outer display's camera (82 points), and there when open too.
    public static let railTop = 152.0
    /// The closed display's area, points; ``main``. The inner display is 9 points lower than the outer one, so the lower height counts.
    public static let mainSize = CGSize(width: 466, height: 669)

    public let pose: DuoPose
    public let window: CGRect
    /// Points per stage pixel.
    public let unit: Double
    /// The whole interface of DELOS, the rail included.
    public let main: CGRect
    /// Where a screen stands that is not the library: ``main`` until the device is unfolded, then its leading half, in the clamshell the half
    /// above the fold.
    public let column: CGRect
    /// The picture has unfolded over the inner display.
    public let unfolded: Bool
    /// The rail at the trailing edge of ``main``: the clock, Back, the navigation and the screen's actions. Nil where the top bar is.
    public let rail: CGRect?
    /// Between the fold and the rail, in the clamshell below the fold: more of the screen's content.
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
            unfolded = pose != .closed && now.unfolded
            // A narrower window (Split View) is the closed display's area alone
            let width = unfolded ? window.width : min(Self.mainSize.width, window.width), height = min(Self.mainSize.height, window.height)
            main = CGRect(x: window.width - width, y: 0, width: width, height: height)
            let railWidth = max(Self.railWidth * unit, pose == .closed ? now.safe.trailing : 0)
            let rail = CGRect(x: window.width - railWidth, y: 0, width: railWidth, height: height)
            self.rail = rail
            if unfolded {
                let gap = folded ?? CGRect(x: window.midX, y: 0, width: 0, height: height)
                column = CGRect(x: 0, y: 0, width: gap.minX, height: height)
                // The content's margin lies in the fold, whose other side is the air to the column
                let start = gap.maxX - Self.margin * unit
                side = CGRect(x: start, y: 0, width: rail.minX - start, height: height)
            } else {
                (column, side) = (main, nil)
            }
            lower = nil
        case .tall, .tent:
            unfolded = pose == .tall && now.unfolded
            (main, column, rail, side, lower) = (window, window, nil, nil, nil)
        case .clamshell:
            unfolded = true
            let folded = folded ?? CGRect(x: 0, y: window.midY, width: window.width, height: 0)
            let below = CGRect(x: 0, y: folded.maxY, width: window.width, height: window.height - folded.maxY)
            (main, column) = (window, CGRect(x: 0, y: 0, width: window.width, height: folded.minY))
            (rail, side, lower) = (nil, below, below)
        }
    }

    var display: DuoDisplay { pose.outer ? .outer : .inner }

    /// The device is held in [goal], as the tutorial asks for it (``LessonId/pose``): opened is every pose of the unfolded inner display.
    func holds(_ goal: DuoPose) -> Bool { goal == .open ? unfolded : pose == goal }

    /// The stage of [rect] of the window at the constant unit. In ``main`` and ``side`` beside the rail it has a Duo screen's insets; elsewhere it
    /// is an ordinary compact stage with DELOS's bars.
    public func stage(in rect: CGRect) -> Stage {
        let bottom = rect.maxY > window.maxY - 20 ? safe.bottom / unit : 0
        var stage = Stage(
            // What lies over the interface stays as the closed display has it (``layer``)
            duo: rail == nil ? nil : unfolded && rect != layer ? DuoInsets(top: Self.openTop, bottom: Self.openBottom - bottom)
                : DuoInsets(top: Self.contentTop, bottom: Self.contentBottom), size: rect.size, unit: unit,
            safe: EdgeInsets(top: 0, leading: pose == .tent ? safe.leading / unit : 0, bottom: bottom,
                             trailing: rail.map { rect.intersects($0) ? $0.width / unit : 0 } ?? (pose == .tent ? safe.trailing / unit : 0)))
        stage.hasDuoSide = rail == nil && pose != .tent
        stage.footerless = pose == .clamshell && lower.map { rect.maxY <= $0.minY } == true
        return stage
    }
}

/// The free room above and below a Duo screen's content, stage pixels: its header is one line, its status is in the rail.
public struct DuoInsets: Equatable, Sendable {
    public var top: Double
    public var bottom: Double
}

/// The device opens, bends, turns or closes. The picture of the opening is the system's: iOS keeps what was on the closed display in place, blurs
/// the moving half and sharpens it with the hinge, so nothing of DELOS moves then and DELOS adds no blur. When the device is open the picture
/// unfolds (``DuoUnfold``).
public enum DuoMotion {
    static let turn = DuoPath(curve: .bezier(startControlPoint: UnitPoint(x: 0.3, y: 0), endControlPoint: UnitPoint(x: 0.1, y: 1)), seconds: 0.4)
    /// The closed picture unfolds over the inner display.
    static let unfold = DuoPath(curve: .bezier(startControlPoint: UnitPoint(x: 0.42, y: 0.02), endControlPoint: UnitPoint(x: 0.16, y: 1)), seconds: 0.88)
    /// It stands this long on the open display first, while iOS's own blur clears.
    static let hold = Duration.milliseconds(320)
    /// The change of the pose that runs now or ran last, for what glides by a state of its own (the library's row).
    @MainActor static var current: Animation?
    /// ``Duo/side`` fades in while the column nears its place.
    @MainActor static var side: Animation { current == nil ? .easeOut(duration: 0.2) : .easeOut(duration: 0.42).delay(0.5) }

    /// Nil where nothing may glide: between the two displays.
    static func path(from old: Duo, to now: Duo) -> DuoPath? {
        if now.pose.outer || !now.unfolded { return nil }
        // Upright the layout is there from the start, so bending it is a turn
        return !old.unfolded && now.rail != nil ? unfold : turn
    }
}

extension EnvironmentValues {
    /// iPhone Duo's layout; nil on every other device.
    @Entry public var duo: Duo?
}

extension View {
    /// Puts the view at [rect] of the window, measured from its trailing edge: that edge stays in the hand when the device opens, so the change
    /// of the window moves nothing.
    func duoPlaced(_ rect: CGRect, in duo: Duo, alignment: Alignment = .topLeading) -> some View {
        environment(\.duoPlace, rect.origin)
            .frame(width: max(rect.width, 0), height: max(rect.height, 0), alignment: alignment)
            .padding(.trailing, duo.window.width - rect.maxX)
            .padding(.top, rect.minY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    /// A screen inside ``Duo/main`` stands in ``Duo/column`` with its stage; [whole]: it has the whole of it. No change on any other device.
    func duoColumn(_ duo: Duo?, whole: Bool) -> some View { modifier(DuoColumn(duo: duo, whole: whole)) }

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

private struct DuoColumn: ViewModifier {
    let duo: Duo?
    let whole: Bool
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        let area = duo.map { whole ? $0.main : $0.column }
        content
            .environment(\.stage, duo.flatMap { duo in area.map { area in
                var own = duo.stage(in: area)
                own.barReach = stage.barReach
                return own
            } } ?? stage)
            .environment(\.duoPlace, area?.origin)
            .frame(width: area?.width, height: area?.height)
            .padding(.trailing, duo.flatMap { duo in area.map { duo.main.maxX - $0.maxX } } ?? 0)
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
        private var hingeless: Bool { !hinged && silent }
        /// An update had a hinge; one in a window had none.
        private var hinged = false, silent = false
        private var unfold = DuoUnfold()
        private var rest: Task<Void, Never>?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            // In the background the time runs on while nothing is heard of the hinge: back in front it starts again
            NotificationCenter.default.addObserver(self, selector: #selector(restAgain), name: UIApplication.willEnterForegroundNotification, object: nil)
            if #available(iOS 27.1, *) {
                // The angle itself is not used: iOS says with it when the fold becomes active or inactive, and when the device is open
                addInteraction(UIHingeInteraction { [weak self] _, update in
                    guard let self else { return }
                    // Out of a window there is no hinge either, which says nothing about the device
                    if update.hinge != nil { hinged = true } else if window != nil { silent = true }
                    unfold.hinge(fullyOpen: update.hinge.map { $0.status == .fullyOpen })
                    rest?.cancel()
                    rest = nil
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
            #if DEBUG
            if let shown = DemoDuo.window { return DuoDevice.shared.report(shown) }
            #endif
            if window.windowScene?.session.role == .windowApplication { AppScene.safeArea = safeAreaInsets }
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
            now.unfolded = unfold.step(now)
            if DuoDevice.shared.turnsWhole(to: now) { turnsWhole() }
            DuoDevice.shared.report(now)
            waitForRest(held: !now.unfolded && !now.pose.outer)
        }

        /// The display turns: UIKit turns the whole interface as one picture, and inside its animation it would also move every view that is laid
        /// out meanwhile, each its own way from the old layout to the new one. Until this turn of the run loop ends nothing in the interface is
        /// animated by UIKit, and what is already on its way is in its place.
        private func turnsWhole() {
            guard UIView.areAnimationsEnabled, let host = sequence(first: self as UIView, next: \.superview).first(where: { $0.next is UIViewController }) else { return }
            for layer in host.layer.sublayers ?? [] { Self.rest(layer) }
            UIView.setAnimationsEnabled(false)
            let end = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, false, Self.beforeCommit) { _, _ in
                MainActor.assumeIsolated { UIView.setAnimationsEnabled(true) }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), end, .commonModes)
        }

        /// Core Animation commits at 2 000 000, after SwiftUI's update.
        private static let beforeCommit = 1_999_999

        private static func rest(_ layer: CALayer) {
            for key in layer.animationKeys() ?? [] where ["position", "bounds", "transform", "opacity"].contains(where: key.hasPrefix) { layer.removeAnimation(forKey: key) }
            for part in layer.sublayers ?? [] { rest(part) }
        }

        @objc private func restAgain() {
            rest?.cancel()
            rest = nil
            setNeedsLayout()
        }

        /// The picture never stays held for ever (``DuoUnfold/patience``); every update of the hinge starts the time again.
        private func waitForRest(held: Bool) {
            guard held else {
                rest?.cancel()
                return rest = nil
            }
            guard rest == nil else { return }
            rest = Task { [weak self] in
                try? await Task.sleep(for: DuoUnfold.patience)
                guard !Task.isCancelled, let self else { return }
                rest = nil
                unfold.rested()
                setNeedsLayout()
            }
        }
    }
}
#endif

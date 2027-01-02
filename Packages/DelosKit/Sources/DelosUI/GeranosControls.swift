import DelosCore
import DelosData
import Combine
import Foundation
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// What DELOS Geranos sends and plays: the stream gives the PC and the device's haptics, the preview gives nothing.
@MainActor
struct GeranosOutput {
    var send: @MainActor (ControllerState) -> Void = { _ in }
    /// The camera's mouse movement, in counts.
    var mouse: @MainActor (Int16, Int16) -> Void = { _, _ in }
    /// A finger on the console's touchpad and its place from 0 to 1 over the pad.
    var touchpad: @MainActor (TouchEventType, Float, Float) -> Void = { _, _, _ in }
    /// A press on the screen.
    var tick: @MainActor () -> Void = {}
}

/// Where a control is drawn, mm.
struct GeranosSpot: Equatable {
    var x: Float, y: Float, radius: Float

    func toward(_ to: GeranosSpot, _ share: Float) -> GeranosSpot {
        GeranosSpot(x: x + (to.x - x) * share, y: y + (to.y - y) * share, radius: radius + (to.radius - radius) * share)
    }
}

/// DELOS Geranos over a stream (`GeranosControls` of DELOS for Android; docs/gui/GERANOS.md there): it owns every finger that no one
/// else took (``GeranosTouch``) and holds what ``GeranosCanvas`` draws. Touches come in points of the view it is laid out on.
@MainActor
@Observable
final class GeranosControls {
    private(set) var settings: GeranosSettings
    /// Every row of its page as the stream has them now (``GeranosPrefs/keys``).
    private(set) var values: StreamSettings
    /// Whether they are over the stream, as gamepads come and go and the stream menu's switch asks.
    private(set) var presence: GeranosPresence
    /// They came or went; what they held is let go already.
    @ObservationIgnored var moved: @MainActor () -> Void = {}
    /// Reduced motion: they come and go at once.
    @ObservationIgnored var still = false
    /// How far they are on their way in, 0 to 1, for all of them. On their way out they take no finger and no room.
    @ObservationIgnored private(set) var entered = 0.0
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private let settle: Duration
    /// Where the controls that show stand, points of the view, the sticks at rest too: what else lies on their part of the window keeps clear
    /// of them (``StreamDuoStrip``).
    private(set) var places: [CGRect] = []
    /// ``places`` while the controls show: switched off, or with a controller, they are laid out but take no room.
    var shownPlaces: [CGRect] { visible ? places : [] }
    /// Where the view stands in the window, points.
    private(set) var origin = CGPoint.zero
    /// The middle of their row at the top, points of the view: what else stands in that row shares it.
    private(set) var top: CGFloat = 0
    /// Counts what changed the picture: the canvas draws again. A finger that rests changes nothing (``redraw(anew:)``).
    private(set) var frame = 0
    @ObservationIgnored private var drawn = Held()
    @ObservationIgnored var output: GeranosOutput
    @ObservationIgnored let playStation: Bool
    @ObservationIgnored private let console: Bool

    @ObservationIgnored private(set) var touch: GeranosTouch?
    /// How visible each control is, 0 to 1: a hidden button grows out of its place.
    @ObservationIgnored private(set) var shown: [Float] = []
    /// The controls in ``places``, a bit each.
    @ObservationIgnored private var placed = 0
    @ObservationIgnored private(set) var pointsPerMm: CGFloat = 1
    @ObservationIgnored private(set) var insetLeft: CGFloat = 0
    /// The view they are laid out on, points: the touches come in its coordinates.
    @ObservationIgnored private(set) var size = CGSize.zero
    @ObservationIgnored private var insets = EdgeInsets()
    @ObservationIgnored private var fold: ClosedRange<CGFloat>?
    /// What ``makeRoom(_:least:glide:)`` was asked for, points of the view.
    @ObservationIgnored private var room: (want: CGFloat, least: CGFloat) = (0, 0)
    /// Where the controls glide from, then the sticks, mm; [glided] of 1 on their way.
    @ObservationIgnored private var from: [GeranosSpot] = []
    @ObservationIgnored private var glided = 1.0
    /// The state the controls hold, as the PC gets it.
    @ObservationIgnored private(set) var state = ControllerState()
    /// Where the console knows a finger on its touchpad.
    @ObservationIgnored private var padSent: (x: Float, y: Float)?
    /// The finger that is the stream menu's (``beginsMenuSwipe(_:at:)``).
    @ObservationIgnored private var menuFinger: Int?
    @ObservationIgnored private var retransmit: Task<Void, Never>?
    #if os(iOS)
    @ObservationIgnored private var link: GeranosLink?
    #endif
    @ObservationIgnored private var lastFrame: Double?

    private static let resends = 3
    private static let resendMs = 25
    private static let firstFrame: Float = 0.008
    /// A frame that took longer turns the camera no farther than this.
    private static let longestFrame: Float = 0.05
    /// How fast a control appears: about 200 ms.
    private static let reveal: Float = 18
    /// The mouse's way for one mm of swipe.
    private static let countsPerMm: Float = 12

    /// `console`: a stream of a console that is no `playStation`.
    init(values: StreamSettings, playStation: Bool = false, console: Bool = false, gamepads: Int = 0, settle: Duration = GeranosPresence.settle,
         output: GeranosOutput = GeranosOutput()) {
        self.values = values
        self.playStation = playStation
        self.console = playStation || console
        self.output = output
        self.settle = settle
        settings = Self.settings(values, playStation: playStation, console: self.console)
        presence = GeranosPresence(on: values.bool(.geranos), onlyWithout: values.bool(.geranosOnlyWithout), gamepads: gamepads)
        entered = presence.shown ? 1 : 0
    }

    /// A console has no mouse, and a PlayStation a touchpad to click.
    private static func settings(_ values: StreamSettings, playStation: Bool, console: Bool) -> GeranosSettings {
        var settings = GeranosPrefs.read(values)
        if console { settings.camera = .stick }
        if playStation { settings.touchpad = true }
        return settings
    }

    /// Whether they show.
    var visible: Bool { presence.shown }

    var opacity: Double { Double(min(max(values.int(.geranosOpacity), 0), 100)) / 100 }

    // MARK: Showing

    /// This many gamepads are there now. The last one's going counts once it stayed away for a while.
    func setGamepads(_ count: Int) {
        settling?.cancel()
        settling = nil
        var away = false
        change { away = $0.seen(count) }
        guard away else { return }
        settling = Task { [weak self, settle] in
            do { try await Task.sleep(for: settle) } catch { return }
            self?.change { $0.settled() }
        }
    }

    private func change(_ edit: (inout GeranosPresence) -> Void) {
        var next = presence
        edit(&next)
        guard next != presence else { return }
        let was = visible
        // What they hold is let go as the player they still are
        if was, !next.shown { release() }
        presence = next
        guard visible != was else { return }
        if still { entered = visible ? 1 : 0 }
        redraw(anew: true)
        moved()
        wake()
    }

    /// The stream menu's page: a row's new [value], at once. Its switch puts the controls over the stream, beside a gamepad too, or takes them away; another
    /// row lays them out again (`GeranosOnStream.set`). False where the settings stay as they were (``GeranosPresence/choose(_:)``).
    @discardableResult
    func set(_ key: SettingKey, _ value: StoredSetting) -> Bool {
        let on = presence.on
        if key == .geranos {
            change { $0.choose(value.bool == true) }
            values.set(.geranos, .bool(presence.on))
            return presence.on != on
        }
        values.set(key, value)
        if key == .geranosOnlyWithout {
            change { $0.onlyWithout = values.bool(.geranosOnlyWithout) }
        } else {
            settings = Self.settings(values, playStation: playStation, console: console)
            layOut()
        }
        return true
    }

    // MARK: Layout

    /// The view's [size] in points and its [origin] in the window, the band of a camera cutout or rounded corner [insets], the panel's millimetres per point, and an
    /// upright fold of iPhone Duo across the view, points.
    func layOut(size: CGSize, origin: CGPoint = .zero, insets: EdgeInsets, mmPerPoint: Double?, fold: ClosedRange<CGFloat>? = nil) {
        if origin != self.origin { self.origin = origin }
        let points = CGFloat(1 / (mmPerPoint ?? 25.4 / 160))
        guard size != self.size || insets != self.insets || points != pointsPerMm || fold != self.fold || touch == nil else { return }
        self.size = size
        self.fold = fold
        self.insets = insets
        pointsPerMm = points
        layOut()
    }

    private func layOut() {
        release()
        guard size.width > 0, size.height > 0 else { return }
        insetLeft = insets.leading
        glided = 1
        let layout = layout()
        top = CGFloat(layout.top) * pointsPerMm
        let next = GeranosTouch(layout) { [weak self] _ in
            guard let self, values.bool(.geranosHaptics) else { return }
            output.tick()
        }
        touch = next
        shown = layout.controls.map { next.shown($0) ? 1 : 0 }
        placed = 0
        findPlaces()
        redraw(anew: true)
        if entered != (visible ? 1 : 0) { wake() }
    }

    private func layout() -> GeranosLayout {
        GeranosLayout(
            width: Float((size.width - insets.leading - insets.trailing) / pointsPerMm), height: Float((size.height - insets.bottom) / pointsPerMm),
            settings: settings,
            fold: fold.map { Float(($0.lowerBound - insets.leading) / pointsPerMm)...Float(($0.upperBound - insets.leading) / pointsPerMm) },
            room: GeranosRoom(want: Float(room.want / pointsPerMm), least: Float(room.least / pointsPerMm)))
    }

    /// The compact statistics have the upper [want] points of the view, in need no more than [least]; 0: none. The controls make room for them (design
    /// system, L19) and have their new ``places`` at once; they are drawn on the way there, without [glide] not. A held one stays held.
    func makeRoom(_ want: CGFloat, least: CGFloat, glide: Bool) {
        guard want != room.want || least != room.least else { return }
        room = (want, least)
        guard let touch else { return }
        let drawn = spots, next = layout()
        touch.move(to: next)
        top = CGFloat(next.top) * pointsPerMm
        guard Self.rests(next) != drawn else { return }
        from = drawn
        glided = glide && visible ? 0 : 1
        placed = 0
        findPlaces()
        redraw(anew: true)
        wake()
    }

    /// Where the controls of [layout] stand, then its sticks at rest.
    private static func rests(_ layout: GeranosLayout) -> [GeranosSpot] {
        let stick = GeranosLayout.stick * layout.scale
        return layout.controls.map { GeranosSpot(x: $0.x, y: $0.y, radius: $0.radius) }
            + [GeranosSpot(x: layout.stickX, y: layout.stickY, radius: stick), GeranosSpot(x: layout.rightX, y: layout.rightY, radius: stick)]
    }

    /// Where they are drawn now, mm: on their way after ``makeRoom(_:least:glide:)``. A held stick is where the thumb has it.
    var spots: [GeranosSpot] {
        guard let touch else { return [] }
        let to = Self.rests(touch.layout)
        guard glided < 1, from.count == to.count else { return to }
        let share = Float(Motion.easeOut(glided))
        return zip(from, to).map { $0.toward($1, share) }
    }

    /// Only once another control shows (the drawer) or they moved: the views that read ``places`` are not drawn anew at every touch.
    private func findPlaces() {
        guard let touch else { return }
        let layout = touch.layout
        let now = layout.controls.indices.reduce(0) { touch.shown(layout.controls[$1]) ? $0 | 1 << $1 : $0 }
        guard now != placed else { return }
        placed = now
        func box(_ x: Float, _ y: Float, _ radius: Float) -> CGRect {
            let side = CGFloat(2 * radius) * pointsPerMm
            return CGRect(x: insetLeft + CGFloat(x - radius) * pointsPerMm, y: CGFloat(y - radius) * pointsPerMm, width: side, height: side)
        }
        let stick = GeranosLayout.stick * layout.scale
        places = layout.controls.indices.filter { now & 1 << $0 != 0 }.map { layout.controls[$0] }.map { box($0.x, $0.y, $0.radius) }
            + [box(layout.stickX, layout.stickY, stick)] + (layout.look ? [] : [box(layout.rightX, layout.rightY, stick)])
    }

    // MARK: Drawing

    /// What the fingers change of the picture: the controls that are down and those that stay down by themselves, a bit each, and the sticks.
    private struct Held: Equatable {
        var on = 0, latched = 0
        var left: GeranosStick?, right: GeranosStick?
    }

    /// Whether [control] is drawn as pressed.
    static func isOn(_ control: GeranosControl, _ touch: GeranosTouch) -> Bool {
        touch.isDown(control.button) || (control.button == .more && touch.open) || (control.button == .touchpad && touch.padHeld)
    }

    /// Has the canvas draw again if a finger changed the picture, or [anew]: the controls moved, appear or go.
    private func redraw(anew: Bool = false) {
        var now = Held()
        if let touch {
            for (i, control) in touch.layout.controls.enumerated() {
                if Self.isOn(control, touch) { now.on |= 1 << i }
                if touch.isLatched(control.button) { now.latched |= 1 << i }
            }
            (now.left, now.right) = (touch.left, touch.right)
        }
        guard anew || now != drawn else { return }
        drawn = now
        frame &+= 1
    }

    // MARK: Touches

    enum Phase: Sendable { case began, moved, ended, cancelled }

    /// A finger [id] at [point] (points of the view) at [time] (ms). True when it is this layer's: every finger that begins while
    /// the controls are up.
    @discardableResult
    func touch(_ id: Int, _ phase: Phase, at point: CGPoint, time: Double) -> Bool {
        guard let touch else { return false }
        if id == menuFinger {
            if phase == .ended || phase == .cancelled { menuFinger = nil }
            return true
        }
        let x = Float((point.x - insetLeft) / pointsPerMm), y = Float(point.y / pointsPerMm), now = Int(time)
        switch phase {
        case .began:
            guard visible else { return false }
            touch.down(id, x, y, now: now)
        case .moved, .ended, .cancelled:
            guard touch.owns(id) else { return false }
            if phase == .moved { touch.move(id, x, y, now: now) } else { touch.up(id, now: now, canceled: phase == .cancelled) }
        }
        // A press goes out with its touch, not with the next frame
        send()
        findPlaces()
        redraw()
        wake()
        return true
    }

    /// Whether the first finger [id], at [point] of the view, begins the stream menu's swipe. It is then no finger of these controls: it moves neither the
    /// stick nor the camera. Nil while they are hidden.
    func beginsMenuSwipe(_ id: Int, at point: CGPoint) -> Bool? {
        menuFinger = nil
        guard visible, let touch else { return nil }
        let begins = touch.layout.beginsMenuSwipe(Float((point.x - insetLeft) / pointsPerMm), Float(point.y / pointsPerMm), shown: touch.shown)
        if begins { menuFinger = id }
        return begins
    }

    /// Lets every finger and button go (the stream menu, Picture in Picture, the controls went away).
    func release() {
        touch?.reset()
        send()
        findPlaces()
        redraw()
    }

    /// The stream or the preview is over.
    func stop() {
        release()
        retransmit?.cancel()
        #if os(iOS)
        link?.stop()
        link = nil
        #endif
    }

    // MARK: Frames

    private func wake() {
        #if os(iOS)
        guard link == nil else { return }
        lastFrame = nil
        link = GeranosLink { [weak self] timestamp in
            guard let self else { return false }
            let more = step(at: timestamp)
            if !more { link = nil }
            return more
        }
        #endif
    }

    /// One display frame at [timestamp] (seconds of the touches' clock): true while something still moves.
    func step(at timestamp: Double) -> Bool {
        guard let touch else { return false }
        let seconds = lastFrame.map { min(max(Float(timestamp - $0), 0), Self.longestFrame) } ?? Self.firstFrame
        lastFrame = timestamp
        touch.tick(seconds, now: Int(timestamp * 1000))
        send()
        findPlaces()
        var moving = glided < 1
        if moving { glided = min(glided + Double(seconds) * 1000 / Motion.fade, 1) }
        let entry: Double = visible ? 1 : 0
        if entered != entry {
            moving = true
            entered += (entry - entered) * Double(min(seconds * Self.reveal, 1))
            if abs(entry - entered) < 0.01 { entered = entry }
        }
        for (i, control) in touch.layout.controls.enumerated() {
            let goal: Float = touch.shown(control) ? 1 : 0
            guard shown[i] != goal else { continue }
            moving = true
            shown[i] += (goal - shown[i]) * min(seconds * Self.reveal, 1)
            if abs(goal - shown[i]) < 0.01 { shown[i] = goal }
        }
        redraw(anew: moving)
        return touch.busy || moving
    }

    // MARK: Sending

    private func send() {
        guard let touch else { return }
        let dx = (touch.mouseX * Self.countsPerMm).rounded(.towardZero), dy = (touch.mouseY * Self.countsPerMm).rounded(.towardZero)
        if dx != 0 || dy != 0 {
            output.mouse(Int16(clamping: Int(dx)), Int16(clamping: Int(dy)))
            touch.takeMouse(dx / Self.countsPerMm, dy / Self.countsPerMm)
        }
        // The finger is on the pad before its click and leaves it after
        if touch.padHeld, padSent == nil || padSent! != (touch.padX, touch.padY) {
            output.touchpad(padSent == nil ? .down : .move, touch.padX, touch.padY)
            padSent = (touch.padX, touch.padY)
        }
        defer {
            if !touch.padHeld, let at = padSent {
                padSent = nil
                output.touchpad(.up, at.x, at.y)
            }
        }
        let next = Self.state(touch, playStation: playStation)
        guard next != state else { return }
        state = next
        output.send(next)
        // A lost packet must not leave a stick or a button held: the last state goes out three more times
        retransmit?.cancel()
        retransmit = Task { [weak self] in
            for _ in 0..<Self.resends {
                do { try await Task.sleep(for: .milliseconds(Self.resendMs)) } catch { return }
                self?.output.send(next)
            }
        }
    }

    /// The controls as the PC gets them.
    static func state(_ touch: GeranosTouch, playStation: Bool) -> ControllerState {
        var state = ControllerState()
        for button in GeranosButton.allCases where touch.isDown(button) {
            if let flag = flag(button, playStation: playStation) { state.buttons.insert(flag) }
        }
        state.leftStickX = axis(touch.left.x)
        state.leftStickY = axis(-touch.left.y)
        state.rightStickX = axis(touch.rightX)
        state.rightStickY = axis(-touch.rightY)
        state.leftTrigger = touch.isDown(.lt) ? 0xFF : 0
        state.rightTrigger = touch.isDown(.rt) ? 0xFF : 0
        return state
    }

    /// The PC's flag of [button]; the triggers are analog and the drawer's button is ours.
    static func flag(_ button: GeranosButton, playStation: Bool) -> ControllerButtons? {
        switch button {
        case .a: .a
        case .b: .b
        case .x: .x
        case .y: .y
        case .lb: .leftShoulder
        case .rb: .rightShoulder
        case .l3: .leftStick
        case .r3: .rightStick
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        // Create is the misc button of a PlayStation stream
        case .back: playStation ? .misc : .back
        case .start: .play
        case .guide: .special
        case .touchpad: .touchpad
        case .lt, .rt, .more: nil
        }
    }

    private static func axis(_ value: Float) -> Int16 { Int16(min(max(value, -1), 1) * 0x7FFE) }

    /// What a button says; nil for the cross, which gets an arrow. An icon of the icon font is one private-use character.
    static func label(_ button: GeranosButton, playStation: Bool) -> String? {
        switch button {
        case .a: playStation ? Symbols.faceCross : "A"
        case .b: playStation ? Symbols.faceCircle : "B"
        case .x: playStation ? Symbols.faceSquare : "X"
        case .y: playStation ? Symbols.faceTriangle : "Y"
        case .lb: playStation ? "L1" : "LB"
        case .rb: playStation ? "R1" : "RB"
        case .lt: playStation ? "L2" : "LT"
        case .rt: playStation ? "R2" : "RT"
        case .l3: "L3"
        case .r3: "R3"
        case .up, .down, .left, .right: nil
        case .back: playStation ? Symbols.padDualsenseCreate : Symbols.filterNone
        case .guide: playStation ? Symbols.padDualsensePs : Symbols.home
        case .start: playStation ? Symbols.padDualsenseOptions : Symbols.menu
        case .touchpad: Symbols.touchpad
        case .more: Symbols.moreHoriz
        }
    }
}

/// DELOS Geranos drawn in the on-screen controls' style (``OscStyle``), over the whole view. Draws only: the touches reach
/// ``GeranosControls`` from the stream's video surface or ``GeranosTouchSurface``.
struct GeranosCanvas: View {
    let controls: GeranosControls
    /// The picture (and so its touches) keeps beside the camera cutout: the controls lie on the picture alone.
    var besideCutout = false
    /// The view is a part of the window that has no cutout (iPhone Duo's room for the controls).
    var apart = false
    /// An upright fold of iPhone Duo's window across the view.
    var fold: ClosedRange<CGFloat>?
    @Environment(\.displayScale) private var displayScale
    @Environment(\.delosOverVideoColors) private var colors

    var body: some View {
        GeometryReader { geometry in
            Canvas { g, _ in
                _ = controls.frame
                draw(&g)
            }
            .onAppear { layOut(geometry) }
            .onChange(of: geometry.size) { _, _ in layOut(geometry) }
            .onChange(of: fold) { _, _ in layOut(geometry) }
            #if os(iOS)
            // Turned around, the cutout changes its side and nothing else does
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification).delay(for: .milliseconds(500), scheduler: RunLoop.main)) { _ in
                layOut(geometry)
            }
            #endif
        }
        .streamRoom(besideCutout: besideCutout, divided: apart)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func layOut(_ geometry: GeometryProxy) {
        var insets = EdgeInsets()
        #if os(iOS)
        // The window's own safe area: a container of this view may have ignored it already
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        if !apart, let scene, let window = scene.keyWindow ?? scene.windows.first {
            let safe = window.safeAreaInsets
            insets = Self.cutout(
                EdgeInsets(top: safe.top, leading: safe.left, bottom: safe.bottom, trailing: safe.right),
                islandLeft: scene.effectiveGeometry.interfaceOrientation == .landscapeRight,
                islandRight: scene.effectiveGeometry.interfaceOrientation == .landscapeLeft,
                frame: geometry.frame(in: .global), window: window.bounds.width)
        }
        #endif
        controls.layOut(size: geometry.size, origin: geometry.frame(in: .global).origin, insets: insets, mmPerPoint: PanelSize.current(displayScale: displayScale), fold: fold)
    }

    /// The part of the view at [frame] in a [window] wide window that a camera cutout takes, on the side it is on (Android's display cutout
    /// insets; iOS reports the same [safe] area on both sides of a landscape iPhone).
    static func cutout(_ safe: EdgeInsets, islandLeft: Bool, islandRight: Bool, frame: CGRect, window: CGFloat) -> EdgeInsets {
        EdgeInsets(
            top: 0, leading: islandLeft ? max(0, safe.leading - frame.minX) : 0, bottom: 0,
            trailing: islandRight ? max(0, safe.trailing - (window - frame.maxX)) : 0)
    }

    private func draw(_ g: inout GraphicsContext) {
        guard controls.entered > 0, let touch = controls.touch else { return }
        let style = OscStyle(colors: colors, stroke: 1)
        let mm = controls.pointsPerMm
        let opacity = controls.opacity
        let spots = controls.spots
        g.translateBy(x: controls.insetLeft, y: 0)
        for (i, control) in touch.layout.controls.enumerated() {
            let shown = CGFloat(controls.shown[i]) * controls.entered
            guard shown > 0 else { continue }
            let on = GeranosControls.isOn(control, touch)
            let radius = CGFloat(spots[i].radius) * mm * (0.7 + 0.3 * shown) * (on ? 0.94 : 1)
            let center = CGPoint(x: CGFloat(spots[i].x) * mm, y: CGFloat(spots[i].y) * mm)
            var layer = g
            layer.translateBy(x: center.x - radius, y: center.y - radius)
            style.button(&layer, width: radius * 2, height: radius * 2,
                         label: GeranosControls.label(control.button, playStation: controls.playStation), pressed: on, opacity: opacity * Double(shown))
            switch control.button {
            case .up: style.arrow(&layer, radius: radius, dx: 0, dy: -1, pressed: on, opacity: opacity * Double(shown))
            case .down: style.arrow(&layer, radius: radius, dx: 0, dy: 1, pressed: on, opacity: opacity * Double(shown))
            case .left: style.arrow(&layer, radius: radius, dx: -1, dy: 0, pressed: on, opacity: opacity * Double(shown))
            case .right: style.arrow(&layer, radius: radius, dx: 1, dy: 0, pressed: on, opacity: opacity * Double(shown))
            default: break
            }
            if touch.isLatched(control.button) { style.latch(&g, center: center, radius: radius, opacity: opacity * controls.entered) }
        }
        let count = touch.layout.controls.count
        stick(&g, touch.left, at: spots[count], style: style, opacity: opacity * controls.entered)
        if let right = touch.right { stick(&g, right, at: spots[count + 1], style: style, opacity: opacity * controls.entered) }
    }

    private func stick(_ g: inout GraphicsContext, _ stick: GeranosStick, at spot: GeranosSpot, style: OscStyle, opacity: Double) {
        let mm = controls.pointsPerMm
        let reach = hypot(stick.x, stick.y)
        let k = CGFloat(reach > 1 ? 1 / reach : 1)
        let center = CGPoint(x: CGFloat(stick.held ? stick.baseX : spot.x) * mm, y: CGFloat(stick.held ? stick.baseY : spot.y) * mm), radius = CGFloat(spot.radius) * mm * (0.7 + 0.3 * controls.entered)
        let travel = CGFloat(GeranosStick.travel) * mm
        style.stick(
            &g, center: center, outer: radius,
            knob: CGPoint(x: center.x + CGFloat(stick.x) * k * travel, y: center.y + CGFloat(stick.y) * k * travel), knobRadius: radius / 2,
            active: stick.held, opacity: opacity)
    }
}

#if os(iOS)
/// The display's frames while the controls move, at the display's full rate.
@MainActor
private final class GeranosLink: NSObject {
    private var link: CADisplayLink?
    private let frame: (Double) -> Bool

    init(_ frame: @escaping (Double) -> Bool) {
        self.frame = frame
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(step))
        let most = Float(UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen.maximumFramesPerSecond }.first ?? 60)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, most), maximum: most, preferred: most)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        if !frame(link.timestamp) { stop() }
    }

    func stop() {
        link?.invalidate()
        link = nil
    }
}

/// The tick of a press on the screen (Android's `HapticFeedbackConstants.VIRTUAL_KEY`); nothing on a device without a Taptic Engine.
@MainActor
final class GeranosHaptics {
    private let generator = UIImpactFeedbackGenerator(style: .light)

    func tick() {
        generator.impactOccurred()
        generator.prepare()
    }
}

/// The touches of DELOS Geranos where nothing else takes them (the preview).
struct GeranosTouchSurface: UIViewRepresentable {
    let controls: GeranosControls

    func makeUIView(context: Context) -> GeranosTouchView {
        let view = GeranosTouchView()
        view.controls = controls
        return view
    }

    func updateUIView(_ view: GeranosTouchView, context: Context) { view.controls = controls }

    final class GeranosTouchView: UIView {
        var controls: GeranosControls?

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

        private func report(_ touches: Set<UITouch>, _ phase: GeranosControls.Phase) {
            for touch in touches {
                controls?.touch(ObjectIdentifier(touch).hashValue, phase, at: touch.location(in: self), time: touch.timestamp * 1000)
            }
        }
    }
}
#endif

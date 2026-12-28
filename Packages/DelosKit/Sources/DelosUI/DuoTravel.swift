import SwiftUI
#if os(iOS)
import UIKit
#endif

// How elements get from one layout of iPhone Duo to the next (docs/ARCHITECTURE.md, "From one layout to another").
//
// A screen, or a part of it, that lays itself out anew is a scene (``View/duoTravels(_:)``): its new layout is there at once, and every element with an
// id (``View/duoTravel(_:look:size:anchor:)``) is drawn where it stood and moves from there to its new place, one clock for all of them. Nothing is
// laid out again on the way but what grows with its element (``DuoSurface``).

// MARK: The logic

/// The part of the window a scroll view's content is seen in, points: whole between the two fades, gone outside them.
struct DuoCut: Equatable, Sendable {
    var rect: CGRect
    /// How far the fades reach in from [rect]'s top and bottom.
    var top = 0.0, bottom = 0.0
    /// The same from its trailing side: a row that goes on there.
    var trailing = 0.0
    /// The same from its leading side.
    var leading = 0.0

    /// Whether so much of [frame] is seen that it counts as being on the display.
    func shows(_ frame: CGRect) -> Bool {
        let start = max(frame.minY, rect.minY + top / 2), end = min(frame.maxY, rect.maxY - bottom / 2)
        return end - start >= min(20, frame.height / 2) && frame.maxX > rect.minX && frame.minX < rect.maxX - (trailing > 0 ? trailing / 2 + min(20, frame.width / 2) : 0)
    }

    /// Whether a fade or an edge takes a part of [frame].
    func cuts(_ frame: CGRect) -> Bool { frame.minY < rect.minY + top || frame.maxY > rect.maxY - bottom || trailing > 0 && frame.maxX > rect.maxX - trailing }

    /// On the way from [old]: it opens before the elements need the room and closes with them.
    static func between(_ old: DuoCut, _ now: DuoCut, at way: Double) -> DuoCut {
        let opens = min(way / 0.3, 1)
        func edge(_ a: Double, _ b: Double, opening: Bool) -> Double { a + (b - a) * (opening ? opens : way) }
        let low = edge(old.rect.maxY, now.rect.maxY, opening: now.rect.maxY > old.rect.maxY)
        let high = edge(old.rect.minY, now.rect.minY, opening: now.rect.minY < old.rect.minY)
        let left = edge(old.rect.minX, now.rect.minX, opening: now.rect.minX < old.rect.minX)
        let right = edge(old.rect.maxX, now.rect.maxX, opening: now.rect.maxX > old.rect.maxX)
        return DuoCut(rect: CGRect(x: left, y: high, width: right - left, height: low - high),
                      top: edge(old.top, now.top, opening: false), bottom: edge(old.bottom, now.bottom, opening: false),
                      trailing: edge(old.trailing, now.trailing, opening: false))
    }

    /// A row that scrolls sideways moves with its elements, so its ends stay over the same ones.
    static func moving(_ old: DuoCut, _ now: DuoCut, at way: Double) -> DuoCut {
        func mixed(_ a: Double, _ b: Double) -> Double { a + (b - a) * way }
        return DuoCut(rect: CGRect(x: mixed(old.rect.minX, now.rect.minX), y: mixed(old.rect.minY, now.rect.minY),
                                   width: mixed(old.rect.width, now.rect.width), height: mixed(old.rect.height, now.rect.height)),
                      trailing: mixed(old.trailing, now.trailing), leading: mixed(old.leading, now.leading))
    }
}

/// An element at rest in one layout.
struct DuoStand: Equatable {
    /// Points of the window.
    var rect: CGRect
    /// How large its text or picture is drawn, in a unit of its own; another size in the next layout scales it on the way.
    var size = 1.0
    /// What it looks like: another one is another text, or the same in other lines.
    var look: AnyHashable?
    /// It is a text as wide as its lines: another size is other lines.
    var wraps = false
    /// The scroll view it is in, by its name.
    var room = ""
    var cut: DuoCut?
    /// That scroll view shows what comes in from outside of it on the way (``DuoRoomGate``).
    var opens = false
    /// What it steps back with when another one crosses: a circle and its label.
    var pair: String?
    /// It steps back for every other one, however short its way is.
    var yields = false
    /// How much larger what is around it draws it (a focused card's lift): [rect] and [size] have that in them.
    var zoom = 1.0

    var seen: Bool { cut?.shows(rect) ?? true }
    /// Whether [next] shows it in another look.
    func turns(_ next: DuoStand) -> Bool { next.look != look || wraps && Self.differs(rect.size, next.rect.size, scale: size / next.size) }

    static func differs(_ a: CGSize, _ b: CGSize, scale: Double) -> Bool { abs(a.width - b.width * scale) > 2 || abs(a.height - b.height * scale) > 2 }

    /// The part of it that is on the display.
    var shown: CGRect { cut.map { rect.intersection($0.rect) } ?? rect }
}

/// One element's way at one moment.
struct DuoTrip: Equatable, Sendable {
    /// Where it was; nil: it was nowhere to be seen and appears in its place.
    var from: CGRect?
    /// How much larger it was.
    var scale = 1.0
    /// How much of the way is behind it, 0 to 1.
    var way: Double
    var anchor = UnitPoint.topLeading
    /// The part of the way on which its path crosses another element's: it is not seen then.
    var dims: ClosedRange<Double>?
    /// Its look is another one: the old one leaves before the new one comes. [surface]: what it stands on is the same and stays (``DuoSurface``).
    var turns = false
    var surface = false
    /// It comes to another part of the screen. [emerges]: out of a scroll view's edge or under one, so what is seen of its old place (``DuoLeaving``) goes
    /// with it.
    var moves = false
    var emerges = false
    /// Where it appears or leaves, travellers pass until this share of the way.
    var clear = 0.5
    /// ``DuoStand/zoom`` in the new layout.
    var zoom = 1.0

    static func ramp(_ way: Double, _ start: Double, _ end: Double) -> Double { min(max((way - start) / (end - start), 0), 1) }

    private var middle: Double {
        dims.map { 1 - Self.ramp(way, max($0.lowerBound - 0.25, 0), max($0.lowerBound, 0.1)) + Self.ramp(way, min($0.upperBound + 0.03, 0.98), min($0.upperBound + 0.25, 1)) } ?? 1
    }

    /// The element's opacity.
    var opacity: Double {
        guard from != nil else { return Self.ramp(way, clear, min(clear + 0.4, 1)) }
        return middle * (emerges ? Self.ramp(way, 0, 0.4) : 1) * (surface ? 1 : ink)
    }

    /// The opacity of a text that is laid out in other lines, [size] large.
    func lines(_ size: CGSize) -> Double { from.map { DuoStand.differs($0.size, size, scale: scale) } == true ? Self.ramp(way, 0.3, 0.7) : 1 }

    /// The opacity of what is new on it.
    var ink: Double { turns ? Self.ramp(way, 0.3, 0.7) : 1 }

    /// The opacity of its old look, and of an element that leaves.
    var oldOpacity: Double { middle * (1 - Self.ramp(way, 0, min(max(clear, 0.1), 0.4))) }

    /// How large it is now, of [rest] at the end (points, before its scale).
    func size(_ rest: CGSize) -> CGSize {
        guard let from else { return rest }
        let left = 1 - way, scale = scale * zoom
        return CGSize(width: rest.width + (from.width / scale - rest.width) * left, height: rest.height + (from.height / scale - rest.height) * left)
    }

    /// The scale it is drawn with now.
    var drawn: Double { from == nil ? 1 : 1 + (scale - 1) * (1 - way) }

    /// The offset, in points of the window, that puts an element laid out at [rect] where it is now, and its scale there.
    func place(_ rect: CGRect) -> (offset: CGSize, scale: Double) {
        guard let from else { return (.zero, 1) }
        let left = 1 - way
        return (CGSize(width: (from.minX - rect.minX + anchor.x * (from.width - rect.width)) * left,
                       height: (from.minY - rect.minY + anchor.y * (from.height - rect.height)) * left), drawn)
    }
}

/// Which elements travel, and which of them step back for the others.
enum DuoWays {
    /// Seen in both layouts.
    static func travelling(_ old: [String: DuoStand], _ now: [String: DuoStand]) -> Set<String> {
        Set(old.filter { id, stand in stand.seen && now[id]?.seen == true }.keys)
    }

    /// What is drawn once more in its old look and fades: it leaves, looks different now or has moved to another part of the screen.
    static func leaving(_ old: [String: DuoStand], _ now: [String: DuoStand]) -> [String] {
        old.filter { id, stand in
            guard stand.seen else { return false }
            guard let next = now[id] else { return true }
            return stand.turns(next) || emerges(stand, next)
        }.keys.sorted()
    }

    /// Whether an element that goes from [old] to another part of the screen comes out of an edge or goes under one.
    static func emerges(_ old: DuoStand, _ now: DuoStand) -> Bool {
        guard old.room != now.room else { return false }
        return old.cut?.cuts(old.rect) == true || now.cut.map { !now.opens || $0.cuts(now.rect) } == true
    }

    /// The elements that would cross another one on the way though they stand clear of it before and after, and on which part of the way. The one that
    /// moves least keeps its way free, so of two that cross the farther traveller fades; two that both step back do so while they meet, too.
    static func crossing(_ old: [String: DuoStand], _ now: [String: DuoStand]) -> [String: ClosedRange<Double>] {
        let ways = travelling(old, now).map { (id: $0, pair: now[$0]!.pair ?? $0, yields: now[$0]!.yields, from: old[$0]!.shown, to: now[$0]!.shown) }
            .sorted { a, b in
                if a.yields != b.yields { return b.yields }
                let (x, y) = (length(a.from, a.to), length(b.from, b.to))
                return x == y ? a.id < b.id : x < y
            }
        var back: [String: ClosedRange<Double>] = [:]
        for (index, way) in ways.enumerated() {
            for other in ways[..<index] where other.pair != way.pair {
                let met = meet((other.from, other.to), (way.from, way.to)).filter { back[other.pair]?.contains($0) != true }
                guard let first = met.min(), let last = met.max() else { continue }
                back[way.pair] = min(first, back[way.pair]?.lowerBound ?? 1)...max(last, back[way.pair]?.upperBound ?? 0)
            }
        }
        return ways.reduce(into: [:]) { $0[$1.id] = back[$1.pair] }
    }

    /// How much of the way the travellers take over [rect]: they first reach it at [reached] and leave it for good at [left].
    static func over(_ rect: CGRect, _ old: [String: DuoStand], _ now: [String: DuoStand]) -> (reached: Double, left: Double) {
        let steps = stride(from: 0.0, through: 1, by: 0.05), over = travelling(old, now).flatMap { id in
            steps.filter { overlap(rect, between(old[id]!.shown, now[id]!.shown, at: $0)) }
        }
        return (over.min() ?? 1, over.max() ?? 0)
    }

    static func between(_ a: CGRect, _ b: CGRect, at way: Double) -> CGRect {
        CGRect(x: a.minX + (b.minX - a.minX) * way, y: a.minY + (b.minY - a.minY) * way, width: a.width + (b.width - a.width) * way,
               height: a.height + (b.height - a.height) * way)
    }

    /// A hair of an overlap is two neighbours' rounding.
    private static func overlap(_ a: CGRect, _ b: CGRect) -> Bool {
        let shared = a.intersection(b)
        return !shared.isNull && shared.width > 4 && shared.height > 4
    }

    private static func length(_ a: CGRect, _ b: CGRect) -> Double { hypot(a.midX - b.midX, a.midY - b.midY) }

    private static let steps = stride(from: 0.05, to: 0.93, by: 0.05) + [0.95, 0.97]

    /// The steps of the way at which two elements lie over each other though they do not at either end.
    private static func meet(_ a: (CGRect, CGRect), _ b: (CGRect, CGRect)) -> [Double] {
        // Most of them never come near each other
        guard Self.overlap(a.0.union(a.1), b.0.union(b.1)) else { return [] }
        func overlap(_ way: Double) -> Bool { Self.overlap(between(a.0, a.1, at: way), between(b.0, b.1, at: way)) }
        return overlap(0) || overlap(1) ? [] : steps.filter(overlap)
    }
}

// MARK: The clock

/// A movement between two layouts: SwiftUI's animation of what glides by itself and the clock of what travels.
struct DuoPath: Hashable, Sendable {
    let curve: UnitCurve
    let seconds: Double
    var animation: Animation { .timingCurve(curve, duration: seconds) }
}

/// The one clock of every travelling element: how much of the way is behind them.
@MainActor @Observable final class DuoTravel {
    static let shared = DuoTravel()
    private static let longestStep = 1 / 30.0
    /// 0 to 1 by the movement's curve; nil: everything rests.
    private(set) var way: Double?
    /// Something is on its way.
    private(set) var travelling = false
    @ObservationIgnored private var path: DuoPath?
    /// When the last frame was shown, and how much of the movement's time is over.
    @ObservationIgnored private var last: CFTimeInterval?
    @ObservationIgnored private var time = 0.0
    @ObservationIgnored private var scenes: [Weak] = []
    #if os(iOS)
    @ObservationIgnored private var link: CADisplayLink?
    #endif

    private struct Weak { weak var scene: DuoTravelScene? }

    /// The layout changes now, in this update: the elements are held where they are drawn at this moment. The first frame of the new layout takes
    /// longest, so the time starts when it is on the display.
    func begin(_ path: DuoPath) {
        scenes.removeAll { $0.scene == nil }
        for scene in scenes { scene.scene?.depart(at: way) }
        self.path = path
        (last, time) = (nil, 0)
        (way, travelling) = (0, true)
        #if os(iOS)
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        #endif
    }

    /// The layout is another one at once: nothing is on its way any more.
    func end() {
        guard travelling else { return }
        (way, travelling) = (nil, false)
        for scene in scenes { scene.scene?.arrive() }
        #if os(iOS)
        link?.invalidate()
        link = nil
        #endif
    }

    func add(_ scene: DuoTravelScene) {
        if !scenes.contains(where: { $0.scene === scene }) { scenes.append(Weak(scene: scene)) }
    }

    #if os(iOS)
    @objc private func tick(_ link: CADisplayLink) {
        guard let path else { return }
        // A frame that takes long to draw makes the movement longer instead of swallowing a part of it
        time += min(link.targetTimestamp - (last ?? link.targetTimestamp), Self.longestStep)
        last = link.targetTimestamp
        if time >= path.seconds { end() } else { way = path.curve.value(at: time / path.seconds) }
    }
    #endif
}

// MARK: The scene

/// The elements of one screen, by their ids.
@MainActor @Observable final class DuoTravelScene {
    /// The one of a screen whose panel is not its own view (``DuoSide``).
    static let shell = DuoTravelScene()
    /// Counts what of the new layout has come in, for what is drawn from it (``DuoLeaving``).
    private(set) var changes = 0
    /// Counted already, and not read since.
    @ObservationIgnored private var changing = false
    /// How many movements have begun.
    @ObservationIgnored fileprivate private(set) var departures = 0
    @ObservationIgnored fileprivate var rooms: [String: DuoRoom] = [:]
    /// The drawings of each element, the shown one last: the one that leaves is laid out once more after the new one has come, and a page that slides away
    /// lies beside the next one for a while.
    @ObservationIgnored private var drawings: [String: [Element]] = [:]
    @ObservationIgnored private var before: [String: (stand: DuoStand, picture: (DuoLeaves) -> AnyView)] = [:]
    /// Worked out once for each movement from the places before and after.
    @ObservationIgnored private var dims: [String: ClosedRange<Double>]?
    @ObservationIgnored private var passes: [String: (reached: Double, left: Double)] = [:]

    private struct Element {
        var owner: DuoOwner
        var room: DuoRoom
        /// In the room's own points.
        var rect: CGRect
        var size: Double
        var look: AnyHashable?
        var surface: Bool
        var wraps: Bool
        var pair: String?
        var yields: Bool
        var zoom: Double

        @MainActor var stand: DuoStand {
            DuoStand(rect: rect.offsetBy(dx: room.origin.x, dy: room.origin.y), size: size * zoom, look: look, wraps: wraps, room: room.name, cut: room.cut, opens: room.opens, pair: pair, yields: yields,
                     zoom: zoom)
        }
    }

    fileprivate func room(_ name: String) -> DuoRoom {
        if let room = rooms[name] { return room }
        let room = DuoRoom(name)
        rooms[name] = room
        return room
    }

    private var stands: [String: DuoStand] { drawings.compactMapValues { $0.last?.stand } }

    /// Where [id] rests in the layout of now, points of the window, also while it is still on its way there.
    func rest(_ id: String) -> CGRect? { drawings[id]?.last?.stand.rect }

    /// Where [id], which rests at [rest], is drawn now and how much of it is seen: for what follows it without being a part of it (a glow around it, the
    /// edge its content ends at). [rest] and the result are points of the scene, which begins at [place] in the window.
    func drawn(_ id: String, rest: CGRect, place: CGPoint) -> (rect: CGRect, opacity: Double) {
        guard let way = DuoTravel.shared.way, !before.isEmpty else { return (rest, 1) }
        _ = changes
        guard let old = before[id]?.stand, old.seen else { return (rest, DuoTrip(from: nil, way: way, clear: min(max(over(id).left, 0.5), 0.95)).opacity) }
        return (DuoWays.between(old.rect.offsetBy(dx: -place.x, dy: -place.y), rest, at: way), DuoTrip(from: old.rect, way: way, dims: way > 0 ? crossing[id] : nil).opacity)
    }

    fileprivate func stands(_ id: String, owner: DuoOwner, room: DuoRoom, rect: CGRect, size: Double, look: AnyHashable?, surface: Bool, wraps: Bool, pair: String?,
                            yields: Bool, zoom: Double) {
        let element = Element(owner: owner, room: room, rect: rect, size: size, look: look, surface: surface, wraps: wraps, pair: pair, yields: yields, zoom: zoom)
        if let at = drawings[id]?.firstIndex(where: { $0.owner === owner }) { drawings[id]![at] = element } else { drawings[id, default: []].append(element) }
        changed()
    }

    fileprivate func leaves(_ id: String, owner: DuoOwner) {
        drawings[id]?.removeAll { $0.owner === owner }
        if drawings[id]?.isEmpty == true { drawings[id] = nil }
        changed()
    }

    /// The scroll view of the room [name] shows [cut] of the window now.
    fileprivate func window(_ name: String, _ cut: DuoCut, sideways: Bool) {
        let room = room(name)
        room.sideways = sideways
        guard room.cut != cut || room.window != cut.rect.origin else { return }
        (room.cut, room.window) = (cut, cut.rect.origin)
        changed()
    }

    fileprivate func changed() {
        guard !before.isEmpty else { return }
        (dims, passes) = (nil, [:])
        guard !changing else { return }
        changing = true
        changes += 1
    }

    /// [way]: how far a movement that is still running has come.
    fileprivate func depart(at way: Double?) {
        departures += 1
        let old = before
        before = drawings.compactMapValues { $0.last.map { ($0.stand, $0.owner.picture) } }
        if let way {
            for (id, was) in old where before[id] != nil {
                before[id]!.stand.rect = DuoWays.between(was.stand.rect, before[id]!.stand.rect, at: way)
            }
        }
        let seen = Set(before.values.map(\.stand.room))
        for (name, room) in rooms { room.old = seen.contains(name) ? room.cut : nil }
        (dims, passes) = (nil, [:])
    }

    fileprivate func arrive() {
        before = [:]
        (dims, passes) = (nil, [:])
        for room in rooms.values { room.old = nil }
    }

    /// How the travellers pass over the place of [id], which appears or leaves there.
    private func over(_ id: String) -> (reached: Double, left: Double) {
        if let known = passes[id] { return known }
        let old = before.mapValues(\.stand), now = stands
        let stays = old[id]?.seen == true ? old[id] : now[id], over = stays.map { DuoWays.over($0.shown, old, now) } ?? (1, 0)
        passes[id] = over
        return over
    }

    private var crossing: [String: ClosedRange<Double>] {
        if let dims { return dims }
        let now = DuoWays.crossing(before.mapValues(\.stand), stands)
        dims = now
        return now
    }

    /// The way of [id], laid out in [room] now with [size] and [look]; nil at rest.
    fileprivate func trip(_ id: String, room: String, size: Double, look: AnyHashable?, surface: Bool, anchor: UnitPoint) -> DuoTrip? {
        guard let way = DuoTravel.shared.way, !before.isEmpty else { return nil }
        guard let old = before[id]?.stand, old.seen else { return DuoTrip(from: nil, way: way, clear: min(max(over(id).left, 0.5), 0.95)) }
        // As the first frame is made the new places are not known yet, and nothing is on its way
        let zoom = drawings[id]?.last?.zoom ?? 1
        return DuoTrip(from: old.rect, scale: old.size / (size * zoom), way: way, anchor: anchor, dims: way > 0 ? crossing[id] : nil, turns: old.look != look,
                       surface: surface, moves: old.room != room, emerges: drawings[id]?.last.map { DuoWays.emerges(old, $0.stand) } ?? false, clear: over(id).reached, zoom: zoom)
    }

    fileprivate struct Leaver: Identifiable {
        let id: String
        let old: DuoStand
        /// Nil: it is no more, or not on the display.
        let now: DuoStand?
        let picture: AnyView
        let trip: DuoTrip
    }

    fileprivate var leavers: [Leaver] {
        guard let way = DuoTravel.shared.way, way < 0.4, !before.isEmpty else { return [] }
        _ = changes
        changing = false
        let now = stands
        return DuoWays.leaving(before.mapValues(\.stand), now).map { id in
            let old = before[id]!, next = now[id].flatMap { $0.seen ? $0 : nil }
            // On the same part of the screen its surface goes on with the new look
            let fades = next?.room == old.stand.room && drawings[id]?.last?.surface == true ? DuoLeaves.ink : .whole
            return Leaver(id: id, old: old.stand, now: next, picture: old.picture(fades),
                          trip: DuoTrip(from: old.stand.rect, way: way, dims: way > 0 ? crossing[id] : nil, clear: next == nil ? over(id).reached : 1))
        }
    }
}

/// A part of a scene that scrolls: its elements' places are known in its content, which does not move in it.
@MainActor final class DuoRoom {
    nonisolated static let space = "duo-room"
    let name: String
    /// Where the content begins in the window.
    var origin: CGPoint { CGPoint(x: window.x + content.x, y: window.y + content.y) }
    /// Where its scroll view begins in the window, and its content in the scroll view. What moves around a scroll view (a screen that comes in) is not
    /// reported in its content. No scroll view: the window's corner, and the content in the window.
    fileprivate var window = CGPoint.zero
    /// ``DuoStand/opens``.
    fileprivate var opens = false
    /// It scrolls sideways.
    fileprivate var sideways = false
    fileprivate var content = CGPoint.zero
    /// What of the window it is seen in; [old]: in the layout before, while its elements travel.
    fileprivate(set) var cut: DuoCut?
    fileprivate(set) var old: DuoCut?

    init(_ name: String) { self.name = name }
}

extension EnvironmentValues {
    /// The scene the elements belong to; nil where nothing travels, so on every other device.
    @Entry var duoScene: DuoTravelScene?
    @Entry fileprivate var duoRoom: DuoRoom?
    /// Where the screen or the panel around begins in the window, set by what places it there (``Duo/column``, ``Duo/main``, ``Duo/side``).
    @Entry var duoPlace: CGPoint?
    /// The way of the element around, for what is drawn as large as it is at this moment (``DuoSurface``, ``DuoTrip/size(_:)``).
    @Entry var duoTrip: DuoTrip?
    /// The old look of an element that fades: it is a picture alone and takes neither the focus nor a touch.
    @Entry var duoLeaves: DuoLeaves?
}

/// What fades of an old look.
enum DuoLeaves {
    /// All of it.
    case whole
    /// What stands on its surface, which goes on with the new one.
    case ink
}

// MARK: The views

extension View {
    /// On iPhone Duo this view is laid out anew at once in another pose, and its elements travel to their new places. A panel is a [part] of its own in
    /// the scene of its screen, which draws what leaves for both. Not [on]: what it shows now (the welcome film) glides by its own layout.
    func duoTravels(_ scene: DuoTravelScene, part: String = "", on: Bool = true) -> some View { modifier(DuoTravels(scene: scene, part: part, on: on)) }

    /// The content of a scroll view in a scene, seen in [cut] of the window (``duoRoomEdge(_:_:)`` draws that).
    /// [window]: where the scroll view begins there.
    func duoRoom(_ name: String, _ cut: DuoCut?, window: CGPoint?) -> some View { modifier(DuoRoomSpace(name: name, cut: cut, window: window)) }

    /// A row in a scene that scrolls sideways and fades over [trailing] at its end (points): what comes in or goes out there is drawn over it on the way.
    func duoBand(_ name: String, trailing: FadeEdge) -> some View { modifier(DuoRoomSpace(name: name, cut: nil, band: trailing)) }

    /// The content of a scroll view in a scene that tells itself what it shows (``View/scrollEdgeFade(_:_:growth:bleed:outset:dissolve:shift:travel:room:)``).
    func duoRoom(_ name: String) -> some View { modifier(DuoRoomSpace(name: name, cut: nil, tells: true)) }

    /// The scroll view along [axis] of the room [name], with the lengths of its fades of now (points); nil: it is no room.
    func duoRoomWindow(_ name: String?, _ axis: Axis, start: Double, end: Double) -> some View { modifier(DuoRoomWindow(name: name, axis: axis, start: start, end: end)) }

    /// An element of a scene: the one with the same [id] in the next layout is the same one. [look]: what makes its picture another one (a text's
    /// lines); then the old one fades on the way and the new one comes in. [size]: its text's size, which changes with it on the way. [surface]: it
    /// stands on a ``DuoSurface``, which does not fade with its look; its content is a ``duoInk()``. [anchor]: the point that travels, where its text
    /// begins. [wraps]: it is a text as wide as its lines, so another size is another look. [told]: it goes by the place it reported: what a
    /// list draws from its rows' anchors is not told in time that the list scrolled. [pair]: the element it steps back with where another one
    /// crosses. [yields]: it steps back for every other one that it crosses. Nil: no element. What is in an element is a part of it and does not travel by
    /// itself.
    func duoTravel(_ id: String?, look: AnyHashable? = nil, size: Double = 1, surface: Bool = false, wraps: Bool = false, pair: String? = nil, yields: Bool = false, told: Bool = false,
                   anchor: UnitPoint = .topLeading) -> some View {
        DuoTraveller(id: id, look: look, size: size, surface: surface, wraps: wraps, pair: pair, yields: yields, told: told, anchor: anchor, content: self)
    }

    /// What stands on a travelling element's surface.
    func duoInk() -> some View { modifier(DuoInk()) }

    /// A part of a travelling element that is as large in every layout, though the element is not ([on]).
    func duoKeepsSize(_ on: Bool = true) -> some View { modifier(DuoKeepsSize(on: on)) }
}

private struct DuoTravels: ViewModifier {
    let scene: DuoTravelScene
    let part: String
    let on: Bool
    @Environment(\.duo) private var duo
    @Environment(\.duoPlace) private var place

    func body(content: Content) -> some View {
        // The screen around glides to its new place: its elements travel by themselves, so theirs is there at once
        let pinned = on && DuoTravel.shared.travelling ? place : nil
        content
            .environment(\.duoScene, duo == nil || !on ? nil : scene)
            .modifier(DuoRoomSpace(name: part, cut: nil, scene: duo == nil || !on ? nil : scene))
            // As large as its place, from whose corner it is pinned
            .frame(maxWidth: duo != nil && part.isEmpty ? .infinity : nil, maxHeight: duo != nil && part.isEmpty ? .infinity : nil)
            .overlay(alignment: .topLeading) { if duo != nil, part.isEmpty { DuoLeaving(scene: scene, origin: place ?? .zero) } }
            // What comes in on the way moves with the rest of the scene: a view that is new has no old place to glide from by itself
            .geometryGroup()
            .visualEffect { [pinned] effect, proxy in
                let now = proxy.frame(in: .global).origin
                return effect.offset(x: pinned.map { $0.x - now.x } ?? 0, y: pinned.map { $0.y - now.y } ?? 0)
            }
            .transaction(value: duo) { if on, DuoTravel.shared.travelling { $0.animation = nil } }
            .onAppear { DuoTravel.shared.add(scene) }
    }
}

private struct DuoRoomSpace: ViewModifier {
    let name: String
    let cut: DuoCut?
    /// A row whose own ends are the cut, with this fade at the trailing one.
    var band: FadeEdge?
    /// The scroll view tells the cut (``DuoRoomWindow``).
    var tells = false
    /// Where the scroll view begins in the window, if it does not tell; nil: no scroll view.
    var window: CGPoint?
    var scene: DuoTravelScene?
    @Environment(\.duoScene) private var around

    func body(content: Content) -> some View {
        let scene = scene ?? around, room = scene?.room(name)
        if band == nil, !tells { room?.cut = cut }
        if let window { room?.window = window }
        room?.opens = tells
        let scrolls = tells || window != nil
        return content
            .environment(\.duoRoom, room)
            .coordinateSpace(name: DuoRoom.space)
            .onGeometryChange(for: CGRect.self) { scrolls ? $0.frame(in: .scrollView) : $0.frame(in: .global) } action: { frame in
                room?.content = frame.origin
                if let band {
                    // Its rings and glows reach over and under it
                    let rect = CGRect(x: frame.minX, y: frame.minY - 1000, width: frame.width - band.clear, height: frame.height + 2000)
                    room?.cut = DuoCut(rect: rect, trailing: band.solid - band.clear)
                }
                scene?.changed()
            }
    }
}

private struct DuoRoomWindow: ViewModifier {
    let name: String?
    let axis: Axis
    let start: Double
    let end: Double
    @State private var frame: CGRect?
    @Environment(\.duoScene) private var scene

    private struct Shown: Equatable { var frame: CGRect?, start: Double, end: Double }

    @ViewBuilder func body(content: Content) -> some View {
        if let name {
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
                .onChange(of: Shown(frame: frame, start: start, end: end)) { _, now in
                    guard let frame = now.frame else { return }
                    let sideways = axis == .horizontal
                    scene?.window(name, sideways ? DuoCut(rect: frame, trailing: now.end, leading: now.start) : DuoCut(rect: frame, top: now.start, bottom: now.end),
                                  sideways: sideways)
                }
        } else {
            content
        }
    }
}

private struct DuoKeepsSize: ViewModifier {
    let on: Bool
    @Environment(\.duoTrip) private var trip

    func body(content: Content) -> some View { content.scaleEffect(on ? trip.map { 1 / $0.drawn } ?? 1 : 1) }
}

private struct DuoInk: ViewModifier {
    @Environment(\.duoTrip) private var trip
    @Environment(\.duo) private var duo

    @ViewBuilder func body(content: Content) -> some View {
        if duo == nil { content } else { content.opacity(trip?.ink ?? 1).clipShape(Edge(trip: trip)) }
    }

    /// On the way it ends where its surface does.
    private struct Edge: Shape {
        let trip: DuoTrip?
        nonisolated func path(in rect: CGRect) -> Path {
            Path(CGRect(origin: rect.origin, size: trip?.size(rect.size) ?? rect.size).insetBy(dx: trip == nil ? -1000 : 0, dy: trip == nil ? -1000 : 0))
        }
    }
}

private struct DuoTraveller<Content: View>: View {
    let id: String?
    let look: AnyHashable?
    let size: Double
    let surface: Bool
    let wraps: Bool
    let pair: String?
    let yields: Bool
    let told: Bool
    let anchor: UnitPoint
    let content: Content
    @Environment(\.duoScene) private var scene
    @Environment(\.duoLeaves) private var leaves

    var body: some View {
        if let id, let scene, leaves == nil {
            DuoElement(id: id, look: look, size: size, surface: surface, wraps: wraps, pair: pair, yields: yields, told: told, anchor: anchor, content: content, scene: scene)
        } else {
            content
        }
    }
}

/// One drawing of an element; its place as last laid out.
@MainActor private final class DuoOwner {
    var rect: CGRect?
    /// ``DuoStand/zoom``.
    var zoom = 1.0
    /// The movement (``DuoTravelScene/departures``) in or after which it reported that place.
    var departure = 0
    /// It as it was drawn last.
    var picture: (DuoLeaves) -> AnyView = { _ in AnyView(EmptyView()) }
    /// It is not shown. One that comes back with its state (a variant of `ViewThatFits`) has the place it had, which no geometry change reports.
    var left = false
}

private struct DuoElement<Content: View>: View {
    let id: String
    let look: AnyHashable?
    let size: Double
    let surface: Bool
    let wraps: Bool
    let pair: String?
    let yields: Bool
    let told: Bool
    let anchor: UnitPoint
    let content: Content
    let scene: DuoTravelScene
    @Environment(\.duoRoom) private var room
    @Environment(\.self) private var environment
    @State private var owner = DuoOwner()

    var body: some View {
        let trip = scene.trip(id, room: room?.name ?? "", size: size, look: look, surface: surface, anchor: anchor), cut = room?.cut
        let sideways = room?.sideways == true
        let resting = told && trip != nil ? restingPlace(way: trip?.way ?? 0) : nil
        let _ = owner.picture = { [content, environment] fades in AnyView(content.environment(\.duoLeaves, fades).environment(\.self, environment)) }
        content
            .environment(\.duoTrip, trip)
            .environment(\.duoScene, nil)
            .opacity(trip?.opacity ?? 1)
            .visualEffect { [trip, cut, anchor, wraps, resting, sideways] effect, proxy in
                var place = (offset: CGSize.zero, scale: 1.0), shown = 1.0
                if var trip {
                    let rest = resting ?? proxy.frame(in: .global)
                    // What the new layout does not show fades where it was
                    if cut?.shows(rest) == false {
                        // Out of sight before and after, it is out of sight on the way: the part it lies outside of comes past there
                        // (beside a row that scrolls sideways lies another part of the screen)
                        if trip.from == nil { shown = sideways ? 0 : DuoTrip.ramp(trip.way, 0.9, 1) } else { (shown, trip.way) = (trip.moves ? 0 : trip.oldOpacity, 0) }
                    }
                    place = trip.place(rest)
                    let zoom = DuoPlaced.zoom(rest.width, of: proxy.size.width)
                    place.offset = CGSize(width: place.offset.width / zoom, height: place.offset.height / zoom)
                    if wraps { shown *= trip.lines(rest.size) }
                }
                return effect.scaleEffect(place.scale, anchor: anchor).offset(place.offset).opacity(shown)
            }
            // Outside of its own movement: where it rests
            .onGeometryChange(for: DuoPlaced.self) { DuoPlaced($0) } action: { now in
                owner.zoom = now.zoom
                stands(now.rect)
            }
            .onChange(of: look) { if let rect = owner.rect { stands(rect) } }
            .onAppear {
                guard owner.left else { return }
                owner.left = false
                if let rect = owner.rect { stands(rect) }
            }
            .onDisappear {
                owner.left = true
                scene.leaves(id, owner: owner)
            }
    }

    /// Where it reported to rest in the new layout, once it has; every report on the way asks anew.
    private func restingPlace(way: Double) -> CGRect? {
        _ = scene.changes
        guard let room, let rect = owner.rect, way > 0 || owner.departure == scene.departures else { return nil }
        return rect.offsetBy(dx: room.origin.x, dy: room.origin.y)
    }

    private func stands(_ rect: CGRect) {
        guard let room else { return }
        (owner.rect, owner.departure) = (rect, scene.departures)
        // One that is fading out is still laid out, and may report after it has left
        guard !owner.left else { return }
        scene.stands(id, owner: owner, room: room, rect: rect, size: size, look: look, surface: surface, wraps: wraps, pair: pair, yields: yields, zoom: owner.zoom)
    }
}

/// Where a drawing of an element is in its room, and how much larger than laid out.
private struct DuoPlaced: Equatable, Sendable {
    let rect: CGRect
    let zoom: Double

    init(_ proxy: GeometryProxy) {
        rect = proxy.frame(in: .named(DuoRoom.space))
        zoom = Self.zoom(rect.width, of: proxy.size.width)
    }

    static func zoom(_ drawn: CGFloat, of laidOut: CGFloat) -> Double {
        let zoom = laidOut > 0 && drawn > 0 ? drawn / laidOut : 1
        return abs(zoom - 1) < 0.001 ? 1 : zoom
    }
}

/// The old looks of a scene's elements, over the new layout: each moves with its element, seen as much as it was, and fades.
private struct DuoLeaving: View {
    let scene: DuoTravelScene
    /// The scene's place in the window, where it is pinned.
    let origin: CGPoint

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(scene.leavers) { leaver in
                let old = leaver.old.rect, way = leaver.trip.way
                let at = leaver.now.map { DuoWays.between(old, $0.rect, at: way) } ?? old, zoom = leaver.old.zoom
                leaver.picture
                    .frame(width: old.width / zoom, height: old.height / zoom, alignment: .topLeading)
                    .scaleEffect(zoom, anchor: .topLeading)
                    .frame(width: old.width, height: old.height, alignment: .topLeading)
                    .mask(alignment: .topLeading) {
                        if let cut = leaver.old.cut, cut.cuts(old) {
                            DuoCutShade(cut: cut).offset(x: cut.rect.minX - old.minX, y: cut.rect.minY - old.minY)
                        } else {
                            // Its shadow and its ring are part of it
                            Rectangle().padding(-1000)
                        }
                    }
                    .scaleEffect(leaver.now.map { 1 + ($0.size / leaver.old.size - 1) * way } ?? 1, anchor: .topLeading)
                    .offset(x: at.minX - origin.x, y: at.minY - origin.y)
                    .opacity(leaver.trip.oldOpacity)
                    // It is there and gone at once, and moves by the clock alone
                    .transition(.identity)
            }
        }
        .transaction { $0.animation = nil }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// What a ``DuoCut`` lets through.
struct DuoCutShade: View {
    let cut: DuoCut

    var body: some View {
        let height = max(cut.rect.height, 1)
        LinearGradient(stops: [.init(color: cut.top > 0 ? .clear : .black, location: 0), .init(color: .black, location: cut.top / height),
                               .init(color: .black, location: 1 - cut.bottom / height), .init(color: cut.bottom > 0 ? .clear : .black, location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .frame(width: cut.rect.width, height: cut.rect.height)
            .mask {
                if cut.trailing > 0 || cut.leading > 0 {
                    let width = max(cut.rect.width, 1)
                    LinearGradient(stops: [.init(color: cut.leading > 0 ? .clear : .black, location: 0), .init(color: .black, location: min(cut.leading / width, 1)),
                                           .init(color: .black, location: max(1 - cut.trailing / width, 0)), .init(color: cut.trailing > 0 ? .clear : .black, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                } else {
                    Rectangle()
                }
            }
    }
}

/// The mask of a scroll view that is a room (``View/duoRoomWindow(_:_:start:end:)``) while its elements travel: from what the old layout showed to what
/// it shows now, up and down alone, for its elements come from everywhere at its sides. One that scrolls sideways moves whole, with its ends.
struct DuoRoomGate: View {
    let name: String
    @Environment(\.duoScene) private var scene

    var body: some View {
        let _ = scene?.changes
        let room = scene?.room(name)
        if let room, room.sideways, let cut = room.cut, let old = room.old, let way = DuoTravel.shared.way {
            let now = DuoCut.moving(old, cut, at: way)
            Color.clear.overlay(alignment: .topLeading) {
                // Its rings and glows reach over and under it
                DuoCutShade(cut: DuoCut(rect: now.rect.insetBy(dx: 0, dy: -1000), trailing: now.trailing, leading: now.leading))
                    .offset(x: now.rect.minX - cut.rect.minX, y: now.rect.minY - cut.rect.minY - 1000)
            }
        } else if let cut = room?.cut, let way = DuoTravel.shared.way, room?.sideways != true {
            // A scroll view that only the new layout has shows everything at first
            let now = DuoCut.between(room?.old ?? DuoCut(rect: cut.rect.insetBy(dx: 0, dy: -400)), cut, at: way)
            Color.clear.overlay(alignment: .topLeading) {
                DuoCutShade(cut: DuoCut(rect: CGRect(x: 0, y: 0, width: 4000, height: now.rect.height), top: now.top, bottom: now.bottom))
                    .offset(x: -2000, y: now.rect.minY - cut.rect.minY)
            }
        } else {
            Rectangle().padding(-2000)
        }
    }
}

/// The mask of a scroll view whose content is the room [name]: [cut] at rest, and on the way from the old layout what lies between the two. [origin]:
/// where the scroll view begins in the window.
struct DuoRoomEdge: View {
    let name: String
    let cut: DuoCut
    let origin: CGPoint
    @Environment(\.duoScene) private var scene

    var body: some View {
        let now = DuoTravel.shared.way.flatMap { way in scene?.room(name).old.map { DuoCut.between($0, cut, at: way) } } ?? cut
        DuoCutShade(cut: now)
            .offset(x: now.rect.minX - origin.x, y: now.rect.minY - origin.y)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A picture as a travelling element, or in one: laid out [rest] large and drawn as large as it is at this moment.
struct DuoSized<Content: View>: View {
    let rest: CGSize
    @ViewBuilder let content: (CGSize) -> Content
    @Environment(\.duoTrip) private var trip

    var body: some View {
        let size = trip?.size(rest) ?? rest, anchor = trip?.anchor ?? .topLeading
        content(size)
            .offset(x: anchor.x * (rest.width - size.width), y: anchor.y * (rest.height - size.height))
            .frame(width: rest.width, height: rest.height, alignment: .topLeading)
    }
}

/// The surface under a travelling element (a card, a focus ring's place): laid out as large as the element, drawn as large as it is at this moment.
struct DuoSurface<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.duoTrip) private var trip
    @Environment(\.duoLeaves) private var leaves

    var body: some View {
        Stretch(trip: trip) { content }.opacity(leaves == .ink ? 0 : 1)
    }

    private struct Stretch: Layout {
        let trip: DuoTrip?

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { subviews.first?.sizeThatFits(proposal) ?? .zero }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let size = trip?.size(bounds.size) ?? bounds.size, anchor = trip?.anchor ?? .topLeading
            subviews.first?.place(at: CGPoint(x: bounds.minX + anchor.x * (bounds.width - size.width), y: bounds.minY + anchor.y * (bounds.height - size.height)),
                                  proposal: ProposedViewSize(size))
        }
    }
}

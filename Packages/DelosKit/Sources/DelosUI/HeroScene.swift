import CoreGraphics
import DelosCore
import Foundation
import Metal
import QuartzCore

/// A value on its way, as SwiftUI animates one along a timing curve: a new target starts a movement of its own on top of those still running.
struct BackdropFade: Equatable {
    private struct Move: Equatable {
        let by: Double
        let start: Date
        let length: Double
        let gentle: Bool
    }

    private(set) var target: Double
    private var moves: [Move] = []

    private static let fastOutSlowIn = CubicBezier(0.4, 0, 0.2, 1)

    init(_ value: Double) { target = value }

    /// To [value] in [milliseconds] on ``Motion/fastOutSlowIn(_:)``, or on CSS `ease` ([gentle], ``Motion/fadeIn``).
    mutating func go(to value: Double, at date: Date, _ milliseconds: Double, gentle: Bool = false) {
        guard value != target else { return }
        moves.removeAll { !Self.runs($0, date) }
        moves.append(Move(by: value - target, start: date, length: milliseconds / 1000, gentle: gentle))
        target = value
    }

    func value(at date: Date) -> Double {
        let left = moves.reduce(0) { sum, move in
            guard Self.runs(move, date) else { return sum }
            let curve = move.gentle ? CubicBezier.ease : Self.fastOutSlowIn
            return sum + move.by * (1 - curve(date.timeIntervalSince(move.start) / move.length))
        }
        return min(max(target - left, 0), 1)
    }

    func moves(at date: Date) -> Bool { moves.contains { Self.runs($0, date) } }

    /// A movement that the system's clock was set back before is over.
    private static func runs(_ move: Move, _ date: Date) -> Bool { (0..<move.length).contains(date.timeIntervalSince(move.start)) }
}

/// A picture the backdrop's pass draws: [image] as a texture.
struct HeroPicture: @unchecked Sendable {
    let image: CGImage
    let texture: any MTLTexture
    /// It has the screen's shape and does not tilt: a placeholder. Every other fills the hero area.
    var covers = false

    /// It has details a drawing smaller than the screen would lose: a placeholder, or a game background without a blur.
    var sharp: Bool { covers || image.width > HeroRender.width }
}

/// The pictures of the game backgrounds as textures, each uploaded once, off the main thread, and the last ones kept.
@MainActor final class HeroTextures {
    static let shared = HeroTextures()
    private var kept = MemoryCache<HeroPicture>(costLimit: 48 * 1024 * 1024) { $0.texture.allocatedSize }
    private var warning: MemoryWarning?
    private nonisolated static let device = MTLCreateSystemDefaultDevice()

    /// [center]: where the system says that it runs out of memory; what shows is held by the ``HeroScene``.
    init(center: NotificationCenter = .default) {
        warning = MemoryWarning(center) { [weak self] in self?.kept.removeAll() }
    }

    // A kept picture holds its image, so no other image can have its identity
    private static func key(_ image: CGImage) -> String { "\(ObjectIdentifier(image).hashValue)" }

    /// [image]'s texture, at once when it is known; nil: the GPU has no room for it.
    func picture(_ image: CGImage) async -> HeroPicture? {
        let key = Self.key(image)
        if let known = kept[key] { return known }
        let made = await Self.upload(image)
        kept[key] = made
        return made
    }

    /// The picture with this [name], which [draw] makes when it is not known.
    func picture(named name: String, _ draw: () async -> CGImage?) async -> HeroPicture? {
        if let known = kept[name] { return known }
        guard let image = await draw(), var made = await Self.upload(image) else { return nil }
        made.covers = true
        kept[name] = made
        return made
    }

    /// [image] as a texture of its own, which is not kept (a frame of an animation).
    @concurrent nonisolated static func upload(_ image: CGImage) async -> HeroPicture? { texture(image).map { HeroPicture(image: image, texture: $0) } }

    /// One clear pixel.
    nonisolated static func clear() -> (any MTLTexture)? { Bitmap(width: 1, height: 1)?.image().flatMap(texture) }

    private nonisolated static let order = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

    nonisolated static func texture(_ image: CGImage) -> (any MTLTexture)? {
        let (width, height) = (image.width, image.height)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device?.makeTexture(descriptor: descriptor) else { return nil }
        let region = MTLRegionMake2D(0, 0, width, height)
        // What ``HeroRender`` makes has the texture's own layout; any other picture is drawn into it
        if image.bitsPerPixel == 32, image.bitmapInfo.rawValue == order, image.colorSpace?.name == CGColorSpace.sRGB,
           let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data), CFDataGetLength(data) >= image.bytesPerRow * height {
            texture.replace(region: region, mipmapLevel: 0, withBytes: bytes, bytesPerRow: image.bytesPerRow)
        } else {
            guard var bitmap = Bitmap(width: width, height: height) else { return nil }
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            bitmap.pixels.withUnsafeBytes { texture.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 4) }
        }
        return texture
    }
}

/// An animated game background as the pass draws it: the frames of [looped], each uploaded when it changes.
@MainActor final class HeroLoop {
    let looped: LoopedAnimation
    /// It fades in over the still.
    var shown = BackdropFade(0)
    /// What is drawn: a frame of the older pass, and of the newer one that fades in over it by [mix].
    private(set) var drawn: (bottom: HeroPicture, top: HeroPicture?, mix: Double)?
    private var uploading = false

    init(_ looped: LoopedAnimation) { self.looped = looped }

    /// Takes the frame due at [date]; [ready] is called once a new one can be drawn. Until then the last one stays, whole: of two passes never
    /// only one changes.
    func advance(to date: Date, ready: @escaping @MainActor () -> Void) {
        let frame = looped.frame(at: date)
        func known(_ image: CGImage) -> HeroPicture? { [drawn?.bottom, drawn?.top].compactMap { $0 }.first { $0.image === image } }
        let bottom = known(frame.bottom), top = frame.top.flatMap(known)
        if let bottom, frame.top == nil || top != nil {
            drawn = (bottom, top, frame.mix)
            return
        }
        guard !uploading else { return }
        uploading = true
        Task {
            var (bottom, top) = (bottom, top)
            if bottom == nil { bottom = await HeroTextures.upload(frame.bottom) }
            if top == nil, let image = frame.top { top = await HeroTextures.upload(image) }
            uploading = false
            guard let bottom else { return }
            drawn = (bottom, top, top == nil ? 0 : frame.mix)
            ready()
        }
    }
}

/// The game backgrounds on the backdrop: the game shown and those that still fade out. SwiftUI's state machine (``HeroArt``) says what shows,
/// the backdrop's pass draws it (``AmbientRenderer``).
@MainActor final class HeroScene {
    /// The pass draws no more at once; of more the one that shows least leaves early.
    nonisolated static let most = 4
    /// Android's cross-fade from one game to the next, and the fade of all of it, ms.
    static let change = 900.0, arrival = 800.0

    @MainActor struct Game {
        let key: String
        var presence: BackdropFade
        /// The rendered picture or the placeholder.
        var still: HeroPicture?
        /// The still leaves once the animation has faded in over it.
        var stillShare = BackdropFade(1)
        var loop: HeroLoop?
        /// The animation stands on the frame it shows.
        var held = false

        func moves(at date: Date) -> Bool {
            if presence.moves(at: date) || stillShare.moves(at: date) { return true }
            guard let loop else { return false }
            return !held || loop.drawn == nil || loop.shown.moves(at: date)
        }
    }

    /// The oldest first.
    private(set) var games: [Game] = []
    /// How much of the game background shows at all.
    private(set) var presence = BackdropFade(0)
    /// The game whose picture belongs here; the last one stays until it is there.
    private var wanted: String?
    /// The game that was there with the backdrop itself comes without a fade.
    private var unfaded: String?
    private var begun = false
    private var heldKey: String?
    /// Something to draw changed.
    var changed: () -> Void = {}

    /// The backdrop is over the library with the game [key], or shows none.
    func want(_ key: String?, at date: Date = .now) {
        defer { begun = true }
        if !begun {
            presence = BackdropFade(key == nil ? 0 : 1)
            (wanted, unfaded) = (key, key)
            return
        }
        guard key != wanted else { return }
        wanted = key
        unfaded = nil
        presence.go(to: key == nil ? 0 : 1, at: date, Self.arrival)
        if key == nil { leave(except: nil, at: date) }
        changed()
    }

    /// Game [key]'s picture is there (nil: it has none).
    func show(_ key: String, _ picture: HeroPicture?, at date: Date = .now) {
        guard let index = arrive(key, at: date) else { return }
        games[index].still = picture
        changed()
    }

    func play(_ key: String, _ looped: LoopedAnimation, at date: Date = .now) {
        guard let index = arrive(key, at: date) else { return }
        let loop = HeroLoop(looped)
        loop.shown.go(to: 1, at: date, Motion.fade, gentle: true)
        games[index].loop = loop
        changed()
    }

    /// The animation of [key] stands still ([held]) or plays.
    func hold(_ key: String, _ held: Bool) {
        heldKey = held ? key : nil
        edit(key) { $0.held = held }
    }

    /// The animation of [key] is released; its still picture is back.
    func stop(_ key: String) {
        edit(key) { $0.loop = nil }
    }

    /// The still picture under [key]'s animation is back at once, or fades out.
    func still(_ key: String, shows: Bool, at date: Date = .now) {
        edit(key) { if shows { $0.stillShare = BackdropFade(1) } else { $0.stillShare.go(to: 0, at: date, Motion.fade) } }
    }

    private func edit(_ key: String, _ change: (inout Game) -> Void) {
        guard let index = games.firstIndex(where: { $0.key == key }) else { return }
        change(&games[index])
        changed()
    }

    /// Where game [key] is, on its way in while the others leave; nil: another one is wanted by now.
    private func arrive(_ key: String, at date: Date) -> Int? {
        guard key == wanted else { return nil }
        if let index = games.firstIndex(where: { $0.key == key }) {
            games[index].presence.go(to: 1, at: date, Self.change)
        } else {
            var game = Game(key: key, presence: BackdropFade(key == unfaded ? 1 : 0), held: heldKey == key)
            game.presence.go(to: 1, at: date, Self.change)
            games.append(game)
        }
        unfaded = nil
        leave(except: key, at: date)
        if games.count > Self.most, let least = games.filter({ $0.key != key }).min(by: { $0.presence.value(at: date) < $1.presence.value(at: date) }) {
            games.removeAll { $0.key == least.key }
        }
        return games.firstIndex { $0.key == key }
    }

    private func leave(except key: String?, at date: Date) {
        for index in games.indices where games[index].key != key { games[index].presence.go(to: 0, at: date, Self.change) }
    }

    /// Takes the animations' frames of [date] and drops the games that have left.
    func advance(to date: Date) {
        games.removeAll { $0.presence.target == 0 && !$0.presence.moves(at: date) }
        for game in games {
            guard let loop = game.loop, !game.held || loop.drawn == nil else { continue }
            loop.advance(to: date) { [weak self] in self?.changed() }
        }
    }

    /// Whether it looks different a moment after [date].
    func moves(at date: Date) -> Bool { presence.moves(at: date) || games.contains { $0.moves(at: date) } }
    /// Whether a game background shows that the tilt moves.
    func tilts(at date: Date) -> Bool { shows(at: date) && games.contains { $0.still?.covers == false || $0.loop != nil } }
    func shows(at date: Date) -> Bool { presence.value(at: date) > 0 && !games.isEmpty }
    /// Whether a picture shows that a drawing smaller than the screen would blur.
    func sharp(at date: Date) -> Bool { shows(at: date) && games.contains { $0.still?.sharp == true || $0.loop?.drawn?.bottom.sharp == true } }
}

/// The very slow tilt of the game background (`heroTilt`): the plane's normal orbits 15° around the centre once in 25 s, seen through a camera
/// 2.2 times the plane's longer side away, scaled by ``HeroMotion/overscan`` so the area covers the screen at every phase. The phase is a
/// function of the clock, so a new game's background is in the same pose. Off with reduced motion.
enum HeroTilt {
    /// The matrix about the hero area's centre at [turn] of the orbit, for an area of [size]; y points down.
    static func transform(turn: Double, size: CGSize) -> CATransform3D {
        let pitch = HeroMotion.pitch(turn, reduced: false) * .pi / 180
        let yaw = HeroMotion.yaw(turn, reduced: false) * .pi / 180
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / (max(size.width, size.height) * HeroMotion.cameraDistanceFactor)
        var t = CATransform3DMakeScale(HeroMotion.overscan, HeroMotion.overscan, 1)
        t = CATransform3DConcat(t, CATransform3DMakeRotation(yaw, 0, 1, 0))
        t = CATransform3DConcat(t, CATransform3DMakeRotation(pitch, 1, 0, 0))
        return CATransform3DConcat(t, perspective)
    }
}

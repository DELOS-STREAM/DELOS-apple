import DelosData
import DelosHost
import DelosMedia
import ImageIO
import Observation
import SwiftUI

/// Art of a game (`GameArt` of DELOS for Android): the two hues and the icon of its procedural placeholder, the [image] of
/// its game background once loaded (the SteamGridDB hero, else its cover, else the PC's box art) and, when that is a
/// SteamGridDB hero that is an animation, the [animation] that plays over it.
struct GameArt: Equatable {
    /// "host/app".
    let id: String
    let hue: Double
    let hue2: Double
    let icon: String
    var image: CGImage?
    var animation: AnimatedSource?

    static func == (a: GameArt, b: GameArt) -> Bool {
        a.id == b.id && a.image.map(ObjectIdentifier.init) == b.image.map(ObjectIdentifier.init) && a.animation == b.animation
    }

    /// The placeholder's hues from the app's name (`appArt`: Java's `String.hashCode`, so both apps pick the same).
    init(hostID: String, app: HostApp, image: CGImage? = nil, animation: AnimatedSource? = nil) {
        id = Self.key(hostID, app.id)
        let hue = Self.placeholderHue(app.title)
        self.hue = hue
        hue2 = (hue + 35).truncatingRemainder(dividingBy: 360)
        icon = Self.builtInIcon(app) ?? Symbols.sportsEsports
        self.image = image
        self.animation = animation
    }

    /// A game that is not a PC's app, by its [id] and its placeholder's [hue].
    init(id: String, hue: Double, icon: String, image: CGImage?) {
        (self.id, self.hue, hue2, self.icon, self.image) = (id, hue, (hue + 40).truncatingRemainder(dividingBy: 360), icon, image)
    }

    /// The placeholder's icon of DELOS's own entries (`appArt`), nil for a game.
    static func builtInIcon(_ app: HostApp) -> String? { BundledArtwork.kind(app)?.icon }

    static func key(_ hostID: String, _ appID: Int) -> String { "\(hostID)/\(appID)" }

    /// The first hue of a game's placeholder from its name (`placeholderHue`, Art.kt); the second is 35° further.
    static func placeholderHue(_ title: String) -> Double { Double(Int(javaHash(title) & 0x7fff_ffff) % 360) }

    /// `String.hashCode` of the JVM: s[0]·31^(n−1) + … + s[n−1] over UTF-16 code units, in 32-bit arithmetic.
    static func javaHash(_ text: String) -> Int32 {
        text.utf16.reduce(Int32(0)) { $0 &* 31 &+ Int32($1) }
    }
}

/// The artwork of the library on screen (the image half of DELOS for Android's `ArtworkStore`, `BoxArtCache` and
/// `HeroBitmaps`): decoded images kept in memory, each game's colors, the rendered game backgrounds, and the game
/// background the backdrop shows ([hero], `ShellState.hero`).
@MainActor
@Observable
final class HomeArt {
    /// The focused game's art while the library shows; the backdrop draws it.
    var hero: GameArt?
    /// How far the game overview's page is scrolled (stage pixels, 0 without an overview): the backdrop zooms and drifts
    /// with it (``OverviewMotion/heroZoom(_:)``, ``OverviewMotion/heroDrift(_:)``), as the whole background does in DELOS
    /// for Android.
    var overviewScroll = 0.0 {
        didSet {
            let deep = OverviewMotion.deep(overviewScroll) > 0.5
            if deep != heroDeep { heroDeep = deep }
        }
    }
    /// The page is scrolled so far that Game info's darkened copy of ``hero`` is what shows.
    private(set) var heroDeep = false
    /// The colors of each game's cover once worked out (a nil value: a grey cover), by game key.
    private(set) var coverColors: [String: GameColors?] = [:]
    /// The colors of each game's background once rendered.
    private(set) var heroColors: [String: GameColors?] = [:]
    /// How bright the background behind the texts is where, by game (``HeroLuma``; they read it to stay legible): of the ``lumasKept`` games shown last.
    private(set) var heroLumas: [String: HeroLuma] = [:]
    /// The render each of ``heroLumas`` was measured on, the one shown last at the end.
    @ObservationIgnored private var measured: [(id: String, render: String)] = []
    /// More than are ever on their way through the backdrop at once.
    static let lumasKept = 24
    /// How bright the picture of ``hero`` is where; nil: it has none, or is not measured yet.
    var heroLuma: HeroLuma? { hero.flatMap { $0.image == nil ? nil : heroLumas[$0.id] } }

    @ObservationIgnored let artwork: ArtworkStore
    @ObservationIgnored private var warning: MemoryWarning?
    @ObservationIgnored private var images = MemoryCache<CGImage>(imageBytes: 96 * 1024 * 1024)
    @ObservationIgnored private var renders = MemoryCache<HeroRender.Result>(costLimit: 64 * 1024 * 1024) { $0.image.width * $0.image.height * 4 + $0.luma.bytes }
    /// What ``animation(hostID:app:kind:)`` found, by image and the game's artwork revision (an entry may be nil: a still image).
    @ObservationIgnored private var animations = MemoryCache<AnimatedSource?>(costLimit: 512) { _ in 1 }
    /// The image each game's cover colors were taken from.
    @ObservationIgnored private var coverSources: [String: ObjectIdentifier] = [:]

    /// [center]: where the system says that it runs out of memory.
    init(artwork: ArtworkStore, center: NotificationCenter = .default) {
        self.artwork = artwork
        warning = MemoryWarning(center) { [weak self] in self?.releaseMemory() }
    }

    /// The colors the interface takes from a game: its cover's, the game background's while those are unknown.
    func gameColors(_ key: String) -> GameColors? {
        if let cover = coverColors[key] { return cover }
        return heroColors[key] ?? nil
    }

    /// Whether the game's colors are worked out (they may be nil: a grey image).
    func colorsKnown(_ key: String) -> Bool { coverColors[key] != nil || heroColors[key] != nil }

    /// The main hue of the game's background once rendered (the title's gradient).
    func heroHue(_ key: String) -> Double? { (heroColors[key] ?? nil)?.hues.first }

    // MARK: Images

    /// The longest side of a decoded game background: 2560 on iPhone, iPad and Mac, and 1600 on Apple TV, whose interface is
    /// drawn at 1× (``TVInterfaceScale``) and whose unblurred background is ``HeroRender/sharpWidth`` wide. The blurred
    /// background is only 420 wide anywhere, so 1600 is all the platform can show.
    static var heroPixels: Int {
        #if os(tvOS)
        HeroRender.sharpWidth
        #else
        2560
        #endif
    }

    /// The SteamGridDB image of [kind], decoded; nil when there is none. Kept by the game's own artwork revision
    /// (``ArtworkStore/revision(hostID:appID:)``): another game's download keeps this decoded image, so the screens that show it
    /// do not see a new image and fade or slide it in again.
    func image(hostID: String, appID: Int, kind: ArtKind) async -> CGImage? {
        let key = sgdbKey(hostID: hostID, appID: appID, kind: kind)
        if let image = images[key] { return image }
        guard let data = await artwork.image(hostID: hostID, appID: appID, kind: kind),
              let image = await Self.decode(data, maxPixels: kind == .logo ? LogoSize.longest : kind == .hero ? Self.heroPixels : 1500,
                                            fit: kind == .logo ? LogoSize.box : nil) else { return nil }
        images[key] = image
        return image
    }

    /// The image of [kind] for [app]: DELOS's own entries (Desktop, Remote Input, ...) have bundled artwork, a game its
    /// SteamGridDB image; nil when there is none (the logo of a bundled entry is its name). [titled] false: a bundled cover without its title.
    func image(hostID: String, app: HostApp, kind: ArtKind, titled: Bool = true) async -> CGImage? {
        guard let bundled = BundledArtwork.kind(app) else { return await image(hostID: hostID, appID: app.id, kind: kind) }
        let key = Self.bundledKey(bundled, kind, titled: titled)
        if let image = images[key] { return image }
        guard let image = await BundledArtwork.image(bundled, kind, maxPixels: kind == .hero ? Self.heroPixels : 1500, titled: titled) else { return nil }
        images[key] = image
        return image
    }

    private static func bundledKey(_ bundled: BundledArtwork.Kind, _ kind: ArtKind, titled: Bool) -> String {
        "bundled/\(bundled.rawValue)/\(bundled.file(kind, titled: titled) ?? "")"
    }

    /// The same without waiting, for what is in memory already.
    func cachedImage(hostID: String, app: HostApp, kind: ArtKind, titled: Bool = true) -> CGImage? {
        if let bundled = BundledArtwork.kind(app) { return images[Self.bundledKey(bundled, kind, titled: titled)] }
        return cachedImage(hostID: hostID, appID: app.id, kind: kind)
    }

    /// The PC's box art of an app, from the cache or the PC.
    func boxArt(hostID: String, appID: Int, hosts: HostStore) async -> CGImage? {
        let key = "box/\(hostID)/\(appID)"
        if let image = images[key] { return image }
        #if DEBUG
        if let data = DemoHarness.cover(appID), let image = await Self.decode(data, maxPixels: 1500) {
            images[key] = image
            return image
        }
        #endif
        guard let (client, _, pin) = try? hosts.pairedClient(hostID),
              let data = await artwork.boxArt(hostID: hostID, appID: appID, fetch: { try await client.appAsset(appID: appID, pin: pin) }),
              let image = await Self.decode(data, maxPixels: 1500) else { return nil }
        images[key] = image
        return image
    }

    /// A choice's thumbnail on the Artwork screen, decoded no larger than a tile needs.
    func thumbnail(_ image: SteamGridDBImage) async -> CGImage? {
        let key = "thumb/\(image.id)"
        if let cached = images[key] { return cached }
        guard let data = await artwork.thumbnail(image), let decoded = await Self.decode(data, maxPixels: 700) else { return nil }
        images[key] = decoded
        return decoded
    }

    func cachedThumbnail(_ image: SteamGridDBImage) -> CGImage? { images["thumb/\(image.id)"] }

    func cachedImage(hostID: String, appID: Int, kind: ArtKind) -> CGImage? {
        images[sgdbKey(hostID: hostID, appID: appID, kind: kind)]
    }

    /// The cache key of a game's SteamGridDB image of [kind] at its current artwork revision.
    private func sgdbKey(hostID: String, appID: Int, kind: ArtKind) -> String {
        "sgdb/\(hostID)/\(appID)/\(kind.rawValue)#\(artwork.revision(hostID: hostID, appID: appID))"
    }

    /// Keeps [boxArt] as the PC's picture of an app (tests, whose PC never answers).
    func keep(boxArt: CGImage, hostID: String, appID: Int) { images["box/\(hostID)/\(appID)"] = boxArt }

    func cachedBoxArt(hostID: String, appID: Int) -> CGImage? { images["box/\(hostID)/\(appID)"] }

    /// What a cover of the library shows, from memory (``Cover``): the SteamGridDB cover (the wide one for the [wide]
    /// first cover; DELOS's own entries' bundled art, without its title where that is not [titled]), else the PC's box art; nil when none is decoded yet.
    func cachedCard(hostID: String, app: HostApp, wide: Bool, titled: Bool = true) -> CGImage? {
        let kind: ArtKind = wide ? .wide : .cover
        if BundledArtwork.kind(app) != nil { return cachedImage(hostID: hostID, app: app, kind: kind, titled: titled) }
        if artwork.enabled, let tile = cachedImage(hostID: hostID, appID: app.id, kind: kind) { return tile }
        return cachedBoxArt(hostID: hostID, appID: app.id)
    }

    /// The logo of a game's title (`GameTitle`, the overview's header): its SteamGridDB logo, the player's choice or else
    /// the default one; nil without SteamGridDB, without a logo, and for DELOS's own entries, whose name is their logo.
    func logo(hostID: String, app: HostApp) async -> CGImage? {
        guard BundledArtwork.kind(app) == nil, artwork.enabled else { return nil }
        return await image(hostID: hostID, appID: app.id, kind: .logo)
    }

    /// The same without waiting, for a logo in memory already.
    func cachedLogo(hostID: String, app: HostApp) -> CGImage? {
        guard BundledArtwork.kind(app) == nil, artwork.enabled else { return nil }
        return cachedImage(hostID: hostID, appID: app.id, kind: .logo)
    }

    /// The key of the animation ``animation(hostID:app:kind:)`` gives (``AnimatedFrames`` knows its frame by it).
    func animationKey(hostID: String, appID: Int, kind: ArtKind) -> String {
        sgdbKey(hostID: hostID, appID: appID, kind: kind)
    }

    /// The SteamGridDB image of [kind] when it is an animation that plays (its still first frame is ``image(hostID:appID:kind:)``),
    /// nil for a still image, none, or DELOS's own entries (`rememberAnimatedArtwork`). The answer is kept per artwork revision.
    func animation(hostID: String, app: HostApp, kind: ArtKind) async -> AnimatedSource? {
        guard BundledArtwork.kind(app) == nil, artwork.enabled else { return nil }
        let key = animationKey(hostID: hostID, appID: app.id, kind: kind)
        if let known = animations[key] { return known }
        let source = await artwork.animation(hostID: hostID, appID: app.id, kind: kind).map { AnimatedSource(key: key, data: $0) }
        animations[key] = .some(source)
        return source
    }

    /// Decodes an image no larger than [maxPixels] on its longer side, and than [fit] where there is one, off the main thread.
    nonisolated static func decode(_ data: Data, maxPixels: Int, fit: CGSize? = nil) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            InterfaceTestSignals.timed(.decode) {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                var side = maxPixels
                if let fit, let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                   let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int {
                    side = min(side, LogoSize.side(width: width, height: height, box: fit))
                }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: side,
                ] as CFDictionary)
            }
        }.value
    }

    // MARK: Colors and backgrounds

    /// Works out the colors of a game's [cover] once per image (`HeroBitmaps.analyzeCover`), off the main thread.
    func analyzeCover(_ key: String, _ cover: CGImage) {
        let source = ObjectIdentifier(cover)
        guard coverSources[key] != source else { return }
        coverSources[key] = source
        Task {
            let colors = await Task.detached(priority: .utility) { () -> GameColors? in
                let width = 120, height = min(max(Int(120.0 * Double(cover.height) / Double(max(cover.width, 1))), 1), 360)
                guard var small = Bitmap(width: width, height: height) else { return nil }
                small.draw(cover, in: CGRect(x: 0, y: 0, width: width, height: height))
                return GameColors.dominant(small.argb())
            }.value
            // A newer image of the game is on its way: its colors replace these
            guard coverSources[key] == source else { return }
            coverColors[key] = .some(colors)
        }
    }

    /// The game background of [art] with a blur of [blur] stage pixels for [area], rendered once and kept. [behindTexts]: it is the backdrop's, by which
    /// the texts over it are judged (``heroLumas``), not another crop or blur of the same game.
    /// Nil for a task that was cancelled meanwhile: a newer picture is there already.
    func background(_ art: GameArt, blur: Int, area: HeroArea, behindTexts: Bool = false) async -> CGImage? {
        guard let source = art.image else { return nil }
        let key = Self.renderKey(art, source, blur, area)
        let result: HeroRender.Result
        if let known = renders[key] {
            result = known
        } else {
            guard let made = await Task.detached(priority: .userInitiated, operation: {
                InterfaceTestSignals.timed(.render) { HeroRender.render(source, blur: blur, area: area) }
            }).value
            else { return nil }
            result = made
            renders[key] = made
            heroColors[art.id] = .some(made.colors)
        }
        guard !Task.isCancelled else { return nil }
        if behindTexts { measure(art.id, key, result.luma) }
        return result.image
    }

    private func measure(_ id: String, _ render: String, _ luma: HeroLuma) {
        let known = measured.firstIndex { $0.id == id }.map { measured.remove(at: $0) }
        measured.append((id, render))
        if known?.render != render { heroLumas[id] = luma }
        if measured.count > Self.lumasKept { heroLumas[measured.removeFirst().id] = nil }
    }

    func cachedBackground(_ art: GameArt, blur: Int, area: HeroArea) -> CGImage? {
        art.image.flatMap { renders[Self.renderKey(art, $0, blur, area)]?.image }
    }

    private static func renderKey(_ art: GameArt, _ source: CGImage, _ blur: Int, _ area: HeroArea) -> String {
        "\(art.id)/\(ObjectIdentifier(source).hashValue)/\(blur)/\(area.width)x\(area.height)"
    }

    /// The system runs out of memory: what no view holds goes and is decoded again when it is shown.
    private func releaseMemory() {
        images.removeAll()
        renders.removeAll()
        animations.removeAll()
    }
}

/// A small least-recently-used memory cache limited by cost (decoded images: bytes), not by count. A value dearer than
/// the whole limit is not kept.
struct MemoryCache<Value> {
    let costLimit: Int
    private let cost: (Value) -> Int
    private var values: [String: (value: Value, cost: Int)] = [:]
    private var order: [String] = []
    private(set) var totalCost = 0

    init(costLimit: Int, cost: @escaping (Value) -> Int) {
        self.costLimit = costLimit
        self.cost = cost
    }

    subscript(key: String) -> Value? {
        mutating get {
            guard let entry = values[key] else { return nil }
            order.removeAll { $0 == key }
            order.append(key)
            return entry.value
        }
        set {
            order.removeAll { $0 == key }
            if let old = values.removeValue(forKey: key) { totalCost -= old.cost }
            guard let newValue else { return }
            let price = cost(newValue)
            guard price <= costLimit else { return }
            values[key] = (newValue, price)
            totalCost += price
            order.append(key)
            while totalCost > costLimit, !order.isEmpty {
                if let dropped = values.removeValue(forKey: order.removeFirst()) { totalCost -= dropped.cost }
            }
        }
    }

    mutating func removeAll() {
        values.removeAll()
        order.removeAll()
        totalCost = 0
    }
}

extension MemoryCache where Value == CGImage {
    /// A cache of decoded images: a bitmap costs width × height × 4 bytes.
    init(imageBytes: Int) {
        self.init(costLimit: imageBytes) { $0.width * $0.height * 4 }
    }
}

/// The size a game's title logo is decoded at (`SteamGridDb.kt · decodeTitleLogo`, `logoSize`): its title box on this screen, at the
/// largest interface scale. The screen draws a picture smaller by reading its nearest pixels alone, which made the edges of a logo several
/// times its box jagged, a tall one's most. ImageIO's reduction takes in every pixel, so it needs no halves on the way (Android's
/// `halvings`).
enum LogoSize {
    /// Never larger than this, pixels.
    static let longest = 1200

    /// The title box, pixels of this screen.
    @MainActor static var box: CGSize {
        #if canImport(UIKit)
        let window = AppScene.window
        let size = window?.bounds.size ?? .zero, scale = window?.interfaceDisplayScale ?? 1
        #else
        let screen = NSScreen.main
        let size = screen?.frame.size ?? .zero, scale = Double(screen?.backingScaleFactor ?? 1)
        #endif
        let stage = Stage(size: size, sizing: StageSizing(mmPerPoint: PanelSize.current(displayScale: scale),
                                                        size: Double(InterfaceSize.options.max() ?? 100) / 100, fitShare: StageSizing.platformFitShare))
        return CGSize(width: stage.px(HomeLayout.titleMaxBeside) * scale, height: stage.px(HomeLayout.titleBoxMax - 2 * HomeLayout.logoPad) * scale)
    }

    /// The longer side of a [width] x [height] logo that fits in [box], never enlarged.
    static func side(width: Int, height: Int, box: CGSize) -> Int {
        guard width > 0, height > 0, box.width > 0, box.height > 0 else { return longest }
        let share = min(box.width / Double(width), box.height / Double(height), 1)
        return max(Int((Double(max(width, height)) * share).rounded()), 1)
    }
}

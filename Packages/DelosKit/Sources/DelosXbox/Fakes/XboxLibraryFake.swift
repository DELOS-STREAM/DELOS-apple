#if DELOS_XBOX && DELOS_XBOX_CLOUD && DEBUG
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// Debug builds only: a cloud library of invented games, one fixed `name` per preview (XboxLibraryFake.kt); nothing asks the network. Its pictures are
/// drawn into the app's caches. The names:
/// - `ready` (and every unknown one): 48 playable games of 160, all shelves, 9 h 40 min of 10 h left; `few`: three playable games.
/// - `titles`, `names`, `covers`: the steps of the first opening, standing still; `opening`: the same three running, about 6 s, then `ready`.
/// - `failed`: the first opening without a connection. `offline`: the kept library after a failed check. `checking`: the kept one during a check.
/// - `no_plan`, `not_here`: the account may not play; `none`: it may, but has no game.
/// - `hours_low`, `hours_none`, `unlimited`, `no_hours`: the time left. `no_shelves`: the service gave no shelf and nothing was played.
/// - `ahead`, `ahead_paused`: covers of the catalogue on their way, or waiting for a network that is not metered; missing covers come after a moment.
/// - `wait_short`, `wait_long`: 4 and 12 minutes of wait for every game. `other_game`: another game of the account still runs; `other_unknown`: the
///   same, and the service does not say which.
///
/// Ratings, time to beat and time played: every sixth game has no sure match, others only one value; the first eight of "recent" were played. `bare`:
/// none, and full records with the name alone. `no_pictures`: no picture ever comes.
@MainActor @Observable
package final class XboxLibraryFake: XboxLibrary {
    package var state: CloudLibrary
    package let playedChanges = 0
    @ObservationIgnored private let name: String?
    @ObservationIgnored private let games = (0..<160).map(XboxLibraryFake.game)
    @ObservationIgnored private var drawn: Set<String> = []
    @ObservationIgnored private var other: Bool
    @ObservationIgnored private let folder: URL

    package init(_ name: String?) {
        self.name = name
        other = ["other_game", "other_unknown", "other_several", "same_game"].contains(name)
        folder = URL.cachesDirectory.appending(path: "xbox-library-fake", directoryHint: .isDirectory)
        state = Self.library(name, games)
    }

    package func shown() {}
    package func glance() {}
    package let uncounted: Int64? = nil
    package func awaitCount() async {}
    package func refresh() {
        guard name == "failed" || name == "offline" else { return }
        state.failure = nil
        state.checking = true
    }
    package func visible(_ ids: [String]) {}

    /// `opening`: runs the three steps; the preview calls it from a task of its own.
    package func run() async {
        guard name == "opening" else { return }
        await Self.rest(1_000)
        for (step, total) in [(CloudStep.titles, 2_933), (.names, 2_933), (.covers, 48)] {
            for tenth in 0...10 {
                if Task.isCancelled { return }
                state = CloudLibrary(access: .allowed, opening: CloudOpening(step: step, done: total * tenth / 10, total: total))
                await Self.rest(180)
            }
        }
        state = Self.library("ready", games)
    }

    private static func rest(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    private static func library(_ name: String?, _ games: [CloudGame]) -> CloudLibrary {
        var full = CloudLibrary(
            access: .allowed, plan: "Game Pass Premium", time: CloudTime(leftMinutes: 580, totalMinutes: 600, resets: .monthly), games: games,
            recent: [0, 7, 12, 3, 21, 30, 5, 18, 40, 9, 33, 26].enumerated().map { i, n in CloudPlayed(id: id(n), at: now - Int64(i * i * 11 + 1) * 3_600_000) },
            new: [3, 50, 61, 14, 72, 80, 95].map(id), leaving: [9, 55, 70].map(id), popular: [12, 0, 60, 33, 51, 7, 90, 21, 104].map(id),
            checkedAt: now, ahead: CloudAhead(kept: games.count, total: games.count))
        func opening(_ step: CloudStep, _ done: Int, _ total: Int) -> CloudLibrary {
            CloudLibrary(access: .allowed, opening: CloudOpening(step: step, done: done, total: total))
        }
        func hours(_ left: Int) -> CloudTime { CloudTime(leftMinutes: left, totalMinutes: 600, resets: .monthly) }
        switch name {
        case "titles", "opening": return CloudLibrary(opening: CloudOpening(step: .titles))
        case "names": return opening(.names, 1_250, 2_933)
        case "covers": return opening(.covers, 41, 69)
        case "failed": return CloudLibrary(failure: .noNetwork)
        case "no_plan": return CloudLibrary(access: .noPlan)
        case "not_here": return CloudLibrary(access: .notInCountry)
        case "offline": full.failure = .noNetwork
        case "checking": full.checking = true
        case "none", "few":
            let playable = name == "few" ? 3 : 0
            full.games = games.enumerated().map { i, game in
                var game = game
                game.playable = i < playable
                return game
            }
            full.recent = Array(full.recent.prefix(name == "few" ? 1 : 0))
        case "hours_low": full.time = hours(42)
        case "hours_none": full.time = hours(0)
        case "unlimited":
            full.plan = "Game Pass Ultimate"
            full.time = CloudTime(leftMinutes: 0, totalMinutes: nil, unlimited: true)
        case "no_hours": (full.plan, full.time) = (nil, nil)
        case "no_shelves": (full.recent, full.new, full.leaving, full.popular) = ([], [], [], [])
        case "ahead": full.ahead = CloudAhead(kept: 61, total: games.count)
        case "ahead_paused": full.ahead = CloudAhead(kept: 61, total: games.count, pause: .metered)
        default: break
        }
        return full
    }

    private func file(_ address: String, _ kind: CloudPicture) -> URL {
        folder.appending(path: "\(address.dropFirst("fake:".count).replacing(":", with: "-"))-\(kind.width).png", directoryHint: .notDirectory)
    }

    package func kept(_ address: String, _ kind: CloudPicture) -> URL? {
        let file = file(address, kind)
        return drawn.contains(file.lastPathComponent) ? file : nil
    }

    package func picture(_ address: String, _ kind: CloudPicture) async -> URL? {
        if name == "no_pictures" { return nil }
        if let file = kept(address, kind) { return file }
        if name == "ahead" { await Self.rest(700) }
        let file = file(address, kind)
        guard await Task.detached(operation: { Self.draw(file, address, kind) }).value else { return nil }
        drawn.insert(file.lastPathComponent)
        return file
    }

    private func index(_ id: String) -> Int? { games.firstIndex { $0.id == id } }

    package func details(_ id: String) async -> CloudDetails? {
        await Self.rest(150)
        guard let n = index(id) else { return nil }
        if name == "bare" { return CloudDetails(id: id) }
        let game = games[n]
        return CloudDetails(
            id: id, description: (0..<4).map { Self.story[(n + $0) % Self.story.count] }.joined(separator: "\n\n"), summary: Self.story[n % Self.story.count],
            publisher: game.publisher, developer: Self.studios[(n + 2) % Self.studios.count], released: game.released,
            rating: [CloudRating(name: "PEGI 7", description: "Od sedmi let", age: 7, reasons: ["Mírné násilí"]),
                     CloudRating(name: "PEGI 12", description: "Od dvanácti let", age: 12, reasons: ["Střední násilí", "Nákupy ve hře"]),
                     CloudRating(name: "PEGI 16", description: "Od šestnácti let", age: 16, reasons: ["Silné násilí"])][n % 3],
            features: Array(["Jeden hráč", "Online kooperativní hra (4)", "Úspěchy Xbox"].prefix(1 + n % 3)), wide: "fake:\(n):wide",
            screenshots: (0..<3 + n % 6).map { "fake:\(n):shot\($0)" },
            // Nothing plays behind these addresses
            trailers: (0..<n % 3).map { CloudTrailer(title: "\(game.name): ukázka \($0 + 1)", stream: "https://example.com/\(n)-\($0).m3u8", poster: "fake:\(n):trailer\($0)") })
    }

    package func facts(_ id: String, early: @escaping @MainActor @Sendable (CloudFacts?) -> Void) async -> CloudFacts? {
        // As in life: some time after the page is there
        await Self.rest(1_500)
        guard let n = index(id), name != "bare", name != "offline" else { return nil }
        // As in life: some have no match, some only one of the three
        let found: CloudFacts? = switch n % 6 {
        case 4: nil
        case 5: CloudFacts(beatMinutes: 312)
        case 3: CloudFacts(players: CloudScore(percent: 71, count: 24))
        default: CloudFacts(critics: CloudScore(percent: 70 + n * 7 % 27, count: 12 + n % 40), players: CloudScore(percent: 64 + n * 5 % 33, count: 180 + n * 131 % 9_000),
                            beatMinutes: 95 + n * 347 % 5_400)
        }
        var rated = found
        rated?.beatMinutes = nil
        early(rated)
        await Self.rest(1_500)
        return found
    }

    package func played(_ id: String) -> CloudPlayTime? {
        guard name != "bare", let i = state.recent.prefix(8).firstIndex(where: { $0.id == id }) else { return nil }
        return CloudPlayTime(millis: Int64((9 - i) * 5_400_000 + i * 780_000), lastAt: state.recent[i].at!)
    }

    package func wait(_ id: String) async -> Int? {
        await Self.rest(300)
        return switch name {
        case "wait_short": 4
        case "wait_long": 12
        case "offline": nil
        default: 0
        }
    }

    package func running() async -> CloudRunning? {
        await Self.rest(300)
        if name == "offline" { return nil }
        return other ? CloudRunning(game: name == "other_game" ? games[7] : name == "same_game" ? games[0] : nil, sessions: name == "other_several" ? 2 : 1) : CloudRunning(game: nil, sessions: 0)
    }

    package func endRunning() async -> Bool {
        await Self.rest(600)
        other = false
        return true
    }

    package func picturesSize() async -> Int64 {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    package func deletePictures() async {
        drawn = []
        try? FileManager.default.removeItem(at: folder)
        state.ahead = CloudAhead(kept: 0, total: games.count)
    }

    // MARK: - The pictures

    /// Two hues of the game's own, a few shapes, and on a cover its name.
    private nonisolated static func draw(_ file: URL, _ address: String, _ kind: CloudPicture) -> Bool {
        guard let n = Int(address.split(separator: ":")[1]) else { return false }
        let width = kind == .cover ? 320 : 960, height = kind == .cover ? 480 : 540
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        let hue = Double(n * 47 % 360)
        // Every ninth is nearly white and every eleventh nearly black: what stands on a picture must be readable on them too
        let light = n % 9 == 4 ? 0.97 : n % 11 == 6 ? 0.12 : 0.8
        let strong = n % 9 == 4 ? 0.12 : 0.7
        let ground = CGGradient(colorsSpace: space, colors: [color(hue, strong, light), color(hue + 70, strong, light * 0.55)] as CFArray, locations: nil)!
        c.drawLinearGradient(ground, start: CGPoint(x: 0, y: height), end: CGPoint(x: width, y: 0), options: [])
        var seed = Seed(address)
        for _ in 0..<6 {
            c.setFillColor(color(hue + Double(seed.next(90)), strong * 0.8, min(1, light * 1.2), alpha: 60 / 255))
            let center = CGPoint(x: seed.next(width), y: height - seed.next(height))
            let radius = Double(width) * (0.08 + Double(seed.next(1 << 24)) / Double(1 << 24) * 0.25)
            c.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        if kind == .cover {
            var middle = CTTextAlignment.center
            let style = withUnsafeBytes(of: &middle) { CTParagraphStyleCreate([CTParagraphStyleSetting(spec: .alignment, valueSize: $0.count, value: $0.baseAddress!)], 1) }
            let text = NSAttributedString(string: title(n), attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateUIFontForLanguage(.emphasizedSystem, 40, nil)!,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: light > 0.9 ? 0 : 1, alpha: 1),
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style])
            let box = CGPath(rect: CGRect(x: 24, y: 0, width: Double(width) - 48, height: Double(height) * 0.38), transform: nil)
            CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(text), CFRange(), box, nil), c)
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let image = c.makeImage(), let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(out, image, nil)
        return CGImageDestinationFinalize(out)
    }

    private nonisolated static func color(_ hue: Double, _ strong: Double, _ light: Double, alpha: Double = 1) -> CGColor {
        func part(_ offset: Double) -> Double {
            let k = (offset + hue / 60).truncatingRemainder(dividingBy: 6)
            return light - light * strong * max(0, min(k, 4 - k, 1))
        }
        return CGColor(srgbRed: part(5), green: part(3), blue: part(1), alpha: alpha)
    }

    /// The same numbers for the same address, as `java.util.Random` over the text's hash gives them.
    private struct Seed {
        private var state: UInt64
        private static let mask: UInt64 = 1 << 48 - 1

        init(_ text: String) {
            let hash = text.utf16.reduce(Int32(0)) { $0 &* 31 &+ Int32($1) }
            state = (UInt64(bitPattern: Int64(hash)) ^ 0x5_DEEC_E66D) & Self.mask
        }

        mutating func next(_ bound: Int) -> Int {
            state = (state &* 0x5_DEEC_E66D &+ 0xB) & Self.mask
            let bits = Int(state >> 17)
            return bound & (bound - 1) == 0 ? (bound * bits) >> 31 : bits % bound
        }
    }

    // MARK: - The games

    /// 2026-12-28, a fixed day: a preview looks the same tomorrow.
    private nonisolated static let now: Int64 = 1_798_480_800_000

    private nonisolated static let names = [
        "Lucerna pod ledem", "Copper Tide", "Říční pošta", "Nightglass", "The Quiet Orchard", "Sedm mostů", "Volt Rally", "Harbour of Paper Kings", "Moss & Iron",
        "Echo Valley Express", "Poslední cukrárna", "Starling", "Hollow Crown Tactics", "Pan Vítr", "Deep Lantern: The Long Way Home", "Orbit Farm", "Cinder Road",
        "Zahrada stínů", "Skyline Couriers", "Ember & Oak", "Tichá stanice", "Blue Meridian", "Kingdom of Kites", "Marble Fox", "Northern Freight Simulator 2026",
        "Ink Harbor", "Drátenictví", "Solstice Runner", "Glass Dunes", "Wren", "Papírový drak", "Iron Petals", "Two Rivers", "Midnight Bakery", "Fathom"]
    private nonisolated static let studios = ["Modrá sova", "Tallow Games", "Studio Kaštan", "Nine Paper Boats", "Harbor Light Interactive", "Drobné kolo"]
    private nonisolated static let categories = ["Akční a adventury", "Rolové", "Strategie", "Simulátory", "Závodění a létání", "Plošinové", "Rodina a děti", "Střílečky", "Sport",
                                                 "Puzzle a minihry"]
    private nonisolated static let story = [
        "Město usnulo pod sněhem a jen jedna lucerna ještě svítí. Vydej se s ní ulicemi, které si pamatují víc než jejich obyvatelé.",
        "Build a small fleet, trade with the islands and find out why the tide stopped coming back.",
        "Každé ráno přijde balík bez adresy. Doruč ho dřív, než si řeka najde nové koryto.",
        "A calm game about a very loud machine. Repair it piece by piece, or let it teach you a new song."]

    private nonisolated static func id(_ n: Int) -> String { String(format: "FAKE%08d", n) }
    private nonisolated static func title(_ n: Int) -> String { names[n % names.count] + (n >= names.count ? " \(n / names.count + 1)" : "") }

    private nonisolated static func game(_ n: Int) -> CloudGame {
        let main = n % categories.count, second = (n * 3 + 1) % categories.count
        var players: Set<CloudPlayers> = [.solo]
        if n % 3 == 0 { players.insert(.online) }
        if n % 5 == 0 { players.insert(.local) }
        let known = n % 13 != 5
        return CloudGame(id: id(n), target: XboxTarget(.cloud, "FAKE\(n)"), name: title(n), playable: n < 48, publisher: studios[n % studios.count],
                         categories: main == second ? [categories[main]] : [categories[main], categories[second]], cover: "fake:\(n):cover", touch: n % 4 == 0,
                         players: known ? players : nil, released: known ? CloudDay(2015 + n % 12, 1 + n % 12, 1 + n % 27) : nil)
    }
}
#endif

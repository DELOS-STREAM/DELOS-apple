#if DELOS_XBOX && DELOS_XBOX_CLOUD
import Foundation

/// What the lists need of a game, as the catalogue names it.
struct CatalogEntry: Equatable, Sendable {
    let name: String
    let publisher: String?
    let categories: [String]
    let cover: String?
}

/// The public catalogue (4.3; XboxCatalog.kt), without an account, for one country and language. Blocking; any thread. The short record of a game comes
/// 50 at a time in about a second, the full one 20 at a time in 4 to 18 s (measured 2026-12-28). Names are shown and never logged.
struct XboxCatalog: Sendable {
    let http: any XboxHttp
    let log: XboxLog
    let market: String
    let locale: String

    /// The short records of `ids`, at most ``atOnce``, by id in capitals; one the catalogue does not know is left out.
    func entries(_ ids: [String]) throws(XboxException) -> [String: CatalogEntry] {
        var found: [String: CatalogEntry] = [:]
        for (id, o) in try products(ids, Self.short, Self.names) {
            guard let name = o.named("ProductTitle") else { continue }
            found[id] = CatalogEntry(name: name, publisher: o.named("PublisherName"), categories: o.texts("LocalizedCategories"), cover: Self.picture(o.child("Image_Poster")))
        }
        return found
    }

    /// The full records of `ids`, at most ``detailsAtOnce``.
    func details(_ ids: [String]) throws(XboxException) -> [String: CloudDetails] {
        var found: [String: CloudDetails] = [:]
        for (id, o) in try products(ids, Self.full, "game details") { found[id] = Self.details(id, o) }
        return found
    }

    /// The games of shelf `id` in its order; the first element of the answer describes the shelf.
    func shelf(_ id: String) throws(XboxException) -> [String] {
        let step = "shelf"
        let answer = try http.call(XboxRequest(step: step, method: "GET", url: "https://catalog.gamepass.com/sigls/v2?id=\(id)&market=\(market)&language=\(locale)",
                                               headers: XboxConstants.catalogHeaders), log)
        if !answer.ok { throw XboxException(.refused, step, answer.code, errorCode(answer.body)) }
        guard let list = Json(parsing: answer.body)?.list else { throw XboxException(.unreadable, step, answer.code) }
        var seen: Set<String> = []
        return list.compactMap { $0.object?.text("id")?.uppercased() }.filter { seen.insert($0).inserted }
    }

    /// Asked once more when it did not come or the catalogue was overloaded, as it often is the first time.
    private func products(_ ids: [String], _ hydration: String, _ step: String) throws(XboxException) -> [(String, JsonObject)] {
        func ask() throws(XboxException) -> JsonObject {
            let body: JsonObject = ["Products": .list(ids.map(Json.text))]
            return try http.call(XboxRequest(step: step, method: "POST", url: XboxConstants.catalogURL(market: market, locale: locale, hydration: hydration),
                                             headers: XboxConstants.catalogHeaders, body: body.description, limitMs: Self.limitMs), log).objectOrFail(step, log)
        }
        let o: JsonObject
        do { o = try ask() } catch {
            if error.failure != .noNetwork && error.failure != .serviceDown { throw error }
            o = try ask()
        }
        // A map by product id, or a list (4.3)
        if let map = o.child("Products") { return map.fields.compactMap { field in field.value.object.map { (field.name.uppercased(), $0) } } }
        return o.children("Products").compactMap { p in p.text("StoreId").map { ($0.uppercased(), p) } }
    }

    /// The catalogue takes 100 at most.
    static let atOnce = 50
    static let detailsAtOnce = 20
    static let names = "title names"
    private static let limitMs: Int64 = 25_000
    private static let short = "RemoteLowJade0"
    private static let full = "RemoteHighSapphire0"

    static let new = "44a55037-770f-4bbf-bde5-a9fa27dba1da"
    static let leaving = "393f05bf-e596-4ef6-9487-6d4fa0eab987"
    static let popular = "e7590b22-e299-44db-ae22-25c61405454c"

    private static func address(_ text: String) -> String { text.hasPrefix("//") ? "https:\(text)" : text }
    private static func picture(_ o: JsonObject?) -> String? { o?.named("URL").map(address) }

    static func details(_ id: String, _ o: JsonObject) -> CloudDetails {
        let features = o.children("Attributes")
        var seen: Set<String> = []
        return CloudDetails(
            id: id, description: o.named("ProductDescription"), summary: o.named("ProductDescriptionShort"), publisher: o.named("PublisherName"),
            developer: o.named("DeveloperName"),
            // The day in UTC: the service means the moment of the start of sale. A placeholder far ahead is no day
            released: o.text("OriginalReleaseDate").flatMap(cloudMoment)?.day.within(1980...2100),
            rating: o.child("ContentRating").flatMap { r in
                r.named("LongName").map { CloudRating(name: $0, description: r.named("Description"), age: r.long("Age").map { Int($0) },
                                                      reasons: r.texts("LocalizedDescriptors") + r.texts("LocalizedInteractiveElements")) }
            },
            features: features.compactMap { $0.named("LocalizedName")?.split(whereSeparator: \.isWhitespace).joined(separator: " ") },
            wide: picture(o.child("Image_Hero")) ?? picture(o.child("Image_TitledHero")),
            screenshots: o.children("Screenshots").compactMap(picture).filter { seen.insert($0).inserted },
            trailers: o.children("Trailers").compactMap { t in
                guard let stream = t.child("FormatURL")?.named("Hls"), XboxCatalogMedia.host(stream) != nil else { return nil }
                return CloudTrailer(title: t.named("Caption"), stream: stream, poster: t.named("PreviewImageURL").map(address))
            },
            players: players(features.compactMap { $0.text("Name") }))
    }

    /// Nil when the record names no way to play.
    static func players(_ names: [String]) -> Set<CloudPlayers>? {
        var players: Set<CloudPlayers> = []
        if names.contains("SinglePlayer") { players.insert(.solo) }
        if names.contains(where: { $0.hasPrefix("XblOnline") || $0.hasPrefix("XblCrossPlatform") }) { players.insert(.online) }
        if names.contains(where: { $0.hasPrefix("XblLocal") || $0 == "SharedSplitScreen" }) { players.insert(.local) }
        return players.isEmpty ? nil : players
    }
}

private extension CloudDay {
    func within(_ years: ClosedRange<Int>) -> CloudDay? { years.contains(year) ? self : nil }
}

private extension JsonObject {
    func named(_ key: String) -> String? {
        guard let text = text(key)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    func texts(_ key: String) -> [String] {
        (self[key]?.list ?? []).compactMap { value in
            guard let text = value.string?.replacingOccurrences(of: "\u{a0}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text
        }
    }
}
#endif

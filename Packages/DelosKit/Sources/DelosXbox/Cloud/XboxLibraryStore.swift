#if DELOS_XBOX && DELOS_XBOX_CLOUD
import CryptoKit
import Foundation

/// The lists as they are kept: `library` without what only a running check knows, the country they are for, and when all names were asked for last.
struct KeptLibrary: Equatable, Sendable {
    let library: CloudLibrary
    let market: String
    let namesAt: Int64
    /// Whose it is (``XboxStore/account``); nil when that was not known.
    var account: String?
}

/// The cloud library on the device, under `root` (XboxLibraryStore.kt; left out of backups): the lists and full records of the signed-in account per
/// language, and the pictures, which are the same for everybody. A file is written beside its place and then moved there, so that none is ever half;
/// one that cannot be read is none. Blocking; any thread, but for ``kept(_:_:)``.
final class XboxLibraryStore: @unchecked Sendable {
    private let root: URL
    private let log: XboxLog
    private let files = FileManager.default
    private let lock = NSLock()
    // The names of the files that are there: asked while the grid is drawn, so never from the disk
    private var there: [CloudPicture: Set<String>] = [:]

    init(_ root: URL, _ log: XboxLog) { (self.root, self.log) = (root, log) }

    /// The app's own place for it. Apple TV lets an app write only under its caches: what the system takes away there is fetched again.
    static var place: URL {
        #if os(tvOS)
        URL.cachesDirectory.appending(path: "xbox-cloud", directoryHint: .isDirectory)
        #else
        URL.applicationSupportDirectory.appending(path: "xbox-cloud", directoryHint: .isDirectory)
        #endif
    }

    /// Learns which pictures there are; once, before anything else is asked.
    func open() {
        try? files.createDirectory(at: root, withIntermediateDirectories: true)
        var place = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
        for kind in CloudPicture.allCases {
            let found = (try? files.contentsOfDirectory(at: folder(kind), includingPropertiesForKeys: [.fileSizeKey])) ?? []
            let names = found.filter { ((try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) > 0 }.map(\.lastPathComponent)
            lock.withLock { there[kind, default: []].formUnion(names) }
        }
    }

    // MARK: - Lists

    private func lists(_ locale: String) -> URL { root.appending(path: "lists-\(locale).json", directoryHint: .notDirectory) }

    func read(_ locale: String) -> KeptLibrary? {
        let file = lists(locale)
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let kept = parseObject(String(decoding: data, as: UTF8.self)).flatMap(Self.library) { return kept }
        log.line("the kept library cannot be read")
        try? files.removeItem(at: file)
        return nil
    }

    @discardableResult
    func write(_ locale: String, _ kept: KeptLibrary) -> Bool { put(lists(locale), Data(Self.json(kept).description.utf8)) }

    // MARK: - Full records

    private func records(_ locale: String) -> URL { root.appending(path: "details-\(locale)", directoryHint: .isDirectory) }

    /// Nil for an id that is no plain name: it comes from the service and becomes a file's.
    private func record(_ locale: String, _ id: String) -> URL? {
        guard (4...32).contains(id.utf8.count), id.utf8.allSatisfy({ 0x30...0x39 ~= $0 || 0x41...0x5A ~= $0 }) else { return nil }
        return records(locale).appending(path: "\(id).json", directoryHint: .notDirectory)
    }

    func details(_ locale: String) -> Set<String> {
        Set(((try? files.contentsOfDirectory(atPath: records(locale).path)) ?? []).filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
    }

    /// The kept record and when it was written.
    func details(_ locale: String, _ id: String) -> (record: CloudDetails, at: Int64)? {
        guard let file = record(locale, id), let data = try? Data(contentsOf: file) else { return nil }
        guard let record = parseObject(String(decoding: data, as: UTF8.self)).flatMap({ Self.details(id, $0) }) else {
            try? files.removeItem(at: file)
            return nil
        }
        let at = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        return (record, Int64(at.timeIntervalSince1970 * 1000))
    }

    /// False when the device has no room for it.
    @discardableResult
    func write(_ locale: String, _ details: CloudDetails) -> Bool {
        guard let file = record(locale, details.id) else { return true }
        return put(file, Data(Self.json(details).description.utf8))
    }

    func dropDetails(_ locale: String, _ ids: some Sequence<String>) {
        for id in ids { if let file = record(locale, id) { try? files.removeItem(at: file) } }
    }

    /// The account is gone: its lists and records in every language, and the pictures of what was looked at. The covers are everybody's and stay.
    func forget() {
        for name in (try? files.contentsOfDirectory(atPath: root.path)) ?? [] where name.hasPrefix("lists-") || name.hasPrefix("details-") {
            try? files.removeItem(at: root.appending(path: name))
        }
        for kind in CloudPicture.allCases where kind != .cover { delete(kind) }
    }

    // MARK: - Pictures

    private var pictures: URL { root.appending(path: "pictures", directoryHint: .isDirectory) }
    private func folder(_ kind: CloudPicture) -> URL { pictures.appending(path: kind.rawValue, directoryHint: .isDirectory) }
    private func file(_ kind: CloudPicture, _ name: String) -> URL { folder(kind).appending(path: name, directoryHint: .notDirectory) }

    /// The file of `address` when it is there. Does not touch the disk.
    func kept(_ address: String, _ kind: CloudPicture) -> URL? {
        let name = Self.name(address)
        return lock.withLock({ there[kind]?.contains(name) == true }) ? file(kind, name) : nil
    }

    func keep(_ address: String, _ kind: CloudPicture, _ bytes: Data) -> URL? {
        let name = Self.name(address), file = file(kind, name)
        guard put(file, bytes) else { return nil }
        lock.withLock { _ = there[kind, default: []].insert(name) }
        return file
    }

    /// Deletes the covers that belong to none of `addresses`.
    func dropCoversBut(_ addresses: [String]) {
        let wanted = Set(addresses.map(Self.name))
        let gone = lock.withLock { () -> Set<String> in
            let gone = there[.cover, default: []].subtracting(wanted)
            there[.cover]?.subtract(gone)
            return gone
        }
        for name in gone { try? files.removeItem(at: file(.cover, name)) }
        if !gone.isEmpty { log.line("covers: \(gone.count) of games that are gone deleted") }
    }

    func size() -> Int64 {
        CloudPicture.allCases.reduce(0) { total, kind in
            ((try? files.contentsOfDirectory(at: folder(kind), includingPropertiesForKeys: [.fileSizeKey])) ?? [])
                .reduce(total) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        }
    }

    func deletePictures() { CloudPicture.allCases.forEach(delete) }

    private func delete(_ kind: CloudPicture) {
        lock.withLock { there[kind] = [] }
        try? files.removeItem(at: folder(kind))
    }

    private func put(_ file: URL, _ data: Data) -> Bool {
        do {
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            return true
        } catch {
            // A full disk: what is there stays
            log.line("the library is not kept (\((error as NSError).code))")
            return false
        }
    }

    /// The last part of an address holds the picture's own id; anything else is named by its hash.
    static func name(_ address: String) -> String {
        let path = address.prefix { $0 != "?" }
        let last = path.lastIndex(of: "/").map { path[path.index(after: $0)...] } ?? path
        func isWord(_ c: UInt8) -> Bool { 0x30...0x39 ~= c || 0x41...0x5A ~= c || 0x61...0x7A ~= c }
        if (8...200).contains(last.utf8.count), isWord(last.utf8.first!), last.utf8.allSatisfy({ isWord($0) || $0 == 0x2E || $0 == 0x2D }) { return String(last) }
        return SHA256.hash(data: Data(address.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - The files' form

    private static let version = 1

    /// Without what is empty: most of three thousand games' fields.
    private static func slim(_ fields: KeyValuePairs<String, Json?>) -> Json {
        .object(JsonObject(fields.compactMap { name, value in
            switch value {
            case nil, .text("")?, .flag(false)?, .list([])?: nil
            case let value?: (name, value)
            }
        }))
    }

    private static func texts(_ list: [String]) -> Json { .list(list.map(Json.text)) }
    private static func number(_ value: (some BinaryInteger)?) -> Json? { value.map { .number($0) } }
    private static func players(_ set: Set<CloudPlayers>?) -> Json? {
        set.map { set in .text(CloudPlayers.allCases.filter(set.contains).map(\.rawValue).joined(separator: ",")) }
    }
    private static func players(_ text: String?) -> Set<CloudPlayers>? {
        let players = Set((text ?? "").split(separator: ",").compactMap { CloudPlayers(rawValue: String($0)) })
        return players.isEmpty ? nil : players
    }

    static func json(_ kept: KeptLibrary) -> Json {
        let library = kept.library
        return slim([
            "version": .number(version), "market": .text(kept.market), "namesAt": .number(kept.namesAt), "account": kept.account.map(Json.text),
            "checkedAt": number(library.checkedAt), "access": .text(library.access.rawValue), "plan": library.plan.map(Json.text),
            "time": library.time.map { time in
                slim(["left": .number(time.leftMinutes), "total": number(time.totalMinutes), "unlimited": .flag(time.unlimited), "resets": time.resets.map { .text($0.rawValue) },
                      "seconds": .number(time.leftSeconds), "countedAt": time.countedAt.map { .number($0) }])
            },
            "games": .list(library.games.map { g in
                slim(["id": .text(g.id), "target": .text(g.target.text), "name": .text(g.name), "playable": .flag(g.playable), "publisher": g.publisher.map(Json.text),
                      "categories": texts(g.categories), "cover": g.cover.map(Json.text), "touch": .flag(g.touch), "players": players(g.players),
                      "released": g.released.map { .text($0.description) }])
            }),
            "recent": .list(library.recent.map { slim(["id": .text($0.id), "at": number($0.at)]) }),
            "new": texts(library.new), "leaving": texts(library.leaving), "popular": texts(library.popular),
        ])
    }

    /// Nil when `o` is no kept library of this version.
    static func library(_ o: JsonObject) -> KeptLibrary? {
        guard o.long("version") == Int64(version), let market = o.text("market"), let access = o.text("access").flatMap(CloudAccess.init(rawValue:)) else { return nil }
        var games: [CloudGame] = []
        for g in o.children("games") {
            guard let id = g.text("id"), let target = g.text("target"), let name = g.text("name") else { return nil }
            games.append(CloudGame(id: id, target: .read(target), name: name, playable: g.flag("playable"), publisher: g.text("publisher"), categories: g.texts("categories"),
                                   cover: g.text("cover"), touch: g.flag("touch"), players: players(g.text("players")), released: g.text("released").flatMap { CloudDay($0) }))
        }
        let time = o.child("time").map { t in
            CloudTime(leftMinutes: Int(t.long("left") ?? 0), totalMinutes: t.long("total").map { Int($0) }, unlimited: t.flag("unlimited"),
                      resets: t.text("resets").flatMap(CloudReset.init(rawValue:)), leftSeconds: t.long("seconds").map { Int($0) }, countedAt: t.long("countedAt"))
        }
        let library = CloudLibrary(access: access, plan: o.text("plan"), time: time, games: games,
                                   recent: o.children("recent").compactMap { r in r.text("id").map { CloudPlayed(id: $0, at: r.long("at")) } },
                                   new: o.texts("new"), leaving: o.texts("leaving"), popular: o.texts("popular"), checkedAt: o.long("checkedAt"))
        return KeptLibrary(library: library, market: market, namesAt: o.long("namesAt") ?? 0, account: o.text("account"))
    }

    static func json(_ d: CloudDetails) -> Json {
        slim([
            "description": d.description.map(Json.text), "summary": d.summary.map(Json.text), "publisher": d.publisher.map(Json.text), "developer": d.developer.map(Json.text),
            "released": d.released.map { .text($0.description) },
            "rating": d.rating.map { r in slim(["name": .text(r.name), "description": r.description.map(Json.text), "age": number(r.age), "reasons": texts(r.reasons)]) },
            "features": texts(d.features), "wide": d.wide.map(Json.text), "screenshots": texts(d.screenshots),
            "trailers": .list(d.trailers.map { slim(["title": $0.title.map(Json.text), "stream": .text($0.stream), "poster": $0.poster.map(Json.text)]) }), "players": players(d.players),
        ])
    }

    static func details(_ id: String, _ o: JsonObject) -> CloudDetails {
        CloudDetails(
            id: id, description: o.text("description"), summary: o.text("summary"), publisher: o.text("publisher"), developer: o.text("developer"),
            released: o.text("released").flatMap { CloudDay($0) },
            rating: o.child("rating").flatMap { r in
                r.text("name").map { CloudRating(name: $0, description: r.text("description"), age: r.long("age").map { Int($0) }, reasons: r.texts("reasons")) }
            },
            features: o.texts("features"), wide: o.text("wide"), screenshots: o.texts("screenshots"),
            trailers: o.children("trailers").compactMap { t in t.text("stream").map { CloudTrailer(title: t.text("title"), stream: $0, poster: t.text("poster")) } },
            players: players(o.text("players")))
    }
}

private extension JsonObject {
    func texts(_ key: String) -> [String] { self[key]?.list?.compactMap(\.string) ?? [] }
}
#endif

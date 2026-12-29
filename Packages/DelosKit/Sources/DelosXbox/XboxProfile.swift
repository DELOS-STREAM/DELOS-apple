#if DELOS_XBOX
import CoreGraphics
import DelosHost
import Foundation
import ImageIO

/// The player as XBOX knows him, each value nil where the service gave none. Personal: shown, never logged.
package struct XboxProfile: Equatable, Sendable {
    package var gamertag: String?
    package var gamerscore: Int?
    package var picture: CGImage?
    /// His real name, where it is another one than the gamertag.
    package var name: String?

    package init(gamertag: String?, gamerscore: Int? = nil, picture: CGImage? = nil, name: String? = nil) {
        (self.gamertag, self.gamerscore, self.picture, self.name) = (gamertag, gamerscore, picture, name)
    }
}

/// A profile as it is kept: `at` is the wall clock's time of the answer, 0 when it is to be asked for again; `picture` the image file's bytes, with
/// the address they came from and the version the host gave them there, when it gave one.
struct XboxKeptProfile: Equatable, Sendable {
    var gamertag: String?
    var gamerscore: Int?
    var at: Int64
    var picture: Data?
    var address: String?
    var version: String?
    var name: String?
}

/// Where the profile stays between starts; it goes with the sign-in. Blocking.
protocol XboxProfileStore: Sendable {
    func read() -> XboxKeptProfile?

    /// Keeps `profile` instead of the one there; nil removes everything of it.
    func write(_ profile: XboxKeptProfile?)
}

/// ``XboxProfileStore`` on the device: names and Gamerscore in the Keychain beside the sign-in (``XboxTokenStore``), the picture as a file in the
/// app's caches. A record that cannot be read or kept is no profile, and nothing of it stays.
final class XboxProfileCache: XboxProfileStore, @unchecked Sendable {
    private static let item = "profile"
    private let secret: any SecretStorage
    private let file: URL
    private let log: XboxLog
    private let lock = NSLock()

    /// `folder`: of the app's caches; the system may empty it.
    init(secret: any SecretStorage = KeychainStorage(service: XboxTokenStore.keychain), folder: URL, log: XboxLog) {
        (self.secret, self.log) = (secret, log)
        file = folder.appending(path: "player", directoryHint: .notDirectory)
    }

    func read() -> XboxKeptProfile? {
        lock.withLock {
            let record: Data?
            do { record = try secret.read(account: Self.item) } catch {
                // It stays: the Keychain may open again
                log.line("the kept profile cannot be read")
                return nil
            }
            guard let record else { return nil }
            guard let o = parseObject(String(decoding: record, as: UTF8.self)) else {
                log.line("the kept profile is unreadable")
                remove()
                return nil
            }
            log.hide(o.text("name"), o.text("real"), o.text("address"))
            let picture = try? Data(contentsOf: file)
            // Without its file the picture is asked for again
            let whole = picture != nil || !o.flag("picture")
            return XboxKeptProfile(gamertag: o.text("name"), gamerscore: o.long("score").map { Int($0) }, at: whole ? o.long("at") ?? 0 : 0, picture: picture,
                                   address: o.text("address"), version: o.text("version"), name: o.text("real"))
        }
    }

    func write(_ profile: XboxKeptProfile?) {
        lock.withLock {
            guard let profile else { return remove() }
            do {
                if let picture = profile.picture {
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try picture.write(to: file, options: .atomic)
                } else {
                    try? FileManager.default.removeItem(at: file)
                }
                var o: JsonObject = ["at": .number(profile.at), "picture": .flag(profile.picture != nil)]
                o["name"] = profile.gamertag.map(Json.text)
                o["score"] = profile.gamerscore.map { .number($0) }
                o["address"] = profile.address.map(Json.text)
                o["version"] = profile.version.map(Json.text)
                o["real"] = profile.name.map(Json.text)
                try secret.write(Data(o.description.utf8), account: Self.item)
            } catch {
                log.line("the profile is not kept")
                remove()
            }
        }
    }

    private func remove() {
        try? secret.delete(account: Self.item)
        try? FileManager.default.removeItem(at: file)
    }
}

/// A picture's file and its `version` at its address (the host's ETag), nil when the host names none.
struct XboxPictureFile: Sendable {
    let bytes: Data
    var version: String?
}

/// Why no picture came: the host answered with HTTP `code` and has none to give, or there was no answer.
enum XboxNoPicture: Error, Equatable {
    case answered(Int)
    case unreached(String)
}

/// The port to pictures: the file at an address, or nil when it is still the one of `version` there. No token goes there. Blocking.
protocol XboxPictures: Sendable {
    func fetch(_ url: String, version: String?) throws(XboxNoPicture) -> XboxPictureFile?
}

/// ``XboxPictures`` over the account's session. A redirect is not followed: it could lead away from Microsoft's hosts.
struct URLSessionXboxPictures: XboxPictures {
    static let maxBytes = 2 * 1024 * 1024
    var session = XboxCall.session

    func fetch(_ url: String, version: String?) throws(XboxNoPicture) -> XboxPictureFile? {
        guard let address = URL(string: url) else { throw .answered(400) }
        @Sendable func same(_ head: HTTPURLResponse) -> Bool { version != nil && head.value(forHTTPHeaderField: "ETag") == version }
        do {
            // The host does not know conditional requests (2026-12-28), but its answer names the version before the file: the rest is not fetched
            let answer = try XboxCall.run(URLRequest(url: address), limitMs: 15_000, maxBytes: Self.maxBytes, session: session) {
                (200..<300).contains($0.statusCode) && !same($0)
            }
            guard (200..<300).contains(answer.response.statusCode) else { throw XboxNoPicture.answered(answer.response.statusCode) }
            return same(answer.response) ? nil : XboxPictureFile(bytes: answer.body, version: answer.response.value(forHTTPHeaderField: "ETag"))
        } catch let error as XboxNoPicture {
            throw error
        } catch let error as XboxNoAnswer {
            throw error == .tooLarge ? .answered(200) : .unreached(error.reason)
        } catch {
            throw .unreached("failed")
        }
    }
}

/// Asks the service for the signed-in player's profile (4.4). Blocking.
struct XboxProfiles: Sendable {
    let http: any XboxHttp
    let pictures: any XboxPictures
    let log: XboxLog
    var decode: @Sendable (Data) -> CGImage? = Self.image

    func shown(_ kept: XboxKeptProfile) -> XboxProfile {
        XboxProfile(gamertag: kept.gamertag, gamerscore: kept.gamerscore, picture: kept.picture.flatMap(decode), name: kept.name)
    }

    /// The settings the service gives for the signed-in player at `url`.
    private func settings(_ web: XboxLiveToken, _ step: String, _ url: String) throws(XboxException) -> [String: String] {
        let answer = try http.call(XboxRequest(step: step, method: "GET", url: url, headers: [
            "Authorization": web.authorization, "x-xbl-contract-version": "2", "Accept": XboxRequest.json]), log).objectOrFail(step, log)
        guard let user = answer.children("profileUsers").first else { throw XboxException(.unreadable, step) }
        log.hide(user.text("id"), user.text("hostId"))
        return Dictionary(user.children("settings").compactMap { one in one.text("id").flatMap { id in one.text("value").map { (id, $0) } } }) { $1 }
    }

    /// The display name is the gamertag where the player's privacy says so; then his own name for himself. Without an answer the one in `old` stays, if it
    /// was his.
    private func realName(_ web: XboxLiveToken, _ gamertag: String?, _ old: XboxKeptProfile?) throws(XboxException) -> String? {
        do {
            return nameBeside(try settings(web, Self.nameStep, XboxConstants.profileNameURL)["RealName"], gamertag)
        } catch {
            if error.failure == .cancelled { throw error }
            log.line("\(Self.nameStep): not given (\(error))")
            return old?.gamertag == gamertag ? old?.name : nil
        }
    }

    /// `name` in one line and hidden from the log; nil where there is none or it is the `gamertag` again.
    private func nameBeside(_ name: String?, _ gamertag: String?) -> String? {
        log.hide(name)
        guard let name else { return nil }
        let line = String(name.replacing(/[\s\p{Cc}\p{Cf}]+/, with: " ").trimmingCharacters(in: .whitespaces).prefix(Self.longestName))
        if line.isEmpty || line.compare(gamertag?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", options: .caseInsensitive) == .orderedSame { return nil }
        log.hide(line)
        return line
    }

    /// The profile of the account of `tokens`, answered at `now`. What of it did not come stays as in `old`, and then it counts as not fresh. Throws
    /// when the service was not reached or refused.
    func load(_ tokens: XboxTokens, _ old: XboxKeptProfile?, _ now: Int64) throws(XboxException) -> XboxKeptProfile {
        let web = try tokens.web()
        let settings = try settings(web, Self.step, XboxConstants.profileURL)
        let gamertag = settings["Gamertag"] ?? web.gamertag
        let display = nameBeside(settings["GameDisplayName"], gamertag)
        let real = if let display { display } else { try realName(web, gamertag, old) }
        let address = settings["GameDisplayPicRaw"].flatMap { $0.contains { !$0.isWhitespace } ? $0 : nil }
        log.hide(gamertag, address)
        var fresh = XboxKeptProfile(gamertag: gamertag, gamerscore: settings["Gamerscore"].flatMap { Int($0) }, at: now, name: real)
        guard let address else { return fresh }
        (fresh.picture, fresh.address, fresh.version) = (old?.picture, old?.address, old?.version)
        guard let url = Self.pictureAddress(address) else {
            log.line("player's picture: not at one of Microsoft's picture hosts")
            return fresh
        }
        // Whether a new picture gets a new address is not known. So the host is asked each time, and sends the file again unless it is the same version
        let same = old?.picture != nil && old?.address == url ? old?.version : nil
        let step = "player's picture"
        let file: XboxPictureFile?
        do {
            file = try pictures.fetch(url, version: same)
        } catch {
            if XboxStop.isStopped { throw XboxException(.cancelled, step) }
            log.line("\(step): not loaded (\(error))")
            fresh.at = 0
            return fresh
        }
        guard let file else { return fresh }
        if decode(file.bytes) == nil {
            log.line("\(step): cannot be read")
            fresh.at = 0
            return fresh
        }
        log.line("\(step): \(file.bytes.count / 1024) KiB")
        (fresh.picture, fresh.address, fresh.version) = (file.bytes, url, file.version)
        return fresh
    }

    private static let step = "profile", nameStep = "profile name"
    /// Longer than any name; more of it would only be measured and cut on the screen.
    static let longestName = 100

    /// The size asked for: the largest the service makes. The circle is 220 px across on a 1080 line stage, more than the next smaller size (208),
    /// and twice that on 4K.
    static let side = 424
    private static let hosts = [".xboxlive.com", ".s-microsoft.com"]

    /// `address` over HTTPS and in the size of ``side``; nil when its host is not one of Microsoft's picture hosts.
    static func pictureAddress(_ address: String) -> String? {
        guard var url = URLComponents(string: address), let host = url.host?.lowercased() else { return nil }
        // The service still names some pictures with http://
        guard let scheme = url.scheme, ["https", "http"].contains(scheme), url.user == nil, url.password == nil, url.port == nil,
              hosts.contains(where: host.hasSuffix) else { return nil }
        // This name has no certificate of its own; the same pictures are at the other (2026-12-28)
        let safe = host == "images-eds.xboxlive.com" ? "images-eds-ssl.xboxlive.com" : host
        let kept = (url.percentEncodedQuery ?? "").split(separator: "&").filter { !["format", "w", "h"].contains($0.prefix { $0 != "=" }) }.map(String.init)
        url.percentEncodedQuery = nil
        return "https://\(safe)\(url.percentEncodedPath)?" + (kept + ["format=png", "w=\(side)", "h=\(side)"]).joined(separator: "&")
    }

    /// The picture in `file`, decoded now and no larger than ``side``; nil when it is none.
    @Sendable static func image(_ file: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(file as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }
}
#endif

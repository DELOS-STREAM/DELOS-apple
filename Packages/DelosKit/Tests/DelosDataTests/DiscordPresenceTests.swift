#if os(macOS)
import Darwin
import Foundation
import Testing
@testable import DelosData

/// What DELOS for Apple shows on Discord on the Mac (DELOS-private#9; DiscordPresenceTest.kt of DELOS for Linux): "Playing
/// <game> · via DELOS", its cover and time, or the library.
@Suite struct DiscordPresenceTests {
    private let texts = PresenceTexts(places: Dictionary(uniqueKeysWithValues: DiscordPlace.allCases.map { ($0, $0.rawValue) }), via: "via DELOS")

    @Test func aStreamShowsTheGameItsSteamCoverAndTheTimeSinceItStarted() throws {
        let activity = try #require(presenceActivity(.streaming(game: "Elden Ring", startedAtMs: 1_700_000_000_123, steamAppID: 1_245_620), texts))
        #expect(activity["details"] as? String == "Elden Ring")
        #expect(activity["state"] as? String == "via DELOS")
        #expect(activity["status_display_type"] as? Int == 2, "the member list reads the game")
        #expect((activity["timestamps"] as? [String: Any])?["start"] as? Int64 == 1_700_000_000)
        let assets = try #require(activity["assets"] as? [String: Any])
        #expect(assets["large_image"] as? String == "https://cdn.cloudflare.steamstatic.com/steam/apps/1245620/library_600x900.jpg")
        #expect((assets["small_image"] as? String)?.hasPrefix("https://delos-stream.com/") == true)
    }

    @Test func aGameWithoutASteamIdShowsTheDelosIcon() throws {
        let activity = try #require(presenceActivity(.streaming(game: "Desktop", startedAtMs: 0, steamAppID: nil), texts))
        let assets = try #require(activity["assets"] as? [String: Any])
        #expect((assets["large_image"] as? String)?.hasPrefix("https://delos-stream.com/") == true)
        #expect(assets["small_image"] == nil)
    }

    @Test func outsideAStreamThePlaceShowsWithoutAGameAndOffClearsThePresence() throws {
        let settings = try #require(presenceActivity(.menu(.settings), texts))
        #expect(settings["details"] as? String == "settings")
        #expect(settings["timestamps"] == nil)
        #expect(settings["status_display_type"] == nil, "the member list reads DELOS, not the line")
        #expect(presenceActivity(.off, texts) == nil)
    }

    @Test func aLongNameFitsDiscordsLimit() throws {
        let activity = try #require(presenceActivity(.streaming(game: String(repeating: "x", count: 300), startedAtMs: 0, steamAppID: nil), texts))
        #expect((activity["details"] as? String)?.count == 128)
    }

    @Test func framesAreOpcodeAndLengthLittleEndianThenTheJson() {
        let frame = DiscordIPC.frame(1, Data("{\"é\":1}".utf8))
        #expect(Array(frame.prefix(8)) == [1, 0, 0, 0, 8, 0, 0, 0])
        #expect(String(decoding: frame.dropFirst(8), as: UTF8.self) == "{\"é\":1}")
    }

    @Test func theSocketIsLookedForInTheUsersTempFolderAlsoFromTheSandbox() {
        // In the App Sandbox TMPDIR is the app's container; the user's folder still names the real temp folder Discord uses
        let temp = DiscordIPC.userTempFolder(userDir: "/var/folders/ab/cdefgh/0/io.github.meitoncz.delos/")
        #expect(temp == "/var/folders/ab/cdefgh/T")
        #expect(DiscordIPC.userTempFolder(userDir: "/var/folders/ab/cdefgh/0/") == "/var/folders/ab/cdefgh/T")
        let paths = DiscordIPC.socketPaths(env: ["TMPDIR": "/Users/me/Library/Containers/io.github.meitoncz.delos/Data/tmp/"], userTemp: temp)
        #expect(paths.first == "/Users/me/Library/Containers/io.github.meitoncz.delos/Data/tmp/discord-ipc-0")
        #expect(paths.contains("/var/folders/ab/cdefgh/T/discord-ipc-0"))
        #expect(paths.contains("/tmp/discord-ipc-9"))
        #expect(paths.count == 30)
        // Outside the sandbox TMPDIR is that folder already: it is tried once
        #expect(DiscordIPC.socketPaths(env: ["TMPDIR": "/var/folders/ab/cdefgh/T/"], userTemp: temp).count == 20)
    }

    /// A fake Discord on a real Unix socket: the handshake, then the activity DELOS sets, then the clear on close.
    @Test func theActivityReachesDiscordAndIsClearedOnClose() throws {
        let fake = try FakeDiscord()
        defer { fake.stop() }
        let presence = DiscordPresence(texts: { [texts] in texts }, ipc: DiscordIPC(clientID: "1584240062541996126", sockets: { [fake.path] }), pid: 42)
        presence.update(.streaming(game: "Elden Ring", startedAtMs: 0, steamAppID: nil))
        let hello = try #require(fake.next())
        #expect(hello.op == 0)
        #expect(hello.body["client_id"] as? String == "1584240062541996126")
        let set = try #require(fake.next())
        #expect(set.body["cmd"] as? String == "SET_ACTIVITY")
        let args = try #require(set.body["args"] as? [String: Any])
        #expect(args["pid"] as? Int == 42)
        #expect((args["activity"] as? [String: Any])?["details"] as? String == "Elden Ring")
        presence.close()
        let clear = try #require(fake.next())
        #expect((clear.body["args"] as? [String: Any])?["activity"] is NSNull, "closing clears the presence")
    }

    @Test func withoutDiscordNothingIsSentAndNothingBlocks() {
        let presence = DiscordPresence(texts: { [texts] in texts }, ipc: DiscordIPC(clientID: "1", sockets: { [] }))
        presence.update(.streaming(game: "Elden Ring", startedAtMs: 0, steamAppID: nil))
        presence.close()
    }
}

/// Discord's side of the socket: answers the handshake with READY and every frame after it, and hands each frame it got to
/// the test.
private final class FakeDiscord: @unchecked Sendable {
    let path: String
    private let server: Int32
    private let condition = NSCondition()
    private var frames: [(op: Int32, body: Data)] = []

    init() throws {
        path = FileManager.default.temporaryDirectory.appendingPathComponent("discord-\(UInt32.random(in: 0...UInt32.max))").path
        server = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = Self.address(path)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, listen(server, 1) == 0 else { throw POSIXError(.EADDRINUSE) }
        Thread { [self] in serve() }.start()
    }

    /// The next frame DELOS sent, as JSON; nil after five seconds without one.
    func next() -> (op: Int32, body: [String: Any])? {
        condition.lock()
        defer { condition.unlock() }
        let end = Date(timeIntervalSinceNow: 5)
        while frames.isEmpty { if !condition.wait(until: end) { return nil } }
        let frame = frames.removeFirst()
        return (frame.op, (try? JSONSerialization.jsonObject(with: frame.body)) as? [String: Any] ?? [:])
    }

    func stop() {
        close(server)
        unlink(path)
    }

    private func serve() {
        let client = accept(server, nil, nil)
        guard client >= 0 else { return }
        defer { close(client) }
        var first = true
        while let frame = Self.read(client) {
            condition.lock()
            frames.append(frame)
            condition.broadcast()
            condition.unlock()
            let reply = first ? #"{"cmd":"DISPATCH","evt":"READY"}"# : #"{"cmd":"SET_ACTIVITY","evt":null}"#
            first = false
            let frame = DiscordIPC.frame(1, Data(reply.utf8))
            _ = frame.withUnsafeBytes { send(client, $0.baseAddress, $0.count, 0) }
        }
    }

    private static func read(_ fd: Int32) -> (Int32, Data)? {
        guard let header = fill(fd, 8) else { return nil }
        let op = header.withUnsafeBytes { Int32(littleEndian: $0.loadUnaligned(fromByteOffset: 0, as: Int32.self)) }
        let length = header.withUnsafeBytes { Int32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: Int32.self)) }
        return fill(fd, Int(length)).map { (op, $0) }
    }

    private static func fill(_ fd: Int32, _ size: Int) -> Data? {
        var data = Data(count: size)
        var got = 0
        while got < size {
            let n = data.withUnsafeMutableBytes { recv(fd, $0.baseAddress! + got, size - got, 0) }
            if n <= 0 { return nil }
            got += n
        }
        return data
    }

    private static func address(_ path: String) -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        return address
    }
}
#endif

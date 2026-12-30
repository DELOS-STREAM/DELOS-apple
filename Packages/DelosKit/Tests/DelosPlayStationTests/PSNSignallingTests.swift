import Foundation
import Testing
@testable import DelosPlayStation

/// PSN bodies, session messages and the notification queue (spec 9.2-9.6; PsnSignallingTest of DELOS for Android).
struct PSNSignallingTests {
    private func object(_ text: String) -> [String: Any] { PSJSON.parse(text) as! [String: Any] }

    @Test func sessionMessagesRoundTripAndSonysMissingValueIsRepaired() throws {
        let m = PSNSessionMessage(action: PSNSessionMessage.offer, reqID: 3, sid: 77, peerSid: 88, natType: 2,
                                  candidates: [PSCandidate(type: .STUN, addr: "203.0.113.4", port: 6000)],
                                  localHashedID: Data(repeating: 5, count: 20).base64EncodedString(), accountID: "123456")
        let payload = PSNSessionMessage.payload(m)
        #expect(payload.hasPrefix("ver=1.0, type=text, body={"))
        let o = object(String(payload[payload.range(of: "body=")!.upperBound...]))
        let req = o["connRequest"] as! [String: Any]
        #expect(req["skey"] as? String == Data(count: 16).base64EncodedString())
        let peer = req["localPeerAddr"] as! [String: Any]
        #expect(peer["platform"] as? String == "REMOTE_PLAY")
        #expect(peer["accountId"] as? String == "123456")
        #expect(req["defaultRouteMacAddr"] as? String == "")
        let back = try #require(PSNSessionMessage.parse(payload))
        var expected = m
        expected.accountID = ""
        #expect(back == expected)
        #expect(back.hashedID == [UInt8](repeating: 5, count: 20))
        // RESULT has an empty connRequest
        #expect(PSNSessionMessage(action: PSNSessionMessage.result, reqID: 3).json.contains("\"connRequest\":{}"))
        #expect((object(PSNSessionMessage(action: PSNSessionMessage.result, reqID: 3).json)["connRequest"] as! [String: Any]).isEmpty)
        // Sony's invalid JSON
        let sony = "ver=1.0, type=text, body={\"action\":\"OFFER\",\"reqId\":1,\"error\":0,\"connRequest\":{\"sid\":5,\"localPeerAddr\":,\"candidate\":[]}}"
        #expect(PSNSessionMessage.parse(sony)?.sid == 5)
        #expect(PSNSessionMessage.repair("{\"a\":{},\"localPeerAddr\":{\"x\":1}}") == "{\"a\":{},\"localPeerAddr\":{\"x\":1}}")
        #expect(PSNSessionMessage.parse("no body") == nil)
    }

    @Test func psnBodies() {
        let create = object(PSNApi.createSessionBody("uuid-1"))
        let member = (((create["remotePlaySessions"] as! [Any])[0] as! [String: Any])["members"] as! [Any])[0] as! [String: Any]
        #expect(member["accountId"] as? String == "me")
        #expect(((member["pushContexts"] as! [Any])[0] as! [String: Any])["pushContextId"] as? String == "uuid-1")

        let start = object(PSNApi.startBody(consoleDUID: "ABCDEF", accountID: "9223372036854775807", sessionID: "sess",
                                            data1: [UInt8](repeating: 1, count: 16), data2: [UInt8](repeating: 2, count: 16)))
        let detail = start["commandDetail"] as! [String: Any]
        #expect(detail["commandType"] as? String == "remotePlay")
        #expect(detail["duid"] as? String == "abcdef")
        #expect(detail["messageDestination"] as? String == "SQS")
        #expect(detail["platform"] as? String == "PS5")
        let initial = (detail["parameters"] as! [String: Any])["initialParams"] as! String
        #expect(initial.contains("\"accountId\":9223372036854775807,"))
        let params = object(initial)
        #expect(params["sessionId"] as? String == "sess")
        #expect(params["clientType"] as? String == "Windows")
        #expect(PSJSON.int(params["roomId"]) == 0)
        #expect(Data(base64Encoded: params["data1"] as! String) == Data(repeating: 1, count: 16))

        let msg = object(PSNApi.messageBody(accountID: "42", consoleDUID: "DUID", message: PSNSessionMessage(action: PSNSessionMessage.result, reqID: 1)))
        #expect(msg["channel"] as? String == "remote_play:1")
        let to = (msg["to"] as! [Any])[0] as! [String: Any]
        #expect(to["accountId"] as? String == "42")
        #expect(to["deviceUniqueId"] as? String == "duid")
        #expect(to["platform"] as? String == "PS5")
        #expect((msg["payload"] as! String).hasPrefix("ver=1.0, type=text, body="))
    }

    @Test func psnAnswers() {
        let number = PSNApi.parseSession(PSJSON.parse("{\"remotePlaySessions\":[{\"sessionId\":\"s-1\",\"members\":[{\"accountId\":1234567890123}]}]}"))
        #expect(number?.sessionID == "s-1" && number?.accountID == "1234567890123")
        let text = PSNApi.parseSession(PSJSON.parse("{\"remotePlaySessions\":[{\"sessionId\":\"s-2\",\"members\":[{\"accountId\":\"99\"}]}]}"))
        #expect(text?.sessionID == "s-2" && text?.accountID == "99")
        #expect(PSNApi.parseSession(PSJSON.parse("{}")) == nil)

        let consoles = PSNApi.parseConsoles(PSJSON.parse("{\"clients\":[{\"duid\":\"AA\",\"device\":{\"name\":\"PS5-123\",\"enabledFeatures\":[\"remotePlay\"]}},"
            + "{\"duid\":\"BB\",\"device\":{\"name\":\"Salon\",\"enabledFeatures\":[]}}]}"))
        #expect(consoles == [PSNConsole(duid: "aa", name: "PS5-123", remotePlay: true), PSNConsole(duid: "bb", name: "Salon", remotePlay: false)])
        #expect(PSRemoteSession.match(consoles, names: ["ps5-123"])?.duid == "aa")
        #expect(PSRemoteSession.match(consoles, names: ["Other"])?.duid == "aa") // the only one with Remote Play
        #expect(PSRemoteSession.match(consoles + [PSNConsole(duid: "cc", name: "Two", remotePlay: true)], names: ["Other"]) == nil)

        let inner = Data((0..<20).map { UInt8($0) }).base64EncodedString()
        let custom = Data(inner.utf8).base64EncodedString()
        #expect(PSNApi.customData1(custom) == (0..<16).map { UInt8($0) })
        #expect(PSNApi.customData1("!!") == nil)
    }

    @Test func tokens() throws {
        let duid = PSNAuth.newDUID(random: [UInt8](repeating: 0xAB, count: 16))
        #expect(duid.count == 48)
        #expect(duid == "0000000700410080" + String(repeating: "ab", count: 16))
        let t = try PSNAuth.parse(Data("{\"access_token\":\"A\",\"refresh_token\":\"R\",\"expires_in\":3600}".utf8), duid: duid, requestedAtMs: 1000)
        #expect(t == PSNTokens(access: "A", refresh: "R", expiresAtMs: 3_601_000, duid: duid))
        #expect(t.fresh(nowMs: 1000))
        #expect(!t.fresh(nowMs: 3_601_000 - PSNTokens.refreshMarginMs))
        // A refresh answer without a refresh token keeps the old one
        #expect(try PSNAuth.parse(Data("{\"access_token\":\"B\",\"expires_in\":10}".utf8), duid: duid, requestedAtMs: 0, previousRefresh: "R").refresh == "R")
        #expect(throws: PSRemoteError.self) { try PSNAuth.parse(Data("{\"access_token\":\"B\"}".utf8), duid: duid, requestedAtMs: 0) }
    }

    private func notification(_ type: String, _ data: String) -> String { "{\"dataType\":\"\(type)\",\"body\":{\"data\":\(data)}}" }

    private func messageNote(_ m: PSNSessionMessage) -> String {
        notification(PSNNotification.sessionMessage, "{\"sessionMessage\":{\"payload\":\(PSJSON.quote(PSNSessionMessage.payload(m)))}}")
    }

    /// RESULTs on the delivering thread, in order, for the assertions (the app sends them on their own thread).
    struct Inline: PSNReplies { func execute(_ work: @escaping @Sendable () -> Void) { work() } }

    final class Sent: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [PSNSessionMessage] = []
        func add(_ m: PSNSessionMessage) { lock.withLock { list.append(m) } }
        var all: [PSNSessionMessage] { lock.withLock { list } }
    }

    @Test func notificationsAreQueuedAndOffersAcknowledgedOnce() throws {
        let sent = Sent()
        let n = PSNNotifications(sendMessage: { sent.add($0) }, replies: Inline())
        n.deliver(notification(PSNNotification.customData1, "{\"customData1\":\"abc\"}"))
        n.deliver(notification(PSNNotification.memberCreated, "{\"members\":[{\"deviceUniqueId\":\"ME\"}]}"))
        n.deliver(notification(PSNNotification.memberCreated, "{\"members\":[{\"deviceUniqueId\":\"CONSOLE\"}]}"))
        n.deliver("not json")
        #expect(try n.notification(PSNNotification.memberCreated, timeoutMs: 100, what: "console") {
            $0.text("/body/data/members/0/deviceUniqueId") == "CONSOLE"
        }.text("/body/data/members/0/deviceUniqueId") == "CONSOLE")
        #expect(try n.notification(PSNNotification.customData1, timeoutMs: 100, what: "cd1").text("/body/data/customData1") == "abc")
        _ = try n.notification(PSNNotification.memberCreated, timeoutMs: 100, what: "member")
        do { _ = try n.notification(PSNNotification.memberCreated, timeoutMs: 50, what: "member"); Issue.record("no member left") } catch {
            #expect("\(error)".contains("member"))
        }

        let offer = PSNSessionMessage(action: PSNSessionMessage.offer, reqID: 4, sid: 9)
        n.deliver(messageNote(offer))
        n.deliver(messageNote(offer)) // re-sent: acknowledged again, handed out once
        n.deliver(messageNote(PSNSessionMessage(action: PSNSessionMessage.result, reqID: 1)))
        let result4 = PSNSessionMessage(action: PSNSessionMessage.result, reqID: 4)
        #expect(sent.all == [result4, result4])
        #expect(try n.message(timeoutMs: 1000, what: "offer") { $0.action == PSNSessionMessage.offer }.sid == 9)
        #expect(try n.message(timeoutMs: 1000, what: "result") { $0.action == PSNSessionMessage.result }.reqID == 1)
        #expect(throws: PSRemoteError.self) { try n.message(timeoutMs: 50, what: "offer") { $0.action == PSNSessionMessage.offer } }
        n.fail("closed")
        do { _ = try n.message(timeoutMs: 5000, what: "anything") { _ in true }; Issue.record("waited after a failure") } catch {
            #expect("\(error)".contains("closed"))
        }
    }

    @Test func aSlowResultReplyDoesNotHoldUpTheNotificationsBehindIt() throws {
        let release = DispatchSemaphore(value: 0)
        let sent = DispatchSemaphore(value: 0)
        let n = PSNNotifications(sendMessage: { _ in _ = release.wait(timeout: .now() + 5); sent.signal() })
        let started = Date()
        n.deliver(messageNote(PSNSessionMessage(action: PSNSessionMessage.offer, reqID: 4, sid: 9)))
        n.deliver(notification(PSNNotification.customData1, "{\"customData1\":\"abc\"}"))
        // Both arrived while PSN still holds the RESULT call
        #expect(try n.notification(PSNNotification.customData1, timeoutMs: 1000, what: "cd1").text("/body/data/customData1") == "abc")
        #expect(try n.message(timeoutMs: 1000, what: "offer") { $0.action == PSNSessionMessage.offer }.sid == 9)
        #expect(Date().timeIntervalSince(started) < 1)
        release.signal()
        #expect(sent.wait(timeout: .now() + 5) == .success)
    }

    @Test func unreadNotificationsAreBounded() throws {
        let n = PSNNotifications(sendMessage: { _ in }, replies: Inline())
        for i in 0..<(PSNNotifications.maxQueued + 10) { n.deliver(notification(PSNNotification.customData1, "{\"customData1\":\"\(i)\"}")) }
        // The oldest went first
        #expect(try n.notification(PSNNotification.customData1, timeoutMs: 100, what: "cd1").text("/body/data/customData1") == "10")
    }

    @Test func closingEndsEveryWaitButTheLeave() throws {
        let n = PSNNotifications(sendMessage: { _ in }, replies: Inline())
        Thread.detachNewThread { Thread.sleep(forTimeInterval: 0.05); n.cancel("internet play: closed") }
        let started = Date()
        do { _ = try n.notification(PSNNotification.memberCreated, timeoutMs: 10_000, what: "console"); Issue.record("not ended") } catch {
            #expect("\(error)".contains("closed"))
        }
        #expect(Date().timeIntervalSince(started) < 5)
        // Leaving still waits for PSN's confirmation, either kind
        n.deliver(notification(PSNNotification.sessionDeleted, "{}"))
        #expect(try n.notification([PSNNotification.memberDeleted, PSNNotification.sessionDeleted], timeoutMs: 1000, what: "left",
                                   afterCancel: true).dataType == PSNNotification.sessionDeleted)
    }

    @Test func failuresBecomeTheReasonsThePlayerReads() {
        #expect(PSRemoteFailure.of(PSRemoteError.signInNeeded("HTTP 401")) == .signIn)
        #expect(PSRemoteFailure.of(PSRemoteError.io("timeout")) == .psnUnreachable)
        #expect(PSRemoteFailure.of(PSRemoteError.failed("PSN session: HTTP 503", httpStatus: 503)) == .psnUnreachable)
        #expect(PSRemoteFailure.of(PSRemoteError.timeout("PSN: no session created in time")) == .psnUnreachable)
        #expect(PSRemoteFailure.of(PSRemoteError.remote(.nat, "no address answered")) == .nat)
        #expect(PSRemoteFailure.of(PSRemoteError.failed("RUDP: no INIT_ACK")) == .other)
        // Every reason has its own text
        #expect(Set(PSRemoteFailure.allCases.map(\.textKey)).count == PSRemoteFailure.allCases.count)
    }

    final class Record: PSNSessionRecord, @unchecked Sendable {
        var pendingSession: String?
        init(_ pendingSession: String?) { self.pendingSession = pendingSession }
    }

    @Test func aSessionLeftBehindIsLeftAtTheNextStart() {
        var left: [String] = []
        let record = Record("old")
        PSRemotePlay.leaveLeftover(record) { left.append($0) }
        #expect(left == ["old"])
        #expect(record.pendingSession == nil)
        // Nothing recorded: nothing to leave
        PSRemotePlay.leaveLeftover(record) { _ in Issue.record("left without a session") }
    }

    @Test func aSessionPsnNoLongerHasIsForgottenOneItCannotReachIsKept() {
        let gone = Record("old")
        PSRemotePlay.leaveLeftover(gone) { _ in throw PSRemoteError.failed("PSN leave: HTTP 404", httpStatus: 404) }
        #expect(gone.pendingSession == nil)
        let offline = Record("old")
        PSRemotePlay.leaveLeftover(offline) { _ in throw PSRemoteError.io("no network") }
        #expect(offline.pendingSession == "old")
    }

    @Test func theLeaveAtTheEndForgetsASessionTheConsoleAlreadyEnded() {
        // The stream's end: PSN answers 404 when the console's side closed the session first; the next start must not leave it again
        let record = Record("s1")
        #expect(!PSRemotePlay.leave(record: record, id: "s1", what: "the session") { _ in throw PSRemoteError.failed("PSN leave: HTTP 404", httpStatus: 404) })
        #expect(record.pendingSession == nil)
        // A confirmed leave
        record.pendingSession = "s2"
        #expect(PSRemotePlay.leave(record: record, id: "s2", what: "the session") { _ in })
        #expect(record.pendingSession == nil)
        // No answer (the network is gone): kept for the next start
        record.pendingSession = "s3"
        #expect(!PSRemotePlay.leave(record: record, id: "s3", what: "the session") { _ in throw PSRemoteError.io("Software caused connection abort") })
        #expect(record.pendingSession == "s3")
    }

    /// PSN answered in place (no network): records each request's method, path and Authorization header.
    final class FakePSN: PSNHTTP, @unchecked Sendable {
        let code: Int, body: String
        private let lock = NSLock()
        private var list: [String] = []
        init(code: Int = 204, body: String = "") { (self.code, self.body) = (code, body) }
        var seen: [String] { lock.withLock { list } }

        func execute(_ request: URLRequest) throws -> (status: Int, body: Data) {
            let line = "\(request.httpMethod ?? "") \(request.url!.path) \(request.value(forHTTPHeaderField: "Authorization") ?? "")"
            lock.withLock { list.append(line) }
            return (code, Data(body.utf8))
        }
    }

    /// The access token goes to the host this answer names.
    @Test func thePushServerIsSonysOrNone() throws {
        func host(_ name: String) throws -> String {
            try PSNApi(token: { "t" }, http: FakePSN(code: 200, body: "{\"fqdn\":\(PSJSON.quote(name))}"), base: "https://psn.example").pushServer()
        }
        let sonys = "44-234-166-159-pushcl.np.communication.playstation.net"
        #expect(try host(sonys) == sonys)
        for name in ["", "playstation.net", ".playstation.net", "evil.example", "evil.example/x.playstation.net", "evil.example#.playstation.net", "evil.example:1@a.playstation.net",
                     "a.playstation.net:444", "a.playstation.net.evil.example", "aplaystation.net", "a b.playstation.net", "a.playstation.net\n", "a%2F.playstation.net", "ä.playstation.net"] {
            #expect(throws: PSRemoteError.self, "\(name)") { try host(name) }
        }
    }

    final class Token: @unchecked Sendable { var value = "first" }

    @Test func everyPsnCallTakesTheTokenOfItsMoment() throws {
        // After an hour's stream the leave uses the refreshed token, not the one the session started with
        let token = Token()
        let psn = FakePSN()
        let api = PSNApi(token: { token.value }, http: psn, base: "https://psn.example")
        try api.leave("s1")
        token.value = "refreshed"
        try api.leave("s1")
        #expect(psn.seen == ["DELETE /api/sessionManager/v1/remotePlaySessions/s1/members/me Bearer first",
                             "DELETE /api/sessionManager/v1/remotePlaySessions/s1/members/me Bearer refreshed"])
        do { try PSNApi(token: { "t" }, http: FakePSN(code: 401), base: "https://psn.example").leave("s1"); Issue.record("not refused") } catch {
            guard case PSRemoteError.signInNeeded = error else { Issue.record("\(error)"); return }
        }
    }

    @Test func aSessionClosedBeforeItOpensCallsNothing() {
        let psn = FakePSN()
        let s = PSRemoteSession(api: PSNApi(token: { "t" }, http: psn, base: "https://psn.example"), consoleDUID: "DUID")
        s.close()
        s.close()
        #expect(throws: (any Error).self) { try s.open { _ in } }
        #expect(psn.seen.isEmpty)
    }
}

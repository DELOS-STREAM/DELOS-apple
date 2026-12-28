#if DELOS_XBOX
import Foundation
import Testing
@testable import DelosXbox

extension XboxTests {
    /// The calls as they leave the device, and what a refused or broken answer becomes (XboxHttpTest.kt).
    @Suite struct Http {
        private let lines = Lines()

        private func failure(_ call: () throws(XboxException) -> Void) -> XboxException? { do { try call(); return nil } catch { return error } }

        @Test func aCallCarriesItsHeadersAndItsBodyUnchanged() throws {
            let server = LocalServer { _ in .init(status: "202 Accepted", headers: ["Set-Cookie": "a=b"], body: Data(#"{"a":1}"#.utf8)) }
            defer { server.stop() }
            let http = URLSessionXboxHttp()
            let answer = try http.send(.json("step", server.url("/x"), ["X-Test": "1"], ["text": "čaj"]))
            #expect(answer.code == 202 && answer.body == #"{"a":1}"#)
            _ = try http.send(.form("step", server.url("/f"), ["scope": "a b", "code": "x&y"]))
            _ = try http.send(XboxRequest(step: "step", method: "GET", url: server.url("/g")))
            let sent = server.requests
            #expect([sent[0].method, sent[0].path, sent[0].headers["x-test"], sent[0].text] == ["POST", "/x", "1", #"{"text":"čaj"}"#])
            #expect(sent[0].headers["content-type"] == "application/json", "no charset is added")
            #expect(sent[1].headers["content-type"] == "application/x-www-form-urlencoded" && sent[1].text == "scope=a+b&code=x%26y")
            #expect(sent[2].method == "GET" && sent[2].text.isEmpty)
            #expect(sent.allSatisfy { $0.headers["cookie"] == nil }, "no cookie is kept")
        }

        @Test func aCallThatTakesTooLongIsNoNetwork() {
            let server = LocalServer { _ in .silence }
            defer { server.stop() }
            let end = failure { () throws(XboxException) in _ = try URLSessionXboxHttp().call(XboxRequest(step: "slow", method: "GET", url: server.url(), limitMs: 200), lines.log) }
            #expect(end == XboxException(.noNetwork, "slow"))
            #expect(lines.all.count == 1 && lines.all[0].hasPrefix("slow: no answer ("))
        }

        /// A 307 would repeat the body, which may hold a token, wherever the answer points.
        @Test func aRedirectIsAnAnswerAndNotFollowed() throws {
            let server = LocalServer { $0.path == "/a" ? .init(status: "307 Temporary Redirect", headers: ["Location": "/b"]) : .init() }
            defer { server.stop() }
            #expect(try URLSessionXboxHttp().send(.form("step", server.url("/a"), ["refresh_token": "secret"])).code == 307)
            #expect(server.requests.map(\.path) == ["/a"])
        }

        @Test func leavingEndsACallThatWaitsForItsAnswer() async throws {
            let server = LocalServer { _ in .silence }
            defer { server.stop() }
            let log = lines.log, url = server.url()
            let call = Task { try await blocking { () throws(XboxException) in try URLSessionXboxHttp().call(XboxRequest(step: "slow", method: "GET", url: url), log) } }
            while server.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
            let left = ContinuousClock.now
            call.cancel()
            await #expect(throws: CancellationError.self) { try await call.value }
            #expect(ContinuousClock.now - left < .seconds(3), "long before the call's own limit")
            #expect(lines.all.isEmpty, "a leaving player is no failure of the network")
        }

        @Test func anAddressThatIsNoneAndAHostThatIsNotThereAreNoAnswer() {
            for url in ["", "http://127.0.0.1:1/"] {
                #expect(failure { () throws(XboxException) in _ = try URLSessionXboxHttp().call(XboxRequest(step: "s", method: "GET", url: url), lines.log) }?.failure == .noNetwork)
            }
        }

        @Test func anAnswerIsLoggedWithoutItsFreeText() {
            let o: JsonObject = ["version": 3, "on": true, "state": "Ready", "title": "A game of the player", "inner": ["list": [1, 2]], "none": .null]
            #expect(XboxLog.fields(o) == "{version 3, on true, state Ready, title (text), inner {list [2]}, none null}")
            #expect(XboxLog.fields(["state": "Ready"], codes: false) == "{state (text)}")
        }

        @Test func everyServicesErrorCodeIsFoundAndFreeTextIsNot() {
            let rows: [(JsonObject, String?)] = [
                (["error": "invalid_grant"], "invalid_grant"), (["XErr": 2148916233], "2148916233"), (["code": "Busy"], "Busy"), (["errorCode": "E1"], "E1"),
                (["errorDetails": ["code": "Nested"]], "Nested"), (["error": ["code": "Inner"]], "Inner"), (["other": 1], nil), (["error": "The console of a player"], nil)]
            for (body, code) in rows { #expect(errorCode(body.description) == code, "\(body)") }
            #expect(errorCode("<html>") == nil)
            func end(_ status: Int, _ body: String) -> XboxException? {
                failure { () throws(XboxException) in _ = try HttpsAnswer(code: status, body: body).objectOrFail("step", lines.log) }
            }
            #expect(end(403, #"{"code":"Busy"}"#) == XboxException(.refused, "step", 403, "Busy"))
            #expect(end(200, "<html>")?.failure == .unreadable)
            #expect(lines.all == ["step: HTTP 403 Busy", "step: HTTP 200"])
            struct Down: XboxHttp { func send(_ request: XboxRequest) throws(XboxNoAnswer) -> HttpsAnswer { HttpsAnswer(code: 503, body: "") } }
            #expect(failure { () throws(XboxException) in _ = try Down().call(XboxRequest(step: "s", method: "GET", url: "u"), lines.log) }?.failure == .serviceDown)
            #expect(lines.all.last == "s: HTTP 503")
        }

        /// The picture's download: whole, never more than its limit, and no redirect to somewhere else (XboxTokenStoreTest.kt).
        @Test func aPictureComesWholeOrNotAtAll() throws {
            let server = LocalServer { request in
                var answer = LocalServer.Answer(headers: ["ETag": "\"v1\"", "Location": "/ok"])
                switch request.path {
                case "/ok": answer.body = Data(count: 3)
                case "/large": answer.body = Data(count: URLSessionXboxPictures.maxBytes + 1)
                case "/gone": answer.status = "404 Not Found"
                case "/down": answer.status = "503 Service Unavailable"
                default: answer.status = "302 Found"
                }
                return answer
            }
            defer { server.stop() }
            func fetch(_ path: String, _ version: String? = nil) throws(XboxNoPicture) -> XboxPictureFile? { try URLSessionXboxPictures().fetch(server.url(path), version: version) }
            let file = try fetch("/ok")
            #expect(file?.bytes.count == 3 && file?.version == "\"v1\"")
            #expect(try fetch("/ok", "\"v1\"") == nil, "the same version again")
            #expect(try fetch("/ok", "\"v0\"")?.bytes.count == 3)
            for (path, end) in [("/large", XboxNoPicture.answered(200)), ("/gone", .answered(404)), ("/down", .answered(503)), ("/moved", .answered(302))] {
                #expect(throws: end) { _ = try fetch(path) }
            }
            #expect(server.requests.count { $0.path == "/ok" } == 3, "the redirect was not followed")
            #expect(throws: XboxNoPicture.self) { _ = try URLSessionXboxPictures().fetch("http://127.0.0.1:1/", version: nil) }
        }

        #if DELOS_XBOX_CLOUD
        @Test func bytesComeWithTheirHeaders() throws {
            let server = LocalServer { _ in .init(body: Data([1, 2])) }
            defer { server.stop() }
            let answer = try URLSessionXboxBytes().get(server.url("/b"), ["Accept": "application/x-protobuf"])
            #expect(answer.code == 200 && answer.body == Data([1, 2]) && server.requests[0].headers["accept"] == "application/x-protobuf")
        }
        #endif
    }

    /// The JSON of the services: read strictly, written without loss.
    @Suite struct JsonText {
        @Test func everyKindOfValueSurvives() {
            let text = #"{"a":"q\"\\\n\r\t\u0001/","b":-1.5e+3,"c":[true,false,null,{}],"d":{"e":[]},"f":"č😀"}"#
            #expect(Json(parsing: " \(text)\n")?.description == text)
            #expect(Json(parsing: #""\ud83d\ude00\u010d\/\b\f""#)?.string == "😀č/\u{8}\u{C}")
            #expect(Json(parsing: #""\ud83dx""#)?.string == "\u{FFFD}x", "half a pair")
            #expect(Json.text("a\u{2028}b").description == #""a\u2028b""#)
        }

        @Test func whatIsNoJsonIsNone() {
            let rows = ["", "{", "[1,]", "{\"a\"}", "{\"a\":}", "{a:1}", "01", "1.", "1e", "-", "tru", "\"a", "\"\\x\"", "\"\\u12\"", "\"\\u12zz\"", "\"\n\"", "[1 2]", "{\"a\":1 \"b\":2}", "1 2",
                        String(repeating: "[", count: 100) + String(repeating: "]", count: 100)]
            for text in rows { #expect(Json(parsing: text) == nil, "\(text)") }
        }

        @Test func fieldsAreReadAsWhatTheyAre() {
            var o: JsonObject = ["n": 5, "t": "7", "d": .number("2.9"), "big": .number("1e30"), "low": .number("-1e30"), "no": "x", "l": ["a", ["k": 1]]]
            #expect(["n", "t", "d", "big", "low", "no", "l"].map(o.long) == [5, 7, 2, .max, .min, nil, nil])
            #expect(o.children("l").count == 1 && o.children("n").isEmpty)
            o["n"] = nil
            o["t"] = true
            #expect(o["n"] == nil && o.flag("t") && o.text("t") == "true" && o.text("l") == nil)
        }
    }
}
#endif

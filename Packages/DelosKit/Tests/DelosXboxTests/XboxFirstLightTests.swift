#if DELOS_XBOX
import Foundation
import Testing
@testable import DelosXbox

extension XboxTests {
    /// A whole run against the scripted service and transport: order, limits, errors, the session's end on every way out, and the log
    /// (XboxFirstLightTest of DELOS for Android).
    final class FirstLightTests {
        private let clock = FakeClock()
        private let service: FakeService
        private let lines = Lines()
        /// One for all: what one part hides, no other may say.
        private let log: XboxLog
        private let store = FakeStore()
        private let transport = Box<FakeTransport?>(nil)
        private let prepare = Box<@Sendable (FakeTransport) -> Void>({ _ in })
        private let stages = Box<[XboxStage]>([])
        private let standard = XboxStreamSettings(seconds: 60, withInput: false)
        private let withInput = XboxStreamSettings(seconds: 180)

        init() {
            service = FakeService(clock)
            log = lines.log
        }

        private func tokens() throws -> XboxTokens {
            let signIn = XboxSignIn(http: service, clock: clock, log: log)
            let tokens = XboxTokens(service, clock, store, log)
            tokens.signIn(try signIn.await(signIn.start()))
            return tokens
        }

        private func run(_ settings: XboxStreamSettings? = nil, hasTransport: Bool = true) throws -> XboxReport {
            let tokens = try tokens()
            let factory: XboxTransportFactory = { [clock, transport, prepare] request, media, events in
                guard hasTransport else { return nil }
                let made = FakeTransport(clock, request, media, events)
                transport.value = made
                prepare.value(made)
                return made
            }
            let light = XboxFirstLight(http: service, tokens: tokens, store: store, transports: factory, clock: clock, log: log)
            let console = try #require(XboxApi(service, tokens, .windows, log).consoles().first)
            return light.run(console, "STANDARD", settings ?? standard, locale: "cs-CZ", timezoneOffsetMinutes: 60, XboxRun.Listener(stage: { [stages] in stages.value += [$0] }))
        }

        private func expectEnded(_ what: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
            #expect(service.steps().last == "DELETE session end", "\(what)", sourceLocation: sourceLocation)
            #expect(store.pendingSession == nil, "\(what)", sourceLocation: sourceLocation)
            #expect(transport.value?.closed != false, "\(what)", sourceLocation: sourceLocation)
        }

        /// After the connection, `ms` later.
        private func connected(_ ms: Int64, _ then: @escaping @Sendable (FakeTransport) -> Void) {
            prepare.value = { [clock] t in t.onCandidate = { t in t.connect(); clock.after(ms) { then(t) } } }
        }

        private func texts() -> [JsonObject] { transport.value!.texts.compactMap { parseObject($0.text) } }

        @Test func aGoodRunCountsAMinuteAndSaysWhatItSaw() throws {
            let report = try run()
            #expect(report.failure == nil)
            #expect(report.states == ["play", "Provisioning", "ReadyToConnect", "Provisioned"])
            #expect(stages.value == [.starting, .negotiating, .connecting, .streaming, .ending])
            #expect(report.seconds.count == 60)
            #expect(report.verdict() == "It works: 1920 × 1080, 60.0 pictures and 20.0 Mbit per second.")
            #expect(report.path == "host IPv4 local network → host IPv4 internet")
            #expect(report.remoteCandidates == ["host IPv6 Teredo", "host TCP IPv4 internet"])
            #expect(transport.value?.candidates.map(\.port) == [40000, 9002], "our device has no IPv6: the address inside, on both ports")
            #expect(report.channelsReady)
            #expect(service.count("session connect") == 1)
            // 20 s apart, while connecting and through the minute
            #expect((3...4).contains(service.count("keepalive")))
            expectEnded()
        }

        @Test func theChannelsStartInTheirOrderWhateverOrderTheyOpenIn() throws {
            _ = try run()
            let t = transport.value!, texts = texts()
            #expect(t.texts[0].label == "message")
            #expect(texts[0].text("type") == "Handshake")
            #expect(t.texts[1].label == "control")
            #expect(texts[1].text("message") == "authorizationRequest")
            #expect(t.input == ["start"], "a run without input announces nothing")
            #expect(texts.dropFirst(2).prefix(6).map { $0.text("target") } == XboxChannels.configuration(store.installID).map(\.target))
            #expect(texts.count { $0.text("message") == "videoKeyframeRequested" } == 1, "the fake asked for one keyframe")
        }

        @Test func aRunWithInputAnnouncesTheControllerAndOutlivesTheMinute() throws {
            let report = try run(withInput)
            #expect(report.failure == nil)
            let t = transport.value!
            #expect(t.input == ["+0", "start"])
            // 7.1: the handshake, the authorization, the controller, only then the input channel
            #expect(t.textsBeforeInput == 3)
            #expect(t.texts[2].text == #"{"message":"gamepadChanged","gamepadIndex":0,"wasAdded":true}"#)
            #expect(report.seconds.count == 180)
            #expect(report.lines().contains("Outlived 60 s: YES, it ran 180 s of 180 s"))
            #expect(report.lines().contains("Input sent: 1 client metadata, 540 changes, 720 heartbeats; 0 failed, 0 restarts"))
        }

        @Test func aKickAfter58SecondsIsReportedAsSuch() throws {
            connected(58_300) { $0.receive(disconnect("KickForNoClientConnection")) }
            let report = try run(withInput)
            #expect(report.endReason == "KickForNoClientConnection")
            #expect(report.lines().contains { $0.hasPrefix("Outlived 60 s: NO") })
        }

        @Test func deadInputThatRunsAgainAnnouncesTheControllerAnew() throws {
            connected(20_000) { $0.revive() }
            _ = try run(withInput)
            #expect(texts().filter { $0.text("message") == "gamepadChanged" }.map { $0.flag("wasAdded") } == [true, false, true])
        }

        @Test func everyTransactionOfTheServerIsAnswered() throws {
            connected(5_000) { t in
                t.receive(#"{"type":"TransactionStart","id":"77","target":"/streaming/something/new","content":"{}"}"#)
                t.receive(#"{"type":"Message","id":"78","target":"/streaming/properties/titleinfo","content":"{}"}"#)
                t.receive(disconnect("WarningForBeingIdle"))
            }
            #expect(try run().failure == nil, "a warning ends nothing")
            #expect(texts().filter { $0.text("type") == "TransactionComplete" }.map { $0.text("id") } == ["77", "7"])
        }

        @Test func everyWayOutEndsTheSession() throws {
            func states(_ states: HttpsAnswer...) -> () -> Void { { [service] in service.states = states } }
            func answer(_ step: String, _ reply: HttpsAnswer?) -> () -> Void {
                { [service] in service.override = { (r, _) throws(XboxNoAnswer) in
                    if r.step != step { return nil }
                    guard let reply else { throw offline }
                    return reply
                } }
            }
            func link(_ links: XboxLink...) -> () -> Void { { [prepare] in prepare.value = { t in t.onCandidate = { t in links.forEach { t.link($0) } } } } }
            for (failure, step, setUp) in [
                (.refused, "session state", states(FakeService.state("Failed", code: "SomeError"))),
                (.remoteFeaturesOff, "session state", states(FakeService.state("Failed", code: "WNSError", message: "WaitingForServerToRegister: disabled streaming"))),
                (.consoleOffline, "session state", states(FakeService.state("Failed", code: "WNSError", message: "WaitingForServerToRegister"))),
                (.consoleServiceFailed, "session state", states(FakeService.state("Failed", code: "X", message: "at xboxstreaminghelper.cpp:1"))),
                (.timedOut, "session state", states(FakeService.state("Provisioning"))),
                (.refused, "session connect", { states(FakeService.state("ReadyToConnect"))(); answer("session connect", FakeService.error(400, "BadToken"))() }),
                (.refused, "offer", answer("offer", FakeService.error(400, "BadSdp"))),
                (.timedOut, "answer", answer("answer", HttpsAnswer(code: 204, body: ""))),
                (.sessionGone, "answer", answer("answer", HttpsAnswer(code: 404, body: ""))),
                (.noNetwork, "candidates", answer("candidates", nil)),
                (.noPath, "network path", link()),
                (.notSecured, "secured connection", link(.pathFound)),
                (.notSecured, "connection", link(.pathFound, .failed)),
                (.noPath, "connection", link(.failed)),
                (.connectionLost, "connection", { self.connected(5_000) { $0.link(.disconnected) } }),
                (.endedByService, "stream", { self.connected(5_000) { $0.receive(disconnect("KickByNewSession")) } }),
                (.endedByService, "stream", answer("keepalive", HttpsAnswer(code: 410, body: ""))),
            ] as [(XboxFailure, String, () -> Void)] {
                service.forget()
                service.override = { _, _ in nil }
                service.states = [FakeService.state("Provisioned")]
                prepare.value = { _ in }
                transport.value = nil
                store.pendingSession = nil
                setUp()
                let report = try run()
                #expect(report.failure?.failure == failure, "\(failure) \(step)")
                #expect(report.failure?.step == step, "\(failure) \(step)")
                expectEnded("\(failure) \(step)")
            }
        }

        @Test func aRefusedStartEndsNothingAndNamesTheCode() throws {
            service.override = { r, _ in r.step == "session start" ? FakeService.error(400, "NotAllowed") : nil }
            let report = try run()
            #expect(report.failure == XboxException(.cannotStart, "session start", 400, "NotAllowed"))
            #expect(service.count("session end") == 0)
            #expect(report.lines().contains { $0.contains("HTTP 400, code NotAllowed") })
        }

        @Test func aWakingConsoleIsAskedSixTimesAndEveryTryIsEnded() throws {
            service.states = [FakeService.state("Failed", code: "AgentCommandError")]
            #expect(try run().failure?.failure == .consoleBusy)
            #expect(service.count("session start") == 6)
            #expect(service.count("session end") == 6)
            // It wakes at the third try
            service.forget()
            service.states = [FakeService.state("Failed", code: "AgentCommandError"), FakeService.state("Failed", code: "AgentCommandError"), FakeService.state("Provisioned")]
            #expect(try run().failure == nil)
            #expect(service.count("session start") == 3)
        }

        @Test func anExpiredServiceTokenIsRenewedAndTheCallRepeatedOnce() throws {
            service.override = { r, before in r.step == "offer" && before == 0 ? HttpsAnswer(code: 401, body: "") : nil }
            #expect(try run().failure == nil)
            #expect(service.count("offer") == 2)
            #expect(service.count("streaming login") == 2)
        }

        @Test func stoppingEndsTheSessionAndKeepsTheStop() throws {
            let stop = XboxStop()
            connected(5_000) { _ in stop.stop() }
            let report = try stop.run { try run() }
            #expect(report.failure == XboxException(.cancelled, "wait"))
            #expect(stop.isStopped, "the stop still holds for the caller")
            expectEnded()
        }

        @Test func aSessionThatCouldNotBeEndedIsEndedAtTheNextStart() throws {
            service.override = { (r, before) throws(XboxNoAnswer) in if r.step == "session end", before == 0 { throw offline } else { return nil } }
            _ = try run()
            #expect(store.pendingSession != nil)
            service.states = [FakeService.state("Provisioned")]
            _ = try run()
            #expect(store.pendingSession == nil)
            let ended = service.requests.filter { $0.step == "session end" }
            #expect(ended.count == 3)
            #expect(ended.allSatisfy { $0.url == "https://first.xboxlive.com/v5/sessions/home/\(Secrets.session)" && $0.limitMs == 5_000 })
        }

        @Test func withoutATransportTheRunSaysSo() throws {
            #expect(try run(hasTransport: false).failure?.failure == .transport)
            expectEnded()
        }

        @Test func aTransferToAForeignHostIsNotFollowed() throws {
            service.states = [FakeService.ok(["state": "Provisioning", "transferUri": "https://evil.example/x"]),
                              FakeService.ok(["state": "Provisioning", "transferUri": "https://third.xboxlive.com/x"]), FakeService.state("Provisioned")]
            _ = try run()
            #expect(!service.requests.contains { $0.url.contains("evil") })
            #expect(service.requests.first { $0.step == "offer" }?.url == "https://third.xboxlive.com/v5/sessions/home/\(Secrets.session)/sdp")
        }

        @Test func theConfigurationsAddressesAreTriedAndItsPulseIsKept() throws {
            service.override = { r, _ in
                r.step == "session configuration" ? FakeService.ok(["keepAlivePulseInSeconds": 7, "serverDetails": ["ipV4Address": "192.168.1.9", "ipV4Port": 50500]]) : nil
            }
            let report = try run()
            #expect(transport.value?.candidates.prefix(2).map(\.port) == [50500, 9002])
            #expect(report.triedCandidates.prefix(2) == ["host IPv4 local network", "host IPv4 local network"])
            #expect((8...10).contains(service.count("keepalive")))
        }

        @Test func nothingSecretReachesTheLogOrTheReport() throws {
            var shown: [String] = []
            for settings in [standard, withInput, XboxStreamSettings(offer: .sized, seconds: 60), XboxStreamSettings(identity: .android, seconds: 60)] {
                service.states = [FakeService.state("Provisioned")]
                shown += try run(settings).lines()
            }
            // Failures quote the service: its text names the player and the session
            service.states = [FakeService.state("Failed", code: "Oops", message: "\(Secrets.gamertag) on \(Secrets.consoleID) in \(Secrets.session) from \(Secrets.itsAddress)")]
            shown += try run().lines()
            service.override = { r, _ in r.step == "streaming token" ? FakeService.error(401, "code with spaces \(Secrets.xsts)") : nil }
            do { _ = try run() } catch { shown.append("\(error)") }

            #expect(lines.all.count > 50, "the log was written")
            #expect(lines.all.contains { $0.hasPrefix("answer: a=fmtp:127") }, "the redacted answer is in it")
            lines.holdNoSecret(shown)
            #expect(service.requests.contains { $0.headers.values.contains { $0.hasPrefix("Bearer") } })
            #expect(!lines.all.contains { $0.contains("Bearer") || $0.contains(XboxConstants.controlAccessKey) })
        }

        @Test func aReportWithoutAPictureSaysWhatWasMissing() {
            let report = XboxReport("x", standard)
            #expect(report.verdict() == "The console connected, but no video came.")
            var second = FakeTransport.second(1)
            second.framesTotal = 0
            report.add(second)
            #expect(report.verdict() == "Video packets came, but not one whole picture.")
            for n in 2...200 { report.add(FakeTransport.second(n)) }
            #expect(report.seconds.count == XboxReport.kept)
            #expect(report.counted == 200)
        }
    }
}
#endif

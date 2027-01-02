#if DELOS_XBOX
import DelosCore
import DelosInput
import Foundation
import Testing
@testable import DelosXbox

extension XboxTests {
    /// The stream's view of an XBOX connection, against the scripted service and transport: what it hears, and that every end ends the session
    /// (XboxConnectionTest of DELOS for Android).
    final class ConnectionTests {
        /// Writes down what the stream is told.
        private final class Heard: XboxConnectionListener, @unchecked Sendable {
            let all = Box<[String]>([])
            let over = DispatchSemaphore(value: 0)
            /// The app's answer to a refusing decoder; nil: nothing smaller is left.
            var lower: (XboxVideoMode) -> XboxVideoMode? = { _ in nil }

            func stageStarting(_ stage: XboxConnectionStage) { all.value += ["start \(stage.rawValue)"] }
            func stageFailed(_ stage: XboxConnectionStage) { all.value += ["failed \(stage.rawValue)"]; over.signal() }
            func connectionStarted() { all.value += ["started"] }
            func connectionTerminated(graceful: Bool) { all.value += [graceful ? "ended" : "lost"]; over.signal() }
            func display(_ notice: XboxNotice) { all.value += ["\(notice)"] }
            func connectionStatusUpdate(_ status: ConnectionStatus) { all.value += ["status \(status)"] }
            func rumble(controller: UInt16, low: UInt16, high: UInt16, leftTrigger: UInt16, rightTrigger: UInt16) {
                all.value += ["rumble \(controller) \(low) \(high) \(leftTrigger) \(rightTrigger)"]
            }
            func motionWanted(rateHz: UInt16) { all.value += ["motion \(rateHz)"] }
            func lowerVideoMode(_ mode: XboxVideoMode) -> XboxVideoMode? { all.value += ["lower \(mode.width)×\(mode.height)"]; return lower(mode) }
        }

        private struct Speaker: XboxSpeaker {
            func open(samples: Int, swapChannels: Bool) -> Bool { true }
            func received() {}
            func hold(keepMs: Int, atMostMs: Int) -> Int { atMostMs }
            func play(_ units: [[UInt8]?]) {}
            func close() {}
        }

        private let clock = FakeClock()
        private let service: FakeService
        private let lines = Lines()
        /// One for all: what one part hides, no other may say.
        private let log: XboxLog
        private let store = FakeStore()
        private let decoder = FakeDecoder()
        private let heard = Heard()
        private let made = Box<FakeTransport?>(nil)
        private let play = Box<@Sendable (FakeTransport) -> Void>({ _ in })
        /// Whether a first picture comes.
        private let picture = Box(true)
        private let asked = Box(0)
        /// The second from which on the decoder gives nothing back.
        private let stuckFrom = Box(Int.max)
        private let left = Box(0)
        private let prefs: UserDefaults

        init() {
            service = FakeService(clock)
            log = lines.log
            let suite = "xbox-connection-tests"
            UserDefaults.standard.removePersistentDomain(forName: suite)
            prefs = XboxPrefs.prepared(UserDefaults(suiteName: suite)!)
        }

        private var transport: FakeTransport { made.value! }

        private func connection(_ target: XboxTarget = .console(Secrets.consoleID), mode: XboxVideoMode = XboxVideoMode(width: 2560, height: 1440, framesPerSecond: 60),
                                metered: Bool = false, hasTransport: Bool = true) throws -> XboxConnection {
            let signIn = XboxSignIn(http: service, clock: clock, log: log)
            let tokens = XboxTokens(service, clock, store, log)
            tokens.signIn(try signIn.await(signIn.start()))
            let factory: XboxTransportFactory = { [clock, made, play, picture] request, media, events in
                guard hasTransport else { return nil }
                let t = FakeTransport(clock, request, media, events)
                made.value = t
                t.onCandidate = { t in
                    t.connect()
                    if picture.value { clock.after(1_000) { _ = t.media!.picture(FakeDecoder.key(1, 2560, 1440)) } }
                    play.value(t)
                }
                return t
            }
            let parts = XboxConnection.Parts(
                http: service, tokens: { tokens }, store: store, clock: clock, log: log, transports: factory, decoder: decoder, speaker: Speaker(),
                counters: { [asked, stuckFrom] in
                    asked.value += 1
                    let n = min(asked.value, stuckFrom.value)
                    return (n * 45, n * 44, 6)
                },
                sessionLeft: { [left] in left.value += 1 })
            return XboxConnection(target, mode: mode, prefs: prefs, metered: metered, parts: parts, listener: heard)
        }

        /// The stream's thread waits as it does in real time, until something stops it.
        private static func untilStopped() { #expect(throws: XboxException.self) { try SystemXboxClock().sleep(60_000) } }

        /// Streams until the stream ends by itself, then leaves as the app does.
        @discardableResult
        private func untilItEnds(_ connection: XboxConnection) -> XboxConnection {
            connection.start()
            #expect(heard.over.wait(timeout: .now() + 20) == .success, "the stream ends")
            connection.stop()
            return connection
        }

        private func expectEnded(sourceLocation: SourceLocation = #_sourceLocation) {
            #expect(service.steps().last == "DELETE session end", sourceLocation: sourceLocation)
            #expect(store.pendingSession == nil, sourceLocation: sourceLocation)
            #expect(made.value?.closed != false, sourceLocation: sourceLocation)
            #expect(lines.all.contains { $0.hasPrefix("result: ") }, sourceLocation: sourceLocation)
            lines.holdNoSecret(sourceLocation: sourceLocation)
        }

        /// The tiers asked for.
        private func control() -> [String] { transport.texts.filter { $0.label == "control" }.compactMap { parseObject($0.text)?.text("resolutionAlias") } }
        private func setups() -> [String] { decoder.calls.filter { $0.hasPrefix("setup") } }

        @Test func aStreamStartsWithItsFirstPictureAndEndsWhenTheConsoleGoesSilent() throws {
            let connection = untilItEnds(try connection())
            #expect(heard.all.value == ["start XBOX session", "start XBOX connection", "started", "lost"])
            #expect(decoder.calls == ["setup 2560×1440@60", "1 key 15", "cleanup"])
            #expect(connection.problem == nil, "the result tells it, with its retry")
            #expect(!transport.decodeTimes.isEmpty && transport.decodeTimes.allSatisfy { $0 == 6 }, "the decoder's time goes to the console")
            #expect(connection.statistics.targetKbps == 20_000)
            #expect(control() == [], "an unasked size stays the console's choice")
            #expect(connection.estimatedRoundTrip?.rtt == .milliseconds(5))
            expectEnded()
        }

        /// Its decoder, renderer and sound go with it: nothing of a stream that was left holds it.
        @Test func aStreamThatWasLeftIsLetGo() throws {
            weak var gone: XboxConnection?
            try autoreleasepool { gone = untilItEnds(try connection()) }
            // What the test alone still holds: the transport, and the plans of its clock that were closed
            made.value = nil
            try clock.sleep(600_000)
            // The thread of the stream lets go of it as it ends
            for _ in 0..<500 where gone != nil { usleep(2_000) }
            #expect(gone == nil)
        }

        @Test func leavingEndsTheSessionAtOnceAndTellsNoFailure() throws {
            let streaming = DispatchSemaphore(value: 0)
            play.value = { [clock] _ in clock.after(5_000) { streaming.signal(); Self.untilStopped() } }
            let before = Box<String?>(nil)
            service.override = { [decoder] r, _ in if r.step == "session end" { before.value = decoder.calls.last }; return nil }
            let connection = try connection()
            connection.start()
            #expect(streaming.wait(timeout: .now() + 20) == .success)
            connection.sendKeepAlive()
            connection.stop()
            #expect(before.value == "cleanup", "the picture is going: the decoder does not wait for the service")
            #expect(decoder.cleanupCouldWait)
            #expect(decoder.calls.count { $0 == "cleanup" } == 1)
            #expect(transport.awake == 1)
            #expect(!heard.all.value.contains { $0 == "lost" || $0.hasPrefix("failed") })
            expectEnded()
        }

        @Test func leavingWithoutTheServiceKeepsTheSessionForLater() throws {
            let streaming = DispatchSemaphore(value: 0)
            play.value = { [clock] _ in clock.after(5_000) { streaming.signal(); Self.untilStopped() } }
            service.override = { (r, _) throws(XboxNoAnswer) in if r.step == "session end" { throw offline } else { return nil } }
            let connection = try connection()
            connection.start()
            #expect(streaming.wait(timeout: .now() + 20) == .success)
            connection.stop()
            #expect(store.pendingSession != nil)
            #expect(left.value == 1)
        }

        @Test func theControllersAndTheirStatesReachTheConsoleAndItsRumbleTheListener() throws {
            let connection = try connection()
            play.value = { [clock] t in
                clock.after(2_000) {
                    try? connection.input.sendController(number: 0, activeGamepadMask: 1, state: ControllerState(buttons: .a))
                    try? connection.input.sendControllerArrival(number: 1, activeGamepadMask: 1, type: .xbox, supportedButtons: [], capabilities: [])
                    try? connection.input.sendController(number: 1, activeGamepadMask: 3, state: ControllerState(buttons: .b))
                    t.rumble(XboxRumble(left: 100, leftTrigger: 20, durationMs: 100))
                }
                clock.after(4_000) { try? connection.input.sendController(number: 0, activeGamepadMask: 1, state: ControllerState()) }
            }
            untilItEnds(connection)
            // The states come again with the news of their controllers
            var buttons: [String] = []
            for (index, pad) in transport.pads where !buttons.contains("\(index) \(pad.buttons)") { buttons.append("\(index) \(pad.buttons)") }
            #expect(buttons == ["0 \(XboxButton.a)", "1 \(XboxButton.b)", "0 0"])
            #expect(transport.texts.compactMap { parseObject($0.text) }.filter { $0.text("message") == "gamepadChanged" }.map { "\($0.text("gamepadIndex")!) \($0.flag("wasAdded"))" }
                == ["0 true", "1 true", "1 false"])
            #expect(heard.all.value.filter { $0.hasPrefix("rumble") } == ["rumble 0 65535 0 13107 0", "rumble 0 0 0 0 0"])
        }

        @Test func aSizeThatIsNotSentIsSaidPlainly() throws {
            XboxPrefs.setSize(prefs, "1440")
            untilItEnds(try connection())
            #expect(lines.all.filter { $0.hasPrefix("quality:") } == ["quality: asked for 1440, a smaller picture came: 1920 × 1080, 10 s after the request"])
            #expect(lines.all.contains { $0.contains("Quality: asked for 1440, a smaller picture came: 1920 × 1080") })
            #expect(lines.all.contains { $0.contains("20.0 in the highest second, 20.1 or less in 95 % of them, 30 asked for") })
        }

        @Test func inputThatStartsOverLeavesNoMotorRunning() throws {
            play.value = { [clock] t in clock.after(2_000) { t.rumble(XboxRumble(left: 100, durationMs: 2550, repeats: 235)); t.revive() } }
            untilItEnds(try connection())
            #expect(heard.all.value.filter { $0.hasPrefix("rumble") } == ["rumble 0 65535 0 0 0", "rumble 0 0 0 0 0"])
        }

        @Test func whatEndedTheStreamNamesItsPage() throws {
            play.value = { [clock, told = disconnect("KickByNewSession")] t in clock.after(5_000) { t.receive(told) } }
            #expect(untilItEnds(try connection()).problem == .otherDevice)
            #expect(heard.all.value.last == "lost")
            expectEnded()
        }

        @Test func aStartThatFailsSaysWhichStageAndLeavesNoSession() throws {
            service.states = [FakeService.state("Failed", code: "WNSError", message: "WaitingForServerToRegister")]
            let connection = untilItEnds(try connection())
            #expect(heard.all.value == ["start XBOX session", "failed XBOX session"])
            #expect(connection.problem == .unreachable)
            #expect(decoder.calls == [])
            expectEnded()
        }

        @Test func aDecoderThatCannotStartIsBlamedAndNotTheConsole() throws {
            decoder.lines = 0
            picture.value = false
            // The picture comes on the transport's own thread, not on the stream's
            play.value = { [clock] t in clock.after(500) {
                Thread.detachNewThread { _ = t.media!.picture(FakeDecoder.key(1, 1280, 720)) }
                Self.untilStopped()
            } }
            let connection = untilItEnds(try connection())
            #expect(heard.all.value.suffix(2) == ["lower 1280×720", "failed video stream"], "told once, with no lower mode left")
            #expect(heard.all.value.count { $0.hasPrefix("failed") } == 1)
            #expect(connection.problem == nil)
            #expect(connection.failureText == "video stream · DECODER")
            expectEnded()
        }

        @Test func aPictureThatStandsStillWhileTheStreamGoesOnEndsIt() throws {
            stuckFrom.value = 20
            play.value = { [clock] t in for n in 2...60 { clock.after(Int64(n) * 1_000 - 500) { _ = t.media!.picture(FakeDecoder.key(n, 2560, 1440)) } } }
            let connection = untilItEnds(try connection())
            #expect(connection.failureText == "video stream · DECODER · stands_still")
            #expect(asked.value == 30, "ten seconds, not the whole stream")
            expectEnded()
        }

        /// Pictures come, but the transport keeps them until a keyframe is whole: the decoder is not to blame.
        @Test func aPictureThatWaitsForAKeyframeForLongIsTheConnections() throws {
            stuckFrom.value = 20
            let connection = untilItEnds(try connection())
            #expect(connection.failureText == "video stream · CONNECTION_LOST · stands_still")
            #expect(asked.value == 35)
            expectEnded()
        }

        @Test func soundWithoutAPictureIsAFailedStart() throws {
            picture.value = false
            let connection = untilItEnds(try connection())
            #expect(heard.all.value.last == "failed XBOX connection")
            #expect(connection.failureText == "first picture · TIMED_OUT")
            #expect(asked.value == 15)
            expectEnded()
        }

        @Test func aStreamThatNothingPressedReachesIsEnded() throws {
            play.value = { $0.acknowledges = false }
            #expect(untilItEnds(try connection()).failureText == "channels · CONNECTION_LOST · not_ready")
            expectEnded()
        }

        @Test func aChannelThatDidNotTakeTheAuthorizationIsAskedAgain() throws {
            play.value = { $0.refusals = 2 }
            untilItEnds(try connection())
            #expect(transport.texts.count { $0.text.contains("authorizationRequest") } == 1)
            #expect(lines.all.contains { $0.contains("configuration sent") })
        }

        @Test func aRefusingDecoderGetsASmallerPictureInTheSameSession() throws {
            decoder.lines = 1080
            heard.lower = { XboxVideoMode(width: 1920, height: 1080, framesPerSecond: $0.framesPerSecond) }
            play.value = { [clock] t in
                clock.after(2_000) { #expect(!t.media!.picture(FakeDecoder.key(2, 2560, 1440))) }
                clock.after(3_000) { #expect(t.media!.picture(FakeDecoder.key(3, 1920, 1080))) }
            }
            untilItEnds(try connection())
            #expect(heard.all.value.drop { !$0.hasPrefix("lower") }.prefix(2) == ["lower 2560×1440", "started"])
            #expect(setups() == ["setup 2560×1440@60", "setup 1920×1080@60"])
            #expect(control() == ["1080HQ"], "nothing was asked before")
            let sizes = transport.texts.filter { $0.text.contains("dimensionschanged") }
            #expect(sizes.count == 2 && sizes.last!.text.contains("1080"), "the display's size follows")
            #expect(service.count("session start") == 1)
            expectEnded()
        }

        @Test func aLowerRateIsAskedForAsWell() throws {
            decoder.lines = 720
            heard.lower = { [decoder] in decoder.lines = 1440; return XboxVideoMode(width: $0.width, height: $0.height, framesPerSecond: 30) }
            play.value = { [clock] t in clock.after(2_000) { _ = t.media!.picture(FakeDecoder.key(2, 2560, 1440)) } }
            untilItEnds(try connection())
            #expect(setups() == ["setup 2560×1440@60", "setup 2560×1440@30"])
            #expect(control() == ["Auto"])
            #expect(transport.texts.contains { $0.text.contains("\"maxFPS\":30") })
        }

        /// A console starts with its own size and only then takes the one asked for: a refusal of the first says nothing of the second.
        @Test func theConsolesFirstPictureIsNoRefusalOfTheSizeThatWasChosen() throws {
            XboxPrefs.setSize(prefs, "1080")
            decoder.lines = 1080
            play.value = { [clock] t in clock.after(2_000) { _ = t.media!.picture(FakeDecoder.key(2, 1920, 1080)) } }
            untilItEnds(try connection(mode: XboxVideoMode(width: 1920, height: 1080, framesPerSecond: 60)))
            #expect(heard.all.value.contains("started"))
            #expect(!heard.all.value.contains { $0.hasPrefix("failed") || $0.hasPrefix("lower") })
            #expect(control() == ["1080HQ"])
        }

        @Test func aSizeLoweredBeforeTheStartIsAskedForAndWaitedFor() throws {
            play.value = { [clock] t in clock.after(2_000) { _ = t.media!.picture(FakeDecoder.key(2, 1920, 1080)) } }
            untilItEnds(try connection(mode: XboxVideoMode(width: 1920, height: 1080, framesPerSecond: 60)))
            #expect(setups() == ["setup 1920×1080@60"], "the larger first picture never reaches the decoder")
            #expect(control() == ["1080HQ"])
            #expect(transport.request.videoSection.contains("b=AS:20000"))
        }

        @Test func aMeteredNetworkIsToldAndKeepsItsBitrate() throws {
            untilItEnds(try connection(metered: true))
            #expect(heard.all.value.first == "\(XboxNotice.metered(kbps: 5_000))")
            #expect(transport.request.settings.bitsPerSecond == 5_000_000)
        }

        @Test func whatOnlyAPCHasReachesNoConsole() throws {
            let input = try connection().input
            #expect(throws: InputError.unsupportedByHost) { try input.sendMouseMove(deltaX: 1, deltaY: 1) }
            #expect(throws: InputError.unsupportedByHost) { try input.sendMouseButton(.left, pressed: true) }
            #expect(throws: InputError.unsupportedByHost) { try input.sendKey(code: 1, pressed: true, modifiers: [], nonNormalized: false) }
            #expect(throws: InputError.unsupportedByHost) { try input.sendText("a") }
            #expect(throws: InputError.unsupportedByHost) { try input.sendServerCommand(1) }
            #expect(throws: InputError.unsupportedByHost) { try input.sendScroll(clicks: 1) }
            #expect(throws: InputError.unsupportedByHost) { try input.sendHorizontalScroll(clicks: 1) }
            #expect(throws: InputError.unsupportedByHost) { try input.sendHighResolutionScroll(amount: 1) }
            #expect(throws: InputError.unsupportedByHost) { try input.sendHighResolutionHorizontalScroll(amount: 1) }
            #expect(throws: InputError.unsupportedByHost) { try input.sendMousePosition(x: 1, y: 1, referenceWidth: 2, referenceHeight: 2) }
            #expect(throws: InputError.unsupportedByHost) { try input.sendMouseMoveAsMousePosition(deltaX: 1, deltaY: 1, referenceWidth: 2, referenceHeight: 2) }
            #expect(throws: InputError.unsupportedByHost) { try input.sendControllerTouch(number: 0, .down, pointerID: 0, x: 0, y: 0, pressure: 1) }
            #expect(throws: InputError.unsupportedByHost) {
                try input.sendTouch(.down, pointerID: 0, x: 0, y: 0, pressureOrDistance: 1, contactAreaMajor: 0, contactAreaMinor: 0, rotation: nil)
            }
            #expect(throws: InputError.unsupportedByHost) { try input.sendControllerMotion(number: 0, sensor: .gyroscope, x: 1, y: 1, z: 1) }
            #expect(throws: Never.self) { try input.sendControllerBattery(number: 0, state: .full, percentage: 100) }
            let connection = try connection()
            #expect(connection.estimatedRoundTrip == nil)
            #expect(connection.statistics.targetKbps == 0)
            #expect(connection.failureText == nil && connection.problem == nil && !connection.leavingQuits)
        }

        @Test func aPoorConnectionIsToldAndTakenBack() throws {
            play.value = { $0.silent = 10..<16 }
            untilItEnds(try connection())
            #expect(heard.all.value.filter { $0.hasPrefix("status") }.prefix(2) == ["status poor", "status okay"])
        }

        /// Asks for sleep five seconds into the stream, on whose thread the answer is waited for.
        private func rest(_ then: @escaping @Sendable (FakeTransport) -> Void = { _ in }) throws -> Bool? {
            let connection = try connection()
            let answer = Box<Bool?>(nil)
            play.value = { [clock] t in clock.after(5_000) {
                let answered = DispatchSemaphore(value: 0)
                Task.detached { answer.value = await connection.rest(); answered.signal() }
                #expect(answered.wait(timeout: .now() + 20) == .success)
                then(t)
            } }
            untilItEnds(connection)
            expectEnded()
            return answer.value
        }

        @Test func aConsoleThatTakesTheCommandToSleepEndsTheStreamWithoutAnError() throws {
            service.override = { r, _ in r.step == "turn off" ? HttpsAnswer(code: 200, body: "{}") : nil }
            let left = try rest { [service] t in
                #expect(service.count("session end") == 0, "the session is still there")
                t.link(.disconnected)
            }
            #expect(left == true)
            #expect(heard.all.value.last == "ended")
        }

        @Test func aConsoleThatRefusesToSleepKeepsPlaying() throws {
            service.override = { r, _ in r.step == "turn off" ? FakeService.error(403, "RemoteManagementDisabled") : nil }
            #expect(try rest() == false)
            #expect(heard.all.value.last == "lost", "a later end is an ordinary one")
            #expect(lines.all.contains { $0.contains("HTTP 403 RemoteManagementDisabled") })
        }

        @Test func withoutATransportNothingStreams() throws {
            let connection = untilItEnds(try connection(hasTransport: false))
            #expect(heard.all.value.last == "failed XBOX connection")
            #expect(connection.failureText == "transport · TRANSPORT")
            expectEnded()
        }

        private var withGame: XboxTarget { .console(Secrets.consoleID, open: "9NGAME1") }

        /// Lets the stream go on until `happened`: the command has a thread of its own.
        private func hold(until happened: @escaping @Sendable () -> Bool) {
            play.value = { [clock] _ in clock.after(3_000) {
                let from = ContinuousClock.now
                while !happened(), ContinuousClock.now - from < .seconds(5) { usleep(2_000) }
            } }
        }

        @Test func theConsoleOpensTheGameOnceTheConnectionStands() throws {
            service.override = { r, _ in r.step == XboxCommands.openStep ? FakeService.ok(["status": ["errorCode": "OK"]]) : nil }
            let connection = try connection(withGame)
            #expect(connection.again == withGame, "not sent yet: Try again opens it again")
            hold { [service] in service.count(XboxCommands.openStep) == 1 }
            untilItEnds(connection)
            #expect(service.count(XboxCommands.openStep) == 1, "once")
            let steps = service.steps()
            #expect(steps.firstIndex(of: "POST \(XboxCommands.openStep)")! > steps.firstIndex(of: "POST session start")!, "after the session, which woke the console")
            #expect(connection.again == .console(Secrets.consoleID), "Try again only connects")
            #expect(!heard.all.value.contains("\(XboxNotice.openRefused)"))
            #expect(!lines.text.contains("9NGAME1"))
        }

        @Test func aRefusedCommandIsSaidAndTheStreamGoesOn() throws {
            service.override = { r, _ in r.step == XboxCommands.openStep ? FakeService.error(403, "NotAllowed") : nil }
            hold { [heard] in heard.all.value.contains("\(XboxNotice.openRefused)") }
            untilItEnds(try connection(withGame))
            #expect(heard.all.value.contains("\(XboxNotice.openRefused)") && heard.all.value.contains("started"))
        }

        @Test func aStartThatFailedSentNoCommand() throws {
            service.states = [FakeService.state("Failed", code: "WNSError", message: "x")]
            let connection = untilItEnds(try connection(withGame))
            #expect(service.count(XboxCommands.openStep) == 0 && connection.again == withGame)
        }

        @Test func aTargetSurvivesItsText() {
            for target in [XboxTarget.console("a b c"), .console("a b", open: "9N"), .console("open")] { #expect(XboxTarget.read(target.text) == target) }
        }

        @Test func problemsWithAPageOfTheirOwnAndTheRest() {
            func of(_ failure: XboxFailure, _ code: String? = nil, started: Bool = false, cloud: Bool = false) -> XboxProblem? {
                XboxConnection.problem(of: XboxException(failure, "step", nil, code), started: started, cloud: cloud)
            }
            #expect(of(.signedOut) == .signIn)
            #expect(of(.noNetwork) == .service)
            #expect(of(.noNetwork, started: true) == nil, "a lost network during play is a lost connection")
            #expect(of(.consoleBusy) == .unreachable)
            #expect(of(.consoleBusy, cloud: true) == .cloud, "a game of the cloud never speaks of a console")
            #expect(of(.timedOut, cloud: true) == .cloud && of(.timedOut) == nil)
            #expect(of(.consoleBusy, started: true, cloud: true) == nil && of(.decoder, cloud: true) == nil)
            #expect(of(.endedByService, "KickForNoClientConnection") == nil)
            #expect(of(.endedByService, "KickForBeingIdle", cloud: true) == .idle)
            #expect(of(.endedByService, "KickForBeingIdle") == nil)
            #expect(of(.endedByService, "KickForOutOfStreamingTime", cloud: true) == .playtime)
            #expect(of(.decoder) == nil)
            #expect(of(.refused, cloud: true) == .cloud && of(.cannotStart, "NoPlaytime", cloud: true) == .cloud)
            #expect(of(.refused, "other_session", cloud: true) == .running)
            #expect(of(.refused) == nil && of(.refused, started: true, cloud: true) == nil)
        }

        @Test func theChosenPictureIsAskedForAfterTheAuthorization() throws {
            XboxPrefs.setSize(prefs, "1440")
            untilItEnds(try connection())
            let control = transport.texts.filter { $0.label == "control" }.map(\.text)
            #expect(control.prefix(4).map { parseObject($0)?.text("message") } == ["authorizationRequest", "gamepadChanged", "VideoPreference", "userRequestedResolutionUpdate"])
            #expect(control[3] == #"{"message":"userRequestedResolutionUpdate","resolutionAlias":"1440"}"#)
            #expect(control[2].contains(#""dimensions":{"width":2560,"height":1440},"maxFPS":60"#))
            let sizes = transport.texts.map(\.text).filter { $0.contains("dimensionschanged") }
            #expect(sizes.count == 1 && sizes[0].contains("2560") && !sizes[0].contains("1920"))
            #expect(transport.request.videoSection.contains("b=AS:30000"))
        }

        @Test func aTierOnTrialTakesThePlaceOfTheSettings() throws {
            XboxQuality.trial = "720"
            defer { XboxQuality.trial = nil }
            untilItEnds(try connection())
            #expect(control() == ["720"])
            #expect(transport.request.settings.bitsPerSecond == 30_000_000)
            #expect(lines.all.contains { $0.contains(", chosen on the test screen") })
        }

        @Test func gyroAimingMovesTheRightStickOfTheFirstController() throws {
            let connection = try connection()
            connection.input.setGyroAim(mode: "aim", horizontal: 100, vertical: 180)
            play.value = { [clock] _ in clock.after(2_000) {
                let input = connection.input
                try? input.sendController(number: 0, activeGamepadMask: 1, state: ControllerState(rightStickX: 1000, rightStickY: 2000))
                try? input.sendControllerMotion(number: 0, sensor: .gyroscope, x: 0, y: 0, z: 20)
                try? input.sendController(number: 0, activeGamepadMask: 1, state: ControllerState(leftTrigger: 255))
                try? input.sendControllerMotion(number: 0, sensor: .gyroscope, x: 20, y: 0, z: 0)
                input.setGyroAim(mode: "off", horizontal: 100, vertical: 180)
            } }
            untilItEnds(connection)
            #expect(heard.all.value.contains("motion 200"))
            let sticks = transport.pads.map { ($0.pad.rightX, $0.pad.rightY) }
            #expect(sticks[0] == (1000, 2000), "the pad's own stick first: the left trigger is not held")
            #expect(sticks[1].0 > 15_000 && sticks[1].1 == 0, "turning right moves it right")
            #expect(sticks[2].0 == 0 && sticks[2].1 > 15_000, "tilting up moves it up")
            #expect(sticks[3] == (0, 0), "off lets go of it")
        }

        @Test func theLogTellsAConsoleThatSendsLessFromADeviceThatShowsLess() throws {
            untilItEnds(try connection())
            #expect(lines.all.contains("flow 20: a second 60.0 arrived, 45.0 decoded, 44.0 shown; at most 2 waiting, held 3 ms, 17 ms apart by the console's clock; "
                + "1 times behind, 0 refused; decoding 6 ms"))
            #expect(lines.all.contains { $0.hasPrefix("second 10: ") && $0.contains("rtt 5 ms by REPORT") })
            let kept = lines.all.filter { $0.hasPrefix("result: from second ") }
            #expect(kept.map { $0.split(separator: " ")[3] } == ["1", "61", "121"])
            #expect(kept[0].contains("(arrived/decoded/shown): 60/45/44 60/45/44"))
        }

        @Test func aSleepingConsoleIsWokenByTheStartAndTheLoaderSaysSo() throws {
            service.power = "ConnectedStandby"
            // Not found twice while it wakes, then slower than a console that is on may be
            let notYet = FakeService.state("Failed", code: "WNSError", message: "WaitingForServerToRegister")
            service.states = [notYet, notYet] + Array(repeating: FakeService.state("Provisioning"), count: 80) + [FakeService.state("Provisioned")]
            untilItEnds(try connection())
            #expect(heard.all.value.prefix(4) == ["start XBOX session", "start XBOX wake", "start XBOX connection", "started"])
            #expect(service.count("session start") == 3)
            expectEnded()
        }

        @Test func aSleepingConsoleThatNeverWakesIsReportedInTime() throws {
            service.power = "ConnectedStandby"
            service.states = [FakeService.state("Failed", code: "WNSError", message: "WaitingForServerToRegister")]
            let from = clock.now()
            #expect(untilItEnds(try connection()).problem == .unreachable)
            #expect(clock.now() - from <= XboxStateMachine.wakeLimitMs + 60_000)
            #expect(heard.all.value.last == "failed XBOX wake")
            expectEnded()
        }

        #if DELOS_XBOX_CLOUD
        private func asked(at size: String, cloud: Bool, _ lines: @escaping @Sendable (Int) -> Int) throws -> [String] {
            XboxPrefs.setSize(prefs, size)
            play.value = { $0.lines = lines }
            untilItEnds(try connection(cloud ? XboxTarget(.cloud, Secrets.title) : .console(Secrets.consoleID)))
            return control()
        }

        @Test func aCloudThatStaysLargerThan720IsAskedForThePlainTierOnceMore() throws {
            #expect(try asked(at: "720", cloud: true) { _ in 1080 } == ["720", "720HQ", "720"])
            #expect(lines.all.filter { $0.hasPrefix("quality:") } == ["quality: asked for 720HQ, a larger picture came: 1920 × 1080, 6 s after the request; now 720 alone",
                                                                      "quality: asked for 720, a larger picture came: 1920 × 1080, 10 s after the request"])
            #expect(lines.all.contains { $0.hasPrefix("channels: asked for 720, then 720HQ, 1280 × 720 at") })
        }

        @Test func aCloudThatTakes720IsNotAskedAgainWhateverComesLater() throws {
            #expect(try asked(at: "720", cloud: true) { (4...30).contains($0) ? 720 : 1080 } == ["720", "720HQ"])
        }

        @Test func aConsoleIsAskedFor720OnceAndForThePlainTierOnlyWhenItStaysLarger() throws {
            #expect(try asked(at: "720", cloud: false) { $0 < 4 ? 1080 : 720 } == ["720HQ"])
        }

        @Test func aConsoleThatStaysLargerThan720GetsThePlainTierToo() throws { #expect(try asked(at: "720", cloud: false) { _ in 1080 } == ["720HQ", "720"]) }

        @Test func theLargerSizesAreAskedForAloneAndOnceInTheCloud() throws { #expect(try asked(at: "1080", cloud: true) { _ in 1440 } == ["1080HQ"]) }

        @Test func aLongQueueSaysSoAgain() throws {
            service.states = Array(repeating: FakeService.state("WaitingForResources"), count: 40) + [FakeService.state("Provisioned")]
            untilItEnds(try connection(XboxTarget(.cloud, Secrets.title)))
            #expect(heard.all.value.count { $0 == "start XBOX cloud queue" } == 3, "at once and every 15 s of 40")
            #expect(heard.all.value.count { $0.hasPrefix("queue") } == 1, "the minutes once")
        }

        @Test func aGameQuitInTheMenuOfXboxEndsCalmly() throws {
            play.value = { [clock, told = disconnect("KickForStopCommand")] t in clock.after(5_000) { t.receive(told) } }
            let connection = untilItEnds(try connection(XboxTarget(.cloud, Secrets.title)))
            #expect(heard.all.value.last == "ended")
            #expect(connection.problem == nil)
            let shown = XboxConnection.lastRun
            #expect(shown.first?.hasPrefix("It works") == true && !shown.contains { $0.contains("Failed") } && shown.contains("Ended: the game was quit in XBOX's own menu"))
            expectEnded()
        }

        @Test func theServicesReasonsHaveTheirPagesAndItsWarningIsShown() throws {
            play.value = { [clock, warning = disconnect("WarningForBeingIdle"), kick = disconnect("KickForBeingIdle")] t in
                clock.after(5_000) { t.receive(warning) }
                clock.after(9_000) { t.receive(kick) }
            }
            #expect(untilItEnds(try connection(XboxTarget(.cloud, Secrets.title))).problem == .idle)
            #expect(heard.all.value.count { $0 == "idle" } == 1)
        }

        @Test func aTitleOfTheCloudIsAskedForInTheChosenSizeAndHasNoConsoleToPutToSleep() async throws {
            XboxPrefs.setSize(prefs, "720")
            service.states = [FakeService.state("WaitingForResources"), FakeService.state("Provisioning"), FakeService.state("Provisioned")]
            let connection = try connection(XboxTarget(.cloud, Secrets.title))
            #expect(connection.leavingQuits)
            #expect(await !connection.rest())
            untilItEnds(connection)
            #expect(control().prefix(2) == ["720", "720HQ"], "the plain tier first, for the regions that ignore the other")
            #expect(setups() == ["setup 2560×1440@60"])
            #expect(service.count("console list") == 0)
            #expect(heard.all.value.filter { $0.hasPrefix("queue") } == ["\(XboxNotice.queue(minutes: 7))"])
            #expect(heard.all.value.filter { $0.hasPrefix("start ") } == ["sign-in", "queue", "machine", "connection"].map { "start XBOX cloud \($0)" })
            #expect(service.count("turn off") == 0)
            let shown = XboxConnection.lastRun
            #expect(shown.contains { $0.contains("cloud xgpuweb, identity windows") })
            #expect(shown.contains { $0.hasPrefix("Start: ready after 2 s, 1 s of it") })
            #expect(shown.contains { $0.hasPrefix("Round trip: 5 to 5 ms") })
            lines.holdNoSecret(shown)
            expectEnded()
        }
        #endif
    }
}
#endif

import DelosData
import DelosCore
import DelosHost
import DelosInput
import DelosPlayStation
import Foundation
import Testing
@testable import DelosUI

/// A stream attempt driven by the test: it records the calls and fails or reports what it is told to.
@MainActor
private final class FakeSteps: StreamSteps {
    let pcName = "Gaming-PC"
    let appName = "Desktop"
    let events: AsyncStream<StreamEvent>
    let continuation: AsyncStream<StreamEvent>.Continuation
    var input: (any StreamInputSink)? { nil }

    var launchFailure: LaunchFailure?
    var connectFailure: StreamError?
    /// Reported while connecting, before `connect` waits for ``finishConnect()``.
    var stages: [StreamStage] = []
    /// A console's steps, reported after ``stages``.
    var consoleStages: [ConsoleStage] = []
    var quitSucceeds = true
    /// `launch` waits for ``finishLaunch()``, `stop` for ``finishStop()``, `quitApp` for ``finishQuit()``.
    var holdsLaunch = false
    var holdsStop = false
    var holdsQuit = false
    private(set) var launchedOn: DisplayInfo?
    private(set) var stops = 0
    private(set) var quits = 0
    private var gate: CheckedContinuation<Void, Never>?
    private var launchGate: CheckedContinuation<Void, Never>?
    private var stopGate: CheckedContinuation<Void, Never>?
    private var quitGate: CheckedContinuation<Void, Never>?

    init() {
        (events, continuation) = AsyncStream.makeStream(of: StreamEvent.self)
    }

    func launch(display: DisplayInfo) async throws(LaunchFailure) {
        launchedOn = display
        if holdsLaunch { await withCheckedContinuation { launchGate = $0 } }
        if let launchFailure { throw launchFailure }
    }

    func finishLaunch() {
        launchGate?.resume()
        launchGate = nil
    }

    var isLaunching: Bool { launchGate != nil }

    func connect() async throws(StreamError) {
        for stage in stages { continuation.yield(.stageStarting(stage)) }
        for stage in consoleStages { continuation.yield(.consoleStage(stage)) }
        await withCheckedContinuation { gate = $0 }
        if let connectFailure { throw connectFailure }
        continuation.yield(.connectionStarted)
    }

    func finishConnect() {
        gate?.resume()
        gate = nil
    }

    var isConnecting: Bool { gate != nil }

    /// Ends a connect that waits, as a real session's stop does; here the connect returns normally, as a start that
    /// won the race against the stop would.
    func stop() async {
        stops += 1
        finishConnect()
        continuation.finish()
        if holdsStop { await withCheckedContinuation { stopGate = $0 } }
    }

    func finishStop() {
        stopGate?.resume()
        stopGate = nil
    }

    var isStopping: Bool { stopGate != nil }

    func quitApp() async -> Bool {
        quits += 1
        if holdsQuit { await withCheckedContinuation { quitGate = $0 } }
        return quitSucceeds
    }

    func finishQuit() {
        quitGate?.resume()
        quitGate = nil
    }

    var isQuitting: Bool { quitGate != nil }
}

@MainActor
private func eventually(_ condition: @MainActor () -> Bool) async {
    for _ in 0..<500 where !condition() {
        try? await Task.sleep(for: .milliseconds(2))
    }
}

private let iPhone = DisplayInfo(pixelWidth: 1290, pixelHeight: 2796, maxFramesPerSecond: 120)

@MainActor private final class PresentedFrameCount {
    var value = 17
}

@MainActor private final class Toasts {
    private(set) var items: [(text: String, kind: ToastKind?)] = []

    func attach(to controller: StreamController) {
        controller.toast = { [self] text, kind, _ in items.append((text, kind)) }
    }
}

/// A controller whose stream runs.
@MainActor
private func streaming(_ steps: FakeSteps, stops: StreamStops = StreamStops()) async -> StreamController {
    let controller = StreamController(stops: stops) { steps }
    controller.start(display: iPhone)
    await eventually { steps.isConnecting }
    steps.finishConnect()
    await eventually { controller.phase == .streaming }
    return controller
}

@MainActor
@Suite struct StreamControllerTests {
    @Test func aCompletedPCCheckCannotNavigateAfterTheResultWasDismissed() async {
        let steps = FakeSteps()
        steps.launchFailure = .resumeForeign(code: 470)
        let controller = StreamController { steps }
        let navigator = Navigator(root: .start)
        controller.start(display: iPhone)
        await eventually { controller.phase != .connecting }
        controller.dismiss()
        StreamRetry.apply(.start(appID: 42), controller: controller, navigator: navigator,
                          toasts: nil, feedback: nil, hostID: "pc")
        #expect(navigator.current == .start)
        #expect(controller.phase == .ended)
    }

    @Test func consoleRetryStartsAnotherConsoleAttemptWithoutAPCStore() async {
        let first = FakeSteps()
        first.launchFailure = .resumeForeign(code: 470)
        let second = FakeSteps()
        var count = 0
        let controller = StreamController {
            count += 1
            return count == 1 ? first : second
        }
        controller.menuVariant = .playStation
        controller.start(display: iPhone)
        await eventually { controller.phase != .connecting }
        StreamRetry.run(controller: controller, hosts: nil, navigator: nil, toasts: nil, feedback: nil,
                        hostID: "ps-console", appID: 0)
        await eventually { second.isConnecting }
        #expect(count == 2)
        #expect(second.isConnecting)
        await controller.leave(quit: false)
    }

    @Test func aDismissedConsoleResultCannotRetry() async {
        let steps = FakeSteps()
        steps.launchFailure = .resumeForeign(code: 470)
        var attempts = 0
        let controller = StreamController { attempts += 1; return steps }
        controller.menuVariant = .playStation
        controller.start(display: iPhone)
        await eventually { controller.phase != .connecting }
        controller.dismiss()
        StreamRetry.run(controller: controller, hosts: nil, navigator: nil, toasts: nil, feedback: nil,
                        hostID: "ps-console", appID: 0)
        #expect(attempts == 1)
        #expect(controller.phase == .ended)
    }

    @Test func eachAttemptBaselinesTheReusedRenderersFrameCount() async {
        let first = FakeSteps()
        first.launchFailure = .resumeForeign(code: 470)
        let second = FakeSteps()
        var count = 0
        let frames = PresentedFrameCount()
        let controller = StreamController { count += 1; return count == 1 ? first : second }
        controller.presentedFrames = { frames.value }
        controller.start(display: iPhone)
        await eventually { controller.phase != .connecting }
        #expect(controller.firstFrameBaseline == 17)
        frames.value = 42
        controller.retry()
        await eventually { second.isConnecting }
        #expect(controller.firstFrameBaseline == 42)
        await controller.leave(quit: false)
    }

    @Test func stagesTellTheirLinesThenTheStreamRuns() async {
        let steps = FakeSteps()
        steps.stages = [.platformInit, .rtspHandshake]
        let controller = StreamController { steps }
        #expect(controller.greeting == L("stream_loader_greeting", "Gaming-PC"))
        controller.start(display: iPhone)
        await eventually { steps.isConnecting && controller.progress > 0.1 }
        #expect(steps.launchedOn == iPhone)
        #expect(controller.phase == .connecting)
        #expect(abs(controller.progress - 0.16) < 0.001)
        #expect(StageLines.options(.rtsp, pcName: "Gaming-PC").contains(controller.line))
        // A second report of the display (a new layout) does not start again
        controller.start(display: iPhone)
        steps.finishConnect()
        await eventually { controller.phase == .streaming }
        #expect(controller.phase == .streaming)
        #expect(controller.progress == 1)
    }

    @Test func aConsolesStepsTellTheWakeThenTheSessionLine() async {
        let steps = FakeSteps()
        steps.consoleStages = [.wake]
        let controller = StreamController { steps }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting && controller.progress > 0.05 }
        #expect(abs(controller.progress - 0.08) < 0.001)
        #expect(StageLines.options(.playStationWake, pcName: "Gaming-PC").contains(controller.line))
        steps.continuation.yield(.consoleStage(.session))
        await eventually { controller.progress > 0.1 }
        #expect(abs(controller.progress - 0.16) < 0.001)
        #expect(StageLines.options(.playStationSession, pcName: "Gaming-PC").contains(controller.line))
        steps.finishConnect()
        await eventually { controller.phase == .streaming }
        #expect(controller.progress == 1)
    }

    @Test func aLaunchFailureShowsAndroidsMessage() async {
        let steps = FakeSteps()
        steps.launchFailure = .resumeForeign(code: 470)
        let controller = StreamController { steps }
        controller.start(display: iPhone)
        await eventually { controller.phase != .connecting }
        #expect(controller.phase == .failed(ResultText(
            title: L("stream_result_start_title"), sentence: L("conn_resume_foreign", Int32(470)), details: nil)))
        #expect(steps.stops == 1)
    }

    @Test func aFailedStageNamesTheStageAndTheCode() async {
        let steps = FakeSteps()
        steps.connectFailure = .stageFailed(.rtspHandshake, errorCode: -408)
        let controller = StreamController { steps }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase != .connecting }
        guard case .failed(let text) = controller.phase else {
            Issue.record("not failed: \(controller.phase)")
            return
        }
        #expect(text.sentence == L("stream_result_timeout"))
        #expect(text.details?.hasPrefix(L("stream_result_failed_stage", StreamStage.rtspHandshake.name, Int32(-408))) == true)
    }

    @Test func theBackgroundClosesTheStreamAndTheReturnConnectsAgain() async {
        final class Made { var steps: [FakeSteps] = [] }
        let made = Made()
        let controller = StreamController {
            let steps = FakeSteps()
            made.steps.append(steps)
            return steps
        }
        controller.start(display: iPhone)
        await eventually { made.steps.last?.isConnecting == true }
        made.steps.last?.finishConnect()
        await eventually { controller.phase == .streaming }
        await controller.enteredBackground()?.value
        // Closed at once, no failure shown, the loader waits for the return
        #expect(made.steps[0].stops == 1)
        #expect(controller.phase == .connecting)
        controller.returnedToForeground()
        await eventually { made.steps.count == 2 && made.steps[1].isConnecting }
        made.steps[1].finishConnect()
        await eventually { controller.phase == .streaming }
        #expect(controller.phase == .streaming)
        #expect(made.steps[1].launchedOn == iPhone)
    }

    /// Control Center, a notification or a look at the app switcher makes the app inactive and active again: the held keys come
    /// up at the PC and the connection stays.
    @Test func aShortInactiveKeepsTheStream() async {
        let steps = FakeSteps()
        let controller = await streaming(steps)
        await controller.focusLost()?.value
        #expect(controller.phase == .streaming && !controller.suspended)
        controller.returnedToForeground()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(controller.phase == .streaming && steps.stops == 0)
        await controller.leave(quit: false)
    }

    @Test func theReturnLaunchesOnlyOnceTheClosedConnectionHasStopped() async {
        final class Made { var steps: [FakeSteps] = [] }
        let made = Made()
        let controller = StreamController {
            let steps = FakeSteps()
            made.steps.append(steps)
            return steps
        }
        controller.start(display: iPhone)
        await eventually { made.steps.last?.isConnecting == true }
        made.steps[0].finishConnect()
        await eventually { controller.phase == .streaming }
        made.steps[0].holdsStop = true

        let closed = controller.enteredBackground()
        controller.returnedToForeground()
        await eventually { made.steps[0].isStopping }
        // The core still stops: the new attempt waits instead of finding it taken
        #expect(made.steps.count == 2)
        #expect(made.steps[1].launchedOn == nil)
        made.steps[0].finishStop()
        await closed?.value
        await eventually { made.steps[1].isConnecting }
        #expect(made.steps[1].launchedOn == iPhone)
    }

    @Test func aLaunchThatFailsAfterTheReturnDoesNotFailTheNewAttempt() async {
        final class Made { var steps: [FakeSteps] = [] }
        let made = Made()
        let controller = StreamController {
            let steps = FakeSteps()
            if made.steps.isEmpty {
                steps.holdsLaunch = true
                steps.launchFailure = .offline
            }
            made.steps.append(steps)
            return steps
        }
        controller.start(display: iPhone)
        await eventually { made.steps[0].isLaunching }
        await controller.enteredBackground()?.value
        controller.returnedToForeground()
        await eventually { made.steps.count == 2 && made.steps[1].isConnecting }

        // The first attempt's launch ends only now, and fails
        made.steps[0].finishLaunch()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(controller.phase == .connecting)
        made.steps[1].finishConnect()
        await eventually { controller.phase == .streaming }
        #expect(controller.phase == .streaming)
    }

    @Test func aConnectionThatCompletesAfterTheBackgroundIsNotShown() async {
        let steps = FakeSteps()
        let controller = StreamController { steps }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }

        // The stop lets the waiting connect return normally
        await controller.enteredBackground()?.value
        try? await Task.sleep(for: .milliseconds(50))

        #expect(controller.phase == .connecting)
        #expect(controller.suspended)
    }

    @Test func tryAgainAfterALostConnectionLaunchesOnceTheOldOneHasStopped() async {
        final class Made { var steps: [FakeSteps] = [] }
        let made = Made()
        let controller = StreamController {
            let steps = FakeSteps()
            made.steps.append(steps)
            return steps
        }
        controller.start(display: iPhone)
        await eventually { made.steps.last?.isConnecting == true }
        made.steps[0].finishConnect()
        await eventually { controller.phase == .streaming }
        made.steps[0].holdsStop = true
        made.steps[0].continuation.yield(.terminated(.noVideoTraffic))
        await eventually { controller.phase != .streaming }

        controller.retry()
        await eventually { made.steps[0].isStopping }
        #expect(made.steps[0].stops == 1)
        #expect(made.steps.count == 2 && made.steps[1].launchedOn == nil)
        made.steps[0].finishStop()
        await eventually { made.steps[1].isConnecting }
        #expect(made.steps[1].launchedOn == iPhone)
    }

    @Test func consoleRefusalShowsTheNamedResultInsteadOfGenericStageFailure() async {
        let steps = FakeSteps()
        steps.connectFailure = .playStationRefused(status: 403, reason: 0x80108b10, detail: "session refused")
        let controller = StreamController { steps }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase != .connecting }
        #expect(controller.phase == .failed(ResultText(
            title: L("ps_error_in_use_title", "Gaming-PC"), sentence: L("ps_error_in_use"),
            details: "session refused\nHTTP 403\nRP-Application-Reason: 0x80108b10")))
    }

    @Test func returningWithoutHavingLeftDoesNothing() async {
        let steps = FakeSteps()
        let controller = StreamController { steps }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        controller.returnedToForeground()
        #expect(steps.stops == 0)
        #expect(controller.phase == .connecting)
    }

    @Test func tryAgainStartsANewAttempt() async {
        final class Made { var steps: [FakeSteps] = [] }
        let made = Made()
        let controller = StreamController {
            let steps = FakeSteps()
            steps.launchFailure = made.steps.isEmpty ? .offline : nil
            made.steps.append(steps)
            return steps
        }
        controller.start(display: iPhone)
        await eventually { controller.phase != .connecting }
        #expect(controller.phase == .failed(StreamText.launchFailure(.offline, pcName: "Gaming-PC", appName: "Desktop")))
        controller.retry()
        #expect(controller.phase == .connecting)
        await eventually { made.steps.count == 2 && made.steps[1].isConnecting }
        made.steps[1].finishConnect()
        await eventually { controller.phase == .streaming }
        #expect(controller.phase == .streaming)
    }

    @Test func aLostConnectionShowsTheResultAndANormalEndGoesBack() async {
        for (termination, ended) in [(StreamTermination.noVideoTraffic, false), (.graceful, true)] {
            let steps = FakeSteps()
            let controller = StreamController { steps }
            controller.start(display: iPhone)
            await eventually { steps.isConnecting }
            steps.finishConnect()
            await eventually { controller.phase == .streaming }
            steps.continuation.yield(.terminated(termination))
            await eventually { controller.phase != .streaming }
            if ended {
                #expect(controller.phase == .ended)
            } else {
                // The stream leaves at once with the plain text; the port test then adds the lost video ports (the fake's test
                // cannot tell whether they are blocked)
                let ports = PortTest.describe(PortTest.ports(termination: termination))
                let enriched = StreamController.Phase.failed(StreamText.termination(termination, ports: ports)!)
                await eventually { controller.phase == enriched }
                #expect(controller.phase == enriched)
            }
        }
    }

    /// The PC's own end and a lost connection give the device's sound back as Disconnect does, once, and the next stream waits for it.
    @Test func aStreamThatEndedByItselfStopsOnceHoweverItIsLeft() async {
        for termination in [StreamTermination.noVideoTraffic, .graceful] {
            let steps = FakeSteps(), stops = StreamStops()
            steps.holdsStop = true
            let controller = await streaming(steps, stops: stops)
            steps.continuation.yield(.terminated(termination))
            await eventually { steps.isStopping }
            #expect(steps.stops == 1 && stops.busy)
            steps.finishStop()
            await eventually { !stops.busy }
            #expect(!stops.busy)
            // Back to library, and the screen's own leaving as it goes
            controller.dismiss()
            await controller.leave(quit: false)
            #expect(controller.phase == .ended && steps.stops == 1)
        }
    }

    @Test func disconnectStopsAndQuitAlsoQuitsTheApp() async {
        for quit in [false, true] {
            let steps = FakeSteps()
            let controller = StreamController { steps }
            controller.start(display: iPhone)
            await eventually { steps.isConnecting }
            steps.finishConnect()
            await eventually { controller.phase == .streaming }
            controller.openMenu()
            #expect(controller.menuOpen)
            await controller.leave(quit: quit)
            #expect(controller.phase == .ended)
            #expect(!controller.menuOpen)
            await eventually { steps.stops == 1 }
            #expect(steps.stops == 1)
            #expect(steps.quits == (quit ? 1 : 0))
        }
    }

    /// DelosStreamActivity.java:1822-1831: the library comes back with an error toast, not the result of a lost stream.
    @Test func aRefusedQuitIsAToastInTheLibrary() async {
        let steps = FakeSteps()
        steps.quitSucceeds = false
        let toasts = Toasts()
        let controller = await streaming(steps)
        toasts.attach(to: controller)
        await controller.leave(quit: true)
        #expect(controller.phase == .ended)
        #expect(toasts.items.map(\.text) == [StreamText.quitFailure(appName: "Desktop")])
        #expect(toasts.items.map(\.kind) == [.error])
    }

    @Test func aSecondLeaveReturnsWithTheFirst() async {
        let steps = FakeSteps()
        steps.holdsStop = true
        let controller = await streaming(steps)
        let first = Task { await controller.leave(quit: true) }
        await eventually { steps.isStopping }
        // What the app does on Command-Q after the screen's own leaving has begun
        var secondReturned = false
        let second = Task {
            await controller.leave(quit: false)
            secondReturned = true
        }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!secondReturned && controller.phase != .ended, "the PC has not quit the app")
        steps.finishStop()
        await first.value
        await second.value
        #expect(secondReturned && controller.phase == .ended)
        #expect(steps.stops == 1 && steps.quits == 1)
    }

    @Test func leavingWhileConnectingIsNoFailure() async {
        let steps = FakeSteps()
        steps.connectFailure = .cancelled
        let controller = StreamController { steps }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        await controller.leave(quit: false)
        #expect(controller.phase == .ended)
    }

    @Test func theMenuTakesTheControllerAndBClosesIt() async {
        let steps = FakeSteps()
        let controller = StreamController { steps }
        let focus = FocusModel()
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase == .streaming }
        controller.loaderEnded()
        // The stream owns every command while the menu is closed
        #expect(StreamScreen.capture(.accept, controller: controller, focus: focus))
        #expect(StreamScreen.capture(.back, controller: controller, focus: focus))
        #expect(controller.phase == .streaming)
        controller.openMenu()
        // The menu's focus gets the directions and A; B closes the menu
        let later = Date.now.addingTimeInterval(1)
        #expect(StreamScreen.capture(.right, controller: controller, focus: focus, at: later) == false)
        #expect(StreamScreen.capture(.back, controller: controller, focus: focus))
        #expect(!controller.menuOpen)
    }

    @Test func aDirectionOrAcceptHeldFromTheGameNeverReachesTheMenuOrWrapsOntoQuit() async {
        let steps = FakeSteps()
        let controller = StreamController { steps }
        let focus = FocusModel()
        var cancelled = 0
        controller.menuOpened = { cancelled += 1 }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase == .streaming }
        controller.loaderEnded()
        controller.openMenu()
        #expect(cancelled == 1)
        // Just opened: the held direction and its repeats, and a press of A, are swallowed
        for repeats in 0..<3 {
            #expect(StreamScreen.capture(.left, controller: controller, focus: focus, repeatCount: repeats))
        }
        #expect(StreamScreen.capture(.accept, controller: controller, focus: focus))
        // Later a new press is the player's, a repeat of a held direction still is not
        let later = Date.now.addingTimeInterval(1)
        #expect(StreamScreen.capture(.left, controller: controller, focus: focus, repeatCount: 0, at: later) == false)
        #expect(StreamScreen.capture(.left, controller: controller, focus: focus, repeatCount: 3, at: later))
    }

    @Test func theSiriRemoteOpensTheStreamMenuWithPlayPauseAndWithoutAControllerWithMenu() async {
        let steps = FakeSteps()
        let controller = StreamController { steps }
        let focus = FocusModel()
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase == .streaming }
        controller.loaderEnded()
        // A controller's Menu button reaches the app as Menu too, but it is Start for the PC: nothing opens
        #expect(StreamScreen.capture(.back, controller: controller, focus: focus, fromRemote: true, hasGamepad: true))
        #expect(!controller.menuOpen)
        // X of a controller is the same command as Play/Pause, but not from the remote: the PC gets it
        #expect(StreamScreen.capture(.options, controller: controller, focus: focus, fromRemote: false, hasGamepad: true))
        #expect(!controller.menuOpen)
        // Play/Pause opens the menu and closes it again; so does Menu while it is open
        #expect(StreamScreen.capture(.options, controller: controller, focus: focus, fromRemote: true, hasGamepad: true))
        #expect(controller.menuOpen)
        #expect(StreamScreen.capture(.options, controller: controller, focus: focus, fromRemote: true, hasGamepad: true))
        #expect(!controller.menuOpen)
        // Without a controller the remote's Menu opens it, and closes it
        #expect(StreamScreen.capture(.back, controller: controller, focus: focus, fromRemote: true, hasGamepad: false))
        #expect(controller.menuOpen)
        #expect(StreamScreen.capture(.back, controller: controller, focus: focus, fromRemote: true, hasGamepad: false))
        #expect(!controller.menuOpen)
    }

    @Test func touchesAreIgnoredOutsideTheRunningStream() {
        let controller = StreamController { FakeSteps() }
        // No crash and no effect while connecting
        let area = StreamController.TouchArea(width: 1000, height: 600)
        controller.touch(1, .began, at: CGPoint(x: 500, y: 550), area: area, time: 0)
        controller.touch(1, .moved, at: CGPoint(x: 500, y: 100), area: area, time: 0.05)
        controller.touch(1, .ended, at: .zero, area: area, time: 0.1)
        #expect(!controller.menuOpen)
        #expect(controller.phase == .connecting)
    }
}

@MainActor
@Suite struct StreamTextTests {
    @Test(arguments: [(UInt64(0x80108b10), "ps_error_in_use"),
                      (0x80108b15, "ps_error_crashed"), (0x80108b11, "ps_error_rp_version")])
    func consoleRefusalsKeepTheirMeaning(reason: UInt64, key: String) throws {
        let refusal = PSSession.Failure.controlRefused(status: 403, reason: reason, detail: "session refused")
        let error = PlayStationLiveStream.connectionFailure(refusal)
        #expect(error == .playStationRefused(status: 403, reason: reason, detail: "session refused"))
        let text = try #require(StreamText.startFailure(error, pcName: "PS5"))
        #expect(text.sentence == L(key))
        #expect(text.title == (reason == 0x80108b10 ? L("ps_error_in_use_title", "PS5") : L("stream_result_start_title")))
        #expect(text.details?.contains("HTTP 403") == true)
        #expect(text.details?.contains("0x" + String(reason, radix: 16)) == true)
    }

    @Test(arguments: [(403, UInt64?.none), (403, UInt64?(0x80108bff)), (500, UInt64?(0x80108b10))])
    func unknownConsoleFailuresStayGeneric(status: Int, reason: UInt64?) {
        let text = StreamText.startFailure(.playStationRefused(status: status, reason: reason, detail: "refused"))
        #expect(text?.title == L("stream_result_start_title"))
        #expect(text?.sentence == L("stream_result_connecting"))
        #expect(PlayStationLiveStream.connectionFailure(PSSession.Failure.noSession("timeout"))
                == .stageFailed(.controlStreamStart, errorCode: -1))
        #expect(PlayStationLiveStream.connectionFailure(CancellationError()) == .cancelled)
    }

    @Test func failuresUseAndroidsTexts() {
        let denied = StreamText.stageFailure(stage: "RTSP handshake", errorCode: 403)
        #expect(denied.title == L("stream_result_start_title"))
        #expect(denied.sentence == L("stream_result_denied"))
        #expect(denied.details == L("stream_result_failed_stage", "RTSP handshake", Int32(403)) + "\n\n" + L("stream_result_denied_details"))
        #expect(StreamText.stageFailure(stage: "x", errorCode: 61).sentence == L("stream_result_connecting"))
        #expect(StreamText.startFailure(.cancelled) == nil)
        #expect(StreamText.termination(.graceful) == nil)
        #expect(StreamText.termination(.protectedContent)?.title == L("stream_result_closed_title"))
        #expect(StreamText.termination(.noVideoFrame)?.sentence == L("stream_result_slow"))
    }

    /// Vibepollo, Apollo and Sunshine answer 401 when this device's certificate matches no enabled pairing (DELOS-android#184).
    @Test func aLaunchTheHostRefusesForThePairingSaysToCheckThePairing() {
        let refused = HostError.hostStatus(code: 401, message: "The client is not authorized. Certificate verification failed.")
        #expect(LiveStream.launchFailure(refused) == .unauthorized)
        #expect(LiveStream.launchFailure(HostError.httpStatus(401)) == .unauthorized)
        #expect(LiveStream.resumeFailure(refused) == .unauthorized)
        #expect(LiveStream.launchFailure(HostError.hostStatus(code: 403, message: nil)) == .denied)
        #expect(LiveStream.launchFailure(HostError.hostStatus(code: 500, message: "Busy")) == .launchFailed(detail: "Busy (500)"))
        let text = StreamText.launchFailure(.unauthorized, pcName: "Gaming-PC", appName: "Desktop")
        #expect(text.title == L("stream_result_start_title"))
        #expect(text.sentence == L("stream_result_unauthorized"))
        #expect(text.details == L("stream_result_failed_stage", "Desktop", Int32(401)) + "\n\n" + L("stream_result_unauthorized_details"))
    }

    @Test func largeErrorCodesAreHexadecimalLikeAndroid() {
        #expect(StreamText.errorCode(-1) == "-1")
        #expect(StreamText.errorCode(1000) == "1000")
        #expect(StreamText.errorCode(Int32(bitPattern: 0x800E_0001)) == "800e0001")
        #expect(StreamText.errorCode(4096) == "1000")
    }

    @Test func theHostsLaunchAnswersMapLikeNvConnection() {
        #expect(LiveStream.resumeFailure(HostError.hostStatus(code: 470, message: nil)) == .resumeForeign(code: 470))
        #expect(LiveStream.resumeFailure(HostError.hostStatus(code: 525, message: nil)) == .appMinimized)
        #expect(LiveStream.resumeFailure(HostError.refused) == .resumeFailed(detail: String(describing: HostError.refused)))
        #expect(LiveStream.detail(HostError.hostStatus(code: 500, message: "Busy")) == "Busy (500)")
    }

    @Test func everyStageHasLinesInEveryGroup() {
        for stage in StreamStage.allCases {
            let options = StageLines.options(StageLines.group(stage), pcName: "PC")
            #expect(options.count == 3)
            #expect(Set(options).count == 3)
        }
    }
}

@MainActor
extension StreamControllerTests {
    @Test func aLeavingFromTheMenuKeepsTheExitSceneForItsHoldThenEnds() async {
        let steps = FakeSteps()
        let controller = StreamController { steps }
        controller.leavingHold = .milliseconds(300)
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase == .streaming }
        let began = ContinuousClock.now
        let leaving = Task { await controller.leave(quit: true, scene: true) }
        await eventually { if case .leaving = controller.phase { true } else { false } }
        #expect(controller.leavingScene && controller.leavingQuit)
        try? await Task.sleep(for: .milliseconds(100))
        if case .leaving = controller.phase {} else { Issue.record("the scene ended before its hold") }
        await leaving.value
        #expect(controller.phase == .ended)
        #expect(ContinuousClock.now - began >= .milliseconds(290))
        #expect(steps.quits == 1)
    }

    /// DELOS-apple#112: the stop goes on behind the library (DelosStreamActivity.java:1741-1770), however long it takes.
    @Test func disconnectBringsTheLibraryBackWhileTheStopStillRuns() async {
        let steps = FakeSteps()
        steps.holdsStop = true
        let stops = StreamStops()
        let controller = await streaming(steps, stops: stops)
        controller.leavingHold = .milliseconds(100)
        await controller.leave(quit: false, scene: true)
        #expect(controller.phase == .ended)
        #expect(controller.leavingOver == .distantPast, "the scene has nothing to wait for")
        #expect(steps.isStopping && stops.busy)
        steps.finishStop()
        await eventually { !stops.busy }
        #expect(!stops.busy)
    }

    /// Shell.kt:554-570: the portal and its text stay until the PC has quit the game.
    @Test func quitKeepsItsSceneUntilThePCHasAnswered() async {
        let steps = FakeSteps()
        steps.holdsQuit = true
        let controller = await streaming(steps)
        controller.leavingHold = .milliseconds(20)
        controller.leavingFade = .milliseconds(100)
        let leaving = Task { await controller.leave(quit: true, scene: true) }
        await eventually { steps.isQuitting }
        try? await Task.sleep(for: .milliseconds(80))
        guard case .leaving = controller.phase else { Issue.record("left before the PC answered"); return }
        #expect(controller.leavingOver == nil)
        let answered = ContinuousClock.now
        steps.finishQuit()
        await leaving.value
        #expect(controller.phase == .ended)
        #expect(controller.leavingOver != nil)
        #expect(ContinuousClock.now - answered >= .milliseconds(95), "the scene still fades")
    }

    /// Shell.kt:566: after 25 s the library comes back anyway; the PC's late answer is a toast there, with the stream's screen
    /// long gone.
    @Test func aQuitWithoutAnAnswerEndsAnywayAndItsResultComesLater() async {
        let steps = FakeSteps()
        steps.holdsQuit = true
        let toasts = Toasts()
        let stops = StreamStops()
        var controller: StreamController? = await streaming(steps, stops: stops)
        #expect(controller?.quitWait == .seconds(25))
        controller?.quitWait = .milliseconds(80)
        toasts.attach(to: controller!)
        await controller?.leave(quit: true, scene: true)
        #expect(controller?.phase == .ended)
        #expect(stops.busy && toasts.items.isEmpty)
        controller = nil
        steps.finishQuit()
        await eventually { !stops.busy }
        #expect(toasts.items.map(\.text) == [StreamText.quitSuccess(appName: "Desktop")])
        #expect(toasts.items.map(\.kind) == [.success])
    }

    @Test func aLeavingWithoutTheSceneEndsAtOnce() async {
        let steps = FakeSteps()
        let controller = StreamController { steps }
        controller.leavingHold = .seconds(30)
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase == .streaming }
        await controller.leave(quit: false)
        #expect(controller.phase == .ended)
        #expect(!controller.leavingScene && !controller.leavingQuit)
    }

    @Test func theNameOfTheGameAndThePCAreTheLaunchScenesWords() {
        let controller = StreamController { FakeSteps() }
        #expect(controller.appName == "Desktop" && controller.pcName == "Gaming-PC")
    }
}

@Suite struct LaunchChoiceTests {
    @Test func aLaunchNeverQuitsAnotherRunningApp() {
        #expect(LaunchChoice.of(app: 7, running: 0) == .launch)
        #expect(LaunchChoice.of(app: 7, running: 7) == .resume)
        #expect(LaunchChoice.of(app: 7, running: 9) == .otherAppRunning)
        #expect(StreamText.launchFailure(.otherAppRunning, pcName: "PC", appName: "A").sentence
            == L("scut_other_game_running"))
    }
}

/// Cancelling the loader (issue #5, Android #92): B, Escape and the Cancel pill end this client's attempt in every phase; the game
/// is never quit on the PC and the library comes back.
@MainActor
@Suite struct LoaderCancelTests {
    @Test func theStateMachineCancelsOnceWhileTheSceneIsUp() {
        var loader = LoaderCancel()
        #expect(loader.phase == .connecting && loader.cancellable)
        loader.connected()
        #expect(loader.phase == .opening && loader.cancellable)
        let first = loader.request()
        #expect(first)
        #expect(loader.phase == .cancelled && !loader.cancellable)
        let second = loader.request()
        #expect(!second, "one cancel for one attempt")
        loader.ended()
        #expect(loader.phase == .cancelled, "a cancelled loader stays cancelled")
        loader.connected()
        #expect(loader.phase == .cancelled)
    }

    @Test func aFinishedSceneCannotBeCancelled() {
        var loader = LoaderCancel()
        loader.connected()
        loader.ended()
        #expect(loader.phase == .gone && !loader.cancellable)
        let late = loader.request()
        #expect(!late)
        var early = LoaderCancel()
        early.ended()
        let earlyRequest = early.request()
        #expect(early.phase == .gone && !earlyRequest)
    }

    @Test func aCancelOnlyStopsTheConnectionAndGoesBack() {
        let plan = LoaderCancel.plan
        #expect(plan.stopConnection && plan.returnToLibrary)
        #expect(!plan.quitGame && !plan.showResult)
    }

    @Test func cancelWhileLaunchingStopsTheAttemptAndNeverQuitsTheGame() async {
        let steps = FakeSteps()
        steps.holdsLaunch = true
        let controller = StreamController { steps }
        controller.start(display: iPhone)
        await eventually { steps.isLaunching }
        #expect(controller.loaderCancellable)
        await controller.cancelLoader()
        #expect(controller.phase == .ended)
        #expect(steps.stops == 1)
        #expect(steps.quits == 0)
        #expect(controller.loader.phase == .cancelled)
        steps.finishLaunch()
    }

    @Test func cancelWhileConnectingEndsWithoutAResultOverlay() async {
        let steps = FakeSteps()
        let controller = StreamController { steps }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        await controller.cancelLoader()
        #expect(controller.phase == .ended)
        #expect(steps.quits == 0)
        // Asking again changes nothing
        await controller.cancelLoader()
        #expect(steps.stops == 1)
    }

    @Test func bAndEscapeCancelWhileConnecting() async {
        let steps = FakeSteps()
        let controller = StreamController { steps }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        #expect(StreamScreen.capture(.accept, controller: controller, focus: FocusModel()))
        #expect(controller.phase == .connecting)
        #expect(StreamScreen.capture(.back, controller: controller, focus: FocusModel()))
        await eventually { controller.phase == .ended }
        #expect(controller.phase == .ended)
        #expect(steps.quits == 0)
    }

    @Test func whileTheSceneOpensOverTheStreamBCancelsAndNothingElseGetsThrough() async {
        let steps = FakeSteps()
        let controller = StreamController { steps }
        let focus = FocusModel()
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase == .streaming }
        #expect(controller.loader.phase == .opening && controller.loaderCancellable)
        // The other buttons are the loader's too: no menu opens from the remote, nothing moves
        #expect(StreamScreen.capture(.options, controller: controller, focus: focus, fromRemote: true, hasGamepad: false))
        #expect(!controller.menuOpen)
        // A touch is not the PC's trackpad and not the menu's swipe
        let area = StreamController.TouchArea(width: 2796, height: 1290, scale: 3)
        controller.touch(1, .began, at: CGPoint(x: 1400, y: 1150), area: area, time: 0)
        controller.touch(1, .moved, at: CGPoint(x: 1400, y: 600), area: area, time: 0.1)
        #expect(!controller.menuOpen)
        #expect(StreamScreen.capture(.back, controller: controller, focus: focus))
        await eventually { controller.phase == .ended }
        #expect(controller.phase == .ended)
        #expect(steps.quits == 0)
    }

    @Test func onceTheSceneIsOverBIsTheMenusAndNoLongerCancels() async {
        let steps = FakeSteps()
        let controller = StreamController { steps }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase == .streaming }
        controller.loaderEnded()
        #expect(!controller.loaderCancellable)
        await controller.cancelLoader()
        #expect(controller.phase == .streaming)
        #expect(steps.stops == 0)
    }

    /// A running stream on an iPhone 18 Pro Max in landscape (pixels).
    private static let phone = StreamController.TouchArea(width: 2868, height: 1320, scale: 3)
    /// iPhone Duo's outer display, its inner one, and the inner one held upright.
    private static let duo = [(2034.0, 1398.0), (2853, 2007), (2007, 2853)].map { StreamController.TouchArea(width: $0.0, height: $0.1, scale: 3) }

    private func runningStream(swipe: Bool = true) async -> StreamController {
        let steps = FakeSteps()
        let controller = StreamController(menuSwipe: swipe) { steps }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase == .streaming }
        controller.loaderEnded()
        return controller
    }

    /// "Swipe up from the bottom edge": a finger that starts in the last points of the screen opens the menu on every display.
    /// iPhone Duo's outer display kept 34 points there for the home indicator, and such a swipe did nothing (player, 2026-12-21).
    @Test func aSwipeUpFromTheVeryEdgeOpensTheMenuOnEveryDisplay() async {
        for area in Self.duo + [Self.phone, StreamController.TouchArea(width: 2752, height: 2064, scale: 2)] {
            for points in [1.0, 10, 20, 33] {
                let controller = await runningStream()
                let x = area.width / 2, y = area.height - points * area.scale
                controller.touch(1, .began, at: CGPoint(x: x, y: y), area: area, time: 0)
                controller.touch(1, .moved, at: CGPoint(x: x, y: y - area.height * 0.13), area: area, time: 0.1)
                #expect(controller.menuOpen, "\(points) points above the edge of \(area)")
            }
        }
    }

    @Test func aSwipeUpFromTheBandAboveTheBottomEdgeOpensTheMenu() async {
        let controller = await runningStream()
        let area = Self.phone
        controller.touch(1, .began, at: CGPoint(x: 1400, y: 1200), area: area, time: 0)
        // 12 % of the height up (158.4 px) opens it, not before
        controller.touch(1, .moved, at: CGPoint(x: 1400, y: 1042), area: area, time: 0.05)
        #expect(!controller.menuOpen)
        controller.touch(1, .moved, at: CGPoint(x: 1420, y: 1040), area: area, time: 0.1)
        #expect(controller.menuOpen)
        controller.touch(1, .ended, at: CGPoint(x: 1420, y: 1040), area: area, time: 0.2)
        #expect(controller.menuOpen)
    }

    @Test func theLeftEdgeAStartAboveTheBandAndASidewaysDragDoNotOpenIt() async {
        let controller = await runningStream()
        let area = Self.phone
        // The old left-edge swipe
        controller.touch(1, .began, at: CGPoint(x: 10, y: 600), area: area, time: 0)
        controller.touch(1, .moved, at: CGPoint(x: 900, y: 600), area: area, time: 0.1)
        controller.touch(1, .ended, at: CGPoint(x: 900, y: 600), area: area, time: 0.2)
        // A start above the band (it begins at 82 % of the height, 1082.4 px)
        controller.touch(2, .began, at: CGPoint(x: 1400, y: 1080), area: area, time: 1)
        controller.touch(2, .moved, at: CGPoint(x: 1400, y: 500), area: area, time: 1.1)
        controller.touch(2, .ended, at: CGPoint(x: 1400, y: 500), area: area, time: 1.2)
        // More sideways than up
        controller.touch(3, .began, at: CGPoint(x: 1000, y: 1200), area: area, time: 2)
        controller.touch(3, .moved, at: CGPoint(x: 1400, y: 900), area: area, time: 2.1)
        controller.touch(3, .ended, at: CGPoint(x: 1400, y: 900), area: area, time: 2.2)
        #expect(!controller.menuOpen)
    }

    @Test func theProfileCanTurnTheSwipeOff() async {
        let controller = await runningStream(swipe: false)
        controller.touch(1, .began, at: CGPoint(x: 1400, y: 1200), area: Self.phone, time: 0)
        controller.touch(1, .moved, at: CGPoint(x: 1400, y: 700), area: Self.phone, time: 0.1)
        #expect(!controller.menuOpen)
    }

    /// The system defers its own swipe at the bottom edge only while the home indicator does not hide itself: in a stream
    /// played by touch it must stay, or the swipe that should open the menu goes to the Home Screen.
    @Test func theHomeIndicatorStaysOnlyInAStreamPlayedByTouch() {
        #expect(!StreamEdgeGestures.hidesHomeIndicator(streaming: true, kind: .touch))
        for kind in InputKind.allCases {
            #expect(StreamEdgeGestures.hidesHomeIndicator(streaming: false, kind: kind))
            if kind != .touch { #expect(StreamEdgeGestures.hidesHomeIndicator(streaming: true, kind: kind)) }
        }
    }

    @Test func aNewAttemptHasAFreshLoader() async {
        let steps = FakeSteps()
        steps.connectFailure = .stageFailed(.rtspHandshake, errorCode: -408)
        var made = [FakeSteps]()
        let controller = StreamController {
            let next = made.isEmpty ? steps : FakeSteps()
            made.append(next)
            return next
        }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase != .connecting }
        controller.retry()
        #expect(controller.loader.phase == .connecting && controller.loaderCancellable)
    }
}

/// A tap outside the stream menu: the popover closes first, then the menu; the stream is never left and no click reaches the game.
@MainActor
@Suite struct StreamMenuOutsideTapTests {
    @Test func theNavigationClosesThePopoverBeforeTheMenu() {
        #expect(StreamMenuNavigation.afterOutsideTap(.main) == .closeMenu)
        #expect(StreamMenuNavigation.afterOutsideTap(.more) == .dismissPopover(PageExit(page: .main, focusTile: .more, focusRow: nil)))
        #expect(StreamMenuNavigation.afterOutsideTap(.keys) == .dismissPopover(PageExit(page: .main, focusTile: .more, focusRow: nil)))
    }

    @Test func twoTapsOutsideCloseThePopoverThenTheMenuAndTheStreamKeepsRunning() async {
        let steps = FakeSteps()
        let controller = StreamController { steps }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase == .streaming }
        controller.loaderEnded()
        controller.tapOutside()
        #expect(!controller.menuOpen, "no menu: nothing to close")
        controller.openMenu()
        controller.openMenuPage(.more)
        #expect(controller.menu.isOpen)
        controller.tapOutside()
        #expect(controller.menuOpen && !controller.menu.isOpen, "the popover closes first")
        controller.tapOutside()
        #expect(!controller.menuOpen)
        #expect(controller.phase == .streaming)
        #expect(steps.stops == 0 && steps.quits == 0)
    }
}

/// The connected time of a stream goes to the playtime store (`PlaytimeTracker` of DELOS for Android).
@MainActor
@Suite struct StreamPlaytimeTests {
    /// A clock the test moves and the slices the tracker wrote.
    @MainActor private final class Ledger {
        var now = 1000.0
        var slices: [Double] = []
        var total: Double { slices.reduce(0, +) }
        lazy var tracker = PlaytimeTracker(clock: { [unowned self] in now }, sink: { [unowned self] in slices.append($0) })
    }

    private func streaming(_ ledger: Ledger, steps: FakeSteps = FakeSteps(), interval: Duration = .seconds(30)) async -> StreamController {
        let controller = StreamController(playtime: ledger.tracker, playtimeFlushInterval: interval) { steps }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase == .streaming }
        return controller
    }

    @Test func aNormalEndWritesTheConnectedTimeOnce() async {
        let ledger = Ledger()
        let controller = await streaming(ledger)
        ledger.now += 125
        await controller.leave(quit: false)
        #expect(ledger.total == 125)
        // Leaving again, dismissing and the screen closing add nothing
        ledger.now += 50
        await controller.leave(quit: false)
        controller.dismiss()
        #expect(ledger.slices == [125])
    }

    @Test func nothingIsRecordedBeforeTheFirstConnectedMoment() async {
        let ledger = Ledger()
        let steps = FakeSteps()
        steps.holdsLaunch = true
        let controller = StreamController(playtime: ledger.tracker) { steps }
        controller.start(display: iPhone)
        await eventually { steps.isLaunching }
        ledger.now += 40
        await controller.leave(quit: false)
        steps.finishLaunch()
        ledger.now += 40
        #expect(ledger.slices.isEmpty)
        #expect(!ledger.tracker.running)
    }

    @Test func aCancelWhileConnectingRecordsNothing() async {
        let ledger = Ledger()
        let steps = FakeSteps()
        let controller = StreamController(playtime: ledger.tracker) { steps }
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        ledger.now += 20
        await controller.leave(quit: false)
        #expect(ledger.slices.isEmpty)
    }

    @Test func aFailedLaunchRecordsNothing() async {
        let ledger = Ledger()
        let steps = FakeSteps()
        steps.launchFailure = .denied
        let controller = StreamController(playtime: ledger.tracker) { steps }
        controller.start(display: iPhone)
        await eventually { controller.phase != .connecting }
        ledger.now += 20
        #expect(ledger.slices.isEmpty && !ledger.tracker.running)
    }

    @Test func theTimeIsFlushedWhileStreamingAndTheRestAtTheEnd() async {
        let ledger = Ledger()
        let controller = await streaming(ledger, interval: .milliseconds(5))
        ledger.now += 30
        await eventually { ledger.total == 30 }
        #expect(ledger.total == 30, "written while the stream still runs")
        ledger.now += 7
        await controller.leave(quit: false)
        #expect(ledger.total == 37)
        let written = ledger.slices.count
        try? await Task.sleep(for: .milliseconds(30))
        #expect(ledger.slices.count == written, "no flush after the end")
    }

    @Test func theBackgroundEndsTheTimeAndTheReturnCountsAgainFromTheNewConnection() async {
        let ledger = Ledger()
        final class Made { var steps: [FakeSteps] = [] }
        let made = Made()
        let controller = StreamController(playtime: ledger.tracker) {
            let steps = FakeSteps()
            made.steps.append(steps)
            return steps
        }
        controller.start(display: iPhone)
        await eventually { made.steps[0].isConnecting }
        made.steps[0].finishConnect()
        await eventually { controller.phase == .streaming }
        ledger.now += 60
        await controller.enteredBackground()?.value
        #expect(ledger.slices == [60])
        // Away from the app: no time
        ledger.now += 600
        controller.returnedToForeground()
        await eventually { made.steps.count == 2 && made.steps[1].isConnecting }
        ledger.now += 15
        #expect(ledger.slices == [60], "reconnecting is not counted")
        made.steps[1].finishConnect()
        await eventually { controller.phase == .streaming }
        ledger.now += 30
        await controller.leave(quit: false)
        #expect(ledger.slices == [60, 30])
    }

    @Test func aDroppedConnectionWritesTheTimeUpToIt() async {
        let ledger = Ledger()
        let steps = FakeSteps()
        let controller = await streaming(ledger, steps: steps)
        ledger.now += 90
        steps.continuation.yield(.terminated(.unexpectedEarlyTermination))
        await eventually { controller.phase != .streaming }
        #expect(ledger.slices == [90])
        ledger.now += 500
        await controller.leave(quit: false)
        #expect(ledger.slices == [90])
    }

    @Test func tryAgainCountsOnlyTheNewConnection() async {
        let ledger = Ledger()
        final class Made { var steps: [FakeSteps] = [] }
        let made = Made()
        let controller = StreamController(playtime: ledger.tracker) {
            let steps = FakeSteps()
            made.steps.append(steps)
            return steps
        }
        controller.start(display: iPhone)
        await eventually { made.steps[0].isConnecting }
        made.steps[0].finishConnect()
        await eventually { controller.phase == .streaming }
        ledger.now += 10
        made.steps[0].continuation.yield(.terminated(.unexpectedEarlyTermination))
        await eventually { controller.phase != .streaming }
        ledger.now += 100
        controller.retry()
        await eventually { made.steps.count == 2 && made.steps[1].isConnecting }
        made.steps[1].finishConnect()
        await eventually { controller.phase == .streaming }
        ledger.now += 5
        await controller.leave(quit: false)
        #expect(ledger.slices == [10, 5])
    }
}

/// When the stream screen wants the pointer locked (``PointerLock``, issue #17): only over the running stream.
@MainActor
@Suite struct StreamPointerCaptureTests {
    @Test func onlyTheRunningStreamWithNothingOverItTakesThePointer() {
        #expect(StreamContent.capturesPointer(phase: .streaming, menuOpen: false, loaderUp: false))
        #expect(!StreamContent.capturesPointer(phase: .streaming, menuOpen: true, loaderUp: false), "the stream menu")
        #expect(!StreamContent.capturesPointer(phase: .streaming, menuOpen: false, loaderUp: true), "the loader opening over the picture")
        #expect(!StreamContent.capturesPointer(phase: .connecting, menuOpen: false, loaderUp: true), "connecting, or back from the background")
        let result = ResultText(title: "t", sentence: "s", details: nil)
        for phase: StreamController.Phase in [.failed(result), .leaving("Disconnecting"), .ended] {
            #expect(!StreamContent.capturesPointer(phase: phase, menuOpen: false, loaderUp: false))
        }
    }
}

/// The admission of a new stream (StreamStopsTest.kt of DELOS for Android) and the first-frame deadline.
@MainActor
@Suite struct StreamLifecycleParityTests {
    @Test func aNewStreamWaitsUntilTheOldStreamsStopAndQuitAreOver() async {
        let stops = StreamStops()
        let old = FakeSteps()
        let oldStream = StreamController(stops: stops) { old }
        oldStream.start(display: iPhone)
        await eventually { old.isConnecting }
        old.finishConnect()
        await eventually { oldStream.phase == .streaming }
        old.holdsStop = true
        let leaving = Task { await oldStream.leave(quit: true) }
        await eventually { old.isStopping }

        let new = FakeSteps()
        let newStream = StreamController(stops: stops) { new }
        newStream.start(display: iPhone)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(new.launchedOn == nil, "launched while the old stream still stops")
        old.finishStop()
        await leaving.value
        #expect(old.quits == 1)
        await eventually { new.isConnecting }
        #expect(new.launchedOn == iPhone)
        #expect(!stops.busy)
        await newStream.leave(quit: false)
    }

    /// The player is told what the loader waits for, and can still cancel it.
    @Test func aNewStreamSaysThatItWaitsForTheOldOne() async {
        let stops = StreamStops()
        let running = stops.begin()
        let controller = StreamController(stops: stops) { FakeSteps() }
        controller.previousStreamToldAfter = .milliseconds(20)
        controller.previousStreamPatience = .seconds(600)
        controller.start(display: iPhone)
        #expect(controller.line != L("stream_loader_lines_previous_stream"))
        await eventually { controller.line == L("stream_loader_lines_previous_stream") }
        #expect(controller.line == L("stream_loader_lines_previous_stream"))
        #expect(controller.phase == .connecting && controller.loaderCancellable)
        await controller.leave(quit: false)
        running.end()
    }

    /// A stop that never returns (DELOS-apple#112): the player reads that the stream did not start; Try again works as soon as
    /// the old stream has stopped after all.
    @Test func aNewStreamDoesNotWaitForEver() async {
        let stops = StreamStops()
        let running = stops.begin()
        let steps = FakeSteps()
        let controller = StreamController(stops: stops) { steps }
        #expect(controller.previousStreamPatience == .seconds(30))
        controller.previousStreamPatience = .milliseconds(20)
        controller.start(display: iPhone)
        await eventually { controller.phase != .connecting }
        #expect(controller.phase == .failed(StreamText.previousStream()))
        #expect(steps.launchedOn == nil)
        running.end()
        controller.retry()
        await eventually { steps.isConnecting }
        #expect(steps.launchedOn == iPhone)
        await controller.leave(quit: false)
    }

    /// A stop that is over sooner is not worth a word.
    @Test func aShortWaitForTheOldStreamIsNotTold() async {
        let stops = StreamStops()
        let running = stops.begin()
        let steps = FakeSteps()
        let controller = StreamController(stops: stops) { steps }
        controller.start(display: iPhone)
        let line = controller.line
        try? await Task.sleep(for: .milliseconds(150))
        running.end()
        await eventually { steps.isConnecting }
        #expect(steps.isConnecting && controller.line == line)
        await controller.leave(quit: false)
    }

    @Test func aStreamLeftWhileItWaitsNeverContactsThePC() async {
        let stops = StreamStops()
        let running = stops.begin()
        let steps = FakeSteps()
        let controller = StreamController(stops: stops) { steps }
        controller.start(display: iPhone)
        try? await Task.sleep(for: .milliseconds(150))
        await controller.leave(quit: false)
        running.end()
        try? await Task.sleep(for: .milliseconds(250))
        #expect(steps.launchedOn == nil)
        #expect(controller.phase == .ended)
    }

    /// iPhone and iPad: a look at the Notification Center over the whole screen keeps the stream and gives the time back.
    @Test func aShortAbsenceKeepsTheStream() async {
        let steps = FakeSteps(), grace = AbsenceGrace(.seconds(30))
        let controller = await streaming(steps)
        controller.backgroundGrace = grace
        controller.shortAbsence = .milliseconds(200)
        let wait = controller.enteredBackground()
        #expect(grace.running && controller.phase == .streaming)
        controller.returnedToForeground()
        await wait?.value
        try? await Task.sleep(for: .milliseconds(250))
        #expect(!grace.running && controller.phase == .streaming && !controller.suspended && steps.stops == 0)
        await controller.leave(quit: false)
    }

    /// An XBOX stream waits as a PC's does and is never parked; after the wait it ends, as Disconnect does.
    @Test func anXboxStreamWaitsForAShortAbsenceToo() async {
        for returns in [true, false] {
            let steps = FakeSteps(), grace = AbsenceGrace(.seconds(30))
            let controller = await streaming(steps)
            controller.menuVariant = .xbox
            controller.backgroundGrace = grace
            controller.shortAbsence = .milliseconds(returns ? 300 : 20)
            let wait = controller.enteredBackground()
            #expect(grace.running && controller.phase == .streaming)
            if returns { controller.returnedToForeground() }
            await wait?.value
            #expect(!grace.running && !controller.consoleParked)
            #expect(controller.phase == (returns ? .streaming : .ended) && steps.stops == (returns ? 0 : 1))
            if returns { await controller.leave(quit: false) }
        }
    }

    @Test func aPausingWiFiIsToldToThePlayer() async {
        let controller = await streaming(FakeSteps())
        var told: [String] = []
        controller.toast = { text, _, _ in told.append(text) }
        await controller.networkPauses { false }
        #expect(told.isEmpty)
        await controller.networkPauses { true }
        #expect(told.count == 1)
        controller.warningsDisabled = true
        await controller.networkPauses { true }
        #expect(told.count == 1)
        await controller.leave(quit: false)
    }

    @Test func aLongAbsenceClosesTheStream() async {
        let steps = FakeSteps(), grace = AbsenceGrace(.seconds(30))
        let controller = await streaming(steps)
        controller.backgroundGrace = grace
        controller.shortAbsence = .milliseconds(20)
        await controller.enteredBackground()?.value
        #expect(!grace.running && controller.suspended && steps.stops == 1)
    }

    /// The system takes its time back early, or grants too little: the stream is closed at once, never left to break.
    @Test func withoutTheSystemsTimeAnAbsenceClosesTheStreamAtOnce() async {
        let early = FakeSteps(), grace = AbsenceGrace(.seconds(30))
        let first = await streaming(early)
        first.backgroundGrace = grace
        first.shortAbsence = .seconds(5)
        _ = first.enteredBackground()
        grace.expired?()
        #expect(!grace.running && first.suspended)
        for granted in [Duration.seconds(3), nil] {
            let steps = FakeSteps(), grace = AbsenceGrace(granted)
            let controller = await streaming(steps)
            controller.backgroundGrace = grace
            controller.shortAbsence = .seconds(5)
            _ = controller.enteredBackground()
            #expect(!grace.running && controller.suspended)
        }
    }

    /// Most streams are closed as the app goes to the background, where the system would suspend it in the middle of the stop.
    @Test func aRunningStopHoldsTheSystemsBackgroundTime() {
        @MainActor final class Grace: BackgroundGrace {
            var running = 0
            var expired: (@MainActor () -> Void)?
            func begin(expired: @escaping @MainActor () -> Void) -> Duration? {
                running += 1
                self.expired = expired
                return .seconds(30)
            }
            func end() { running = 0 }
        }
        let grace = Grace()
        let stops = StreamStops(grace: grace)
        let first = stops.begin()
        let second = stops.begin()
        #expect(grace.running == 1)
        first.end()
        #expect(grace.running == 1, "a stop still runs")
        second.end()
        #expect(grace.running == 0)
        // A stop that hangs: the time is given back when the system asks for it, or it ends the app
        let hanging = stops.begin()
        grace.expired?()
        #expect(grace.running == 0 && stops.busy)
        hanging.end()
    }

    @Test func endingAStopTwiceDoesNotReleaseAnotherOne() async {
        let stops = StreamStops()
        let first = stops.begin()
        let second = stops.begin()
        first.end()
        first.end()
        #expect(stops.busy, "the second stop still runs")
        second.end()
        #expect(!stops.busy)
        #expect(await stops.awaitIdle(atMost: .zero) { false } == .idle)
    }

    @Test func aConnectionWithoutAnyShownFrameFailsToStartAndStops() async {
        let steps = FakeSteps()
        let controller = StreamController { steps }
        controller.presentedFrames = { 0 }
        controller.noFrameDeadline = .milliseconds(50)
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase != .connecting && controller.phase != .streaming }
        #expect(controller.phase == .failed(StreamText.noVideoFrame()))
        #expect(StreamText.noVideoFrame().sentence == L("stream_result_decoder"))
        await eventually { steps.stops == 1 }
        #expect(steps.stops == 1)
    }

    /// A covered window on the Mac shows no picture of a stream that runs well: judged once it is in sight.
    @Test func aCoveredWindowIsNotJudged() async {
        let steps = FakeSteps(), controller = StreamController { steps }
        var inSight = false
        controller.presentedFrames = { 0 }
        controller.videoInSight = { inSight }
        controller.noFrameDeadline = .milliseconds(50)
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        steps.finishConnect()
        await eventually { controller.phase == .streaming }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(controller.phase == .streaming)
        inSight = true
        await eventually { controller.phase != .streaming }
        #expect(controller.phase == .failed(StreamText.noVideoFrame()))
    }

    @Test func aShownFrameKeepsTheStream() async {
        let steps = FakeSteps()
        let frames = PresentedFrameCount()
        let controller = StreamController { steps }
        controller.presentedFrames = { frames.value }
        controller.noFrameDeadline = .milliseconds(50)
        controller.start(display: iPhone)
        await eventually { steps.isConnecting }
        frames.value += 1
        steps.finishConnect()
        await eventually { controller.phase == .streaming }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(controller.phase == .streaming)
        await controller.leave(quit: false)
    }
}

/// The system's background time as a test sets it: `granted` nil grants none.
@MainActor private final class AbsenceGrace: BackgroundGrace {
    let granted: Duration?
    var expired: (@MainActor () -> Void)?
    private(set) var running = false
    init(_ granted: Duration?) { self.granted = granted }
    func begin(expired: @escaping @MainActor () -> Void) -> Duration? {
        guard let granted else { return nil }
        self.expired = expired
        running = true
        return granted
    }
    func end() { running = false }
}

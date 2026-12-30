#if DELOS_XBOX && DEBUG
import DelosCore
import DelosData
import DelosInput
import DelosMedia
import DelosXbox
import Foundation

/// DEBUG only: an XBOX stream without a console or an account (`-DelosScreen xbox-stream` with a `-DelosXboxPreview` state). Everything but the
/// connection is the real one: the loader and its lines, the picture's screen, the stream menu, the exit and the result.
///   -DelosXboxStream <stage>|fail|problem  stays at that step of the start ("wake", "cloud queue"), or fails there: the general result or a page
///   -DelosXboxStreamCloud YES              a game of the cloud; the hours in its menu are those of -DelosXboxLibrary
///   -DelosXboxStreamRests NO               the console refuses to sleep
@MainActor
final class XboxStreamDemo: StreamSteps, PlayStationStreamActions {
    static var on: Bool { DemoHarness.on && UserDefaults.standard.string(forKey: "DelosXboxPreview") != nil }

    static func target(_ target: XboxTarget, name: String) -> ConsoleStreamTarget {
        let real = ConsoleStreamTarget.xbox(target, name: name)
        var made = ConsoleStreamTarget(name: name, side: .xbox, settings: DemoStreamSteps.settings(real.settings), store: real.store) { renderer in
            let steps = XboxStreamDemo(target, name: name, renderer: renderer)
            return ConsoleStreamTarget.Steps(steps: steps, actions: steps) {
                UserDefaults.standard.string(forKey: "DelosXboxStream") == "problem" ? .xbox(.problem(.off, console: name, details: "session · CONSOLE_OFFLINE")) : nil
            }
        }
        #if DELOS_XBOX_CLOUD
        if target.isCloud {
            made.played = { _ in }
            made.hours = { played in
                XboxHours(XboxLibraryFake(UserDefaults.standard.string(forKey: "DelosXboxLibrary")).state.time, played: played,
                          clock: { 0 }, wall: { 0 }, ask: { _ in }, ended: { _ in })
            }
        }
        #endif
        return made
    }

    let pcName: String
    var appName: String { pcName }
    let events: AsyncStream<StreamEvent>
    var input: (any StreamInputSink)? { picture.input }
    var statisticsSource: (any StreamReadings)? { picture.statisticsSource }
    var failureDetail: String? { "session · CONSOLE_OFFLINE" }
    private let target: XboxTarget
    private let picture: DemoStreamSteps
    private let emit: AsyncStream<StreamEvent>.Continuation

    init(_ target: XboxTarget, name: String, renderer: any VideoRenderer) {
        (self.target, pcName) = (target, name)
        picture = DemoStreamSteps(appID: 1, renderer: renderer, width: 1920, height: 1080)
        (events, emit) = AsyncStream<StreamEvent>.makeStream()
    }

    func launch(display: DisplayInfo) async throws(LaunchFailure) {}

    func connect() async throws(StreamError) {
        let wanted = UserDefaults.standard.string(forKey: "DelosXboxStream") ?? ""
        #if DELOS_XBOX_CLOUD
        let stages: [XboxConnectionStage] = target.isCloud ? [.cloudSignIn, .cloudQueue, .cloudMachine, .cloudConnection] : [.session, .wake, .connection]
        #else
        let stages: [XboxConnectionStage] = [.session, .wake, .connection]
        #endif
        for stage in stages {
            emit.yield(.consoleStage(.named(stage.rawValue)))
            try? await Task.sleep(for: .milliseconds(500))
            while stage.rawValue == "XBOX \(wanted)", !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
        }
        guard !Task.isCancelled else { throw .cancelled }
        if wanted == "fail" || wanted == "problem" { throw .consoleFailed(stage: XboxConnectionStage.session.rawValue, detail: failureDetail ?? "") }
        try await picture.connect()
        emit.yield(.connectionStarted)
    }

    func stop() async {
        await picture.stop()
        emit.finish()
    }

    func quitApp() async -> Bool { false }
    var leavingQuits: Bool { target.isCloud }
    func restMode() async -> Bool { UserDefaults.standard.object(forKey: "DelosXboxStreamRests") == nil || UserDefaults.standard.bool(forKey: "DelosXboxStreamRests") }
    let microphoneAvailable = false
    let microphoneMuted = true
    func setMicrophoneMuted(_ muted: Bool) {}
    func create() {}
    func setGyroAim(_ mode: String) {}
    func park() {}
    func takeBack(_ streams: @escaping @MainActor () -> Void) { streams() }
}
#endif

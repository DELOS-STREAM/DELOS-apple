import CoreGraphics
import DelosCore
import DelosData
import DelosInput
import DelosMedia
import Foundation
import Testing
@testable import DelosUI

/// A stream that takes input only (the hosts' Remote Input; `InputOnlyTest` and `RemoteInputLaunchTest` of DELOS for Android): what it leaves
/// out, that it stays without a picture, and where its message stands.
@MainActor
@Suite struct InputOnlyTests {
    private final class Steps: StreamSteps {
        let pcName = "Gaming-PC", appName = "Remote Input"
        let events: AsyncStream<StreamEvent>
        let continuation: AsyncStream<StreamEvent>.Continuation
        var input: (any StreamInputSink)? { nil }
        var bitrateKbps: Int? { 20_000 }
        init() { (events, continuation) = AsyncStream.makeStream(of: StreamEvent.self) }
        func launch(display: DisplayInfo) async throws(LaunchFailure) {}
        func connect() async throws(StreamError) { continuation.yield(.connectionStarted) }
        func stop() async { continuation.finish() }
        func quitApp() async -> Bool { false }
    }

    private static let touch = StreamMenuCapabilities(systemKeyboard: true, brightness: true, touchscreen: true)

    private func eventually(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(2)) }
    }

    private func streaming() async -> (StreamController, Steps) {
        let steps = Steps(), controller = StreamController(inputOnly: true, capabilities: Self.touch) { steps }
        controller.presentedFrames = { 0 }
        controller.noFrameDeadline = .milliseconds(20)
        controller.start(display: DisplayInfo(pixelWidth: 1920, pixelHeight: 1080, maxFramesPerSecond: 60))
        await eventually { controller.phase == .streaming }
        return (controller, steps)
    }

    @Test func itStartsBesideTheRunningApp() {
        #expect(LaunchChoice.of(app: 7, running: 9, inputOnly: true) == .launch)
        #expect(LaunchChoice.of(app: 7, running: 7, inputOnly: true) == .resume)
        #expect(LaunchChoice.of(app: 7, running: 0, inputOnly: true) == .launch)
    }

    @Test func nothingThatNeedsAPictureStaysOn() {
        var settings = StreamSettings()
        settings.hdr = true
        settings.codec = .pyroWave
        settings.statisticsOverlay = .full
        settings.fps = 90
        for key in [SettingKey.upscaler, .ambientMode, .useVirtualDisplay, .enforceDisplayMode, .enablePip, .geranos] { settings.set(key, .bool(true)) }
        settings.set(.frameGeneration, .text("3"))
        let bare = settings.withoutPicture
        #expect(!bare.hdr && bare.codec == .automatic && !bare.statisticsOverlay.isShown)
        #expect(!bare.upscalerSettings.enabled && !FrameGenerationSettings(value: bare.text(.frameGeneration)).enabled && !bare.ambientSettings.enabled)
        #expect(!bare.bool(.useVirtualDisplay) && !bare.bool(.enforceDisplayMode) && !bare.bool(.enablePip))
        #expect(bare.bool(.geranos) && bare.fps == 90, "the rest is the player's")
    }

    @Test func aStreamWithoutAPictureStaysAndALostConnectionStillShowsItsResult() async {
        let (controller, steps) = await streaming()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(controller.phase == .streaming)
        steps.continuation.yield(.connectionStatus(.poor))
        steps.continuation.yield(.terminated(.error(-1)))
        await eventually { controller.phase != .streaming }
        guard case .failed = controller.phase else {
            Issue.record("a lost connection must show the result: \(controller.phase)")
            return
        }
        #expect(controller.connectionNotice == nil, "without a picture there is no bitrate to lower")
        controller.dismiss()
    }

    @Test func theMenuOffersNothingAboutAPictureAndNoQuit() async {
        let (controller, _) = await streaming()
        #expect(controller.tiles == [.resume, .keyboard, .touch, .more, .disconnect])
        #expect(StreamMenuCapabilities(systemKeyboard: false, brightness: false).tiles(for: .pc, inputOnly: true) == [.resume, .keyboard, .more, .disconnect])
        guard case .rows(let sections) = controller.menuContent(.more) else { Issue.record("More has rows"); return }
        let ids = sections.map(\.id)
        #expect(!ids.contains(MenuRowID.categoryVisuals.rawValue) && ids.contains(MenuRowID.categoryPC.rawValue))
        for section in StreamMoreSection.allCases {
            guard case .rows(let rows) = controller.menuContent(.category(section)) else { continue }
            #expect(!rows.contains { [MenuRowID.zoom.rawValue, MenuRowID.mouseMode.rawValue].contains($0.id) })
        }
        controller.firstUse.beginTour(tiles: controller.tiles, focus: FocusModel())
        #expect(controller.firstUse.tour == nil, "the tour waits for a stream with all tiles")
        await controller.leave(quit: false)
    }

    @Test func theLoaderEndsWithTheConnectionWithoutAPicture() {
        func phase(inputOnly: Bool) -> LaunchTimeline.Phase {
            let director = LaunchDirector(line: nil, reducedMotion: false, inputOnly: inputOnly)
            director.stop()
            var timeline = director.timeline
            let now = LaunchDirector.now()
            timeline.gameRuns(at: now)
            timeline.update(at: now)
            #expect(timeline.reducedMotion == inputOnly, "the calm opening")
            return timeline.phase
        }
        guard case .finishing = phase(inputOnly: true) else {
            Issue.record("it must not wait for a picture")
            return
        }
        guard case .awaitingFrame = phase(inputOnly: false) else {
            Issue.record("any other stream waits for its picture")
            return
        }
    }

    // MARK: The message

    private static let area = HintBox(left: 72, top: 64, right: 1848, bottom: 1024)

    @Test func withoutControlsTheMessageHasTheWholeHeight() {
        #expect(InputOnlyFit.boxes(Self.area, controls: []).first == HintBox(left: 460, top: 64, right: 1460, bottom: 1024))
        #expect(InputOnlyFit.boxes(HintBox(left: 0, top: 0, right: 450, bottom: 600), controls: []).map(\.width) == [450, 420])
    }

    @Test func theMessageKeepsClearOfEveryGeranosLayout() {
        for kind in GeranosKind.allCases {
            // A 6 inch phone, 150 x 68 mm, on a stage 1080 high
            let layout = GeranosLayout(width: 150, height: 68, settings: GeranosSettings(kind: kind)), k = 1080.0 / 68
            let controls = layout.controls.map {
                HintBox(left: Double($0.x - $0.radius) * k, top: Double($0.y - $0.radius) * k, right: Double($0.x + $0.radius) * k, bottom: Double($0.y + $0.radius) * k)
            }
            let boxes = InputOnlyFit.boxes(HintBox(left: 72, top: 64, right: 150 * k - 72, bottom: 1024), controls: controls)
            #expect(!boxes.isEmpty, "\(kind)")
            let air = FocusSpacing.air - 0.1
            for box in boxes {
                for control in controls {
                    let grown = HintBox(left: control.left - air, top: control.top - air, right: control.right + air, bottom: control.bottom + air)
                    #expect(!box.overlaps(grown), "\(kind) \(box) \(control)")
                }
            }
        }
    }

    @Test func controlsThatFillTheMiddleLeaveNoRoom() {
        let above = HintBox(left: 700, top: 0, right: 1220, bottom: 530), below = HintBox(left: 700, top: 550, right: 1220, bottom: 1080)
        #expect(InputOnlyFit.boxes(Self.area, controls: [above, below]).isEmpty)
    }

    /// On iPhone Duo it stands where the picture would, never on the touch controls under it nor in an active fold.
    @Test func onIPhoneDuoItIsClearOfTheControlsAndTheFold() throws {
        for window in DuoTests.all {
            let duo = Duo(window)
            for touch in [false, true] {
                let stream = StreamDuo(duo, aspect: 16.0 / 9, touch: touch, camera: duo.pose == .closed ? 82 : 0), room = stream.message(touch: touch)
                #expect(duo.window.contains(room) && room.height > 150, "\(duo.pose) \(touch)")
                if let controls = stream.controls { #expect(!room.intersects(controls), "\(duo.pose)") }
                if let fold = duo.fold { #expect(!room.intersects(fold), "\(duo.pose)") }
            }
        }
    }

    /// Bent, what stands alone in a stream is spread over both sides of the fold and nothing of it is in the fold (design system, D6 and D14); an
    /// input-only stream's message only in the book, and never on the side of the touch controls.
    @Test func onIPhoneDuoBothHalvesAreUsed() throws {
        for window in DuoTests.all {
            let duo = Duo(window), stream = StreamDuo(duo, aspect: 16.0 / 9, touch: false, camera: 0)
            guard let fold = duo.fold else {
                #expect(stream.halves == nil && stream.messageHalves(touch: false) == nil, "\(duo.pose)")
                continue
            }
            let halves = try #require(stream.halves)
            for half in [halves.first, halves.second] {
                #expect(duo.window.contains(half) && !half.insetBy(dx: 0.01, dy: 0.01).intersects(fold) && min(half.width, half.height) > 400, "\(duo.pose)")
            }
            #expect(duo.pose == .book ? halves.first.maxX <= fold.minX && halves.second.minX >= fold.maxX
                : halves.first.maxY <= fold.minY && halves.second.minY >= fold.maxY)
            #expect((stream.messageHalves(touch: false) != nil) == (duo.pose == .book) && stream.messageHalves(touch: true) == nil)
        }
    }

    /// Beside the open stream menu the message stays only where the menu leaves its half alone, with touch controls and without, at the same place.
    @Test func theMessageStaysBesideTheBooksMenu() {
        for window in DuoTests.all {
            let duo = Duo(window)
            for touch in [false, true] {
                let stream = StreamDuo(duo, aspect: 16.0 / 9, touch: touch, camera: 0)
                #expect(stream.messageStaysBesideMenu == (duo.pose == .book), "\(duo.pose)")
                guard stream.messageStaysBesideMenu else { continue }
                let room = stream.messageHalves(touch: touch)?.first ?? stream.message(touch: touch)
                #expect(room == stream.half(left: true) && !room.intersects(stream.menu), "\(touch)")
            }
        }
    }
}

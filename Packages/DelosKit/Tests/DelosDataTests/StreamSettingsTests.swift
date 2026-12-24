import DelosCore
import DelosHost
import struct DelosMedia.AudioOutputRoute
import Foundation
import Testing
@testable import DelosData

@Suite struct StreamSettingsTests {
    @Test func unknownAndMissingValuesFallBackOneByOne() throws {
        // A codec removed in a later version, numbers out of range and a broken resolution keep the rest
        let json = #"{"codec":"h266","fps":0,"bitrateKbps":5000000,"resolution":{"width":-4,"height":720},"playAudioOnHost":true}"#
        let s = try JSONDecoder().decode(StreamSettings.self, from: Data(json.utf8))
        #expect(s.codec == .automatic)
        #expect(s.fps == 1)
        #expect(s.bitrateKbps == 1_000_000)
        #expect(s.resolution == nil)
        #expect(s.playAudioOnHost)
        let empty = try JSONDecoder().decode(StreamSettings.self, from: Data("{}".utf8))
        #expect(empty == StreamSettings())
        #expect(empty.fps == 60 && empty.bitrateKbps == nil && empty.codec == .automatic && !empty.playAudioOnHost)
    }

    @Test func settingsSurviveAStoreRoundTrip() throws {
        var s = StreamSettings(resolution: StreamResolution(width: 2560, height: 1440), fps: 120, bitrateKbps: 80000)
        s.codec = .hevc
        s.playAudioOnHost = true
        let decoded = try JSONDecoder().decode(StreamSettings.self, from: JSONEncoder().encode(s))
        #expect(decoded == s)
    }

    @Test func theStatisticsOverlayIsKeptByTheProfile() throws {
        #expect(StreamSettings().statisticsOverlay == .off)
        #expect(!StatisticsOverlay.off.isShown && StatisticsOverlay.full.isShown && StatisticsOverlay.compact.isShown)
        var s = StreamSettings()
        s.statisticsOverlay = .compact
        #expect(try JSONDecoder().decode(StreamSettings.self, from: JSONEncoder().encode(s)).statisticsOverlay == .compact)
        // Settings stored before the overlay had modes, or by a version that knew another mode, show none
        #expect(try JSONDecoder().decode(StreamSettings.self, from: Data(#"{"fps":90}"#.utf8)).statisticsOverlay == .off)
        let unknown = try JSONDecoder().decode(StreamSettings.self, from: Data(#"{"fps":90,"statisticsOverlay":"tiny"}"#.utf8))
        #expect(unknown.statisticsOverlay == .off && unknown.fps == 90)
        let suite = "delos.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = StreamSettingsStore(suiteName: suite)
        store.save(s, profile: "a")
        #expect(store.load(profile: "a").statisticsOverlay == .compact)
        #expect(store.load(profile: "b").statisticsOverlay == .off)
    }

    /// `ui_stream_menu_buttons` and `ui_stream_menu_swipe`: Select + Start by default on every device (Home is Guide on the
    /// PC, DELOS-android#320) and the swipe on, both kept by the profile.
    @Test func theStreamMenuButtonsAndSwipeAreKeptByTheProfile() throws {
        #expect(StreamSettings().streamMenuButtons == ["select", "start"])
        #expect(StreamSettings().streamMenuSwipe)
        var s = StreamSettings()
        s.streamMenuButtons = ["l3", "r3"]
        s.streamMenuSwipe = false
        #expect(try JSONDecoder().decode(StreamSettings.self, from: JSONEncoder().encode(s)) == s)
        // Settings stored before these rows existed: the device default and on
        let old = try JSONDecoder().decode(StreamSettings.self, from: Data(#"{"fps":90}"#.utf8))
        #expect(old.streamMenuButtons == StreamSettings().streamMenuButtons && old.streamMenuSwipe)
        // A cleared shortcut stays off, also where the default has buttons
        let cleared = try JSONDecoder().decode(StreamSettings.self, from: Data(#"{"streamMenuButtons":[]}"#.utf8))
        #expect(cleared.streamMenuButtons.isEmpty)
    }

    @Test func settersClampToTheRanges() {
        var s = StreamSettings()
        s.bitrateKbps = 10
        #expect(s.bitrateKbps == 1000)
        s.fps = -3
        #expect(s.fps == 1)
    }

    @Test func eachProfileKeepsItsOwnStreamSettings() {
        let suite = "delos.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = StreamSettingsStore(suiteName: suite)
        store.save(StreamSettings(fps: 30), profile: "a")
        #expect(store.load(profile: "a").fps == 30)
        #expect(store.load(profile: "b") == StreamSettings())
        store.remove(profile: "a")
        #expect(store.load(profile: "a") == StreamSettings())
    }

    @MainActor
    @Test func aNewProfileCopiesTheCurrentOnesStreamSettingsAndDeletingForgetsThem() async throws {
        let suite = "delos.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let profiles = ProfileStore(suiteName: suite, deleteGrace: .milliseconds(20))
        let stream = StreamSettingsStore(suiteName: suite)
        let ann = try #require(profiles.create(name: "Ann", avatar: 0))
        stream.save(StreamSettings(fps: 120), profile: ann.id)
        let bob = try #require(profiles.create(name: "Bob", avatar: 1))
        #expect(stream.load(profile: bob.id).fps == 120)
        // Later changes are independent
        stream.save(StreamSettings(fps: 30), profile: bob.id)
        #expect(stream.load(profile: ann.id).fps == 120)
        profiles.delete(bob.id)
        for _ in 0..<500 where stream.load(profile: bob.id) != StreamSettings() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(stream.load(profile: bob.id) == StreamSettings())
    }

    // MARK: Bitrate

    @Test func theBitrateFollowsTheResolutionAndFrameRateUntilChosen() {
        var s = StreamSettings(resolution: StreamResolution(width: 1920, height: 1080))
        #expect(s.bitrate(at: StreamResolution(width: 1920, height: 1080)) == 20000)
        s.fps = 120
        #expect(s.bitrate(at: StreamResolution(width: 1920, height: 1080)) == 28000)
        #expect(s.bitrate(at: StreamResolution(width: 3840, height: 2160)) == 113000)
        s.bitrateKbps = 50000
        #expect(s.bitrate(at: StreamResolution(width: 3840, height: 2160)) == 50000)
        #expect(StreamSettings.bitrateRange == 1000...1_000_000)
    }

    // MARK: Value lists

    private func sizes(_ list: [(Int, Int)]) -> [StreamResolution] { list.map { StreamResolution(width: $0.0, height: $0.1) } }

    @Test func eachAspectRatioOffersItsFourClasses() {
        // Android AspectRatiosTest: wide shapes keep the class's height, tall ones its width
        #expect(AspectRatios.resolutions(aspect: "16:9", width: 1920, height: 1080) == sizes([(1280, 720), (1920, 1080), (2560, 1440), (3840, 2160)]))
        #expect(AspectRatios.resolutions(aspect: "16:10", width: 1920, height: 1080) == sizes([(1280, 800), (1920, 1200), (2560, 1600), (3840, 2400)]))
        #expect(AspectRatios.resolutions(aspect: "21:9", width: 1920, height: 1080) == sizes([(1720, 720), (2560, 1080), (3440, 1440), (5120, 2160)]))
        for r in AspectRatios.resolutions(aspect: "4:3", width: 1920, height: 1080) {
            #expect(abs(Double(r.width) / Double(r.height) - 4.0 / 3) < 0.01)
        }
        // Device native: the classes in the screen's shape plus the screen itself, in either orientation
        #expect(AspectRatios.resolutions(aspect: "native", width: 1920, height: 1080) == sizes([(1280, 720), (1920, 1080), (2560, 1440), (3840, 2160)]))
        #expect(AspectRatios.resolutions(aspect: "native", width: 2400, height: 1080) == sizes([(1600, 720), (2400, 1080), (3200, 1440), (4800, 2160)]))
        #expect(AspectRatios.resolutions(aspect: "native", width: 1600, height: 2560) == sizes([(1280, 800), (1728, 1080), (1920, 1200), (2560, 1600), (3840, 2400)]))
        // 13" iPad Pro, 4:3: its own 2752 × 2064 between the classes, and its shape at 1080 lines (a large screen's default)
        #expect(AspectRatios.resolutions(aspect: "native", width: 2064, height: 2752)
            == sizes([(1280, 960), (1440, 1080), (1920, 1440), (2560, 1920), (2752, 2064), (3840, 2880)]))
        let all = AspectRatios.resolutions(aspect: AspectRatios.all, width: 2400, height: 1080)
        #expect(sizes([(854, 480), (1920, 1080), (2560, 1080), (1920, 1200), (1920, 1440), (2400, 1080)]).allSatisfy(all.contains))
    }

    @Test func theOfferedSizesStayWithinWhatTheDecoderHandles() {
        // A quarter more pixels than 4K: 16:10 at 3840 stays, 21:9 at 5120 and 4:3 at 3840 do not
        #expect(AspectRatios.values(aspect: "16:10", width: 1920, height: 1080).last == StreamResolution(width: 3840, height: 2400))
        #expect(AspectRatios.values(aspect: "21:9", width: 1920, height: 1080).last == StreamResolution(width: 3440, height: 1440))
        #expect(AspectRatios.values(aspect: "4:3", width: 1920, height: 1080).last == StreamResolution(width: 2560, height: 1920))
    }

    @Test func theNativeChoiceNamesTheScreensRatio() {
        #expect(AspectRatios.label(width: 1920, height: 1080) == "16:9")
        #expect(AspectRatios.label(width: 2560, height: 1600) == "16:10")
        #expect(AspectRatios.label(width: 2400, height: 1080) == "20:9")
        #expect(AspectRatios.label(width: 2340, height: 1080) == "19.5:9")
        #expect(AspectRatios.label(width: 3440, height: 1440) == "21:9")
        #expect(AspectRatios.label(width: 2064, height: 2752) == "4:3")
    }

    @Test func aNewRatioKeepsTheWidthElseTheNearestHeight() {
        let ultrawide = AspectRatios.resolutions(aspect: "21:9", width: 1920, height: 1080)
        #expect(AspectRatios.closest(StreamResolution(width: 1920, height: 1080), in: ultrawide) == StreamResolution(width: 2560, height: 1080))
        #expect(AspectRatios.closest(StreamResolution(width: 3440, height: 1440), in: ultrawide) == StreamResolution(width: 3440, height: 1440))
        #expect(AspectRatios.closest(StreamResolution(width: 1920, height: 1080), in: AspectRatios.resolutions(aspect: "16:10", width: 1920, height: 1080))
            == StreamResolution(width: 1920, height: 1200))
        #expect(AspectRatios.closest(StreamResolution(width: 1920, height: 1080), in: AspectRatios.resolutions(aspect: "4:3", width: 1920, height: 1080))
            == StreamResolution(width: 1920, height: 1440))
        // A tie in height takes the larger
        #expect(AspectRatios.closest(StreamResolution(width: 1366, height: 760), in: sizes([(1280, 720), (1280, 800)])) == StreamResolution(width: 1280, height: 800))
        #expect(AspectRatios.name(StreamResolution(width: 1920, height: 1200)) == "1920 × 1200")
    }

    @Test func theResolutionsAreTheRatiosStepsWithTheDisplaysOwnNamedNative() {
        // iPhone 14 Pro Max, portrait pixels as UIScreen reports them: 19.5:9 steps, its own size Native between them
        #expect(StreamChoices.resolutions(displayWidth: 1290, displayHeight: 2796) == [
            .preset(StreamResolution(width: 1560, height: 720)), .preset(StreamResolution(width: 2340, height: 1080)),
            .native(StreamResolution(width: 2796, height: 1290), portrait: false),
            .preset(StreamResolution(width: 3122, height: 1440)), .preset(StreamResolution(width: 4682, height: 2160)),
        ])
        // A 16:9 1080p display: its native resolution is the Full HD step, listed once
        #expect(StreamChoices.resolutions(displayWidth: 1920, displayHeight: 1080).count == 4)
        // In another ratio the screen's own size leaves the list
        let ultrawide = StreamChoices.resolutions(displayWidth: 1290, displayHeight: 2796, aspect: "21:9")
        #expect(ultrawide.map(\.resolution) == sizes([(1720, 720), (2560, 1080), (3440, 1440)]))
        // A squarish display (aspect below 1.3) also gets its portrait resolution
        let square = StreamChoices.resolutions(displayWidth: 1600, displayHeight: 1440)
        #expect(square.contains(.native(StreamResolution(width: 1440, height: 1600), portrait: true)))
    }

    @Test func aSavedResolutionOfAnotherRatioIsNotDropped() {
        var settings = StreamSettings(resolution: StreamResolution(width: 2560, height: 1080))
        settings.set(.aspectRatio, .text("16:9"))
        let normalized = StreamChoices.normalized(settings, displayWidth: 1920, displayHeight: 1080, maxFramesPerSecond: 60, decodable: [.h264])
        #expect(normalized.resolution == StreamResolution(width: 2560, height: 1080))
    }

    @Test(arguments: [
        (60, [30, 60]),
        (61, [30, 60, 61]),
        (90, [30, 60, 90]),
        (100, [30, 60, 90, 100]),
        (120, [30, 60, 90, 120]),
        (144, [30, 60, 90, 120, 144]),
        (165, [30, 60, 90, 120, 144, 165]),
        (240, [30, 60, 90, 120, 144, 165, 240]),
    ])
    func theFrameRatesFollowTheDisplay(maxFPS: Int, expected: [Int]) {
        let list = StreamChoices.frameRates(maxFramesPerSecond: maxFPS)
        #expect(list.map(\.fps) == expected)
        // A rate the presets do not have, or a display of 144, 165 or 240 Hz, is the display's own
        let natives = list.filter { if case .native = $0 { true } else { false } }
        #expect(natives.map(\.fps) == (StreamChoices.presetFrameRates.contains(maxFPS) && maxFPS <= 120 ? [] : [maxFPS]))
    }

    @Test func onlyDecodableCodecsAreOffered() {
        #expect(VideoCodec.choices(decodable: .h264) == [.automatic, .h264])
        #expect(VideoCodec.choices(decodable: [.h264, .hevc]) == [.automatic, .h264, .hevc])
        #expect(VideoCodec.choices(decodable: [.h264, .hevc, .av1Main8]) == [.automatic, .h264, .hevc, .av1])
        #expect(VideoCodec.choices(decodable: [.h264, .hevc, .av1Main8], pyroWave: true) == [.automatic, .h264, .hevc, .av1, .pyroWave])
    }

    @Test func theCodecChoosesTheOfferedFormats() {
        let all: VideoFormats = [.h264, .hevc, .av1Main8]
        // Automatic offers H.264 and HEVC; AV1 only when chosen (DELOS for Android's decoder choice)
        #expect(VideoCodec.automatic.formats(decodable: all) == [.h264, .hevc])
        // PyroWave (PyroWaveFormatsTest.java): 4:2:0 always as the fallback, 4:4:4 only without HDR, HDR10 4:2:0 with it,
        // never 10-bit 4:4:4; the usual codecs stay offered for a host without PyroWave
        let pyro: VideoFormats = [.h264, .hevc, .hevcMain10, .pyroWave, .pyroWave444, .pyroWaveHDR10, .pyroWaveHDR10_444]
        #expect(VideoCodec.pyroWave.formats(decodable: pyro) == [.h264, .hevc, .pyroWave])
        #expect(VideoCodec.pyroWave.formats(decodable: pyro, chroma444: true) == [.h264, .hevc, .pyroWave, .pyroWave444])
        #expect(VideoCodec.pyroWave.formats(decodable: pyro, hdr: true, chroma444: true) == [.h264, .hevc, .hevcMain10, .pyroWave, .pyroWaveHDR10])
        #expect(VideoCodec.pyroWave.formats(decodable: all, chroma444: true) == [.h264, .hevc])
        #expect(VideoCodec.av1.formats(decodable: all) == all)
        #expect(VideoCodec.hevc.formats(decodable: all) == [.h264, .hevc])
        #expect(VideoCodec.h264.formats(decodable: all) == .h264)
        // A codec the device cannot decode is never offered
        #expect(VideoCodec.av1.formats(decodable: [.h264, .hevc]) == [.h264, .hevc])
        #expect(VideoCodec.hevc.formats(decodable: .h264) == .h264)
    }

    @Test func choicesTheDeviceDoesNotOfferAreReplaced() {
        var s = StreamSettings(resolution: StreamResolution(width: 2732, height: 2048), fps: 120)
        s.codec = .av1
        let n = StreamChoices.normalized(s, displayWidth: 1290, displayHeight: 2796, maxFramesPerSecond: 60, decodable: [.h264, .hevc])
        // The closest size this screen's shape offers (Android `StreamSettingsStore.normalizeResolution`)
        #expect(n.resolution == StreamResolution(width: 4682, height: 2160))
        #expect(n.fps == 60)
        #expect(n.codec == .automatic)
        // What the device offers stays, and no resolution stays no resolution
        let kept = StreamSettings(fps: 30)
        #expect(StreamChoices.normalized(kept, displayWidth: 1290, displayHeight: 2796, maxFramesPerSecond: 120, decodable: .h264) == kept)
    }

    /// Screens and windows with an odd side, in pixels: iPhone Duo's inner display in both poses, iPhone 15 Pro and iPhone 11 Pro,
    /// an iPad window in Split View and a Mac window; and even ones.
    static let screens = [(2853, 2007), (2007, 2853), (2034, 1398), (1179, 2556), (1125, 2436), (1507, 1135), (3023, 1965), (2796, 1290), (1601, 1401)]
        .map { StreamResolution(width: $0.0, height: $0.1) }

    private func isEven(_ r: StreamResolution) -> Bool { r.width % 2 == 0 && r.height % 2 == 0 && r.width > 0 && r.height > 0 }

    /// H.264, HEVC, AV1 and 4:2:0 PyroWave need even sides: with iPhone Duo's own 2853 × 2007 the PC's encoder never started and
    /// the stream ended with "This device couldn't start the video decoder" (player, 2026-12-24).
    @Test(arguments: screens) func everyOfferedResolutionIsEven(screen: StreamResolution) {
        let ratios = AspectRatios.choices + [AspectRatios.all]
        for aspect in ratios {
            let list = StreamChoices.resolutions(
                displayWidth: screen.width, displayHeight: screen.height, custom: StreamResolution(width: 1922, height: 1082), aspect: aspect)
            #expect(list.allSatisfy { isEven($0.resolution) }, "\(aspect): \(list)")
        }
        // The screen's own size stays the native choice, one pixel less at most
        let native = StreamChoices.resolutions(displayWidth: screen.width, displayHeight: screen.height).compactMap { choice -> StreamResolution? in
            if case .native(let r, portrait: false) = choice { r } else { nil }
        }
        #expect(native == [StreamResolution(width: max(screen.width, screen.height), height: min(screen.width, screen.height)).even])
        for large in [false, true] {
            #expect(isEven(.forDisplay(pixelWidth: screen.width, pixelHeight: screen.height, large: large)))
        }
    }

    /// Whatever chose the size, the launch request and the stream's configuration carry the same even one.
    @Test(arguments: screens) func theStreamAsksThePCForAnEvenSize(screen: StreamResolution) {
        for chosen in [nil, screen, StreamResolution(width: 1921, height: 1081), StreamResolution(width: 1, height: 1)] {
            for large in [false, true] {
                let plan = StreamPlan(
                    app: HostApp(id: 7, title: "Desktop"), settings: StreamSettings(resolution: chosen), display: screen,
                    decodable: [.h264, .hevc], refreshRate: 60, displaySupportsHDR: false, largeScreen: large)
                #expect(isEven(StreamResolution(width: plan.request.width, height: plan.request.height)))
                #expect(plan.request.width == plan.configuration.width && plan.request.height == plan.configuration.height)
            }
        }
    }

    @Test func aStoredOddResolutionBecomesTheEvenOne() throws {
        let odd = StreamResolution(width: 2853, height: 2007), even = StreamResolution(width: 2852, height: 2006)
        let stored = try JSONDecoder().decode(StreamSettings.self, from: JSONEncoder().encode(StreamSettings(resolution: odd)))
        #expect(stored.resolution == even)
        // Still the native choice, so opening Settings keeps it
        #expect(StreamChoices.normalized(stored, displayWidth: 2853, displayHeight: 2007, maxFramesPerSecond: 60, decodable: [.h264]).resolution == even)
        var game = GameSettingsOverride()
        game.resolution = .fixed(odd)
        let read = try JSONDecoder().decode(GameSettingsOverride.self, from: JSONEncoder().encode(game))
        #expect(read.merged(onto: StreamSettings()).resolution == even)
        var custom = StreamSettings()
        custom.set(.customResolution, .text("1921x1081"))
        #expect(StreamChoices.customResolution(custom) == StreamResolution(width: 1920, height: 1080))
    }

    /// The native size of iPhone Duo's outer display is no choice on the inner one: Settings opened there takes the closest size
    /// of the inner display's shape, not a 16:9 4K stream.
    @Test func theOtherDisplaysNativeSizeBecomesTheClosestOne() {
        let outer = StreamSettings(resolution: StreamResolution(width: 2034, height: 1398))
        let unfolded = StreamChoices.normalized(outer, displayWidth: 2853, displayHeight: 2007, maxFramesPerSecond: 60, decodable: [.h264])
        #expect(unfolded.resolution == StreamResolution(width: 1920, height: 1350))
    }

    // MARK: The stream

    @Test func thePlanUsesTheStoredSettings() {
        var s = StreamSettings(fps: 120, bitrateKbps: 45000)
        s.codec = .h264
        s.playAudioOnHost = true
        let plan = StreamPlan(
            app: HostApp(id: 7, title: "Desktop"), settings: s, display: StreamResolution(width: 1290, height: 2796),
            decodable: [.h264, .hevc], refreshRate: 120, displaySupportsHDR: true)
        // No resolution chosen: the HD class in the display's shape
        let display = StreamResolution.forDisplay(pixelWidth: 1290, pixelHeight: 2796)
        #expect(display == StreamResolution(width: 1560, height: 720))
        #expect(plan.request.width == display.width && plan.request.height == display.height)
        #expect(plan.configuration.width == display.width && plan.configuration.height == display.height)
        #expect(plan.request.frameRate == 120 && plan.configuration.fps == 120)
        #expect(plan.configuration.bitrateKbps == 45000)
        #expect(plan.configuration.supportedVideoFormats == .h264)
        #expect(plan.request.playAudioOnHost)
        // GeForce Experience's "optimize game settings" stays off, as DELOS for Android sends it
        #expect(!plan.request.optimizeGameSettings)
    }

    @Test func thePlanUsesTheChosenResolutionAndItsDefaultBitrate() {
        let plan = StreamPlan(
            app: HostApp(id: 7, title: "Desktop"), settings: StreamSettings(resolution: StreamResolution(width: 2560, height: 1440)),
            display: StreamResolution(width: 1290, height: 2796), decodable: [.h264, .hevc, .av1Main8], refreshRate: 60, displaySupportsHDR: true)
        #expect(plan.request.width == 2560 && plan.request.height == 1440)
        #expect(plan.configuration.bitrateKbps == 40000)
        #expect(plan.configuration.supportedVideoFormats == [.h264, .hevc])
    }

    private func plan(_ settings: StreamSettings) -> StreamPlan {
        StreamPlan(
            app: HostApp(id: 7, title: "Desktop"), settings: settings, display: StreamResolution(width: 1920, height: 1080),
            decodable: [.h264, .hevc], refreshRate: 60, displaySupportsHDR: false)
    }

    /// `list_audio_config` (PreferenceConfiguration.java:811-820): "71" and "51" ask for surround, anything else is
    /// stereo; the core and the launch request get the same layout.
    @Test(arguments: [
        (nil, AudioConfiguration.stereo), ("2", .stereo), ("51", .surround51), ("71", .surround71), ("6", .stereo),
    ] as [(String?, AudioConfiguration)])
    func thePlanAsksForTheChosenSpeakerLayout(stored: String?, layout: AudioConfiguration) {
        var s = StreamSettings()
        if let stored { s.values[SettingKey.audioConfiguration.rawValue] = .text(stored) }
        let planned = plan(s)
        #expect(planned.configuration.audio == layout)
        #expect(planned.request.surroundAudioInfo == layout.channelMask << 16 | layout.channelCount)
    }

    /// Auto asks for what the output at the start plays (Android `SurroundAuto`): an HDMI receiver's eight channels give
    /// 7.1, six give 5.1, a stereo output stereo; the launch request carries the same layout.
    @Test(arguments: [(8, AudioConfiguration.surround71), (6, .surround51), (2, .stereo)])
    func autoAsksForWhatTheOutputPlays(channels: Int, layout: AudioConfiguration) {
        var s = StreamSettings()
        s.set(.audioConfiguration, .text("auto"))
        let planned = StreamPlan(
            app: HostApp(id: 7, title: "Desktop"), settings: s, display: StreamResolution(width: 1920, height: 1080),
            decodable: [.h264], refreshRate: 60, displaySupportsHDR: false,
            audioRoute: AudioOutputRoute(ports: ["HDMIOutput"], channels: channels, spatialAudio: false))
        #expect(planned.configuration.audio == layout)
        #expect(planned.request.surroundAudioInfo == layout.channelMask << 16 | layout.channelCount)
        // A fixed choice ignores the output
        s.set(.audioConfiguration, .text("2"))
        #expect(StreamPlan.audioConfiguration(s, route: AudioOutputRoute(channels: 8)) == .stereo)
    }

    /// `seekbar_resolution_scale_factor` goes to the launch request's `scaleFactor` (NvHTTP.java:919), within 20…200.
    @Test func thePlanSendsTheResolutionScaleFactor() {
        var s = StreamSettings()
        #expect(plan(s).request.resolutionScaleFactor == 100)
        s.set(.resolutionScaleFactor, .int(150))
        #expect(plan(s).request.resolutionScaleFactor == 150)
        s.values[SettingKey.resolutionScaleFactor.rawValue] = .int(5)
        #expect(plan(s).request.resolutionScaleFactor == 20)
        s.values[SettingKey.resolutionScaleFactor.rawValue] = .int(900)
        #expect(plan(s).request.resolutionScaleFactor == 200)
    }

    /// `checkbox_full_range` asks the host for full-range video (MediaCodecDecoderRenderer.java:588-595).
    @Test func thePlanAsksForFullRangeWhenChosen() {
        var s = StreamSettings()
        #expect(plan(s).configuration.colorRange == .limited)
        s.set(.fullRange, .bool(true))
        #expect(plan(s).configuration.colorRange == .full)
    }

    /// A virtual display is asked for only when chosen and the PC has one ready (GameLauncher.kt:100-103).
    @Test(arguments: [(false, false, false), (false, true, false), (true, false, false), (true, true, true)])
    func thePlanAsksForAVirtualDisplayOnlyWhenThePCHasOneReady(chosen: Bool, ready: Bool, asked: Bool) {
        var s = StreamSettings()
        s.set(.useVirtualDisplay, .bool(chosen))
        let planned = StreamPlan(
            app: HostApp(id: 7, title: "Desktop"), settings: s, display: StreamResolution(width: 1920, height: 1080),
            decodable: .h264, refreshRate: 60, displaySupportsHDR: false, virtualDisplayReady: ready)
        #expect(planned.request.virtualDisplay == asked)
    }

    // MARK: HDR

    private let tenBitDevice: VideoFormats = [.h264, .hevc, .hevcMain10, .av1Main8, .av1Main10]

    @Test func hdrOffersTheMain10ProfilesOfTheChosenCodecAndAsksTheHostForHDR() {
        func plan(_ codec: VideoCodec, hdr: Bool, decodable: VideoFormats) -> StreamPlan {
            var s = StreamSettings()
            s.codec = codec
            s.hdr = hdr
            return StreamPlan(
                app: HostApp(id: 7, title: "Desktop"), settings: s, display: StreamResolution(width: 1920, height: 1080),
                decodable: decodable, refreshRate: 60, displaySupportsHDR: true)
        }
        // Off: no 10-bit format and no flag
        var off = plan(.automatic, hdr: false, decodable: tenBitDevice)
        #expect(off.configuration.supportedVideoFormats == [.h264, .hevc] && !off.request.hdr)
        // Automatic: HEVC Main10 next to HEVC (HDR implies HEVC), no AV1
        var on = plan(.automatic, hdr: true, decodable: tenBitDevice)
        #expect(on.configuration.supportedVideoFormats == [.h264, .hevc, .hevcMain10] && on.request.hdr)
        // AV1 chosen: both Main10 profiles
        on = plan(.av1, hdr: true, decodable: tenBitDevice)
        #expect(on.configuration.supportedVideoFormats == [.h264, .hevc, .hevcMain10, .av1Main8, .av1Main10] && on.request.hdr)
        // H.264 has no HDR
        on = plan(.h264, hdr: true, decodable: tenBitDevice)
        #expect(on.configuration.supportedVideoFormats == .h264 && !on.request.hdr)
        // A device without a hardware Main10 session offers none and does not ask the host for HDR
        off = plan(.automatic, hdr: true, decodable: [.h264, .hevc])
        #expect(off.configuration.supportedVideoFormats == [.h264, .hevc] && !off.request.hdr)
        // AV1 Main10 alone carries HDR when HEVC Main10 is missing
        on = plan(.av1, hdr: true, decodable: [.h264, .hevc, .av1Main8, .av1Main10])
        #expect(on.configuration.supportedVideoFormats == [.h264, .hevc, .av1Main8, .av1Main10] && on.request.hdr)
    }

    @Test func aStoredHDRFlagIsIgnoredWhenTheDisplayCannotShowHDR() {
        var s = StreamSettings()
        s.hdr = true
        let plan = StreamPlan(
            app: HostApp(id: 7, title: "Desktop"), settings: s, display: StreamResolution(width: 1920, height: 1080),
            decodable: tenBitDevice, refreshRate: 60, displaySupportsHDR: false)
        #expect(!plan.request.hdr)
        #expect(plan.configuration.supportedVideoFormats.isDisjoint(with: .tenBit))
    }

    /// Android's `negotiatedHdr` (NvConnection.java:300-304): no 10-bit codec on the PC, no HDR in the request, and the stream says so.
    @Test func aPCWithoutA10BitCodecStreamsSDR() {
        func plan(_ codec: VideoCodec, hdr: Bool = true, host: Bool) -> StreamPlan {
            var s = StreamSettings()
            s.codec = codec
            s.hdr = hdr
            return StreamPlan(
                app: HostApp(id: 7, title: "Desktop"), settings: s, display: StreamResolution(width: 1920, height: 1080),
                decodable: tenBitDevice.union(.pyroWave), refreshRate: 60, displaySupportsHDR: true, hostSupportsHDR: host)
        }
        for codec in [VideoCodec.automatic, .hevc, .av1, .pyroWave] {
            let sdr = plan(codec, host: false)
            #expect(!sdr.request.hdr && sdr.hdrUnsupportedByHost)
            #expect(sdr.configuration.supportedVideoFormats.isDisjoint(with: .tenBit))
            #expect(sdr.configuration.supportedVideoFormats.contains(.hevc))
            #expect(plan(codec, host: true).request.hdr && !plan(codec, host: true).hdrUnsupportedByHost)
        }
        // Nothing was wanted, nothing to say
        #expect(!plan(.automatic, hdr: false, host: false).hdrUnsupportedByHost)
        #expect(!plan(.h264, host: false).hdrUnsupportedByHost)
    }

    @Test(arguments: [
        (0, false, true), (0x1 | 0x100, false, false), (0x1 | 0x100 | 0x200, true, true), (0x1 | 0x20000, true, true),
        (0x1 | 0x100 | 0x10000, false, false),
    ])
    func thePCsCodecsTellWhetherItStreamsHDR(modes: Int, streams: Bool, may: Bool) throws {
        let info = try ServerInfo.parse(Data("""
        <root status_code="200"><hostname>PC</hostname><uniqueid>pc</uniqueid><HttpsPort>47984</HttpsPort>\
        <appversion>7.1.431.-1</appversion><PairStatus>1</PairStatus><ServerCodecModeSupport>\(modes)</ServerCodecModeSupport>\
        <state>SUNSHINE_SERVER_FREE</state></root>
        """.utf8))
        let record = HostRecord(firstReply: ServerInfoReply(
            info: info, address: HostAddress(host: "192.168.1.5", port: 47989), source: .plainHTTP))
        #expect(record.streamsHDR == streams && record.mayStreamHDR == may)
    }

    @Test func hdrIsStoredLeniently() throws {
        var s = StreamSettings()
        #expect(!s.hdr)
        s.hdr = true
        let decoded = try JSONDecoder().decode(StreamSettings.self, from: JSONEncoder().encode(s))
        #expect(decoded.hdr)
        #expect(try !JSONDecoder().decode(StreamSettings.self, from: Data("{}".utf8)).hdr)
        #expect(try !JSONDecoder().decode(StreamSettings.self, from: Data(#"{"hdr":"yes"}"#.utf8)).hdr)
    }

    @Test func aMeteredNetworkAsksForTheMeteredBitrate() {
        let size = StreamResolution(width: 1920, height: 1080)
        var s = StreamSettings(bitrateKbps: 40_000)
        #expect(StreamPlan.bitrateKbps(s, at: size, metered: false) == 40_000)
        // Unset: a quarter of the normal bitrate, as the row's help and Android's PreferenceConfiguration say
        #expect(StreamPlan.bitrateKbps(s, at: size, metered: true) == 10_000)
        s.set(.meteredBitrate, .int(5_000))
        #expect(StreamPlan.bitrateKbps(s, at: size, metered: true) == 5_000)
        #expect(StreamPlan.bitrateKbps(s, at: size, metered: false) == 40_000)
        // The default bitrate follows the resolution, and so does its quarter
        let following = StreamSettings()
        #expect(StreamPlan.bitrateKbps(following, at: size, metered: true) == StreamPlan.defaultBitrateKbps(width: 1920, height: 1080, fps: 60) / 4)
    }

    @Test func theCustomFrameRateChoiceIsStoredAndKeptByNormalizing() throws {
        var s = StreamSettings(fps: 48)
        s.set(.customRefreshRate, .text("47.95"))
        // Stored before the choice had its own flag: the whole rate only the custom rate gives is that choice
        let normalized = StreamChoices.normalized(s, displayWidth: 1920, displayHeight: 1080, maxFramesPerSecond: 60, decodable: .h264)
        #expect(normalized.fps == 48 && normalized.customFrameRateChosen)
        let decoded = try JSONDecoder().decode(StreamSettings.self, from: JSONEncoder().encode(normalized))
        #expect(decoded.customFrameRateChosen && decoded.launchFrameRate(refreshRate: 60) == 47.95)
        var warp = decoded
        warp.framePacing = .warp
        #expect(warp.launchFrameRate(refreshRate: 60) == 95.9)
    }
}

import DelosData
import DelosHost
import DelosMedia
import Foundation
import Testing
@testable import DelosUI

@Suite @MainActor struct GameSettingsScreenTests {
    private let app = HostApp(id: 7, title: "Hades")
    private let device = StreamDevice(pixelWidth: 2796, pixelHeight: 1290, maxFramesPerSecond: 120, decodable: [.h264, .hevc])

    @Test func unavailableRowsIgnoreBothHorizontalDirections() throws {
        let (model, _, _) = make()
        let row = try #require(model.rows.first { $0.id == SettingKey.upscalerMode.rawValue })
        #expect(!row.enabled)
        var changes = 0
        for direction in [-1, 1] {
            #expect(!GameSettingsScreen.stepHorizontally(row, by: direction, repeatCount: 0) { _ in
                changes += 1
                return true
            })
        }
        #expect(changes == 0)
    }

    private func make() -> (model: GameSettingsModel, game: GameSettingsStore, streams: StreamSettingsStore) {
        let suite = "delos.tests.\(UUID().uuidString)"
        let streams = StreamSettingsStore(suiteName: suite)
        var settings = StreamSettings(resolution: StreamResolution(width: 1920, height: 1080), fps: 60, bitrateKbps: 30_000)
        settings.codec = .hevc
        streams.save(settings, profile: "p")
        let game = GameSettingsStore(suiteName: suite)
        return (GameSettingsModel(hostID: "pc", app: app, profileID: "p", device: device, store: game, streams: streams), game, streams)
    }

    private func value(_ model: GameSettingsModel, _ id: String) -> String {
        GameSettingsModel.valueLabel(model.rows.first { $0.id == id }!)
    }

    @Test func theRowsAreTheStreamSettingsThatExistHereAndFollowTheProfile() {
        let (model, _, _) = make()
        // HDR needs an HDR display and a Main10 decoder, the built-in gyroscope rows a device gyroscope, the touchscreen rows a
        // touchscreen, the rumble rows of the device a motor and Picture in Picture its support; this device has none of them
        let shown = Set(model.rows.map(\.id))
        #expect(model.rows.map(\.id) == GameSettingsOverride.Key.allCases.map(\.rawValue).filter(shown.contains))
        #expect(model.rows.allSatisfy { $0.customLine == nil && $0.note == "From profile" })
        #expect(model.overrides.isEmpty)
        // Compact: the dock under the list says where the focused value comes from, so a plain row keeps only the bitrate's
        // recommendation (GameSettingsScreen.kt:336)
        let compact = model.rows(.stream, compact: true)
        #expect(compact.allSatisfy { $0.note == nil || $0.id == StreamSettingsForm.bitrate })
        #expect(compact.map(\.id) == model.rows(.stream).map(\.id))
    }

    @Test func eachTabShowsSettingsRowsInTheirSectionsLessTheAppWideOnes() {
        // A device with every capability: the per-game keys are exactly Settings' rows of the four tabs less APP_WIDE
        var full = StreamDevice(pixelWidth: 2796, pixelHeight: 1290, maxFramesPerSecond: 120, decodable: [.h264, .hevc, .hevcMain10],
                                hdrDisplay: true, cutoutFree: StreamResolution(width: 2440, height: 1288), touchscreen: true, deviceMotion: true, haptics: true, pictureInPicture: true,
                                dualSenseAudio: true)
        full.pyroWave = true
        let suite = "delos.tests.\(UUID().uuidString)"
        let model = GameSettingsModel(hostID: "pc", app: app, profileID: "p", device: full, store: GameSettingsStore(suiteName: suite),
                                      streams: StreamSettingsStore(suiteName: suite))
        // An app's settings list PyroWave's colour detail whatever the codec (GameSettingsScreen.kt:126)
        var form = StreamSettingsForm(settings: StreamSettings(), device: full)
        form.listsPyroWaveChroma = true
        for tab in GameSettingsModel.tabs {
            let settings = (form.nativeRows(tab) + form.catalogRows(tab)).groupedBySection().map(\.id)
                .filter { !GameSettingsModel.appWide.contains($0) }
            #expect(model.rows(tab).map(\.id) == settings, "\(tab)")
            // DELOS Geranos is off: its switch shows and its own rows do not
            let keys = GameSettingsModel.keys(tab).map(\.rawValue).filter { GeranosPrefs.shows($0, StreamSettings()) }
            #expect(model.rows(tab).map(\.id) == keys, "\(tab)")
        }
        #expect(GameSettingsModel.tabs == [.stream, .display, .audio, .controls])
        #expect(GameSettingsModel.step(.controls, by: 1) == .stream && GameSettingsModel.step(.stream, by: -1) == .controls)
    }

    @Test func aControlsRowIsCustomAndCountedOnItsTab() {
        let (model, _, streams) = make()
        #expect(model.step(SettingKey.flipFaceButtons.rawValue, by: 1))
        #expect(model.isCustom(SettingKey.flipFaceButtons.rawValue) && model.customCounts == [0, 0, 0, 1])
        #expect(!streams.load(profile: "p").bool(.flipFaceButtons))
        // A text row writes the app's value through the same rules as Settings
        #expect(model.setText(SettingKey.customRefreshRate.rawValue, "abc") != nil)
        #expect(model.setText(SettingKey.customRefreshRate.rawValue, "75") == nil)
        #expect(model.customCounts == [1, 0, 0, 1])
    }

    @Test func anEditMakesOnlyThatRowCustomAndStoresItForTheAppNotTheProfile() {
        let (model, game, streams) = make()
        let profileFPS = value(model, StreamSettingsForm.frameRate)
        #expect(model.step(StreamSettingsForm.frameRate, by: 1))
        #expect(model.overrides.keys == [.frameRate] && model.overrides.fps == 90)
        let row = model.rows.first { $0.id == StreamSettingsForm.frameRate }!
        #expect(row.customLine == "Profile: \(profileFPS)" && row.note == nil)
        #expect(model.isCustom(StreamSettingsForm.frameRate) && !model.isCustom(StreamSettingsForm.codec))
        #expect(value(model, StreamSettingsForm.frameRate) != profileFPS)
        // The profile is untouched; the app's entry is stored
        #expect(streams.load(profile: "p").fps == 60)
        #expect(game.load(profile: "p", hostID: "pc", appID: 7).fps == 90)
        #expect(game.load(profile: "p", hostID: "pc", appID: 8).isEmpty)
    }

    @Test func theBitrateAndTheAudioToggleAreOverridesToo() {
        let (model, _, _) = make()
        model.slide(to: 80_000)
        model.step(StreamSettingsForm.hostAudio, by: 1)
        #expect(model.overrides.bitrateKbps == 80_000 && model.overrides.playAudioOnHost == true)
        #expect(model.form.effectiveBitrate == 80_000)
        #expect(value(model, StreamSettingsForm.bitrate) == "80 Mbps")
        #expect(value(model, StreamSettingsForm.hostAudio) == "On")
    }

    @Test func aChoiceIsPickedFromItsList() {
        let (model, _, _) = make()
        let options = model.form.codecOptions
        let h264 = options.firstIndex { $0.value == .h264 }!
        model.pick(StreamSettingsForm.codec, option: h264)
        #expect(model.overrides.codec == .h264)
        // Picking what is already chosen changes nothing
        model.pick(StreamSettingsForm.codec, option: h264)
        #expect(model.overrides.keys == [.codec])
    }

    @Test func aProfileEditShowsThroughUntouchedRows() {
        let (model, _, streams) = make()
        model.step(StreamSettingsForm.codec, by: 1)
        var edited = streams.load(profile: "p")
        edited.bitrateKbps = 50_000
        streams.save(edited, profile: "p")
        let reopened = GameSettingsModel(hostID: "pc", app: app, profileID: "p", device: device, store: GameSettingsStore(suiteName: nil), streams: streams)
        #expect(reopened.form.effectiveBitrate == 50_000)
    }

    @Test func resettingARowOrAllFollowsTheProfileAgainAndUndoRestoresWhatWasRemoved() {
        let (model, game, _) = make()
        model.step(StreamSettingsForm.frameRate, by: 1)
        model.step(StreamSettingsForm.codec, by: 1)
        let backup = model.reset(StreamSettingsForm.frameRate)
        #expect(model.overrides.keys == [.codec] && !model.isCustom(StreamSettingsForm.frameRate))
        model.restore(backup)
        #expect(model.overrides.keys == [.frameRate, .codec])
        let all = model.resetAll()
        #expect(model.overrides.isEmpty && game.customApps(profile: "p", hostID: "pc").isEmpty)
        // Undo of Reset all, with a row changed meanwhile: that one is kept
        model.step(StreamSettingsForm.codec, by: -1)
        let changed = model.overrides.codec
        model.restore(all)
        #expect(model.overrides.fps == 90 && model.overrides.codec == changed)
    }

    @Test func theChipAndTheSummarySayHowMuchIsCustom() {
        #expect(GameSettingsText.customLabel(0) == "Follows your profile")
        #expect(GameSettingsText.customLabel(1) == "1 custom setting")
        #expect(GameSettingsText.customLabel(3) == "3 custom settings")
        #expect(GameSettingsText.summary([0, 0, 0, 0]) == "Change a row and it becomes custom for this app.")
        #expect(GameSettingsText.summary([2, 1, 0, 3]) == "2 on Stream · 1 on Display · 0 on Audio · 3 on Controls")
    }
}

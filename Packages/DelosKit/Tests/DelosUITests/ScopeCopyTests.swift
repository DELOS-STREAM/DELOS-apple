import DelosData
import Foundation
import Testing
@testable import DelosUI
#if DELOS_XBOX
import DelosXbox

/// "Use … also for" reaches only the platforms that offer the same value, and its Undo puts everything back (`ScopeCopyTest` of DELOS for Android).
@MainActor @Suite struct ScopeCopyTests {
    private let device = StreamDevice(pixelWidth: 1920, pixelHeight: 1080, maxFramesPerSecond: 120, decodable: [.h264, .hevc])
    private let store: StreamSettingsStore
    private let ps5: PlayStationSettings, ps4: PlayStationSettings, xbox: PlayStationSettings
    private let xboxPrefs: UserDefaults
    private let all: [PlatformSide] = [.pc, .playStation, .xbox]

    init() {
        func suite() -> UserDefaults { UserDefaults(suiteName: "scope-copy-\(UUID().uuidString)")! }
        let store = StreamSettingsStore(suiteName: "scope-copy-\(UUID().uuidString)"), prefs = suite()
        self.store = store
        xboxPrefs = prefs
        ps5 = PlayStationSettings(defaults: suite(), profileID: "p", streamStore: store)
        ps4 = PlayStationSettings(defaults: suite(), profileID: "p", streamStore: store)
        xbox = PlayStationSettings(defaults: prefs, profileID: "p", streamStore: store)
        ps5.set("list_resolution", .text("1920x1080"))
        ps4.set("list_resolution", .text("1280x720"))
    }

    private func copy(both: Bool = false) -> ScopeCopy {
        ScopeCopy.of(all, device: device, store: store, profileID: "p", open: nil, paired: both ? [true, false] : [true], playStation: { [ps5, ps4] in $0 ? ps5 : ps4 },
                     used: { _ in false }, xbox: { [xboxPrefs] in xboxPrefs })
    }

    private func answers(_ key: String, _ side: PlatformSide, _ value: StoredSetting, both: Bool = false) -> [String: ScopeCopy.Answer] {
        Dictionary(uniqueKeysWithValues: copy(both: both).lines(key, side: side, ps5: side == .playStation ? true : nil, value).map { ($0.place.name, $0.answer) })
    }

    @discardableResult private func give(_ key: String, _ side: PlatformSide, _ value: StoredSetting, both: Bool = false) -> () -> Void {
        let copy = copy(both: both)
        return copy.copy(copy.lines(key, side: side, ps5: side == .playStation ? true : nil, value))
    }

    @Test func aValueGoesWhereItIsOfferedAndAnotherOneIsHeld() {
        #expect(answers("seekbar_deadzone", .pc, .int(20), both: true) == ["PlayStation 5": .takes, "PlayStation 4": .takes, "XBOX": .takes])
        let held = [ps5, ps4, xbox].map { $0.stored("seekbar_deadzone") }
        let undo = give("seekbar_deadzone", .pc, .int(20), both: true)
        #expect([ps5, ps4, xbox].map { $0.stored("seekbar_deadzone") } == [.int(20), .int(20), .int(20)])
        #expect(Set(answers("seekbar_deadzone", .pc, .int(20), both: true).values) == [.same])
        undo()
        #expect([ps5, ps4, xbox].map { $0.stored("seekbar_deadzone") } == held)
        #expect(Set(answers("list_fps", .pc, .text("120")).values) == [.refuses], "120 pictures a second only a PC knows")
        #expect(Set(answers("list_fps", .playStation, .text("30")).values) == [.takes])
    }

    @Test func aConsoleWithAnAutomaticBitrateTakesNone() {
        let undo = give("seekbar_bitrate_kbps", .pc, .int(10_000))
        #expect(Set(answers("seekbar_bitrate_kbps", .pc, .int(10_000)).values) == [.refuses], "its stream would not ask for it")
        #expect([ps5, xbox].allSatisfy { $0.stored("seekbar_bitrate_kbps") == .int(20_000) })
        undo()
    }

    @Test func aSliderStaysInTheOthersRange() {
        for console in [ps5, xbox] { console.set("ps_auto_bitrate", .bool(false)) }
        #expect(answers("seekbar_bitrate_kbps", .pc, .int(45_000)) == ["PlayStation": .takes, "XBOX": .refuses], "an XBOX ends at 30 Mbps, a PlayStation at 50")
        #expect(answers("seekbar_bitrate_kbps", .pc, .int(90_000))["PlayStation"] == .refuses)
        ps5.set("ps_unlock_bitrate", .bool(true))
        #expect(answers("seekbar_bitrate_kbps", .pc, .int(90_000))["PlayStation"] == .takes)
    }

    @Test func aRowMayHaveAnotherKeyAndAnotherNameOfTheValueThere() {
        give("list_resolution", .playStation, .text("1280x720"), both: true)
        #expect(xboxPrefs.string(forKey: XboxPrefs.size) == "720")
        give(XboxPrefs.size, .xbox, .text("1080"))
        #expect(ps5.stored("list_resolution") == .text("1920x1080"))
        #expect(Set(answers(XboxPrefs.size, .xbox, .text(XboxPrefs.auto)).values) == [.refuses], "Auto exists only on an XBOX")
        #expect(Set(answers("checkbox_enable_hdr", .playStation, .bool(true), both: true).keys) == ["PC"], "a PS4 has no HDR row")
    }

    @Test func aCopyToThePcIsPutBackWhole() {
        let before = store.load(profile: "p")
        let undo = give("video_format", .playStation, .text("neverh265"))
        #expect(store.load(profile: "p").codec.rawValue == "neverh265")
        undo()
        #expect(store.load(profile: "p") == before)
    }

    @Test func aPlayStationIsTwoPlacesOnceBothModelsAreInUse() {
        #expect(ScopeCopy.models(paired: [], open: nil) { _ in false } == [true], "none yet: the PS5's settings are what a new one gets")
        #expect(ScopeCopy.models(paired: [false], open: nil) { _ in false } == [false])
        #expect(ScopeCopy.models(paired: [false], open: true) { _ in false } == [true, false])
        #expect(ScopeCopy.models(paired: [true], open: nil) { !$0 } == [true, false])
        let suite = "scope-copy-unused-\(UUID().uuidString)"
        #expect(!PlayStationSettings.used(ps5: false, ps4Suite: suite))
        #expect(UserDefaults.standard.persistentDomain(forName: suite) == nil, "asking for the places makes no settings of a PS4")
    }

    private func row(_ id: String, _ value: SettingValue = .toggle(true), label: String = "Name") -> SettingRow {
        SettingRow(id: id, tab: .controls, section: "", icon: "", label: label, value: value, help: "")
    }

    private func scoped(_ row: SettingRow, _ side: PlatformSide) -> SettingRow {
        var row = row
        row.scopes = SettingsScopes.badges(row.id, side, shown: all)
        return row
    }

    @Test func theBadgeAndTheSentenceSayWhoseValueItIs() {
        let rumble = scoped(row("checkbox_enable_rumble"), .xbox), clicks = scoped(row("ui_haptics"), .xbox)
        var entry = row("page:rumble", .action(label: nil))
        entry.scopes = SettingsScopes.badges(behind: [clicks, rumble])
        #expect(rumble.scopes == [.own(.xbox)] && clicks.scopes == [.global] && entry.scopes == [.own(.xbox), .global])
        func text(_ row: SettingRow, _ side: PlatformSide = .xbox) -> String? { SettingsScopes.line(row, side, shown: all)?.text }
        #expect(text(clicks) == "Applies to PC, PlayStation and XBOX.")
        #expect(text(rumble) == "Applies only to XBOX. PC and PlayStation have their own values.")
        #expect(text(entry) == "Some of it applies only to XBOX, some to every platform.")
        #expect(text(scoped(row("checkbox_use_virtual_display"), .pc), .pc)?.contains(L("settings_scope_nowhere_else")) == true)
        #expect(text(scoped(row("about_version", .info("1")), .pc), .pc) == "The same for PC, PlayStation and XBOX.")
        #expect(SettingsScopes.badges("checkbox_enable_rumble", .pc, shown: [.pc]).isEmpty, "an app with one platform says nothing")
    }

    @Test func holdingARowOffersItsValueToTheOthersWithUndo() throws {
        let key = "checkbox_flip_face_buttons", row = row(key)
        #expect(SettingsScopes.holds(row, .pc, shown: all))
        #expect(!SettingsScopes.holds(self.row("ui_sounds"), .pc, shown: all), "a shared row holds nothing to give")
        var said = "", undo: () -> Void = {}
        func more() throws -> RowMore { try #require(copy().more(row, side: .pc, ps5: nil, .bool(true)) { said = $0; undo = $1 }) }
        let first = try more()
        #expect(first.title == "Use On also for")
        #expect(first.places.map(\.label) == ["PlayStation", "XBOX"] && first.places.map(\.detail) == ["now Off", "now Off"])
        try #require(first.all).run()
        #expect([ps5, xbox].map { $0.stored(key) } == [.bool(true), .bool(true)])
        #expect(said == "Name: On for PlayStation and XBOX too")
        let after = try more()
        #expect(after.all == nil && after.places.allSatisfy { $0.done && $0.run == nil && $0.detail == "On" })
        undo()
        #expect([ps5, xbox].map { $0.stored(key) } == [.bool(false), .bool(false)])
    }

    /// The rows as Settings makes them: what an own row holds is offered, what every platform shares is not.
    @Test func theSettingsRowsSayWhatCanBeOffered() {
        let covers = CoversForm(enabled: false, automatic: false, pcName: nil), startup = StartupSetting(startup: Startup(), pcs: [])
        let appearance = AppearanceForm(appearance: Appearance()), form = StreamSettingsForm(settings: store.load(profile: "p"), device: device)
        #if os(macOS)
        var source = SettingsRowSource(appearance: appearance, form: form, covers: covers, startup: startup, diagnosticLogs: false, hintsReset: false, transport: .other,
                                       minute: 0, gpuRevision: 0, language: 0, updatesOn: false)
        #else
        var source = SettingsRowSource(appearance: appearance, form: form, covers: covers, startup: startup, diagnosticLogs: false, hintsReset: false, transport: .other,
                                       minute: 0, gpuRevision: 0)
        #endif
        func holds(_ id: String) -> Bool? { SettingsTab.on(.pc).flatMap(source.rows).first { $0.id == id }?.holds }
        source.shown = all
        #expect(holds("checkbox_flip_face_buttons") == true && holds("ui_sounds") == false)
        source.shown = [.pc]
        #expect(holds("checkbox_flip_face_buttons") == false, "nobody to offer it to")
    }

    /// The owner's case: the PS5 has the PC's size already, the PS4 still has another one.
    @Test func aRowNamesEveryPlaceWithWhatItHolds() throws {
        XboxPrefs.setSize(xboxPrefs, "1080")
        let row = row("list_resolution", .choice(label: "Native", options: ["Native"], selected: 0), label: "Resolution")
        var said = ""
        let copy = copy(both: true)
        let more = try #require(copy.more(row, side: .pc, ps5: nil, .text("1920x1080")) { message, _ in said = message })
        #expect(more.title == "Use 1080p also for" && more.all == nil)
        #expect(more.places.map(\.label) == ["PlayStation 5", "PlayStation 4", "XBOX"])
        #expect(more.places.map(\.detail) == ["1080p", "now 720p", "1080p"] && more.places.map(\.done) == [true, false, true])
        more.places[1].run?()
        #expect(ps4.stored("list_resolution") == .text("1920x1080"))
        #expect(said == "Resolution: 1080p for PlayStation 4 too")
        let large = try #require(copy.more(row, side: .pc, ps5: nil, .text("2560x1440")) { _, _ in })
        #expect(large.places[0].label == "PlayStation 5 does not offer 1440p" && large.places[0].run == nil && !large.places[0].done)
        #expect(copy.more(row, side: .playStation, ps5: false, .text("1280x720")) { _, _ in }?.places.map(\.label) == ["PC", "PlayStation 5", "XBOX"])
    }
}
#endif

#if os(macOS)
import AppKit
import DelosData
import DelosHost
import DelosInput
import DelosPlayStation
#if DELOS_XBOX
import DelosXbox
#endif
import SwiftUI
import Testing
@testable import DelosUI

/// A view that holds a row's view reads the row's parts with its own environment.
extension SettingRowView: DynamicProperty {}

/// The app's texts in another language while ``now`` says so; every other test keeps its own.
private final class SpokenBundle: Bundle, @unchecked Sendable {
    @TaskLocal static var now: String?

    override func localizedString(forKey key: String, value: String?, table: String?) -> String {
        guard let now = Self.now, let path = path(forResource: now, ofType: "lproj"), let spoken = Bundle(path: path) else {
            return super.localizedString(forKey: key, value: value, table: table)
        }
        return spoken.localizedString(forKey: key, value: value, table: table)
    }
}

/// A narrow settings list stacks as a whole (lead's decision 2026-12-19; `RowStackTest` of DELOS for Android): one value row that has to
/// stack makes every value row stack, a list where all of them fit stays on one line. Which it is, is worked out from the rows
/// (``RowWidths``) and has to be what the drawn names and values say.
@MainActor @Suite(.serialized) struct RowStackTests {
    struct Screen: Sendable, CustomTestStringConvertible {
        let name: String, size: CGSize
        var safe = EdgeInsets(), sizing = StageSizing(), pixels = 3.0
        var testDescription: String { name }

        @MainActor func stage(_ size: Double) -> Stage {
            Stage(size: self.size, safeArea: safe, sizing: StageSizing(mmPerPoint: sizing.mmPerPoint, size: size, fitShare: sizing.fitShare))
        }

        init(_ device: TestDevice, pixels: Double) { (name, size, safe, sizing, self.pixels) = (device.name, device.size, device.safe, device.sizing, pixels) }
    }

    nonisolated static let screens = [Screen(TestDevice.all[2], pixels: 3), Screen(LongRowTests.small, pixels: 3), Screen(TestDevice.all[3], pixels: 3),
                                      Screen(TestDevice.all[0], pixels: 2), Screen(TestDevice.all[1], pixels: 2)]
    nonisolated static let languages = ["en", "de", "cs", "ja"]
    private static let sizes = [0.75, 1, 1.25]

    // MARK: The rows

    private static let phone = StreamDevice(pixelWidth: 2796, pixelHeight: 1290, maxFramesPerSecond: 120, decodable: [.h264, .hevc], touchscreen: true, trackpad: true,
                                            deviceMotion: true, haptics: true)

    /// The consoles' settings: both PlayStation models and, in a build with it, an XBOX signed in.
    private func consoles(_ fixture: ShellFixture, _ defaults: UserDefaults) -> [ConsoleSettings] {
        let own = [true, false].map { ConsoleSettings.playStation(ps5: $0, settings: fixture.playStationSettings, actions: fixture.actions, supportsHDR: true) }
        #if DELOS_XBOX
        let settings = PlayStationSettings(defaults: defaults), world = XboxWorld(XboxFakes("ready", walk: false), preview: true, cloud: true)
        return own + [ConsoleSettings(.xbox, settings: settings, actions: fixture.actions, supportsHDR: false) { XboxSettings.kind(world, settings, defaults, fixture.actions, $0) }]
        #else
        return own
        #endif
    }

    /// Every row of every tab and subpage of every side, as its list has it.
    private func rows(_ consoles: [ConsoleSettings]) -> [SettingRow] {
        var settings = StreamSettings()
        settings.set(.geranos, .bool(true))
        let form = StreamSettingsForm(settings: settings, device: Self.phone)
        var source = SettingsRowSource(
            appearance: AppearanceForm(appearance: Appearance(), canVibrate: true), form: form, covers: CoversForm(enabled: true, automatic: true, pcName: "Meiton-PC"),
            startup: StartupSetting(startup: Startup(), pcs: [("a", "Meiton-PC"), ("b", "Living room")]), diagnosticLogs: true, hintsReset: false,
            transport: .wifi, minute: 0, gpuRevision: 0, language: 0, updatesOn: true, updateStatus: nil)
        source.shown = PlatformSide.allCases
        let sources = [source] + consoles.map { console in
            var source = source
            source.console = console.rows(console.form(device: Self.phone), status: StatusInks())
            return source
        }
        return sources.flatMap { source in
            SettingsTab.on(source.side).flatMap { tab in
                let rows = source.rows(tab), pages = ControlsPages.of(tab, source.side)
                return ([nil] + pages.map(\.id)).flatMap { PagedRows(rows, pages: pages, page: $0, open: true).whole }
            }
        }
    }

    /// The texts of [language] by the English ones: for what the app reads once and keeps (the catalog's names, the XBOX part's texts).
    private func dictionary(_ language: String) throws -> [String: String] {
        func table(_ language: String) throws -> [String: String] {
            let url = try #require(Bundle.module.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language))
            var texts = try #require(NSDictionary(contentsOf: url) as? [String: Any]).compactMapValues { $0 as? String }
            #if DELOS_XBOX
            texts.merge(XboxTexts.texts(language)) { own, _ in own }
            #endif
            return texts
        }
        let spoken = try table(language)
        return Dictionary(try table("en").compactMap { key, text in spoken[key].map { (text, $0) } }) { first, _ in first }
    }

    private func translated(_ row: SettingRow, _ texts: [String: String]) -> SettingRow {
        func said(_ text: String) -> String { texts[text] ?? text }
        let value: SettingValue = switch row.value {
        case let .choice(label, options, selected): .choice(label: said(label), options: options, selected: selected)
        case .action(let label): .action(label: label.map(said))
        case let .list(label, reading): .list(label: said(label), reading: reading)
        case .info(let text): .info(said(text))
        default: row.value
        }
        var new = SettingRow(id: row.id, tab: row.tab, section: row.section, icon: row.icon, label: said(row.label), value: value, help: "")
        (new.swatch, new.enabled, new.attached, new.gpuFit, new.progress) = (row.swatch, row.enabled, row.attached, row.gpuFit, row.progress)
        (new.line, new.scopes, new.inset) = (row.line, row.scopes, row.inset)
        return new
    }

    /// Rows with what the lists above may not have at the moment: every kind of value with every mark a row can carry.
    private var made: [SettingRow] {
        let values: [SettingValue] = [
            .toggle(true), .choice(label: "Balanced", options: ["Balanced"], selected: 0), .choice(label: "", options: [""], selected: 0),
            .slider(value: 20, range: 0...100, step: 5, divisor: 1, unit: " %"), .action(label: nil), .action(label: "Added"), .text(""), .text("2560x1440"),
            .text("A value longer than the room a row has for it"), .appSettings(language: "日本語"), .list(label: "Frankfurt", reading: nil),
            .list(label: "Frankfurt", reading: Reading(text: "14 ms", widest: ["000 ms", "—"])), .list(label: "Oslo", reading: Reading(text: nil, widest: ["1111 ms"])),
            .info("1.7.2 (10702)"), .info("Two\nlines of text"),
        ]
        return values.flatMap { value in
            ["list_frame_generation", "edit_diy_w_h", "plain"].flatMap { id in
                (0..<5).map { mark in
                    var row = SettingRow(id: id, tab: .stream, section: "", icon: Symbols.tune, label: "To AVAIL 1111", value: value, help: "")
                    switch mark {
                    case 1: (row.swatch, row.attached, row.scopes) = (StatusInks().ok, true, [.global, .own(.playStation)])
                    case 2: (row.customLine, row.gpuFit, row.progress) = ("Profile: 20 Mbps", GpuFitNote(state: .fits, text: ""), 0.4)
                    case 3: (row.inset, row.line, row.enabled) = (true, "A second line that is longer than the name over it", false)
                    case 4: (row.note, row.impact) = ("A note", SettingImpact(gpu: .low, latency: .medium, network: .high))
                    default: break
                    }
                    return row
                }
            }
        }
    }

    // MARK: Drawn

    private struct DrawnName: View {
        let row: SettingRowView
        var body: some View { row.name }
    }

    private struct DrawnValue: View {
        let row: SettingRowView
        var body: some View { row.valueLine(row.value) }
    }

    /// Writes down how large its subviews are by nature.
    private struct Ruler: Layout {
        final class Reading: @unchecked Sendable { var sizes: [CGSize] = [] }
        let reading: Reading

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            reading.sizes = subviews.map { $0.sizeThatFits(.unspecified) }
            return .zero
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}
    }

    private func drawn(_ rows: [SettingRow], stage: Stage, pixels: Double, locale: Locale) -> [(name: Double, value: Double)] {
        let reading = Ruler.Reading()
        let host = NSHostingView(rootView: Ruler(reading: reading) {
            ForEach(rows.indices, id: \.self) { index in
                let row = SettingRowView(row: rows[index], focused: false, onReset: {})
                DrawnName(row: row)
                DrawnValue(row: row)
            }
        }
        .environment(\.stage, stage).environment(\.rowStack, .beside).environment(\.displayScale, pixels).environment(\.locale, locale))
        host.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        host.layoutSubtreeIfNeeded()
        let widths = reading.sizes.map { Double($0.width) }
        return stride(from: 0, to: widths.count - 1, by: 2).map { (widths[$0], widths[$0 + 1]) }
    }

    /// Compares what ``RowWidths`` says of [rows] with what is drawn. Returns how many of them have to stack.
    private func compare(_ rows: [SettingRow], _ screen: Screen, size: Double, language: String) -> Int {
        let stage = screen.stage(size), locale = Locale(identifier: language), width = SettingsFit.rowWidth(stage)
        let widths = RowWidths(stage: stage, displayScale: screen.pixels, locale: locale), drawn = drawn(rows, stage: stage, pixels: screen.pixels, locale: locale)
        #expect(drawn.count == rows.count)
        var stacked = 0
        for (row, natural) in zip(rows, drawn) {
            let place = "\(row.id) “\(row.label)” in \(language) on \(screen.name) at \(size)"
            #expect(abs(widths.name(row) - natural.name) < 0.01, "\(place): the name \(widths.name(row)), drawn \(natural.name)")
            #expect(abs(widths.value(row) - natural.value) < 0.01, "\(place): \(row.value) \(widths.value(row)), drawn \(natural.value)")
            let has = !row.value.wrapsName
                && RowValueFit.under(room: widths.room(row, width: width), name: natural.name, value: natural.value, gap: stage.cpx(RowValueFit.gap))
            #expect(widths.stacks(row, width: width) == has, "\(place)")
            if has { stacked += 1 }
        }
        return stacked
    }

    @Test(arguments: screens, languages) func everyRowStacksWhereItsDrawnPartsDoNotFit(screen: Screen, language: String) throws {
        _ = DelosFonts.register()
        object_setClass(Bundle.module, SpokenBundle.self)
        let suite = "row-stack-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let consoles = consoles(ShellFixture(), defaults)
        // What the app keeps of its texts for good is made in the tests' own language
        let own = rows(consoles)
        let texts = try dictionary(language), rows = SpokenBundle.$now.withValue(language) { rows(consoles) }.map { translated($0, texts) }
        #expect(own.count == rows.count && rows.count > 200)
        if language != "en" { #expect(zip(own, rows).count { $0.label != $1.label } > rows.count * 3 / 4, "the rows speak \(language)") }
        var unique: [SettingRow] = []
        for row in rows where !unique.contains(where: { $0.label == row.label && $0.value == row.value && $0.scopes == row.scopes && $0.inset == row.inset }) { unique.append(row) }
        SpokenBundle.$now.withValue(language) {
            for size in Self.sizes { _ = compare(unique, screen, size: size, language: language) }
        }
    }

    @Test(arguments: screens) func everyKindOfValueAndMarkIsAsWideAsItIsDrawn(screen: Screen) {
        _ = DelosFonts.register()
        let stacked = Self.sizes.map { compare(made, screen, size: $0, language: "en") }
        #expect(stacked.allSatisfy { $0 < made.count }, "\(stacked)")
    }

    // MARK: The list

    private func row(_ id: String, _ label: String, _ value: SettingValue) -> SettingRow {
        SettingRow(id: id, tab: .stream, section: "", icon: "", label: label, value: value, help: "")
    }

    @Test func oneRowThatHasToStackStacksTheList() {
        _ = DelosFonts.register()
        let widths = RowWidths(stage: Self.screens[0].stage(1), displayScale: 3), width = SettingsFit.rowWidth(widths.stage)
        func choice(_ label: String) -> SettingValue { .choice(label: label, options: [label], selected: 0) }
        let short = row("a", "Picture fit", choice("Fit")), other = row("b", "Codec", choice("HEVC"))
        let long = row("c", "Leistungsstatistiken beim Streamen anzeigen", choice("Ausgewogen (Flüssigkeit bevorzugen)"))
        #expect(widths.stack([short, other], width: width) == .beside && widths.stack([], width: width) == .beside)
        #expect(widths.stack([short, long, other], width: width) == .stacked)
        // A switch and an action's chevron stay at the right, however long the name
        let name = String(repeating: "A long name ", count: 12)
        #expect(widths.stack([short, row("d", name, .toggle(true)), row("e", name, .action(label: "Added"))], width: width) == .beside)
    }

    /// The width the decision counts with is the one the lists give their rows.
    @Test(arguments: ["Settings", "an app's settings", "Debug info"]) func theRowsAreAsWideAsTheirListIsCounted(list: String) async throws {
        let shell = ShellHarness(device: TestDevice.all[2], root: .settings), game = list == "an app's settings"
        if game { await shell.open(.appSettings(hostID: ShellFixture.hostID, appID: ShellFixture.library[2].id)) }
        if list == "Debug info" { await shell.open(.debugInfo) }
        let stage = shell.host.stage, wide = SettingsFit.rowWidth(stage) + (game ? SettingsRowsRoom.side : 0)
        let frames = await shell.host.settle(shell.navigator.focus, atLeast: 6)
        let rows = frames.filter { abs($0.value.width - stage.px(wide)) < 0.5 }
        #expect(rows.count >= 4, "\(stage.px(wide)) in \(frames.mapValues(\.width))")
    }

    // MARK: The row's layout

    /// The layout keeps what it measured only as long as its parts stay the same.
    @Test func aRowFollowsItsParts() {
        struct Row: View {
            let lines: Double, value: Double, reading: Ruler.Reading
            var body: some View {
                Ruler(reading: reading) {
                    RowBodyLayout(gap: 10, chipsGap: 4, noteGap: 4) {
                        Color.clear.frame(width: 0, height: 0)
                        Color.clear.frame(width: 100, height: 20 * lines)
                        Color.clear.frame(width: value, height: 20)
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
            }
        }
        let reading = Ruler.Reading(), host = NSHostingView(rootView: Row(lines: 1, value: 40, reading: reading))
        host.frame = CGRect(x: 0, y: 0, width: 400, height: 100)
        host.layoutSubtreeIfNeeded()
        #expect(reading.sizes == [CGSize(width: 150, height: 20)])
        host.rootView = Row(lines: 2, value: 90, reading: reading)
        host.layoutSubtreeIfNeeded()
        #expect(reading.sizes == [CGSize(width: 200, height: 40)])
    }
}
#endif

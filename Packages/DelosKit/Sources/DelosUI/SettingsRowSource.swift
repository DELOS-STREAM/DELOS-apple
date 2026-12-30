import DelosData
import DelosHost
import Foundation

/// Everything the rows of Settings are made from, as plain values: equal sources make equal rows, so a tab's rows are made once per
/// change (``SettingsRowCache``), and all of them can be made off the main thread, for the search (``SettingsSearchModel``).
struct SettingsRowSource: Equatable, Sendable {
    var appearance: AppearanceForm
    /// The stream settings with what the rows show beside them: the benchmark under way, the audio output now.
    var form: StreamSettingsForm
    var covers: CoversForm
    var startup: StartupSetting
    var diagnosticLogs: Bool
    var hintsReset: Bool
    /// The log to share is being put together.
    var readingLog = false
    /// The next PC stream is a stream test.
    var streamTest = false
    /// The PC the link guidance talks about, and the guidance for it and the profile's stream.
    var linkHost: HostRecord?
    var guidance: LinkGuidance?
    var transport: LinkTransport
    /// The time in whole minutes: how long ago the link was tested.
    var minute: Int64
    /// ``GpuFitRunner/revision``: the rows read the stored GPU measurements themselves.
    var gpuRevision: Int
    #if os(macOS)
    var language: Int
    var updatesOn: Bool
    var updateStatus: String?
    #endif
    /// A console's rows in place of the PC's own ones; nil: the settings of a PC.
    var console: ConsoleRows?

    /// The platforms this app shows.
    var shown: [PlatformSide] = []

    var side: PlatformSide { console?.side ?? .pc }

    /// The rows of [tab] in Android's order (`nativeSettings` + the catalog), each section's rows together; the link
    /// guidance's rows follow the bitrate row.
    func rows(_ tab: SettingsTab) -> [SettingRow] {
        made(tab).map { row in
            var row = row
            row.scopes = SettingsScopes.badges(row.id, side, shown: shown)
            row.holds = SettingsScopes.holds(row, side, shown: shown)
            return row
        }
    }

    private func made(_ tab: SettingsTab) -> [SettingRow] {
        guard let console else { return (appearance.rows(tab) + shellRows(tab) + catalogRows(tab)).groupedBySection() }
        // What every platform shares, but for the stream settings a console may still keep a value of (``ConsoleStorage``)
        let global = (appearance.rows(tab) + shellRows(tab) + languageRows(tab) + DebugInfoSetting.rows(tab)).filter { row in
            SettingScopes.global(row.id) && !ConsoleStorage.shared.contains { $0.rawValue == row.id }
        }
        return (global + console.rows(tab)).groupedBySection()
    }

    /// The rows of every tab, which the search looks through, tab by tab; a subpage's entry before the rows, and where they stand for their section.
    func allRows() -> [SettingRow] { SettingsTab.on(side).flatMap { PagedRows.searched(rows($0), ControlsPages.of($0, side)) } }

    /// The shell's own rows of [tab] besides the appearance (the rest of `nativeSettings`).
    private func shellRows(_ tab: SettingsTab) -> [SettingRow] {
        form.nativeRows(tab) + DeviceBenchmarkSetting.rows(tab, offered: form.device.upscaler) + startup.rows(tab)
            + DevicesSetting.rows(tab) + covers.rows(tab)
            + AboutSetting.rows(tab, diagnosticLogs: diagnosticLogs, hintsReset: hintsReset)
            + DiagnosticsActions.rows(tab, reading: readingLog, armed: streamTest) + updateRows(tab) + GameDataSetting.rows(tab)
    }

    /// About > Updates: DELOS for Mac only (iPhone, iPad and Apple TV update through the App Store and TestFlight).
    private func updateRows(_ tab: SettingsTab) -> [SettingRow] {
        #if os(macOS)
        UpdateSetting.rows(tab, enabled: updatesOn, status: updateStatus)
        #else
        []
        #endif
    }

    /// The stream settings' rows of [tab] (the catalog), with the link guidance's rows after the bitrate row.
    private func catalogRows(_ tab: SettingsTab) -> [SettingRow] {
        LinkGuidanceRows.apply(form.catalogRows(tab), guidance: guidance, host: linkHost, form: form, nowMs: minute * 60_000, transport: transport)
            + languageRows(tab) + DebugInfoSetting.rows(tab)
    }

    private func languageRows(_ tab: SettingsTab) -> [SettingRow] {
        #if os(macOS)
        MacAppLanguageSetting.rows(tab, selected: language)
        #else
        AppLanguageSetting.rows(tab)
        #endif
    }
}

/// The rows of each tab made last, kept while their source is the same: the screen, a press and a move of the focus ask for them, and
/// making a tab's rows reads every setting, its texts and the stored GPU measurements.
@MainActor
final class SettingsRowCache {
    private var source: SettingsRowSource?
    private var tabs: [SettingsTab: [SettingRow]] = [:]

    func rows(_ tab: SettingsTab, of source: SettingsRowSource) -> [SettingRow] {
        if source != self.source {
            self.source = source
            tabs = [:]
        }
        if let rows = tabs[tab] { return rows }
        BodyCount.note("tab rows built")
        let rows = source.rows(tab)
        tabs[tab] = rows
        return rows
    }
}

import Combine
import DelosCore
import DelosData
import DelosInput
import DelosMedia
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Debug info (Settings → About → Debug info; `DebugInfoScreen` of DELOS for Android), in the style of the settings: the device
/// (its system, kernel, model and vibration motor), its displays, the diagnostic log (a preview of exactly what a problem report
/// contains, Report, Share, Copy summary and Clear; docs/DIAGNOSTICS.md), the haptic capabilities and the vibration and rumble
/// tests (``DebugRumbleLab``), the on-screen controls' preview and every connected controller. The panel on the right shows the
/// focused row's description and its technical details; on a compact stage it is a dock under the list.
///
/// Controller: up and down move between the rows, left and right change a slider or switch, A runs the row, B goes back.
/// Touch: a tap focuses a row, a tap on the focused row runs it; a row that only runs something runs at once.
struct DebugInfoScreen: View {
    let profileID: String
    let focus: FocusModel
    let navigator: Navigator
    let feedback: Feedback?
    let actions: ShellActions
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @Environment(\.scenePhase) private var scenePhase
    @State private var lab: DebugRumbleLab?
    /// The diagnostic report exactly as it would be shared now; nil while it is being built.
    @State private var report: DiagnosticReport?
    @State private var reportRun = 0
    @State private var displays = DisplayFacts.all()
    @State private var rendererPreference = RendererChoice.read()
    @State private var rendererPopup: RowPopupState?
    @State private var rendererRowFrame = CGRect.zero
    private static let rendererSpace = "debug-info-renderer"

    private var export: DiagnosticsExport {
        DiagnosticsExport(hosts: actions.hosts, profiles: actions.profiles, artwork: actions.artwork)
    }

    private var rows: [DebugRow] {
        let all = deviceRows + displayRows + diagnosticRows + (lab?.rows() ?? []) + oscRows
        // The lab's controllers come after the on-screen controls, as on Android: the sections in their order, each row kept in place
        return DebugSection.allCases.flatMap { section in all.filter { $0.section == section } }
    }

    private var focusedRow: DebugRow? { rows.first { focus.focused == AnyHashable($0.id) } }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay {
                if let popup = rendererPopup {
                    RowPopover(row: rendererPreference.row.settingRow, kind: popup.kind, focus: popup.focus,
                               anchor: rendererRowFrame, slider: popup.slider, onPick: pickRenderer, onClose: closeRendererPopup)
                }
            }
            .coordinateSpace(.named(Self.rendererSpace))
            .screenModal(rendererPopup?.focus)
            .onAppear {
                navigator.takeInput(focus) { command in capture(command) }
                if lab == nil { lab = DebugRumbleLab(profileID: profileID, toasts: actions.toasts) }
                // The first row, every time the screen opens (Android's first-row request): the rows register their frames
                // before this runs, and the first one to report would otherwise keep the focus, possibly far down the list. Back
                // from a screen over this one (a log's QR code) the focus is on the row that opened it
                if !focus.returning, let first = rows.first { focus.focus(AnyHashable(first.id)) }
            }
            .onDisappear {
                navigator.releaseInput(focus)
                lab?.stopAll()
            }
            .task(id: reportRun) { report = await export.report() }
            // A continuous test repeats until it is cancelled, so it must not go on while the app is in the background
            .onChange(of: scenePhase) { _, now in if now != .active { lab?.stopAll() } }
            .onChange(of: focus.focused, initial: true) {
                updateHints()
            }
            .onChange(of: rendererPopup?.kind) { updateHints() }
            .onReceive(Self.displaysChanged) { _ in displays = DisplayFacts.all() }
    }

    /// A display connected, removed or changed.
    #if os(macOS)
    private static var displaysChanged: NotificationCenter.Publisher {
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
    }
    #else
    private static var displaysChanged: Publishers.Merge3<NotificationCenter.Publisher, NotificationCenter.Publisher, NotificationCenter.Publisher> {
        let center = NotificationCenter.default
        return Publishers.Merge3(center.publisher(for: UIScene.willConnectNotification), center.publisher(for: UIScene.didDisconnectNotification),
                                 center.publisher(for: UIScreen.modeDidChangeNotification))
    }
    #endif

    // MARK: Rows

    private var deviceRows: [DebugRow] {
        let kernel = DeviceFacts.kernel
        let system = DeviceFacts.system
        let name = system.components(separatedBy: " ").first ?? system
        let version = system.dropFirst(name.count).trimmingCharacters(in: .whitespaces)
        let motor = DeviceHardware.haptics
        return [
            DebugRow(id: "system", section: .device, icon: Symbols.version, label: name,
                value: .info("\(version) · \(DeviceFacts.systemBuild)"), description: L("debug_system_description")),
            DebugRow(id: "kernel", section: .device, icon: Symbols.memory, label: L("debug_kernel_label"), value: .info(kernel.version),
                description: L("debug_kernel_description_darwin"), details: kernel.full),
            DebugRow(id: "model", section: .device, icon: Symbols.deviceModel, label: L("debug_model_label"),
                value: .info("\(DeviceFacts.kind) · \(DeviceFacts.model)"), description: L("debug_model_description"),
                details: L("debug_model_details_apple", DeviceFacts.model, DeviceFacts.chip, DeviceFacts.systemBuild)),
            DebugRow(id: "motor", section: .device, icon: Symbols.vibration, label: L("debug_motor_label"),
                value: .info(motor ? L("debug_yes") : L("debug_no")),
                description: motor ? L("debug_motor_yes_description") : L("debug_motor_no_description")),
        ]
    }

    private var displayRows: [DebugRow] {
        displays.map { display in
            DebugRow(id: "display_\(display.id)", section: .displays, icon: Symbols.monitor, label: display.name,
                value: .info(display.role == .main ? L("debug_display_role_main") : L("debug_display_role_external")),
                description: display.role == .main ? L("debug_display_main_description") : L("debug_display_external_description"),
                details: display.details)
        }
    }

    private var diagnosticRows: [DebugRow] {
        let handOver = DiagnosticsExport.canHandOver
        let unavailable = L("debug_unavailable_tv")
        // An Apple TV has no app to share with: the log goes to the report service and the phone opens it from a QR code
        let uploads = !handOver && ReportUploader.shared.enabled
        let share = handOver ? L("debug_share_description_apple") : uploads ? L("debug_share_description_tv") : unavailable
        var rows = [
            // The tests and the report above the log: a D-pad scrolls through the log's whole preview before it leaves that row
            InterfaceTest.fullRow,
            InterfaceTest.row,
            StreamTest.shared.row,
        ]
        // Only in a build with the report service: without it the log leaves the device through Share alone
        if ReportUploader.shared.enabled {
            #if os(tvOS)
            let reportNote = L("shell_problem_note_upload_tv")
            #else
            let reportNote = L("shell_problem_note_upload")
            #endif
            rows.append(DebugRow(id: "diag_report", section: .diagnostics, icon: Symbols.reportIssue, label: L("debug_report_label"),
                value: .action(label: nil), description: reportNote))
            if DiagnosticsExport.saveFolder != nil {
                #if os(iOS)
                let saveNote = L("debug_report_save_description_files")
                #else
                let saveNote = L("debug_report_save_description")
                #endif
                rows.append(DebugRow(id: "diag_report_save", section: .diagnostics, icon: Symbols.download, label: ReportOutcomeText.saveLabel,
                    value: .action(label: nil), description: saveNote))
            }
        }
        let logRow = DebugRow(id: "diag_log", section: .diagnostics, icon: Symbols.diagnosticLogs, label: L("debug_log_label"), value: .info(logValue),
            description: L("debug_log_description"), details: report.map(preview) ?? L("debug_log_preview_reading"))
        let shareRow = DebugRow(id: "diag_share", section: .diagnostics, icon: Symbols.shareLog, label: L("debug_share_label"), value: .action(label: nil),
            description: share, enabled: handOver || uploads)
        // An Apple TV has only the D-pad: Share stands above the log there too
        rows += uploads ? [shareRow, logRow] : [logRow, shareRow]
        rows += [
            DebugRow(id: "diag_copy", section: .diagnostics, icon: Symbols.copySummary, label: L("debug_copy_label"), value: .action(label: nil),
                description: handOver ? L("debug_copy_description") : unavailable, enabled: handOver),
            DebugRow(id: "diag_clear", section: .diagnostics, icon: Symbols.delete, label: L("debug_clear_label"), value: .action(label: nil),
                description: L("debug_clear_description")),
            // What the last stream of this session encrypted (the PC decides about video and audio)
            DebugRow(id: "stream_encryption", section: .diagnostics, icon: Symbols.key, label: L("stream_encryption_label"),
                value: .info(StreamEncryption.last.map(Self.encryptionText) ?? L("stream_encryption_none")),
                description: L("stream_encryption_description")),
            rendererPreference.row,
        ]
        #if DEBUG
        // Debug builds only (never in a release build): the way to see the crash capture and the report card work
        rows.append(DebugRow(id: "diag_test_crash", section: .diagnostics, icon: Symbols.testCrash, label: "Trigger test crash", // l10n-ignore
            value: .action(label: nil), description: "Debug builds only. Crashes Delos on purpose; the next start offers the problem report, once.")) // l10n-ignore
        #endif
        return rows
    }

    /// The on-screen controls exist on a touchscreen only.
    private var oscRows: [DebugRow] {
        guard DeviceHardware.touchscreen else { return [] }
        return [DebugRow(id: "osc_preview", section: .onScreenControls, icon: Symbols.joystick, label: L("debug_osc_label"),
            value: .action(label: nil), description: L("debug_osc_description"))]
    }

    /// "212 KB, 1,904 log lines", "Reading…" while it is built, "Off" when nothing is kept.
    private var logValue: String {
        guard let report else { return L("debug_log_reading") }
        if !DiagLog.isEnabled && report.logLines == 0 { return L("debug_log_off") }
        let lines = report.logLines.formatted(.number.locale(.current))
        return LPlural("debug_log_size", report.logLines, DiagnosticReport.sizeText(report.bytes, locale: .current), lines)
    }

    /// The header, the device block and the newest 40 lines; the note about the hidden lines in the user's language.
    private func preview(_ report: DiagnosticReport) -> String {
        #if os(tvOS)
        // A short one: the D-pad scrolls through all of it before it leaves the row, and a test's lines are hundreds of characters
        // long, too tall together for the panel to draw (DELOS-apple#106)
        guard let parts = report.preview(tailLines: 8) else { return report.text }
        let tail = parts.tail.map { $0.count > 160 ? $0.prefix(160) + "…" : $0 }
        #else
        guard let parts = report.preview() else { return report.text }
        let tail = parts.tail
        #endif
        return (parts.head + [LPlural("diag_preview_hidden_lines", parts.hidden)] + tail).joined(separator: "\n")
    }

    private static func encryptionText(_ encryption: StreamEncryption) -> String {
        func word(_ value: Bool?) -> String {
            switch value {
            case true?: L("common_on")
            case false?: L("common_off")
            case nil: L("stream_encryption_unknown")
            }
        }
        return L("stream_encryption_value", word(encryption.video), word(encryption.audio), word(encryption.control))
    }

    // MARK: Actions

    private func activate(_ row: DebugRow) {
        guard row.enabled else {
            feedback?.play(.error)
            return
        }
        switch row.id {
        case RendererChoice.rowID:
            feedback?.play(.open)
            rendererPopup = RowPopupState.open(row.settingRow) { _ in }
        case "diag_report": reportNow(.upload)
        case "diag_report_save": reportNow(.save)
        case "diag_share": shareLog()
        case "diag_copy": copySummary()
        case "diag_clear": clearLogs()
        case StreamTest.rowID: toggleStreamTest()
        case "osc_preview": go { navigator.push(.oscPreview) }
        case InterfaceTest.fullRowID: actions.interfaceTest.startFull()
        case InterfaceTest.rowID: actions.interfaceTest.start()
        #if DEBUG
        case "diag_test_crash": fatalError("Test crash from Debug info") // l10n-ignore
        #endif
        default:
            if lab?.activate(row.id) == true { return }
        }
    }

    /// Arms the next PC stream as a stream test, or not; its results go into the log, so it needs one.
    private func toggleStreamTest() {
        let test = StreamTest.shared
        guard test.armed || DiagLog.isEnabled else {
            feedback?.play(.error)
            actions.toasts.show(L("stream_test_needs_logs"), icon: Symbols.warning)
            return
        }
        test.toggle()
        actions.toasts.show(L(test.armed ? "stream_test_armed_toast" : "stream_test_off_toast"),
                            icon: test.armed ? Symbols.checkCircle : Symbols.info)
    }

    private func pickRenderer(_ index: Int) {
        let options = RendererChoice.allCases
        guard options.indices.contains(index) else { return }
        let preference = options[index]
        preference.store()
        rendererPreference = preference
        closeRendererPopup()
    }

    private func closeRendererPopup() {
        feedback?.play(.menuClose)
        withAnimation(.easeOut(duration: 0.2)) { rendererPopup = nil }
    }

    private func updateHints() {
        navigator.setHints(ScreenHints(adjustable: ShellHints.adjustable(focusedRow.map(\.settingRow)),
                                       rowPopup: rendererPopup?.kind), from: focus)
    }

    /// A report the user started here: the same two ways as the problem card, without a detected problem.
    private func reportNow(_ mode: ReportMode) {
        let export = export
        let toasts = actions.toasts
        Task {
            let sending = mode == .upload ? toasts.show(ReportOutcomeText.uploading, icon: Symbols.reportIssue) : nil
            let result = await export.submit(problem: nil, mode: mode)
            await DiagnosticsExport.follow(result, sending: sending, toasts: toasts, feedback: feedback, onCode: show)
        }
    }

    /// The page with [code] over this screen; not once the user has left it (Android: the upload's scope ends with the screen).
    private func show(_ code: ReportCode) {
        guard navigator.current == .debugInfo else { return }
        go { navigator.push(.reportCode(code)) }
    }

    private func shareLog() {
        let export = export
        let ready = report
        let toasts = actions.toasts
        Task {
            let text = if let ready { ready } else { await export.report() }
            guard DiagnosticsExport.canHandOver else {
                let sending = toasts.show(ReportOutcomeText.uploading, icon: Symbols.reportIssue)
                switch await ReportSubmission.upload(text) {
                case .uploaded(let link, _, _):
                    toasts.hide(sending)
                    show(ReportCode(url: link, draft: false))
                case .failed(let reason):
                    toasts.show(L("report_upload_failed_not_saved", ReportOutcomeText.reason(reason)), icon: Symbols.warning, durationMs: 6_500)
                }
                return
            }
            let shared = (try? DiagnosticsExport.writeForSharing(text)).map(DiagnosticsExport.share) ?? false
            if !shared {
                feedback?.play(.error)
                toasts.show(L("debug_share_no_app_toast"), icon: Symbols.error)
            }
        }
    }

    private func copySummary() {
        let export = export
        Task {
            DiagnosticsExport.copy(await export.summary().text)
            actions.toasts.show(L("debug_summary_copied_toast"), icon: Symbols.checkCircle)
        }
    }

    private func clearLogs() {
        Task {
            await Task.detached(priority: .utility) {
                DiagLog.clear()
                DiagnosticsExport.clearShared()
            }.value
            report = nil
            reportRun += 1
            actions.toasts.show(L("debug_logs_cleared_toast"), icon: Symbols.checkCircle)
        }
    }

    // MARK: Input

    @State private var detailsScroll = DpadScroll()

    private func capture(_ command: MenuCommand) -> Bool {
        if let popup = rendererPopup {
            popup.capture(command, navigator: navigator, feedback: feedback, close: closeRendererPopup)
            return true
        }
        if command == .up || command == .down {
            if detailsScroll.step(direction: command == .down ? 1 : -1, scale: stage.scale) { return true }
        }
        switch command {
        case .left, .right:
            guard let row = focusedRow else { return false }
            guard row.enabled else { return true }
            switch row.value {
            case .slider, .toggle:
                if lab?.step(row.id, by: command == .right ? 1 : -1) == true { feedback?.play(row.value.changeCue) }
            default: break
            }
            // Left and right never leave the row
            return true
        case .up:
            // A held Up stops at the first row
            return navigator.commandRepeat > 0 && focusedRow?.id == rows.first?.id
        default:
            return false
        }
    }

    private func tapped(_ row: DebugRow, wasFocused: Bool) {
        switch RowTouch.of(row.value, wasFocused: wasFocused, enabled: row.enabled, canPopup: row.id == RendererChoice.rowID) {
        case .focusOnly: feedback?.play(.move)
        case .pick: activate(row)
        case .activate:
            if case .toggle = row.value { feedback?.play(.toggle) } else { feedback?.play(.open) }
            activate(row)
        case .error: feedback?.play(.error)
        case .adjust, .none: break
        }
    }

    // MARK: Layout

    private var content: some View {
        let compact = stage.compact
        let margin = compact ? SettingsLayout.margin(stage) : 150
        // The settings family's limits: the title at the content area's top, the list and the details above its bottom
        // (DebugInfoScreen.kt · DebugLayout)
        let top = SettingsLayout.area(stage).top
        let bottom = SettingsLayout.bottom(stage)
        let listTop = compact ? DebugLayout.compactListTop(stage) : top + DebugLayout.titleToList
        return ZStack(alignment: .topLeading) {
            Text(L("debug_title"))
                .font(DelosFonts.unbounded(stage.tpx(46)))
                .foregroundStyle(colors.text.color)
                .duoTravel("title")
                .offset(x: stage.px(SettingsHeaderLayout.edges(stage).left), y: stage.px(top))
            if beside {
                // The details beside the list where the dock leaves fewer than three whole rows; the rows on two lines, without
                // their inline description (SettingsFit, DebugInfoScreen.kt)
                HStack(alignment: .top, spacing: stage.px(SettingsFit.panelGap)) {
                    list.environment(\.rowValueUnder, true)
                    DebugDetails(row: focusedRow, compact: false, dpad: detailsScroll).frame(width: stage.px(SettingsFit.panelWidth(stage)))
                }
                .padding(.leading, stage.px(margin))
                .padding(.trailing, stage.px(margin))
                .padding(.top, stage.px(listTop))
                .padding(.bottom, stage.px(bottom))
            } else if compact {
                VStack(spacing: stage.px(HelpDockLayout.listGap)) {
                    list
                        .environment(\.rowValueUnder, stage.duo != nil)
                        .padding(.horizontal, duo == nil ? 0 : -stage.px(DuoSettings.listReach(stage)))
                    // Unfolded, iPhone Duo's panel has the details
                    if duo?.side == nil { DebugDetails(row: focusedRow, compact: true, dpad: detailsScroll, rows: rows.map(Optional.some) + [nil])
                        .frame(maxHeight: stage.px(HelpDockLayout.height(
                            stageHeight: stage.height, rowsTop: listTop + 14 + SettingsLayout.sectionHeading,
                            bottom: bottom, rowHeight: SettingsLayout.tallRow(stage)))) }
                }
                .padding(.leading, stage.px(SettingsHeaderLayout.edges(stage).left))
                .padding(.trailing, stage.px(SettingsHeaderLayout.edges(stage).right))
                .padding(.top, stage.px(listTop))
                .padding(.bottom, stage.px(bottom))
                .background { DuoHelpSource(help: duoHelp, pick: { _ in }) }
            } else {
                HStack(alignment: .top, spacing: stage.px(56)) {
                    list
                    DebugDetails(row: focusedRow, compact: false, dpad: detailsScroll).frame(width: stage.px(SettingsFit.widePanel(stage)))
                }
                .padding(.leading, stage.px(margin + stage.safe.leading))
                .padding(.trailing, stage.px(margin + stage.safe.trailing))
                .padding(.top, stage.px(listTop))
                .padding(.bottom, stage.px(bottom))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .duoTravels(.shell)
    }

    /// What iPhone Duo's panel says: the focused row's whole value, its description and its details, in the place of the dock.
    private var duoHelp: DuoHelp {
        guard let row = focusedRow else { return DuoHelp(id: "debug", icon: Symbols.info, place: L("settings_tab_about"), title: L("debug_title"), about: L("debug_panel_default")) }
        var help = DuoHelp.row(row.settingRow(note: false), tab: L("debug_title"), foot: L("debug_panel_default"))
        help.details = row.details
        return help
    }

    /// The details stand beside a compact list where the dock leaves fewer than three whole rows (``SettingsFit``).
    private var beside: Bool {
        stage.compact && stage.duo == nil && duo?.side == nil && SettingsFit.variant(stage, rowsTop: DebugLayout.compactListTop(stage) + 14 + SettingsLayout.sectionHeading) == .beside
    }

    private var list: some View {
        let rows = rows
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: stage.px(SettingsLayout.rowGap)) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index == 0 || rows[index - 1].section != row.section {
                        DebugSectionHeading(label: row.section.title)
                    }
                    FocusItem(id: row.id, model: focus, action: { activate(row) }, tap: { wasFocused in tapped(row, wasFocused: wasFocused) }) { focused in
                        SettingRowView(
                            row: row.settingRow(note: !beside && duo?.side == nil && duo?.pose != .tall), focused: focused, hostedPlate: true, entrance: min(index, Motion.staggerCap),
                            onSlide: { value in
                                focus.focus(AnyHashable(row.id))
                                lab?.slide(row.id, to: value)
                            },
                            onStep: { direction in
                                focus.focus(AnyHashable(row.id))
                                guard row.enabled else {
                                    feedback?.play(.error)
                                    return
                                }
                                if lab?.step(row.id, by: direction) == true { feedback?.play(row.value.changeCue) }
                            })
                    }
                    .id(row.id)
                    .reportsRowFrame(row.id)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        row.id == RendererChoice.rowID ? proxy.frame(in: .named(Self.rendererSpace)) : .zero
                    } action: { frame in
                        if row.id == RendererChoice.rowID { rendererRowFrame = frame }
                    }
                }
            }
            .backgroundPreferenceValue(SettingsRowAnchors.self) { anchors in
                GeometryReader { proxy in
                    let anchor = (focus.focused as? String).flatMap { anchors[$0] }
                    SettingsFocusPlate(anchor: anchor, in: proxy)
                }
            }
            // Room for the focused row's scale and glow, which the scroll view would cut
            .padding(.horizontal, stage.px(18))
            .padding(.top, stage.px(14))
            .padding(.bottom, stage.px(140))
            .focusDrivenScroll()
            .coordinateSpace(.named(SettingsListScroll.contentSpace))
            .duoRoom(SettingsListScroll.room)
            .entranceScope()
        }
        .settingsListScroll(
            focus: focus, contains: { id in rows.contains { $0.id == id } }, resetKey: AnyHashable(0),
            fade: SettingsLayout.listFade(stage.compact), compact: stage.compact)
        .frame(maxWidth: .infinity)
    }
}

extension DebugRow {
    /// The row as the settings draw it: a description of at most 100 characters (Android's limit) is also the line under the
    /// label; every description stays in the panel.
    var settingRow: SettingRow { settingRow(note: true) }

    /// The row without its inline description where [note] is false (the panel beside a compact list, ``SettingsFit/Variant/beside``).
    func settingRow(note: Bool) -> SettingRow {
        SettingRow(id: id, tab: .about, section: section.title, icon: icon, label: label, value: value, help: description, enabled: enabled,
                   note: note && description.count <= 100 ? description : nil)
    }
}

/// A section's heading over its first row: its name in capitals (the settings' heading).
private struct DebugSectionHeading: View {
    let label: String
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        Text(label.uppercased(with: .current))
            .font(DelosFonts.figtree(stage.tpx(16), .semibold))
            .tracking(stage.tpx(16) * 0.08)
            .foregroundStyle(colors.text3.color)
            .duoTravel("section-\(label)")
            .padding(.leading, stage.px(26))
            .padding(.top, stage.px(10 + (duo?.unfolded == true ? 8 : 0)))
            .padding(.bottom, stage.px(2 + (duo?.unfolded == true ? 8 : 0)))
    }
}

/// The focused row's icon on an accent disc, its name, its description and its technical details in a monospaced block (the
/// screen's own text when no row is focused): a glass panel on the right as tall as its text (Android's `DetailsPanel`), or the
/// dock under a compact list. Text longer than the room scrolls by itself.
private struct DebugDetails: View {
    let row: DebugRow?
    let compact: Bool
    let dpad: DpadScroll
    /// Every row the compact dock may show (nil: nothing focused): the dock takes the height of the longest (Android `HelpDock`).
    var rows: [DebugRow?] = [nil]
    @State private var tallest = 0.0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    /// The room above and below the text in the panel (stage px), which is also the scrolling text's fade.
    private static let textInset = 24.0

    var body: some View {
        let title = row?.label ?? L("debug_title")
        let description = row?.description ?? L("debug_panel_default")
        let disc = compact ? HelpDockLayout.disc : 120
        let layout = compact ? AnyLayout(HStackLayout(spacing: stage.px(HelpDockLayout.titleGap))) : AnyLayout(VStackLayout(alignment: .leading, spacing: stage.px(26)))
        VStack(alignment: .leading, spacing: stage.px(compact ? HelpDockLayout.bodyGap : 18)) {
            layout {
                ZStack {
                    Circle().fill(colors.accent.color)
                    SymbolView(symbol: row?.icon ?? Symbols.info, size: compact ? 28 : 64, color: colors.onAccent, filled: true)
                }
                .frame(width: stage.px(disc), height: stage.px(disc))
                Text(title)
                    .font(DelosFonts.unbounded(stage.tpx(compact ? 22 : 30)))
                    .foregroundStyle(colors.text.color)
                    .lineLimit(compact ? 1 : nil)
            }
            let identity = "\(row?.id ?? "debug"):\(description):\(row?.details ?? "")"
            if compact {
                AutoScrollingHelp(identity: identity, edgeFade: HelpDockLayout.fade, dpad: dpad, ownItems: true) { text(row, dissolves: true) }
                    // The tallest help of the list, measured hidden at the area's width: the dock's one height
                    .background(alignment: .top) { TallestHelp(count: rows.count, height: $tallest) { text(rows[$0]) } }
            } else {
                // The panel ends under its text; only text taller than the room fills the panel's height and scrolls. Both
                // keep the same inset, so the text does not move when it starts to scroll
                ViewThatFits(in: .vertical) {
                    text(row).padding(.vertical, stage.px(Self.textInset))
                    AutoScrollingHelp(identity: identity, inset: Self.textInset, dpad: dpad, ownItems: true) { text(row, dissolves: true) }
                }
            }
        }
        .padding(.horizontal, stage.px(compact ? HelpDockLayout.padX : 44))
        .padding(.vertical, stage.px(compact ? HelpDockLayout.padY : 44))
        // The dock: ONE height per list (its longest help, up to its caller's maximum; Android `HelpDock`)
        .frame(maxHeight: compact ? HelpDockLayout.fitHeight(tallest, stage: stage) : nil)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .duoInk()
        .background {
            DuoSurface {
                GlassShape(RoundedRectangle(cornerRadius: stage.px(compact ? 28 : 34)), tint: colors.surface, role: .panel)
                    .overlay(RoundedRectangle(cornerRadius: stage.px(compact ? 28 : 34)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
            }
        }
        .duoTravel("help", look: stage.width, surface: true)
        .frame(maxHeight: compact ? nil : .infinity, alignment: .top)
    }

    /// [dissolves]: in the scrolling text, whose parts dissolve in its faded edges each on its own.
    private func text(_ row: DebugRow?, dissolves: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: stage.px(compact ? HelpDockLayout.rowGap : 18)) {
            Text(row?.description ?? L("debug_panel_default"))
                .font(DelosFonts.figtree(stage.tpx(compact ? 21 : 22)))
                .lineSpacing(stage.tpx(compact ? 21 : 22) * 0.45)
                .foregroundStyle(colors.text2.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(DissolvePart(on: dissolves))
            if row?.enabled == false {
                Text(L("settings_screen_unavailable"))
                    .font(DelosFonts.figtree(stage.tpx(18)))
                    .foregroundStyle(colors.text3.color)
                    .modifier(DissolvePart(on: dissolves))
            }
            if let details = row?.details {
                VStack(alignment: .leading, spacing: stage.px(stage.textStagePx(16) * 0.4)) {
                    let lines = details.components(separatedBy: "\n")
                    ForEach(lines.indices, id: \.self) { index in
                        Text(lines[index].isEmpty ? " " : lines[index])
                            .lineSpacing(stage.tpx(16) * 0.4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .modifier(DissolvePart(on: dissolves))
                    }
                }
                .font(.system(size: stage.tpx(16), design: .monospaced))
                .foregroundStyle(colors.text3.color)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private struct DissolvePart: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View { if on { content.edgeDissolveItem() } else { content } }
    }
}

/// Where Debug info puts its list under the title, which starts at the settings family's content area top
/// (``SettingsLayout/area(_:)``; DebugInfoScreen.kt · DebugLayout).
enum DebugLayout {
    static let titleToList = 106.0, compactTitleToList = 76.0

    /// The compact list's top edge.
    static func compactListTop(_ stage: Stage) -> Double { SettingsLayout.area(stage).top + compactTitleToList }
}

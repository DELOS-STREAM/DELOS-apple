import DelosCore
import DelosData
import SwiftUI

/// Reporting a problem, saving, sharing and clearing the diagnostic log (`DiagnosticsActions.kt`; docs/DIAGNOSTICS.md) and the testers' ``tests``: the rows of Settings → About →
/// Diagnostics and of a Debug build's Debug info.
@MainActor
struct DiagnosticsActions {
    nonisolated static let report = "diag_report", save = "diag_report_save", share = "diag_share", clear = "diag_clear"

    let actions: ShellActions
    var export: DiagnosticsExport { DiagnosticsExport(hosts: actions.hosts, profiles: actions.profiles, artwork: actions.artwork) }

    /// The rows made for testers, in every build (DELOS-apple#93, #103): the interface test and then the stream test, each of them alone.
    nonisolated static let tests = [InterfaceTest.fullRowID, InterfaceTest.rowID, StreamTest.rowID]

    /// [reading]: the text to share is being put together. [armed]: the next PC stream is a stream test.
    nonisolated static func rows(_ tab: SettingsTab, reading: Bool, armed: Bool = false, uploads: Bool = ReportUploader.shared.enabled, handOver: Bool = DiagnosticsExport.canHandOver) -> [SettingRow] {
        guard tab == .about else { return [] }
        func row(_ id: String, _ icon: String, _ label: String, _ help: String, value: SettingValue = .action(label: nil), enabled: Bool = true) -> SettingRow {
            SettingRow(id: id, tab: .about, section: L("settings_native_section_diagnostics"), icon: icon, label: label, value: value, help: help, enabled: enabled)
        }
        var rows: [SettingRow] = []
        // Only in a build with the report service: without it the log leaves the device through Share alone
        if uploads {
            #if os(tvOS)
            let note = L("shell_problem_note_upload_tv")
            #else
            let note = L("shell_problem_note_upload")
            #endif
            rows.append(row(report, Symbols.reportIssue, L("debug_report_label"), note))
            if DiagnosticsExport.saveFolder != nil {
                #if os(iOS)
                let place = L("debug_report_save_description_files")
                #else
                let place = L("debug_report_save_description")
                #endif
                rows.append(row(save, Symbols.download, ReportOutcomeText.saveLabel, place))
            }
        }
        // An Apple TV has no app to share with: the log goes to the report service and the phone opens it from a QR code
        rows.append(row(share, Symbols.shareLog, L("debug_share_label"),
                        handOver ? L("debug_share_description_apple") : uploads ? L("debug_share_description_tv") : L("debug_unavailable_tv"),
                        value: reading ? .info(L("debug_log_reading")) : .action(label: nil), enabled: handOver || uploads))
        rows.append(row(clear, Symbols.delete, L("debug_clear_label"), L("debug_clear_description")))
        rows.append(row(InterfaceTest.fullRowID, Symbols.speed, L("full_test_label"), L("full_test_description")))
        rows.append(row(InterfaceTest.rowID, Symbols.speed, L("debug_interface_test_label"), L("debug_interface_test_description")))
        rows.append(row(StreamTest.rowID, Symbols.speed, L("stream_test_label"), L("stream_test_description"), value: .action(label: armed ? L("stream_test_ready") : nil)))
        return rows
    }

    /// Runs the row [id]; false: it is none of these. [ready]: a report made already, else it is made on the press, which [reading] hears. [cleared]: called
    /// once the log is empty.
    func run(_ id: String, ready: DiagnosticReport? = nil, reading: @escaping @MainActor (Bool) -> Void = { _ in }, cleared: @escaping @MainActor () -> Void = {}) -> Bool {
        switch id {
        case Self.report: submit(.upload)
        case Self.save: submit(.save)
        case Self.share: share(ready, reading)
        case Self.clear: clear(cleared)
        case InterfaceTest.fullRowID: actions.interfaceTest.startFull()
        case InterfaceTest.rowID: actions.interfaceTest.start()
        case StreamTest.rowID: toggleStreamTest()
        default: return false
        }
        return true
    }

    /// Arms the next PC stream as a stream test, or not; its results go into the log, so it needs one.
    private func toggleStreamTest() {
        let test = StreamTest.shared
        guard test.armed || DiagLog.isEnabled else {
            actions.feedback?.play(.error)
            actions.toasts.show(L("stream_test_needs_logs"), icon: Symbols.warning)
            return
        }
        test.toggle()
        actions.toasts.show(L(test.armed ? "stream_test_armed_toast" : "stream_test_off_toast"), icon: test.armed ? Symbols.checkCircle : Symbols.info)
    }

    /// Opens a code's page over the screen it was asked for on; not once the user has left it.
    private func opens() -> @MainActor (ReportCode) -> Void {
        let navigator = actions.navigator, screen = navigator.current
        return { code in
            guard navigator.current == screen else { return }
            go { navigator.push(.reportCode(code)) }
        }
    }

    /// A report the user started: the same two ways as the problem card, without a detected problem.
    private func submit(_ mode: ReportMode) {
        let export = export, toasts = actions.toasts, feedback = actions.feedback, open = opens()
        Task {
            let sending = mode == .upload ? toasts.show(ReportOutcomeText.uploading, icon: Symbols.reportIssue) : nil
            let result = await export.submit(problem: nil, mode: mode)
            await DiagnosticsExport.follow(result, sending: sending, toasts: toasts, feedback: feedback, onCode: open)
        }
    }

    private func share(_ ready: DiagnosticReport?, _ reading: @escaping @MainActor (Bool) -> Void) {
        let export = export, toasts = actions.toasts, feedback = actions.feedback, open = opens()
        Task {
            let text: DiagnosticReport
            if let ready { text = ready } else {
                reading(true)
                text = await export.report()
                reading(false)
            }
            guard DiagnosticsExport.canHandOver else {
                let sending = toasts.show(ReportOutcomeText.uploading, icon: Symbols.reportIssue)
                switch await ReportSubmission.upload(text) {
                case .uploaded(let link, _, _):
                    toasts.hide(sending)
                    open(ReportCode(url: link, draft: false))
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

    private func clear(_ cleared: @escaping @MainActor () -> Void) {
        let toasts = actions.toasts
        Task {
            await Task.detached(priority: .utility) {
                DiagLog.clear()
                DiagnosticsExport.clearShared()
            }.value
            cleared()
            toasts.show(L("debug_logs_cleared_toast"), icon: Symbols.checkCircle)
        }
    }
}

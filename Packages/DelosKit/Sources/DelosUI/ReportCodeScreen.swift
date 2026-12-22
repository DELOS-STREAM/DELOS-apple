import DelosData
import SwiftUI

/// The uploaded log or the GitHub draft of [code] for the phone (`ReportCodeScreen` of DELOS for Android, ReportCodeScreen.kt): an
/// Apple TV has neither a browser nor an app to share with (docs/DIAGNOSTICS.md, "On an Apple TV").
struct ReportCodeScreen: View {
    let code: ReportCode
    let focus: FocusModel
    let onBack: @MainActor () -> Void

    static let doneID = "report-code-done"

    var body: some View {
        QrPage(title: L(code.draft ? "report_code_title_draft" : "report_code_title_log"), note: L("report_code_note"), url: code.url, active: true) {
            // The draft's address is too long to type; the log's is not
            if code.draft {
                PhoneKeyStep(number: 1, text: L("report_code_step_scan"))
            } else {
                PhoneKeyStep(number: 1, text: L("phone_key_step_open"), url: code.url)
            }
            PhoneKeyStep(number: 2, text: L(code.draft ? "report_code_step_draft" : "report_code_step_log"))
            PhoneKeyStep(number: 3, text: L(code.draft ? "report_code_step_submit" : "report_code_step_share"))
        } status: {
        } button: {
            FocusItem(id: Self.doneID, model: focus, action: onBack) { focused in
                PillButton(label: L("phone_key_page_saved_action"), icon: Symbols.checkCircle, focused: focused)
            }
        }
        .onAppear { focus.focus(Self.doneID) }
    }
}

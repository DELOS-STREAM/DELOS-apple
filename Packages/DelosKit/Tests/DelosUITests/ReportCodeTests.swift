@testable import DelosData
import Foundation
import Testing
@testable import DelosUI

/// Where a report goes on (the browser, an Apple TV's QR code) and the short draft address of the code (ReportCodeTest of DELOS for
/// Android).
@Suite struct ReportCodeTests {
    private let link = "https://delos-reports.example-account.workers.dev/r/AbCdEfGhIjKlMnOpQrStUv"
    private let info = DeviceInfo(
        delosVersion: "1.8.0", buildType: "release", buildNumber: "100", deviceKind: "Apple TV", model: "AppleTV14,1", system: "tvOS 26.1",
        systemBuild: "23J80", chip: "Apple A15 Bionic", architecture: "arm64", gpu: "Apple A15 GPU", screen: "3840x2160 at 60 Hz, scale 2.0",
        network: "Ethernet", locale: "en-US", timeZone: "UTC+01:00", settings: [("Codec", "hevc")])

    private func issueURL(_ problem: Problem?) -> String {
        let at = ReportAttachment.link(link, expires: "2027-01-20T10:00:00Z")
        return IssueURL.build(problem.map { ProblemIssue.draft($0, info: info, attachment: at) } ?? ProblemIssue.manualDraft(info: info, attachment: at))
    }

    private func problem(_ subject: String) -> Problem {
        Problem(id: "p", kind: .streamFailed, atMs: 1, subject: subject, detail: "\(subject)\n" + String(repeating: "at a.B.c (B.swift:1)\n", count: 40))
    }

    private func fields(_ url: String) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (URLComponents(string: url)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    @Test func onlyATVWithAnUploadedLogShowsACode() {
        let url = issueURL(nil)
        let uploaded = ReportResult.uploaded(issueURL: url, link: link, expires: "2027-01-20T10:00:00Z")
        let saved = ReportResult.saved(issueURL: url, fileName: "f.txt", uploadFailure: .offline)
        let lost = ReportResult.notSaved(issueURL: url, uploadFailure: .offline)
        for result in [uploaded, saved, lost] { #expect(ReportNext.of(result, tv: false) == .browser(url: url)) }
        #expect(ReportNext.of(uploaded, tv: true) == .code(ReportCode(url: IssueURL.forCode(url, link: link), draft: true)))
        #expect(ReportNext.of(saved, tv: true) == .stay)
        #expect(ReportNext.of(lost, tv: true) == .stay)
    }

    @Test func theShortDraftKeepsTheFormTheAreaTheTitleAndTheLink() {
        let short = IssueURL.forCode(issueURL(problem("No answer & 50 %")), link: link)
        #expect(short.hasPrefix(IssueURL.newIssue + "?"))
        #expect(fields(short) == [
            "template": IssueURL.template, "title": "Stream failed: No answer & 50 %", "area": IssueURL.areaConnection,
            "what-happened": "Diagnostic log: \(link)\n\n",
        ])
        #expect(Set(fields(IssueURL.forCode(issueURL(nil), link: link)).keys) == ["template", "title", "what-happened"])
    }

    @Test(arguments: [
        String(repeating: "x", count: 400), String(repeating: "Připojení se nezdařilo ", count: 20),
        String(repeating: "接続できませんでした", count: 20), String(repeating: "🎮", count: 100),
    ]) func aLongTitleIsCutWholeCharactersAtATimeAndTheLinkNever(subject: String) throws {
        let short = IssueURL.forCode(issueURL(problem(subject)), link: link)
        #expect(short.utf8.count <= IssueURL.maxCodeLength)
        let title = try #require(fields(short)["title"])
        #expect("Stream failed: \(subject)".hasPrefix(title) && title.count > 10)
        #expect(fields(short)["what-happened"]?.contains(link) == true)
        let code = try #require(PhoneKeyQR(short))
        #expect(code.width <= 85)
    }
}

#if os(macOS)
/// The page itself in the shell: Done and Back return to the row that started the report.
@MainActor @Suite struct ReportCodeScreenTests {
    @Test(arguments: [MenuCommandCase.accept, .back]) func doneAndBackReturnToTheRowTheReportWasStartedOn(_ leave: MenuCommandCase) async {
        let shell = ShellHarness()
        await shell.open(.debugInfo)
        #expect(await shell.waitFor("diag_share"))
        shell.navigator.focus.focus(AnyHashable("diag_share"))
        shell.navigator.push(.reportCode(ReportCode(url: "https://reports.example/r/AbCdEfGhIjKlMnOpQrStUv", draft: false)))
        #expect(await shell.waitFor(AnyHashable(ReportCodeScreen.doneID)))
        #expect(await shell.host.until { shell.focused == ReportCodeScreen.doneID })
        shell.letGatesPass()
        shell.press(leave == .accept ? .accept : .back)
        #expect(shell.navigator.current == .debugInfo)
        #expect(await shell.waitFor("diag_share"))
        #expect(shell.focused == "diag_share")
    }

    enum MenuCommandCase: Sendable { case accept, back }
}
#endif

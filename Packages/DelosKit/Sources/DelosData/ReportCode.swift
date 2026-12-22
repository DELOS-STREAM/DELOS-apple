/// What an Apple TV shows as a QR code instead of opening a browser or a share sheet, which it does not have (docs/DIAGNOSTICS.md,
/// "On an Apple TV"; ReportCode.kt of DELOS for Android): [url] is the code's address, the uploaded log itself or, for a report
/// ([draft]), the GitHub draft with the log's link.
public struct ReportCode: Hashable, Sendable {
    public let url: String
    public let draft: Bool

    public init(url: String, draft: Bool) {
        self.url = url
        self.draft = draft
    }
}

/// Where a finished report goes on.
public enum ReportNext: Equatable, Sendable {
    /// The prefilled draft opens in the browser.
    case browser(url: String)
    /// The TV shows the code for the phone.
    case code(ReportCode)
    /// Nothing more: a TV without an uploaded log has no address to show; the toast said why.
    case stay

    public static func of(_ result: ReportResult, tv: Bool) -> ReportNext {
        guard tv else { return .browser(url: result.issueURL) }
        guard case .uploaded(let issueURL, let link, _) = result else { return .stay }
        return .code(ReportCode(url: IssueURL.forCode(issueURL, link: link), draft: true))
    }
}

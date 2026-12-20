import Foundation

// The decisions of the in-app update of DELOS for Mac that are DELOS's own (docs/ARCHITECTURE.md, "In-app update (Mac)"), ported
// from DELOS for Android's `com.limelight.update` package (docs/UPDATES.md there): the schedule, "Later", the setting and the
// release notes' summary. Sparkle 2 (the app target, App/macOS/SparkleUpdates.swift) reads the appcast, compares the versions,
// downloads, checks the EdDSA signature and installs; iPhone, iPad and Apple TV update through the App Store and TestFlight.

/// The first lines of release notes as plain text, for the offer card (Release.kt `ReleaseNotes`). The appcast carries them as
/// Markdown (`DELOS-<version>-mac.md`, tools/release-mac.sh) or HTML.
public enum ReleaseNotes {
    public static let maxLines = 3
    public static let maxLineChars = 160

    private static let comment = try! NSRegularExpression(pattern: "<!--.*?-->", options: .dotMatchesLineSeparators)
    private static let link = try! NSRegularExpression(pattern: #"!?\[([^\]]*)]\([^)]*\)"#)
    private static let heading = try! NSRegularExpression(pattern: #"^#{1,6}\s*"#)
    private static let bullet = try! NSRegularExpression(pattern: #"^[-*+]\s+"#)
    private static let emphasis = try! NSRegularExpression(pattern: #"(?<![\w*_])([*_])(?![\s*_])(.+?)(?<![\s*_])\1(?![\w*_])"#)
    private static let item = try! NSRegularExpression(pattern: #"<li[^>]*>"#, options: .caseInsensitive)
    private static let block = try! NSRegularExpression(pattern: #"<(br|/?p|/?div|/?h[1-6]|/li|/?ul|/?ol)[^>]*>"#, options: .caseInsensitive)
    private static let tag = try! NSRegularExpression(pattern: #"<[^>]+>"#)

    /// The first ``maxLines`` non-empty lines of [markdown] without Markdown marks, each cut at ``maxLineChars``; empty when there
    /// are none.
    public static func summary(_ markdown: String) -> String {
        let lines = replace(comment, in: markdown, with: "").split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var out: [String] = []
        for line in lines {
            let text = plain(String(line))
            if text.isEmpty { continue }
            out.append(text.count > maxLineChars
                ? String(text.prefix(maxLineChars - 1)).trimmingCharacters(in: .whitespacesAndNewlines) + "…" : text)
            if out.count == maxLines { break }
        }
        return out.joined(separator: "\n")
    }

    /// [html] release notes as the same summary: list items become bullets, blocks become lines, the other tags go.
    public static func summary(html: String) -> String {
        var s = replace(comment, in: html, with: "")
        s = replace(item, in: s, with: "\n- ")
        s = replace(block, in: s, with: "\n")
        s = replace(tag, in: s, with: "")
        for (entity, text) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: entity, with: text)
        }
        return summary(s)
    }

    private static func plain(_ line: String) -> String {
        var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        s = replace(heading, in: s, with: "")
        s = replace(bullet, in: s, with: "• ")
        s = replace(link, in: s, with: "$1")
        s = s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "`", with: "")
        s = replace(emphasis, in: s, with: "$2")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}

/// When the updater speaks (UpdateSchedule.kt); pure, the clock (epoch milliseconds) is passed in.
public enum UpdateSchedule {
    /// While the interface stays open, the check repeats after this time.
    public static let recheckWhileOpenMs: Int64 = 15 * 60 * 1000

    /// How long a check that wants to run at [now] waits, the last background check having started at [last] (0: none since the
    /// interface opened).
    public static func nextCheckIn(now: Int64, last: Int64) -> Int64 {
        if last <= 0 { return 0 }
        let since = now - last
        return (0..<recheckWhileOpenMs).contains(since) ? recheckWhileOpenMs - since : 0
    }

    /// "Later" hides the offer of one version for this time.
    public static let laterMs: Int64 = 3 * 24 * 60 * 60 * 1000

    public static func laterUntil(_ now: Int64) -> Int64 { now + laterMs }

    /// Whether the offer of [tag] stays hidden: "Later" was pressed for this very tag and its time has not passed. A newer tag
    /// shows at once; a [laterUntil] farther away than ``laterMs`` (the clock was set back) does not hide.
    public static func hidden(now: Int64, tag: String, laterTag: String?, laterUntil: Int64) -> Bool {
        tag == laterTag && now < laterUntil && laterUntil - now <= laterMs
    }
}

/// The updater's device-wide state in `UserDefaults`, with Android's preference names (UpdateStore.kt). Nothing here leaves the device.
public struct UpdateStore: Sendable {
    public static let enabledKey = "update_check_enabled"
    private static let laterTagKey = "update_later_tag"
    private static let laterUntilKey = "update_later_until"
    /// The appcast a debug build reads instead of the release's (Android's "Update test server"): `defaults write` it, or pass
    /// `-update_debug_server https://…/appcast.xml` as a launch argument.
    private static let debugServerKey = "update_debug_server"

    private let suiteName: String?
    private var defaults: UserDefaults { suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    public init(suiteName: String? = nil) { self.suiteName = suiteName }

    /// "Check for updates" (Settings > About): on by default. Off means the updater makes no request at all.
    public var enabled: Bool {
        get { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.enabledKey) }
    }

    /// The tag "Later" was pressed for, and until when it stays hidden.
    public var laterTag: String? { defaults.string(forKey: Self.laterTagKey) }
    public var laterUntil: Int64 { (defaults.object(forKey: Self.laterUntilKey) as? NSNumber)?.int64Value ?? 0 }

    public func later(tag: String, until: Int64) {
        defaults.set(tag, forKey: Self.laterTagKey)
        defaults.set(until, forKey: Self.laterUntilKey)
    }

    public var debugServer: String? {
        defaults.string(forKey: Self.debugServerKey).map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// The outcome of a check, for the Check now row (UpdateChecker.kt `CheckResult`, as far as the Mac has its cases).
public enum CheckResult: Equatable, Sendable {
    /// "Check for updates" is off: nothing was requested.
    case disabled
    /// A debug build without a test appcast, or a copy without the update key: nothing was requested.
    case debugBuild
    /// The appcast has nothing newer than this copy.
    case upToDate
    /// A newer version, by its name ("1.8.0").
    case available(String)
    /// The appcast could not be read: [network] when the connection failed, else its answer was unusable.
    case failed(network: Bool)
}

#if DELOS_XBOX
import Foundation

/// What a run does now, in one short sentence (XboxFirstLight.kt).
enum XboxStage: String, Sendable {
    case starting = "Asking the console to start."
    case negotiating = "Agreeing on the video with the console."
    case connecting = "Looking for the way to the console."
    case streaming = "Connected. Counting the video."
    case ending = "Ending the session."
}

/// Everything a stream found out, under its `name` (XboxFirstLight.kt). Holds nothing secret, so all of it may be shown and logged (``lines()``).
/// The stream's thread's alone.
final class XboxReport {
    let name: String
    let settings: XboxStreamSettings
    var states: [String] = []
    /// The cloud's region that played.
    var region: XboxRegion?
    /// How long the service took until the session was ready, with the time in its queue.
    var startMs: Int64?
    var queueMs: Int64 = 0
    var links: [XboxLink] = []
    var answer: [String] = []
    var channelVersions: String?
    var localCandidates: [String] = []
    var remoteCandidates: [String] = []
    var triedCandidates: [String] = []
    var path: String?
    var channelsReady = false
    /// The newest seconds, at most ``kept``.
    private(set) var seconds: [XboxSecond] = []
    private(set) var counted = 0
    var last: XboxSecond? { seconds.last }
    /// The pictures asked for, in their order; empty: whatever the console sends.
    var asked: [XboxWantedPicture]
    private var milliseconds = 0
    /// How many seconds had a rate of so many tenths of a Mbit.
    private var rates = [Int](repeating: 0, count: 1000)
    private var most = 0.0
    var endReason: String?
    var failure: XboxException?
    var firstRumble: XboxRumble?

    init(_ name: String, _ settings: XboxStreamSettings) {
        (self.name, self.settings) = (name, settings)
        asked = settings.picture.map { [$0] } ?? []
    }

    func add(_ second: XboxSecond) {
        counted += 1
        milliseconds += second.durationMs
        most = max(most, second.megabits)
        rates[min(max(Int(second.megabits * 10), 0), rates.count - 1)] += 1
        if seconds.count == Self.kept { seconds.removeFirst() }
        seconds.append(second)
    }

    /// Whether the session lived longer than a client without input is allowed to (KickForNoClientConnection after 55 to 60 s).
    var outlivedAMinute: Bool { length > Self.minuteLimitMs }

    /// Whether video came, and how well, in one sentence.
    func verdict() -> String {
        if let failure { return failure.failure.sentence }
        guard let last, last.packetsTotal > 0 else { return "The console connected, but no video came." }
        if last.framesTotal == 0 { return "Video packets came, but not one whole picture." }
        return "It works: \(last.picture?.description ?? "unknown size"), \(Self.rounded(framesPerSecond)) pictures and \(Self.rounded(megabits)) Mbit per second."
    }

    private var length: Int { max(1, milliseconds) }
    var framesPerSecond: Double { Double(last?.framesTotal ?? 0) * 1000 / Double(length) }
    var megabits: Double { Double(last?.bytesTotal ?? 0) * 8 / 1000 / Double(length) }

    /// The rate that 95 of 100 seconds do not exceed, to a tenth of a Mbit: a single burst does not lift it.
    var mostlyUpTo: Double {
        var left = (counted * 95 + 99) / 100
        return Double((rates.firstIndex { left -= $0; return left <= 0 } ?? 0) + 1) / 10
    }

    func lines() -> [String] {
        var lines = [verdict()]
        func add(_ line: String) { lines.append(line) }
        if let failure { add("Failed step: \(failure.step), HTTP \(failure.status.map(String.init) ?? "none"), code \(failure.code ?? "none") (\(failure.failure.rawValue))") }
        add("Test: \(name), identity \(settings.identity.os), offer \(settings.offer.rawValue)")
        add("Session: \(Self.counted(states, " → "))")
        if let region {
            let refused = XboxRegions.chosen.map { $0 != region.name } == true
            add("Region: \(XboxLog.code(region.name) ?? "?")\(region.isDefault ? ", the service's default" : ", chosen")\(refused ? ", because the chosen one refused" : "")")
        }
        if let startMs { add("Start: ready after \(startMs / 1000) s, \(queueMs / 1000) s of it in the queue") }
        if !links.isEmpty { add("Connection: \(links.map(\.rawValue).joined(separator: " → "))") }
        answer.forEach { add("Answer: \($0)") }
        if let channelVersions { add("Channel versions: \(channelVersions)") }
        if !localCandidates.isEmpty { add("Our addresses: \(Self.counted(localCandidates, ", "))") }
        if !remoteCandidates.isEmpty { add("The console's addresses: \(Self.counted(remoteCandidates, ", "))") }
        if !triedCandidates.isEmpty { add("Tried: \(Self.counted(triedCandidates, ", "))") }
        if let path { add("Path in use: \(path)") }
        if links.contains(.secured) { add("Data channels: \(channelsReady ? "started" : "not started")") }
        if let endReason { add(endReason == "KickForStopCommand" ? "Ended: the game was quit in XBOX's own menu" : "Ended by the service: \(endReason)") }
        guard let last else { return lines }
        add("Size: first \(last.firstPicture?.description ?? "none"), last \(last.picture?.description ?? "none"), \(last.pictureChanges) changes, "
            + "H.264 profile \(last.profile) level \(last.level)")
        add("Pictures: \(last.framesTotal) whole, \(last.framesDamagedTotal) damaged, \(Self.rounded(framesPerSecond)) per second over \(counted) s, \(last.keyframesTotal) keyframes")
        add("Quality: " + (asked.last.map { XboxQuality.outcome($0, last.picture) } ?? "nothing asked for, \(last.picture?.description ?? "no picture") came")
            + (asked.count > 1 ? " (before that \(asked.dropLast().map(\.alias).joined(separator: ", ")))" : "")
            + (XboxQuality.trial != nil ? ", chosen on the test screen" : ""))
        add("Mbit/s: \(Self.rounded(megabits)) on average, \(Self.rounded(most)) in the highest second, \(Self.rounded(mostlyUpTo)) or less in 95 % of them, "
            + "\(settings.bitsPerSecond / 1_000_000) asked for")
        add("Packets: \(last.packetsTotal) received, \(last.packetsLostTotal) lost, \(last.packetsRecoveredTotal) repaired, \(last.nacksTotal) asked again, "
            + "\(last.packetsSlowTotal) of them late, \(last.packetsLateTotal) came too late, \(last.packetsTwiceTotal) twice, \(last.keyframeRequestsTotal) keyframe requests")
        let trips = seconds.map(\.rttMs).filter { $0 >= 0 }
        if let shortest = trips.min(), let longest = trips.max() {
            add("Round trip: \(shortest) to \(longest) ms, \(trips.reduce(0, +) / trips.count) on average, by \(last.rttSource)")
        }
        add("Sound packets: \(last.audioPacketsTotal); unknown packets: \(last.unknownPacketsTotal)")
        let input = last.input
        add("Outlived 60 s: \(outlivedAMinute ? "YES" : "NO"), it ran \(length / 1000) s\(settings.seconds.map { " of \($0) s" } ?? "")")
        add("Input sent: \(input.metadata) client metadata, \(input.reports) changes, \(input.heartbeats) heartbeats; \(input.failures) failed, \(input.restarts) restarts")
        add("Rumble received: \(input.rumbles)\(firstRumble.map { ", first \($0)" } ?? "")")
        add("Per second (pictures/Mbit): " + seconds.map { "\($0.frames)/\(Self.rounded($0.megabits))" }.joined(separator: " "))
        return lines
    }

    /// The service ended sessions without input 58 s after the connection (first live test).
    static let minuteLimitMs = 62_000

    static let kept = 180

    static func rounded(_ value: Double) -> String { String(format: "%.1f", value) }

    /// Neighbouring equal items as one with their number.
    private static func counted(_ items: [String], _ separator: String) -> String {
        var groups: [(item: String, count: Int)] = []
        for item in items {
            if groups.last?.item == item { groups[groups.count - 1].count += 1 } else { groups.append((item, 1)) }
        }
        return groups.map { $0.count == 1 ? $0.item : "\($0.item) ×\($0.count)" }.joined(separator: separator)
    }
}
#endif

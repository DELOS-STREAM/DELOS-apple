import Darwin
import DelosCore
import Foundation
import Synchronization

/// The stream test's lines in the diagnostic log, in every build. They are written on a queue of their own: they keep their
/// order, and its short name keeps the lines short (the uploaded report holds 128 KiB).
public enum StreamTestLog {
    /// Every line starts with it.
    public static let prefix = "[stream test]"
    private static let queue = DispatchQueue(label: "test", qos: .utility)

    public static func write(_ text: String) {
        queue.async { DiagLog.i("Stream", "\(prefix) \(text)") }
    }
}

/// The measurements of one phase of the stream test: a header, one line per statistics window (about a second), the frames
/// around at most three stutters and a summary. docs/ARCHITECTURE.md ("Stream test") explains every field; a value that was
/// not measured is left out, never 0.
public final class StreamTestRecorder: Sendable {
    /// The sound's lost and dropped frames since it was set up (``AudioOutput/playbackHealth``).
    public typealias AudioHealth = (underruns: Int, staleFrames: Int, overflowFrames: Int)

    /// The seconds at the phase's start that its summary leaves out and that write no stutter down: the arrival of the
    /// launch scene draws on the GPU until ``VideoLayerSink/effectRelease`` after it.
    static let settle = 4.0
    /// Under this share of the stream's bitrate the picture hardly changes: a menu, a loading screen. Such windows are counted
    /// (`still=`), because a phase of them cannot be compared with one of the game moving.
    static let stillShare = 0.2

    /// The fields of a line in their order: the name and its values, joined by slashes. The figures are ``AbRecorder``'s and
    /// the test's own.
    static let fields: [(name: String, keys: [String])] = [
        ("rx", ["receivedFps"]), ("mbps", ["receivedMbps"]), ("loss", ["lossPct"]), ("rtt", ["rttMs", "rttVarMs"]),
        ("host", ["hostMs"]), ("dec", ["decodedFps"]), ("decms", ["decodeMs", "decodeP95Ms", "decodeMaxMs"]),
        ("wait", ["waitingFrames", "waitingMaxFrames"]), ("busy", ["decodingFrames", "decodingMaxFrames"]), ("fail", ["failures"]),
        ("draw", ["drawnFps"]), ("show", ["shownFps"]), ("skip", ["skipped"]), ("late", ["late"]), ("rep", ["repeated"]),
        ("fw", ["frameWaitMs", "frameWaitP95Ms"]), ("gap", ["arrivalGapMs", "displayGapMs"]), ("stut", ["stutters"]),
        ("gpu", ["gpuMs"]), ("cpu", ["cpuPct"]), ("heat", ["heat"]), ("mem", ["memoryMB"]),
        ("au", ["underruns", "staleFrames", "overflowFrames"]), ("lead", ["audioLeadMs"]),
    ]
    /// Events: a summary gives their total, not the average.
    static let counted: Set = [
        "failures", "skipped", "late", "repeated", "stutters", "underruns", "staleFrames", "overflowFrames",
    ]
    /// The fields of the comparison at the test's end.
    static let compared: Set = ["rx", "mbps", "decms", "busy", "draw", "show", "skip", "gap", "stut", "cpu", "heat", "au", "lead"]

    private struct State {
        var windows: AbWindows
        var summary = AbSummary()
        var cpu: ProcessCpu?
        var began: Double?
        /// The previous window's end and the sound's health then.
        var last: Double?
        var audio: AudioHealth?
        var dumps = 0
        var bitrateKbps: Int?
        var still = 0
        var finished = false
    }

    let probe: StreamTestProbe
    /// "2/5 decoding".
    private let title: String
    private let place: String
    private let setup: String
    private let state: Mutex<State>
    private let write: @Sendable (String) -> Void
    private let memory: @Sendable () -> Double?
    private let heat: @Sendable () -> ProcessInfo.ThermalState

    public convenience init(
        phase: StreamTestPhase, number: Int, of count: Int, fps: Int, write: @escaping @Sendable (String) -> Void = StreamTestLog.write
    ) {
        self.init(phase: phase, number: number, of: count, fps: fps, cpu: ProcessCpu(), write: write)
    }

    init(
        phase: StreamTestPhase, number: Int, of count: Int, fps: Int, cpu: ProcessCpu?,
        memory: @escaping @Sendable () -> Double? = ProcessMemory.megabytes,
        heat: @escaping @Sendable () -> ProcessInfo.ThermalState = { ProcessInfo.processInfo.thermalState },
        write: @escaping @Sendable (String) -> Void
    ) {
        probe = StreamTestProbe(fps: fps)
        place = "\(number)/\(count)"
        title = "\(place) \(phase.kind.rawValue)"
        setup = phase.setup.text
        state = Mutex(State(windows: AbWindows(streamFPS: Double(fps)), cpu: cpu))
        self.write = write
        self.memory = memory
        self.heat = heat
    }

    /// The phase's picture is the player's: the header, with the stream's and the device's `facts`; the windows count from now.
    /// `bitrateKbps`: what the stream may use, for ``stillShare``.
    public func begin(facts: String, bitrateKbps: Int? = nil, now: Double = StreamTestRecorder.now) {
        state.withLock { s in
            guard s.began == nil, !s.finished else { return }
            s.began = now
            s.bitrateKbps = bitrateKbps
            probe.dump(from: now + Self.settle)
            write("phase \(title) \(setup) \(facts)")
        }
    }

    /// The clock of the renderers and the statistics sampler, seconds.
    public static var now: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }

    /// One statistics window. `frames`: the renderer's own figures, nil where the system decodes and presents. `presents`:
    /// the display reports when it showed a picture (``VideoRenderer/reportsPresentation``).
    func window(_ reading: StreamStatistics, frames: AbFrames.Window?, presents: Bool, audio: AudioHealth?, now: Double) {
        state.withLock { s in
            guard let began = s.began, !s.finished else { return }
            let cpu = s.cpu?.sample(now: now)
            let probed = probe.drain()
            let previous = (time: s.last, audio: s.audio)
            s.last = now
            s.audio = audio
            // The first window began before the phase
            guard let last = previous.time, now > last else { return }
            var values = Self.values(reading, frames: frames, presents: presents, probed: probed, seconds: now - last)
            values["cpuPct"] = cpu
            values["heat"] = Double(heat().rawValue)
            values["memoryMB"] = memory()
            if let audio, let before = previous.audio, audio.underruns >= before.underruns {
                values["underruns"] = Double(audio.underruns - before.underruns)
                values["staleFrames"] = Double(audio.staleFrames - before.staleFrames)
                values["overflowFrames"] = Double(audio.overflowFrames - before.overflowFrames)
            }
            let elapsed = now - began
            if elapsed > Self.settle {
                s.summary.add(values)
                if let limit = s.bitrateKbps, let mbps = values["receivedMbps"], mbps * 1000 < Double(limit) * Self.stillShare { s.still += 1 }
                _ = s.windows.add(values)
            }
            write("\(place) t=\(Int(elapsed.rounded()))" + Self.text { key in values[key].map { Self.number($0, wholeFrom: 10) } })
            writeDump(&s, began: began, now: now, ends: false)
        }
    }

    /// The phase is over: its summary, once. Returns its line of the comparison; nil when it never began.
    public func finish(now: Double = StreamTestRecorder.now) -> String? {
        probe.stop()
        return state.withLock { s in
            guard !s.finished else { return nil }
            s.finished = true
            guard let began = s.began else { return nil }
            writeDump(&s, began: began, now: now, ends: true)
            let summary = s.summary
            func average(_ key: String) -> String? {
                summary.average(key).map { Self.number(Self.counted.contains(key) ? $0 * Double(summary.count(of: key)) : $0) }
            }
            let measured = " windows=\(summary.count) stalls=\(s.windows.stalls)" + (s.bitrateKbps == nil ? "" : " still=\(s.still)")
            write("summary \(title) seconds=\(Int((now - began).rounded()))\(measured) dumps=\(s.dumps)" + Self.text { key in
                guard let average = average(key), let worst = summary.worst(key) else { return nil }
                return "\(average)(\(Self.number(worst)))"
            })
            return "result \(title) \(setup)\(measured)" + Self.text(only: Self.compared, average)
        }
    }

    private func writeDump(_ s: inout State, began: Double, now: Double, ends: Bool) {
        guard let dump = probe.takeDump(now: now, ends: ends) else { return }
        s.dumps += 1
        write("dump \(place) #\(s.dumps) t=\(Self.number(dump.at - began)) \(Self.text(dump))")
    }

    // MARK: Text

    /// ` name=value/value …` for every field whose first value `value` knows.
    private static func text(only names: Set<String>? = nil, _ value: (String) -> String?) -> String {
        fields.reduce(into: "") { line, field in
            guard names?.contains(field.name) ?? true else { return }
            let values = field.keys.prefix { value($0) != nil }.compactMap(value)
            if !values.isEmpty { line += " \(field.name)=\(values.joined(separator: "/"))" }
        }
    }

    /// Short and without trailing zeros: two decimals below 1, then one, and none from `wholeFrom` on (the lines of the
    /// seconds have it lower, there are many of them).
    static func number(_ value: Double, wholeFrom: Double = 100) -> String {
        var text = String(format: abs(value) < 1 ? "%.2f" : abs(value) < wholeFrom ? "%.1f" : "%.0f", value)
        guard text.contains(".") else { return text }
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    static func values(
        _ reading: StreamStatistics, frames: AbFrames.Window?, presents: Bool, probed: StreamTestProbe.Window, seconds: Double
    ) -> [String: Double] {
        var values = AbRecorder.values(
            frames,
            network: AbRecorder.Network(
                receivedFPS: reading.incomingFPS, lossPercent: reading.lostFramesPercent, rttMilliseconds: reading.networkMilliseconds,
                rttVarianceMilliseconds: reading.networkVarianceMilliseconds, hostMilliseconds: reading.hostAverageMilliseconds),
            onePercentLowFPS: nil)
        values["receivedMbps"] = reading.receiveMbps
        values["decodeP95Ms"] = frames?.decode?.p95Milliseconds
        values["decodeMaxMs"] = frames?.decode?.maximumMilliseconds
        if let frames {
            values["skipped"] = Double(frames.skipped)
            values["repeated"] = reading.repeatedRefreshesPerSecond.map { ($0 * seconds).rounded() }
            // The video layer's presentation times are the pipeline's estimate
            if presents {
                if frames.seconds > 0 { values["shownFps"] = Double(frames.presented) / frames.seconds }
                values["late"] = reading.lateRefreshesPerSecond.map { ($0 * seconds).rounded() }
            }
        } else {
            // The system's renderer: what it was handed, and its own counts of what it showed and dropped
            values["drawnFps"] = Double(probed.displayed) / seconds
            values["shownFps"] = reading.renderingFPS
            values["skipped"] = reading.droppedFramesPerSecond.map { ($0 * seconds).rounded() }
        }
        values["waitingFrames"] = probed.waiting?.average
        values["waitingMaxFrames"] = probed.waiting.map { Double($0.maximum) }
        values["decodingFrames"] = probed.decoding?.average
        values["decodingMaxFrames"] = probed.decoding.map { Double($0.maximum) }
        if frames != nil { values["failures"] = Double(probed.failures) }
        values["arrivalGapMs"] = probed.longestArrival.map { $0 * 1000 }
        values["displayGapMs"] = probed.longestGap.map { $0 * 1000 }
        values["stutters"] = Double(probed.stutters)
        values["gpuMs"] = probed.gpuSeconds.map { $0 * 1000 }
        values["audioLeadMs"] = reading.audio?.delayMilliseconds
        return values
    }

    /// The frames of a stutter, whole milliseconds: `host,rx,hand,dec,show,KiB` per frame. The first two are the time since
    /// the frame before (the host's stamp, the arrival), the others the frame's own way: complete to handed to the decoder,
    /// from there until its picture came back, from there until it was handed to the display. `-`: did not happen. `K` marks
    /// a key frame, `*` the frame that triggered it, `!n` n frames lost before this one.
    static func text(_ dump: StreamTestProbe.Dump) -> String {
        let reason = switch dump.reason {
        case .gap(let seconds): "gap=\(number(seconds * 1000))"
        case .decode(let seconds): "decode=\(number(seconds * 1000))"
        }
        guard let first = dump.frames.first else { return reason }
        func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
        func arrival(_ frame: StreamTestProbe.Frame) -> Double { frame.complete ?? frame.handed }
        // Differences of rounded times, so the rounding does not add up over the frames
        func host(_ frame: StreamTestProbe.Frame) -> Int { ms((Double(frame.hostUs) - Double(first.hostUs)) / 1_000_000) }
        func received(_ frame: StreamTestProbe.Frame) -> Int { ms(arrival(frame) - arrival(first)) }
        var text = "\(reason) first=\(first.number) frames=\(dump.frames.count) host,rx,hand,dec,show,KiB: "
        var previous = first
        for (index, frame) in dump.frames.enumerated() {
            if index > 0 { text += ";" }
            let lost = frame.number - previous.number - 1
            if index > 0, lost > 0 { text += "!\(lost) " }
            text += "\(host(frame) - host(previous)),\(received(frame) - received(previous)),\(ms(frame.handed - arrival(frame))),"
            text += (frame.decoded.map { "\(ms($0 - frame.handed))" } ?? "-") + ","
            text += (frame.displayed.map { "\(ms($0 - (frame.decoded ?? frame.handed)))" } ?? "-") + ",\((frame.bytes + 512) / 1024)"
            if frame.keyFrame { text += "K" }
            if index == dump.trigger { text += "*" }
            previous = frame
        }
        return text
    }
}

/// The memory the system charges the app with (`phys_footprint`, what Xcode's gauge shows and the system's limit counts).
enum ProcessMemory {
    static func megabytes() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : nil
    }
}

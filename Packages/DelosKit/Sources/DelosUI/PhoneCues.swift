import CoreHaptics
import DelosCore
import Foundation
import Synchronization

extension Cue {
    /// The steps through a list or a value, which repeat while a direction is held.
    var isStep: Bool { self == .move || self == .step }
}

/// A prepared pattern: a cue, or its weaker step while a direction is held.
struct CuePlay: Hashable, Sendable {
    let cue: Cue
    var held = false
}

/// What the iPhone plays for each cue, one cue at a time: a new one replaces what is left of the last.
struct CueVoice {
    struct Turn: Equatable {
        let play: CuePlay
        /// The pattern that still plays and ends here.
        let cuts: CuePlay?
    }

    /// A move this soon after another cue is that press's own focus change: the press is felt, not the move.
    static let samePress = 0.05
    /// Steps closer together than this are one run, held or not (a finger on a slider): each is a weaker one.
    static let run = 0.12

    private var last: (play: CuePlay, at: Double, ends: Double)?

    /// The turn of [cue] at [now]; nil: it plays nothing. [repeating]: a held direction sent it. [lasts]: until its pattern ends.
    mutating func next(_ cue: Cue, at now: Double, repeating: Bool, lasts: Double) -> Turn? {
        if let last {
            let since = now - last.at
            if last.play.cue == cue, since < CueRepeatGuard.interval { return nil }
            if cue.isStep, !last.play.cue.isStep, since < Self.samePress { return nil }
        }
        let running = last.map { $0.play.cue == cue && now - $0.at < Self.run } ?? false
        let play = CuePlay(cue: cue, held: cue.isStep && (repeating || running))
        let cuts = last.flatMap { $0.ends > now ? $0.play : nil }
        last = (play, now, now + lasts)
        return Turn(play: play, cuts: cuts)
    }
}

/// A haptic engine with one prepared player per pattern. ``PhoneCuePlayer`` calls it on its own queue only.
protocol CueEngine: AnyObject, Sendable {
    /// Called from any thread; true: the patterns are gone with the engine, false: it only has to be started again.
    var onStop: (@Sendable (Bool) -> Void)? { get set }
    func start() throws
    func stop()
    func load(_ patterns: [CuePlay: [CueTap]]) throws
    func play(_ play: CuePlay, after delay: Double) throws
    func cut(_ play: CuePlay) throws
}

/// The iPhone's interface haptics (``CuePatterns``). The engine runs and every pattern has its player before the first cue; all
/// work is on a queue of its own, the caller only hands the cue over. Haptics only: neither the sounds' switch nor the ring
/// switch has a say. An engine the system took is made again, and one nobody used for a while rests.
final class PhoneCuePlayer: @unchecked Sendable {
    /// The engine rests after this long without a cue.
    static let rest = 30.0

    private let queue = DispatchQueue(label: "io.github.meitoncz.delos.interface-haptics", qos: .userInteractive)
    private let make: @Sendable () throws -> any CueEngine
    private let clock: @Sendable () -> Double
    private let wanted: Mutex<CueTuning>
    // On the queue only
    private var engine: (any CueEngine)?
    private var running = false
    private var loaded: CueTuning?
    private var voice = CueVoice()
    private var lastUse = 0.0
    private var restPlanned = false
    private var failed = false

    init(tuning: CueTuning = CueTuning(), clock: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime },
         make: @escaping @Sendable () throws -> any CueEngine) {
        wanted = Mutex(tuning)
        self.clock = clock
        self.make = make
    }

    /// Starts the engine ahead of the first cue.
    func prepare() {
        queue.async { [self] in attempt { _ = try ready() } }
    }

    /// Plays [cue] [delay] seconds from now, when its sound is heard. [repeating]: a held direction sent it.
    func play(_ cue: Cue, repeating: Bool = false, delay: Double = 0) {
        let asked = clock()
        queue.async { [self] in
            let taps = wanted.withLock { $0 }.taps(cue)
            guard !taps.isEmpty else { return }
            let lasts = delay + (taps.map { $0.time + $0.duration }.max() ?? 0)
            guard let turn = voice.next(cue, at: asked, repeating: repeating, lasts: lasts) else { return }
            attempt {
                let playing = running
                let engine = try ready()
                if playing, let cuts = turn.cuts { try engine.cut(cuts) }
                try engine.play(turn.play, after: max(0, asked + delay - clock()))
            }
        }
    }

    /// Plays everything as [tuning] says from now on.
    func tune(_ tuning: CueTuning) {
        wanted.withLock { $0 = tuning }
        queue.async { [self] in
            // A slider asks many times: only the newest choice is loaded
            if engine != nil { attempt { try loadIfChanged() } }
        }
    }

    /// Waits for everything asked so far (tests).
    func settle() { queue.sync {} }

    private func ready() throws -> any CueEngine {
        let engine = try self.engine ?? made()
        if !running {
            try engine.start()
            running = true
        }
        try loadIfChanged()
        lastUse = clock()
        planRest()
        failed = false
        return engine
    }

    private func made() throws -> any CueEngine {
        let created = try make()
        created.onStop = { [weak self, weak created] gone in
            guard let self, let created else { return }
            queue.async { [self] in
                guard engine === created else { return }
                running = false
                // Made again at once, so the next cue finds it ready
                if gone {
                    drop()
                    attempt { _ = try ready() }
                }
            }
        }
        engine = created
        return created
    }

    private func loadIfChanged() throws {
        let tuning = wanted.withLock { $0 }
        guard tuning != loaded else { return }
        var patterns: [CuePlay: [CueTap]] = [:]
        for cue in Cue.allCases {
            for held in cue.isStep ? [false, true] : [false] {
                let taps = tuning.taps(cue, held: held)
                if !taps.isEmpty { patterns[CuePlay(cue: cue, held: held)] = taps }
            }
        }
        try engine?.load(patterns)
        loaded = tuning
    }

    private func drop() {
        engine = nil
        running = false
        loaded = nil
    }

    /// A failure costs its own cue only; the next one makes a new engine.
    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch {
            if !failed { DiagLog.w("Feedback", "Interface haptics failed on the iPhone: \(error.localizedDescription)") }
            failed = true
            drop()
        }
    }

    private func planRest(after seconds: Double = PhoneCuePlayer.rest) {
        guard !restPlanned else { return }
        restPlanned = true
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.restPlanned = false
            self?.restIfUnused()
        }
    }

    /// On the queue: stops an engine without a cue for ``rest`` seconds; its players stay for the next start.
    private func restIfUnused() {
        guard running else { return }
        let left = lastUse + Self.rest - clock()
        if left > 0 { return planRest(after: left) }
        running = false
        engine?.stop()
    }

    /// Looks now whether the engine may rest (tests).
    func checkRest() { queue.sync { restIfUnused() } }
}

/// The iPhone's Taptic Engine.
final class TapticCueEngine: CueEngine, @unchecked Sendable {
    var onStop: (@Sendable (Bool) -> Void)?
    private let engine: CHHapticEngine
    private var players: [CuePlay: any CHHapticPatternPlayer] = [:]

    init() throws {
        engine = try CHHapticEngine()
        // Haptics only, as the stream's rumble engines: one that may play audio initializes against the app's audio session
        engine.playsHapticsOnly = true
        // Resuming from the engine's own shutdown would shift a pattern's start: PhoneCuePlayer rests it instead
        engine.isAutoShutdownEnabled = false
        engine.resetHandler = { [weak self] in self?.onStop?(true) }
        engine.stoppedHandler = { [weak self] reason in
            self?.onStop?(reason == .systemError || reason == .engineDestroyed)
        }
    }

    func start() throws { try engine.start() }

    func stop() { engine.stop() }

    func load(_ patterns: [CuePlay: [CueTap]]) throws {
        players = try patterns.mapValues { try engine.makePlayer(with: CueTaps.pattern($0)) }
    }

    func play(_ play: CuePlay, after delay: Double) throws {
        try players[play]?.start(atTime: delay > 0.001 ? engine.currentTime + delay : CHHapticTimeImmediate)
    }

    func cut(_ play: CuePlay) throws { try players[play]?.stop(atTime: CHHapticTimeImmediate) }
}

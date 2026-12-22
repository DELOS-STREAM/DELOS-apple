import DelosCore

/// What one phase of the guided stream test streams with (Debug info's Stream test, ``StreamTestPlan``): the three choices
/// the renderer takes when it is made. Everything else stays the player's.
public struct StreamTestSetup: Sendable, Equatable {
    public var framePacing: FramePacing
    public var asyncDecode: Bool
    public var renderer: RendererChoice

    public init(framePacing: FramePacing, asyncDecode: Bool, renderer: RendererChoice) {
        self.framePacing = framePacing
        self.asyncDecode = asyncDecode
        self.renderer = renderer
    }

    /// Whether a stream with `other` would run the same: two choices of one renderer are the same (automatic is the Metal
    /// layer everywhere but on Apple TV), and asynchronous decoding means nothing where VideoToolbox is not DELOS's (the
    /// system decodes, or the stream is PyroWave).
    func runsLike(_ other: StreamTestSetup, pyroWave: Bool) -> Bool {
        framePacing == other.framePacing && renderer.output == other.renderer.output
            && (asyncDecode == other.asyncDecode || pyroWave || renderer.output == nil)
    }

    var text: String {
        "pacing=\(framePacing.rawValue) async=\(asyncDecode ? "on" : "off") choice=\(renderer.rawValue)"
    }
}

/// One phase of the stream test.
public struct StreamTestPhase: Sendable, Equatable {
    /// What the phase tries; the raw value is its name in the log.
    public enum Kind: String, Sendable {
        /// The player's own settings.
        case own
        /// Asynchronous decoding the other way round.
        case decoding
        /// Balanced frame pacing, or Lowest latency for a player who uses Balanced.
        case pacing
        /// The system decodes and presents (``RendererChoice/layer``).
        case system
        /// The player's own settings again: what differs from the first phase is warm-up, heat or the game.
        case again
    }

    public var kind: Kind
    public var setup: StreamTestSetup

    public init(kind: Kind, setup: StreamTestSetup) {
        self.kind = kind
        self.setup = setup
    }
}

public enum StreamTestPlan {
    /// The phases of a test for a player who streams with `own`, in their order. A phase that would run like an earlier one
    /// is left out, but the last always repeats the first.
    public static func phases(own: StreamTestSetup, pyroWave: Bool = false) -> [StreamTestPhase] {
        var decoding = own, pacing = own, system = own
        decoding.asyncDecode.toggle()
        pacing.framePacing = own.framePacing == .balanced ? .lowestLatency : .balanced
        system.renderer = .layer
        var phases = [StreamTestPhase(kind: .own, setup: own)]
        for (kind, setup) in [(StreamTestPhase.Kind.decoding, decoding), (.pacing, pacing), (.system, system)]
        where !phases.contains(where: { setup.runsLike($0.setup, pyroWave: pyroWave) }) {
            phases.append(StreamTestPhase(kind: kind, setup: setup))
        }
        return phases + [StreamTestPhase(kind: .again, setup: own)]
    }
}

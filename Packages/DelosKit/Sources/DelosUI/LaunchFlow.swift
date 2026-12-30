import DelosMedia

/// Who sends the pictures, for what may still happen to them right after the first one (``LaunchFlow``, `LaunchFlow.kt:4 · LaunchSource`).
enum LaunchSource: Sendable {
    /// Sends nothing while nothing moves on its desktop.
    case pc
    /// A console: pictures all the time.
    case console
    /// Starts its video again seconds after the first pictures, in the size it was asked for or in one of its own.
    case restarting
}

/// What the renderer says about the pictures of a stream that starts (`LaunchFlow.kt:16 · LaunchVideo`). Android's `starts`, `restarting` and
/// `awaitsHdr` have no counterpart: VideoToolbox goes on through a new HDR mode, and a session made again shows as a change of size or a gap.
struct LaunchVideo: Sendable {
    /// A picture was on the screen.
    var presented: Bool
    /// Pictures shown since the start.
    var shown = 1
    var source = LaunchSource.pc
    var size = Size()
    /// The size asked for; zero: none.
    var asked = Size()

    struct Size: Equatable, Sendable {
        var width = 0, height = 0
    }

    init(presented: Bool, shown: Int = 1, source: LaunchSource = .pc, size: Size = Size(), asked: Size = Size()) {
        self.presented = presented
        self.shown = shown
        self.source = source
        self.size = size
        self.asked = asked
    }

    /// The renderer's [counters]; [baseline] pictures were on the screen before this start.
    init(_ counters: VideoPresentationCounters, since baseline: Int, source: LaunchSource, size: Size, asked: Size) {
        self.init(presented: counters.shown > baseline, shown: counters.shown, source: source, size: size, asked: asked)
    }

    /// Turned streams give their size the other way round.
    var asAsked: Bool {
        asked.width == 0 || min(size.width, size.height) == min(asked.width, asked.height)
            && max(size.width, size.height) == max(asked.width, asked.height)
    }
}

/// When a stream that starts really runs, so that the tunnel may open into it: its first picture alone does not say so (owner, 2026-12-29;
/// `LaunchFlow.kt:43`). Asked every few milliseconds with what the renderer shows. Pure; the clock is the caller's, in milliseconds.
struct LaunchFlow {
    /// Pictures in a row that show a stream runs.
    static let inARow = 3
    /// A desktop where nothing moves sends one picture and is quiet.
    static let stillMs: Int64 = 100
    /// Longer without a picture is a gap; three pictures at 30 a second and some jitter fit in.
    static let gapMs: Int64 = 120
    /// One that restarts sends up to four pictures, then none for three seconds.
    static let restartMs: Int64 = 250
    /// In another size than the one asked for it may still change; after this long it has kept its own.
    static let ownSizeMs: Int64 = 1000
    /// After the first picture: from here on any fresh picture opens the tunnel.
    static let longestMs: Int64 = 1500
    static let restartLongestMs: Int64 = 4000
    static let freshMs: Int64 = 100
    /// Whatever happens, no tunnel over a stream that had a picture.
    static let lastMs: Int64 = 10_000

    /// When the first picture was shown.
    private(set) var first: Int64?
    private var counted = 0
    private var size = LaunchVideo.Size()
    // The pictures since the last gap: how many, the first and the last
    private var pictures = 0
    private var from: Int64 = 0
    private var last: Int64 = 0

    /// Whether the tunnel may open.
    mutating func runs(at now: Int64, _ video: LaunchVideo) -> Bool {
        guard let first = first ?? (video.presented ? now : nil) else { return false }
        if self.first == nil {
            self.first = first
            counted = video.shown - 1
            size = video.size
        }
        if video.size != size {
            // What was shown before says nothing about what comes now
            size = video.size
            pictures = 0
        }
        // A counter read in the middle of a change may be off for a moment
        counted = min(counted, video.shown)
        let fresh = video.shown - counted
        if fresh > 0 {
            counted = video.shown
            if pictures == 0 || now - last > Self.gapMs {
                pictures = 0
                from = now
            }
            pictures += fresh
            last = now
        } else if video.source != .pc, now - last > Self.gapMs {
            pictures = 0
        }
        let enough = switch video.source {
        case .pc: pictures >= Self.inARow || pictures > 0 && now - from >= Self.stillMs
        case .console: pictures >= Self.inARow
        case .restarting: pictures > 0 && last - from >= (video.asAsked ? Self.restartMs : Self.ownSizeMs)
        }
        // A bad network never has a long run: the game goes on behind the tunnel, so it opens on a picture that is fresh
        let since = now - first, longest = video.source == .restarting ? Self.restartLongestMs : Self.longestMs
        return enough || since >= longest && pictures > 0 && now - last <= Self.freshMs || since >= Self.lastMs
    }
}

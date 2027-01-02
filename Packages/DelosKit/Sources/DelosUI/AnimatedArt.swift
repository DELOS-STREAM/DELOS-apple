import CoreGraphics
import DelosData
import ImageIO
import SwiftUI

/// When animated artwork plays and how much of it plays at once (`AnimatedPlayback` of DELOS for Android). The animation of
/// a hero, a tile or a logo follows the same rules as the rest of the app's motion: nothing moves with reduced motion or
/// the system's Reduce Motion, and nothing runs where it cannot be seen.
enum AnimatedPlayback {
    /// The most pixels a decoded frame of an Artwork screen tile has across.
    static let tileWidth = 520
    /// A hero frame is decoded at half the hero area (2100 px) at most, which the blur hides anyway.
    static let heroWidth = 1050
    /// How long a game must stay the focused one before its animated hero starts (the still hero shows meanwhile), ms.
    static let heroDwell = 500.0
    /// How long an animated hero that stopped (the focus moved on, a portal opened) stays paused on its last frame before it
    /// is released and the still hero shows, ms. Longer than the 900 ms cross-fade to the next game and the 800 ms fade-out,
    /// which remove the hero themselves.
    static let heroHold = 1000.0

    /// Whether the animated hero may start: playing is allowed ([animate]) and the game has been focused for ``heroDwell``.
    static func heroMayPlay(animate: Bool, dwelledMillis: Double) -> Bool { animate && dwelledMillis >= heroDwell }

    /// Whether the animation of a view plays now. [visible]: the view is on screen and not covered; [foreground]: the app
    /// is active; [streaming]: a stream is being started or runs; [systemReduceMotion]: the system's Reduce Motion
    /// (Android's animations-off developer setting is the closest one).
    static func shouldPlay(visible: Bool, foreground: Bool, streaming: Bool, reducedMotion: Bool, systemReduceMotion: Bool) -> Bool {
        visible && foreground && !streaming && !reducedMotion && !systemReduceMotion
    }

    /// Whether a playing cover holds the frame it shows: in the background, and in the [light] look (``LightLook``) through a
    /// run of fast focus steps, where all the visible covers' new frames come on top of the glide (with the artwork still its row went
    /// from 28 to 36 fps, DELOS-apple#93). It plays on from that frame when the run ends.
    static func held(foreground: Bool, focusRun: Bool, light: Bool = LightLook.on) -> Bool { !foreground || (focusRun && light) }

    /// Whether [layer] stops the library's animated artwork (`layerStopsDashboardArt`): a dialog covers the screen. A
    /// context menu does not: the covers stay visible beside its card (only dimmed), so they keep playing, without a restart.
    static func layerStopsLibraryArt(_ layer: Layers.Layer?) -> Bool {
        switch layer {
        case nil, .context?: false
        case .dialog?, .buttonCapture?, .psModel?: true
        }
    }

    /// The size a [width] × [height] animation is decoded at: never enlarged, the shape kept, and no bigger than the view it
    /// is drawn in needs. With only [maxWidth] it is that many pixels across at most. With a [maxHeight] too, the view is
    /// [maxWidth] × [maxHeight]: a cropped animation (not [fit]) is decoded just big enough to cover it, a [fit] one just big
    /// enough to fit in it.
    static func decodeSize(width: Int, height: Int, maxWidth: Int, maxHeight: Int = .max, fit: Bool = false) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (1, 1) }
        let byWidth = Double(maxWidth) / Double(width)
        let scale = min(maxHeight == .max ? byWidth
            : fit ? min(byWidth, Double(maxHeight) / Double(height))
            : max(byWidth, Double(maxHeight) / Double(height)), 1)
        if scale >= 1 { return (width, height) }
        return (max(Int((Double(width) * scale).rounded()), 1), max(Int((Double(height) * scale).rounded()), 1))
    }
}

/// The clock of a playing animation: which frame shows and when the next one is due, as the Android platform's
/// `AnimatedImageDrawable` keeps it (`onDraw` in hwui). Each frame stays for its duration
/// (``AnimatedImageInfo/frameMillis(unclampedSeconds:clampedSeconds:gif:)``), measured from when it was due, so the
/// animation keeps its pace; at most one frame changes per display frame, so a frame of 0 ms shows for one; and a frame
/// that came late (it was still being decoded, the screen was not drawn) keeps its whole time instead of the following ones
/// rushing by. Times in milliseconds of any clock.
struct FrameClock: Equatable {
    let durations: [Int]
    /// The animation repeats forever; else it plays once and stops on its last frame.
    var repeats: Bool
    /// The frame shown.
    private(set) var index = 0
    /// The pass ended on the last frame (only without [repeats]); a single frame never moves.
    private(set) var finished: Bool
    /// At the last display frame the next frame was due but not decoded yet.
    private(set) var waiting = false
    /// The animation's own time, which runs while it is drawn.
    private var time: Double
    private var lastDraw: Double
    /// When, in [time], the next frame shows.
    private var due: Double

    init(durations: [Int], repeats: Bool, now: Double) {
        self.durations = durations
        self.repeats = repeats
        finished = durations.count < 2
        time = now
        lastDraw = now
        due = now + Double(durations.first ?? 0)
    }

    /// The frame that shows next, nil once the pass has ended.
    var nextIndex: Int? { finished ? nil : index(after: index) }

    /// The frame after [frame] in play order: nil after the last one of a pass that does not repeat.
    func index(after frame: Int) -> Int? {
        repeats || frame + 1 < durations.count ? (frame + 1) % durations.count : nil
    }

    /// A display frame at [now]: the clock runs on, and the next frame shows if it is due and [ready] (decoded). True when
    /// it does.
    mutating func draw(at now: Double, ready: Bool) -> Bool {
        time += now - lastDraw
        lastDraw = now
        let isDue = nextIndex != nil && time >= due
        waiting = isDue && !ready
        guard let next = nextIndex, ready, isDue else { return false }
        let shownAt = due
        index = next
        if !repeats, index == durations.count - 1 {
            finished = true
            return true
        }
        due += Double(durations[index])
        // Shown only now, it would be gone at once: the clock goes back to when this frame was due
        if time >= due { time = shownAt }
        return true
    }
}

/// One playing animation: the frame shown and at most ``lookahead`` frames after it, decoded in order, one at a time, as
/// soon as there is room (a frame of a tile is about a megabyte). The view draws ``frame(at:)`` at every display frame while
/// it plays; ``restart()`` plays it from the first frame again. [label] names it in the debug build's ``ArtFPS`` lines.
@MainActor
final class AnimationPlayer {
    /// The frames decoded ahead of the one shown: two, so a frame keeps the time of two to be decoded and handed to the
    /// main actor, and a 60 fps animation keeps its pace while the main thread is busy (one was not enough for a 62.5 fps
    /// cover with 5 ms of a 120 Hz display frame taken; `AnimatedArtBenchmark`).
    static let lookahead = 2

    let info: AnimatedImageInfo
    private let label: String
    private let decoder: AnimatedFrameDecoder
    /// The first frame, kept for a restart.
    private let first: CGImage
    private let fileRate: Double
    private var repeats: Bool
    private var clock: FrameClock?
    private var current: CGImage
    /// The frames decoded after the one shown, in play order.
    private var ahead: [(index: Int, image: CGImage)] = []
    private var decoding: Int?
    /// Changes at every restart, so a frame still being decoded for the earlier start is dropped.
    private var generation = 0

    private init(info: AnimatedImageInfo, label: String, decoder: AnimatedFrameDecoder, first: CGImage, repeats: Bool) {
        self.info = info
        self.label = label
        self.decoder = decoder
        self.first = first
        self.repeats = repeats
        current = first
        fileRate = Double(info.frameCount) * 1000 / Double(max(info.loopMillis, 1))
    }

    /// The animation of [data] decoded for a view of [maxWidth] × [maxHeight] pixels (``AnimatedPlayback/decodeSize``) with
    /// its first frame ready; nil when it does not play or cannot be decoded. [repeats]: forever, else once.
    static func load(_ data: Data, label: String, maxWidth: Int, maxHeight: Int = .max, fit: Bool = false, repeats: Bool = true,
                     render: (@Sendable (CGImage) -> CGImage?)? = nil) async -> AnimationPlayer? {
        let loaded = await Task.detached(priority: .userInitiated) { () -> (AnimatedImageInfo, AnimatedFrameDecoder, CGImage)? in
            guard let info = AnimatedImageInfo.of(data) else { return nil }
            let size = AnimatedPlayback.decodeSize(width: info.width, height: info.height, maxWidth: maxWidth, maxHeight: maxHeight, fit: fit)
            guard let decoder = AnimatedFrameDecoder(data: data, maxPixelSize: max(size.width, size.height), render: render),
                  let first = await decoder.frame(0) else { return nil }
            return (info, decoder, first)
        }.value
        guard let loaded, !Task.isCancelled else { return nil }
        return AnimationPlayer(info: loaded.0, label: label, decoder: loaded.1, first: loaded.2, repeats: repeats)
    }

    /// Repeats forever from now on (a looped hero whose next pass could not be decoded).
    func repeatForever() {
        repeats = true
        clock?.repeats = true
        prefetch()
    }

    /// The pass has ended on its last frame.
    var finished: Bool { clock?.finished ?? false }

    /// The frame to draw at [date]; the first call starts the clock.
    func frame(at date: Date) -> CGImage {
        let now = date.timeIntervalSinceReferenceDate * 1000
        guard var clock else {
            clock = FrameClock(durations: info.durations, repeats: repeats, now: now)
            prefetch()
            return current
        }
        let upcoming = clock.nextIndex
        let shown = clock.draw(at: now, ready: upcoming != nil && ahead.first?.index == upcoming)
        if shown { current = ahead.removeFirst().image }
        self.clock = clock
        ArtFPS.drew(label, at: now, shown: shown, waited: clock.waiting, width: first.width, height: first.height, fileRate: fileRate)
        prefetch()
        return current
    }

    /// From the first frame at the next draw (the Android platform's `start()` after a `stop()`).
    func restart() {
        clock = nil
        current = first
        ahead = []
        decoding = nil
        generation += 1
    }

    /// Decodes the frame after the last one decoded, while fewer than ``lookahead`` are; each decoded frame asks for the
    /// next one at once, a frame that cannot be decoded is asked for again at the next display frame.
    private func prefetch() {
        guard decoding == nil, ahead.count < Self.lookahead, let clock, !clock.finished,
              let index = clock.index(after: ahead.last?.index ?? clock.index) else { return }
        decoding = index
        let generation = generation
        #if DEBUG
        let asked = ContinuousClock.now
        #endif
        Task { [weak self, decoder] in
            let image = await decoder.frame(index)
            guard let self, self.generation == generation else { return }
            self.decoding = nil
            guard let image else { return }
            #if DEBUG
            let waited = ContinuousClock.now - asked
            ArtFPS.decoded(label, millis: Double(waited.components.seconds) * 1000 + Double(waited.components.attoseconds) / 1e15)
            #endif
            ahead.append((index, image))
            prefetch()
        }
    }
}

/// An animation to play and what names it: a new [key] (another file, a new version of the artwork) loads it again.
struct AnimatedSource: Equatable, Sendable {
    let key: String
    let data: Data

    static func == (a: AnimatedSource, b: AnimatedSource) -> Bool { a.key == b.key }
}

/// The playing animation of an image over its still first frame, which the caller draws underneath (`AnimatedArtLayer`):
/// decoded for a view of [width] × [height] pixels (cropped to fill it, or [fit] whole) only while [playing], released
/// when it stops (the still shows then), and played from its first frame again when the app comes back to the
/// foreground. Nothing is drawn until the first frame is decoded; then it fades in.
struct AnimatedArtLayer: View {
    let source: AnimatedSource?
    let playing: Bool
    let width: Int
    var height = Int.max
    var fit = false
    var alignment = Alignment.center
    /// Drawn by a layer of its own (``AnimatedFramesLayer``), not a SwiftUI timeline: for a view that is never inside a layer
    /// effect, cropped to fill and centred.
    var layered = false
    /// Stands on the frame it shows (the row it lies in moves).
    var held = false
    /// True once the animation has faded in over the still, false as soon as it is released: the caller hides the still
    /// meanwhile, so a transparent animation does not show the first frame through it.
    var covering: Binding<Bool>?

    /// Most pictures have no animation: nothing is made for them.
    var body: some View {
        if let source {
            PlayedArt(source: source, playing: playing, width: width, height: height, fit: fit, alignment: alignment, layered: layered, held: held, covering: covering)
                .transition(.identity)
        }
    }
}

private struct PlayedArt: View {
    let source: AnimatedSource
    let playing: Bool
    let width: Int
    let height: Int
    let fit: Bool
    let alignment: Alignment
    let layered: Bool
    let held: Bool
    let covering: Binding<Bool>?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.focusRun) private var focusRun
    @Environment(\.covered) private var asleep
    @State private var player: AnimationPlayer?
    @State private var retainedKey: String?
    @State private var shown = false

    private struct LoadKey: Equatable {
        let source: AnimatedSource
        let playing: Bool
        let width: Int
        let height: Int
        let fit: Bool
    }

    var body: some View {
        let foreground = scenePhase == .active, playing = playing && !asleep
        ZStack {
            if let player, layered, !fit, alignment == .center {
                AnimatedFramesLayer(player: player, key: source.key, paused: held || AnimatedPlayback.held(foreground: foreground, focusRun: focusRun))
                    .opacity(shown ? 1 : 0)
            } else if let player {
                TimelineView(.ambient(paused: !foreground)) { context in
                    let frame = player.frame(at: context.date)
                    let _ = AnimatedFrames.shown(source.key, frame)
                    Image(decorative: frame, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: fit ? .fit : .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                }
                .clipped()
                .opacity(shown ? 1 : 0)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: LoadKey(source: source, playing: playing, width: width, height: height, fit: fit)) {
            releaseFrame()
            shown = false
            player = nil
            covering?.wrappedValue = false
            guard playing else { return }
            guard let loaded = await AnimationPlayer.load(source.data, label: source.key, maxWidth: width, maxHeight: height, fit: fit) else { return }
            AnimatedFrames.retain(source.key)
            retainedKey = source.key
            player = loaded
            withAnimation(Motion.fadeIn) { shown = true } completion: { if shown { covering?.wrappedValue = true } }
        }
        .onChange(of: foreground) { _, now in if now { player?.restart() } }
        .onDisappear {
            releaseFrame()
            covering?.wrappedValue = false
        }
    }

    private func releaseFrame() {
        if let retainedKey { AnimatedFrames.forget(retainedKey) }
        retainedKey = nil
    }
}

/// The frame each playing animation showed last, by its source's key: a cover that starts flying (the game overview's
/// shared cover) takes the frame its card shows instead of jumping back to the still first frame. One image per
/// playing animation, replaced at every display frame and dropped when its layer releases it.
@MainActor
enum AnimatedFrames {
    private static var frames: [String: CGImage] = [:]
    private static var users: [String: Int] = [:]

    static func retain(_ key: String) { users[key, default: 0] += 1 }

    static func shown(_ key: String, _ frame: CGImage) {
        guard users[key, default: 0] > 0 else { return }
        frames[key] = frame
    }

    static func forget(_ key: String) {
        guard let count = users[key] else { return }
        if count > 1 {
            users[key] = count - 1
        } else {
            users[key] = nil
            frames[key] = nil
        }
    }

    /// The frame the animation [key] showed last, nil when none plays.
    static func last(_ key: String) -> CGImage? { frames[key] }
}

extension Motion {
    /// An animation's fade-in over its still (`Motion.FADE` with `Motion.Ease`).
    static var fadeIn: Animation { .timingCurve(0.25, 0.1, 0.25, 1, duration: fade / 1000) }
}

/// Whether something of the shell covers the screen's animated artwork: the side menu or the portal into a PC. An object that whoever plays
/// artwork reads by itself: as a value of the surroundings it drew the root and the library as the side menu opened.
@MainActor @Observable
final class ShellArtCover {
    var covers = false
}

extension EnvironmentValues {
    /// What of the shell covers the screen's animated artwork (the root sets it).
    @Entry var shellArtCover: ShellArtCover?
    /// Animated artwork may play on this screen now (the library's or the Artwork screen's rule); each view adds whether it is
    /// itself on screen.
    @Entry var artMotion = false
}

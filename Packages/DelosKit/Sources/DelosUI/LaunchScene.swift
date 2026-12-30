import CoreGraphics
import DelosCore
import DelosData
import DelosMedia
import Foundation
import Observation
import SwiftUI

/// Runs the launch scene's ``LaunchTimeline`` on the system's clock while the loader is up: it ticks every 16 ms to move
/// the phases and the connection line, and says when the scene is over. What changes every frame (the ring, the
/// opening, the tunnel) is read by the drawing from ``timeline`` and is not observed.
@MainActor
@Observable
final class LaunchDirector {
    /// The scene is up (it ends when its exit is done, or the stream stops).
    private(set) var isActive = true
    /// The scene opens over the picture.
    private(set) var opens = false
    /// The connection line told now.
    private(set) var line: String?
    @ObservationIgnored private(set) var timeline: LaunchTimeline
    @ObservationIgnored let run = LaunchTunnelRun()
    /// The tunnel of this start, drawn once; nil: the still scene (reduced motion, the light look; as on a TV on Android, StreamLoader.kt `still`).
    @ObservationIgnored let tunnel: LaunchTunnel?
    /// When the scene began on the scene's clock.
    @ObservationIgnored let start = LaunchDirector.now()
    @ObservationIgnored private var lastLine: String?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    /// Draws the picture's arrival when the exit begins (``LaunchTimeline/arrivalSeconds(since:)``).
    @ObservationIgnored private let renderer: (any VideoRenderer)?
    /// The game is not heard before it is seen.
    @ObservationIgnored private let sound = LaunchSound.hold()
    /// Of the opening, where the stream's picture is first seen: a tunnel ends in the dark before it; every other scene gives way from the start
    /// (`LaunchOverlay.kt · launchPictureFrom`).
    private var pictureFrom: Double { run.seen ? LaunchLook.opensAt : 0 }
    /// When each step of the start came, for the log (`LaunchOpening.kt · line`).
    @ObservationIgnored private var connectedAt: Double?
    @ObservationIgnored private var openedAt: Double?
    @ObservationIgnored var onOpening: (@MainActor () -> Void)?

    /// Seconds on the clock the scene runs on.
    nonisolated static func now() -> Double { ProcessInfo.processInfo.systemUptime }

    /// [inputOnly]: no picture follows (``StreamController/inputOnly``): the scene ends with the connection, with the calm opening of reduced
    /// motion, which needs none.
    init(line: String?, reducedMotion: Bool, renderer: (any VideoRenderer)? = nil, inputOnly: Bool = false) {
        timeline = LaunchTimeline(now: Self.now(), line: line, reducedMotion: reducedMotion || inputOnly)
        tunnel = Self.tunnels(reducedMotion: reducedMotion || inputOnly) ? LaunchTunnels().take() : nil
        if inputOnly { timeline.streamRuns() }
        self.line = line
        self.renderer = renderer
        lastLine = line
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    isolated deinit { stop() }

    /// Whether a start flies through a tunnel.
    static func tunnels(reducedMotion: Bool) -> Bool { !reducedMotion && !LightLook.on }

    private func tick() {
        let previous = timeline.phase
        timeline.update(at: Self.now())
        if case .opening = timeline.phase, case .awaitingStream = previous {
            opens = true
            // Without a tunnel to be seen the calm scene stands in, and stays
            run.standsIn = !run.seen
            openedAt = Self.now()
            onOpening?()
        }
        if opens { sound.opening(timeline.opening(at: Self.now()), from: pictureFrom) }
        if let seconds = timeline.arrivalSeconds(since: previous) { renderer?.startArrival(duration: seconds, hidden: pictureFrom > 0) }
        if line != timeline.currentLine { line = timeline.currentLine }
        if !timeline.isActive { stop() }
    }

    /// A connection stage started with this line.
    func stage(_ line: String) {
        guard line != lastLine else { return }
        lastLine = line
        timeline.stage(line: line, at: Self.now())
    }

    /// The connection stands; whether pictures run is another question (``streamRuns()``).
    func gameRuns() {
        connectedAt = connectedAt ?? Self.now()
        sound.connected()
        timeline.gameRuns(at: Self.now())
    }

    /// The console's session waited in the background and is taken back.
    func takenBack() { sound.takenBack() }

    /// Pictures run (``LaunchFlow``).
    func streamRuns() {
        timeline.streamRuns()
    }

    /// The scene goes away at once (the stream failed, or is being left); an arrival still running ends with it.
    func stop() {
        ticker?.cancel()
        ticker = nil
        guard isActive else { return }
        isActive = false
        if timeline.isActive {
            renderer?.cancelArrival()
            sound.ends()
        } else {
            sound.full()
        }
        guard let connectedAt else { return }
        func step(_ at: Double?) -> String { at.map { "+\(Int((($0 - connectedAt) * 1000).rounded()))" } ?? "never" }
        DiagLog.i("Stream", "Start: connected after \(Int(((connectedAt - start) * 1000).rounded())) ms, opened \(step(openedAt)), "
            + "full sound \(step(timeline.isActive ? nil : Self.now()))")
    }
}

/// What the launch scene says about the game and the stream.
struct LaunchCard {
    let title: String
    /// The game's SteamGridDB logo, which replaces the title when it exists.
    var logo: CGImage?
    /// "1920 × 1080 · Auto · 60 FPS · SDR": what the stream asks for.
    let parameters: String
    /// "Calling up <PC>", told before the first stage.
    let greeting: String
    /// The side the stream belongs to: a console's tunnel has colours of its own.
    var side = PlatformSide.pc

    /// What the tunnel and the calm scene are painted with, where the scene wears [colors] (`PlatformSide.kt · tunnelColours`).
    func tunnelColours(_ colors: DelosColors) -> TunnelColours { side.tunnelColours(colors) }
}

enum LaunchText {
    /// The stream's resolution, codec, frame rate and dynamic range (`StreamLoader.parameters`): before negotiation the
    /// profile's choice honestly (Auto until the PC picks one), after setup the codec, size and range the PC set up
    /// ([negotiated]); the line ends with HDR or SDR.
    static func parameters(settings: StreamSettings, display: DisplayInfo?, negotiated: NegotiatedVideo? = nil) -> String {
        guard let display else { return "" }
        var size = settings.resolution(displayWidth: display.pixelWidth, displayHeight: display.pixelHeight, large: display.largeScreen)
        if let negotiated, negotiated.width > 0, negotiated.height > 0 {
            size = StreamResolution(width: negotiated.width, height: negotiated.height)
        }
        let chosen = switch settings.codec {
        case .automatic: L("stream_loader_codec_auto")
        case .av1: "AV1"
        case .hevc: "HEVC"
        case .h264: "H.264"
        case .pyroWave: "PyroWave"
        }
        let hdr: Bool
        if let negotiated, !negotiated.format.isEmpty {
            hdr = !negotiated.format.isDisjoint(with: .tenBit)
        } else {
            hdr = settings.hdr
        }
        return "\(size.width) × \(size.height) · \(negotiated?.codecName ?? chosen) · \(settings.fps) FPS · \(hdr ? "HDR" : "SDR")"
    }

    /// The percentage under the bar.
    static func percent(_ progress: Double) -> String { "\(Int((LaunchLook.unit(progress) * 100).rounded()))%" }
}

/// The loader above the stream while it connects and opens (`LaunchOverlay` and `LoaderScene` of DELOS for Android): the
/// launch tunnel (a still calm scene with reduced motion), the game's logo or title, the stream's parameters, the
/// connection line, the bar and its percentage. Once the stream runs the information fades and the tunnel opens a soft
/// aperture over the picture below.
struct LaunchLoader: View {
    let director: LaunchDirector
    let card: LaunchCard
    /// Cancels the launch (the persistent pill; B and Escape do the same through the screen). Nil: no pill.
    var onCancel: (@MainActor () -> Void)?
    @Environment(\.delosColors) private var colors
    @Environment(\.delosPassageColors) private var passage
    @Environment(\.colorScheme) private var scheme
    @Environment(\.stage) private var window
    @Environment(\.streamDuo) private var duo
    private var stage: Stage { duo.map { $0.stage(in: $0.words) } ?? window }

    /// The pill's height: 64 stage pixels, at least 44 points for a finger.
    private var pillHeight: CGFloat { max(stage.px(LaunchLook.cancelHeight), 44) }

    /// How far the information moves up so that the pill under it does not touch it.
    private var lift: CGFloat {
        guard onCancel != nil else { return 0 }
        let pillTop = stage.px(LaunchLook.cancelBottom + stage.safe.bottom) + pillHeight + stage.px(LaunchLook.cancelGap)
        return max(0, pillTop - stage.px(LaunchLook.infoBottom + stage.safe.bottom))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // The tunnel is an effect while it waits; its opening is a transition, at the display's own rate
            TimelineView(.animation(minimumInterval: director.opens ? nil : AmbientSchedule.interval, paused: !director.isActive)) { _ in
                let now = LaunchDirector.now()
                LaunchScene(
                    card: card, line: director.line, progress: director.timeline.progress(at: now),
                    opening: director.timeline.opening(at: now), time: now - director.start, run: director.run,
                    tunnel: director.tunnel, lift: lift)
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(card.greeting)
            .accessibilityValue(director.line ?? "")
            #if !os(tvOS)
            if let onCancel {
                // A persistent pill, not one that a first tap reveals: the loader lasts seconds on a LAN, so a tap to reveal Cancel
                // and another to press it would come too late. It fades with the information, as long as it can be pressed.
                TimelineView(.animation(minimumInterval: director.opens ? nil : AmbientSchedule.interval, paused: !director.isActive)) { _ in
                    let alpha = LaunchLook.infoAlpha(opening: director.timeline.opening(at: LaunchDirector.now()))
                    LaunchCancelPill(height: pillHeight, action: onCancel)
                        .opacity(alpha)
                        .allowsHitTesting(alpha > 0.5)
                }
                .padding(.bottom, stage.px(LaunchLook.cancelBottom + stage.safe.bottom))
                .frame(maxHeight: duo == nil ? nil : .infinity, alignment: .bottom)
                .streamPart(duo?.words, of: duo)
            }
            #endif
        }
        .ignoresSafeArea()
        // The tunnels are dark in the light theme too, and so is what stands over them (`PlatformSide.kt · passageColors`)
        .environment(\.delosColors, director.tunnel == nil ? colors : passage)
        .environment(\.colorScheme, director.tunnel == nil ? scheme : .dark)
    }
}

/// The Cancel pill of the launch scene (the look of ``PillButton``'s glass pill): a close icon and "Cancel".
struct LaunchCancelPill: View {
    let height: CGFloat
    let action: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        Button(action: action) {
            HStack(spacing: stage.px(12)) {
                SymbolView(symbol: Symbols.close, size: 30, color: colors.text)
                Text(L("common_cancel"))
                    .font(DelosFonts.figtree(stage.tpx(24), .semibold))
                    .foregroundStyle(colors.text.color)
                    .lineLimit(1)
            }
            .padding(.horizontal, stage.px(28))
            .frame(height: height)
            .background {
                GlassShape(Capsule(), tint: colors.surface)
                    .overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
            }
            .contentShape(Capsule())
        }
        .pressButton()
        .accessibilityLabel(L("common_cancel"))
    }
}

/// One frame of the launch scene.
struct LaunchScene: View {
    let card: LaunchCard
    let line: String?
    let progress: Double
    let opening: Double
    /// Seconds since the scene began (the tunnel's clock).
    let time: Double
    let run: LaunchTunnelRun
    /// Nil: the still scene.
    let tunnel: LaunchTunnel?
    /// How far the information is lifted (the Cancel pill is under it), points.
    var lift: CGFloat = 0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var window
    @Environment(\.streamDuo) private var duo
    private var stage: Stage { duo.map { $0.stage(in: $0.words) } ?? window }

    /// Where the tunnel steps back behind the information.
    @State private var text: TunnelText?

    var body: some View {
        ZStack(alignment: .bottom) {
            if let tunnel {
                LaunchTunnelScene(tunnel: tunnel, run: run, time: time, progress: progress, opening: opening, colours: card.tunnelColours(colors), text: text)
            } else {
                LaunchCalm(colours: card.tunnelColours(colors), opening: opening)
            }
            // On iPhone Duo whole on one side of the fold; the tunnel fills the window
            information
                .frame(maxHeight: duo == nil ? nil : .infinity, alignment: .bottom)
                .streamPart(duo?.words, of: duo)
        }
        .coordinateSpace(.named(Self.space))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0; placeText() }
    }

    private static let space = "launch-scene"
    @State private var size = CGSize.zero
    @State private var block = CGRect.zero

    private func placeText() { text = block.isEmpty ? nil : TunnelText(block: block, in: size) }

    private var information: some View {
        VStack(spacing: 0) {
            if let logo = card.logo {
                SmallPicture(logo, box: CGSize(width: stage.px(LaunchLook.logoWidth), height: stage.px(LaunchLook.logoHeight)), fit: true)
                    .scaledToFit()
                    .frame(width: stage.px(LaunchLook.logoWidth), height: stage.px(LaunchLook.logoHeight))
            } else {
                Text(card.title)
                    .font(DelosFonts.unbounded(stage.tpx(LaunchLook.titleSize)))
                    .foregroundStyle(colors.text.color)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            Text(card.parameters)
                .font(DelosFonts.figtree(stage.tpx(LaunchLook.parametersSize)))
                .tracking(stage.tpx(LaunchLook.parametersSize) * LaunchLook.parametersTracking / LaunchLook.parametersSize)
                .foregroundStyle(colors.text2.color)
                .padding(.top, stage.px(18))
            Text(line ?? card.greeting)
                .font(DelosFonts.figtree(stage.tpx(LaunchLook.stageSize)))
                .lineSpacing(stage.tpx(LaunchLook.stageSize) * (LaunchLook.stageLineHeight - 1))
                .foregroundStyle(colors.text.color)
                .multilineTextAlignment(.center)
                .padding(.top, stage.px(15))
            track
                .padding(.top, stage.px(15))
            Text(LaunchText.percent(progress))
                .font(DelosFonts.figtree(stage.tpx(LaunchLook.percentSize)))
                .tracking(stage.tpx(LaunchLook.percentSize) * LaunchLook.percentTracking / LaunchLook.percentSize)
                .monospacedDigit()
                .foregroundStyle(colors.text2.color)
                .padding(.top, stage.px(12))
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { block = $0; placeText() }
        // Clear of the cutouts and, on a compact stage, of the edges by Compact.margin (LaunchOverlay.kt `LaunchInformation`, L2)
        .frame(width: stage.px(min(LaunchLook.infoWidth, stage.width - 2 * (max(stage.safe.leading, stage.safe.trailing)
            + (stage.compact ? Compact.margin : 0)))))
        .padding(.bottom, stage.px(LaunchLook.infoBottom + stage.safe.bottom) + lift)
        .opacity(LaunchLook.infoAlpha(opening: opening))
    }

    private var track: some View {
        let width = stage.px(LaunchLook.trackWidth), height = stage.px(LaunchLook.trackHeight)
        return Capsule().fill(colors.text.opacity(0.16).color)
            .frame(width: width, height: height)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(colors: [colors.gradientEnd.color, colors.accent.color], startPoint: .leading, endPoint: .trailing))
                    .frame(width: width * LaunchLook.unit(progress), height: height)
            }
    }
}

/// Leaving a stream (`StreamExit` of DELOS for Android): the portal opens over the stream ("Disconnecting", "Quitting
/// <game>", the PC below), the DELOS background comes in under it, and the last moments fade the scene into the flat
/// background color that the library then lights up from. With Quit game the portal waits, with its text and pulses, until
/// the PC has quit the game (Shell.kt:554-570). The stream's own blur, zoom and fade are ``StreamExitMotion``.
struct StreamExitScene: View {
    let portal: Portal
    let since: Date
    /// ``StreamController/leavingOver``.
    let over: Date?
    let reducedMotion: Bool
    let focus: FocusModel
    @Environment(\.delosColors) private var colors
    @State private var shown = false

    var body: some View {
        ZStack {
            PortalOverlay(portal: portal, burst: false, focus: focus, holdsFocus: false, onCancel: {})
                .opacity(shown ? 1 : 0)
                .animation(.easeOut(duration: PortalLook.fadeIn), value: shown)
            TimelineView(.animation) { timeline in
                colors.bg.color
                    .opacity(ExitLook.flat(
                        at: timeline.date.timeIntervalSince(since), over: over?.timeIntervalSince(since), reduced: reducedMotion))
                    .ignoresSafeArea()
            }
            .allowsHitTesting(false)
        }
        .onAppear { shown = true }
    }
}

/// The stream's picture while it is left: it blurs and zooms in a little and gives way to the DELOS background. Not
/// moving while the stream runs; the clock is paused then.
struct StreamExitMotion<Content: View>: View {
    /// When leaving began; nil while the stream runs.
    let since: Date?
    let reducedMotion: Bool
    /// The picture, given how much of it has given way (0…1).
    let content: (Double) -> Content
    @Environment(\.stage) private var stage

    var body: some View {
        TimelineView(.animation(paused: since == nil)) { timeline in
            let time = since.map { timeline.date.timeIntervalSince($0) }
            content(time.map { ExitLook.cover(at: $0, reduced: reducedMotion) } ?? 0)
                .scaleEffect(time.map { ExitLook.scale(at: $0, reduced: reducedMotion) } ?? 1)
                .softBlur(radius: time.map { stage.px(ExitLook.blurRadius(at: $0, reduced: reducedMotion)) } ?? 0)
        }
    }
}

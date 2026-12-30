#if os(macOS)
import AppKit
#else
import UIKit
#endif
import QuartzCore
import SwiftUI

/// [tunnel] over the whole scene, drawn by ``TunnelRenderer`` (`LaunchTunnelScene.android.kt:52`). Until its first frame is there, or where it
/// cannot be drawn, the scene is the calm one of reduced motion (``LaunchCalm``).
struct LaunchTunnelScene: View {
    let tunnel: LaunchTunnel
    let run: LaunchTunnelRun
    let time: Double
    let progress: Double
    let opening: Double
    let colours: TunnelColours
    var text: TunnelText?
    @State private var covered = false

    var body: some View {
        ZStack {
            if !covered { LaunchCalm(colours: colours, opening: opening) }
            TunnelSurface(tunnel: tunnel, run: run, time: time, progress: progress, opening: opening, colours: colours, text: text) { covered = true }
        }
    }
}

/// The still scene of reduced motion: the background with the side's soft light glowing in it, fading out with the exit.
struct LaunchCalm: View {
    let colours: TunnelColours
    let opening: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                colours.ground.color
                RadialGradient(
                    colors: [colours.calm.opacity(LaunchLook.calmAlpha).color, colours.ground.color], center: .center, startRadius: 0,
                    endRadius: max(min(proxy.size.width, proxy.size.height) / 2, 1))
            }
        }
        .opacity(1 - LaunchLook.unit(opening))
    }
}

/// The tunnel's layer in the window; every update is one frame.
private struct TunnelSurface {
    let tunnel: LaunchTunnel
    let run: LaunchTunnelRun
    let time: Double
    let progress: Double
    let opening: Double
    let colours: TunnelColours
    let text: TunnelText?
    /// The tunnel covers the calm scene under it.
    let onCovered: @MainActor () -> Void

    @MainActor fileprivate func update(_ view: TunnelView) {
        view.show(tunnel, run, run.step(time: time, progress: progress, opening: opening, text: text), colours, onCovered: onCovered)
    }
}

#if os(macOS)
extension TunnelSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> TunnelView { TunnelView() }
    func updateNSView(_ view: TunnelView, context: Context) { update(view) }
    static func dismantleNSView(_ view: TunnelView, coordinator: ()) { view.release() }
}

private typealias PlatformView = NSView
#else
extension TunnelSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> TunnelView { TunnelView() }
    func updateUIView(_ view: TunnelView, context: Context) { update(view) }
    static func dismantleUIView(_ view: TunnelView, coordinator: ()) { view.release() }
}

private typealias PlatformView = UIView
#endif

private final class TunnelView: PlatformView {
    private let metal = CAMetalLayer()
    private var output: TunnelRenderer.Output?
    private var onCovered: (@MainActor () -> Void)?
    private var last: (frame: TunnelFrame, colours: TunnelColours)?
    private var run: LaunchTunnelRun?
    /// The first frame did not come in time: the tunnel fades in over the calm scene instead of appearing.
    private var late = false
    /// A tunnel that comes this long after its scene was not ready (`LaunchTunnelScene.android.kt:43 · LATE_MS`).
    private static let lateAfter = 0.12

    override init(frame: CGRect) {
        super.init(frame: frame)
        metal.pixelFormat = TunnelRenderer.pixelFormat
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = false
        metal.framebufferOnly = true
        // While the window turns or is resized, the frame drawn for the size before fills the new one undistorted
        metal.contentsGravity = .resizeAspectFill
        #if os(macOS)
        wantsLayer = true
        layer?.addSublayer(metal)
        #else
        isUserInteractionEnabled = false
        layer.addSublayer(metal)
        #endif
        metal.device = MTLCreateSystemDefaultDevice()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    #if os(macOS)
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); place(scale: window?.backingScaleFactor) }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); place(scale: window?.backingScaleFactor) }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); place(scale: window?.backingScaleFactor) }
    #else
    override func layoutSubviews() { super.layoutSubviews(); place(scale: (window?.interfaceDisplayScale).map { CGFloat($0) }) }
    override func didMoveToWindow() { super.didMoveToWindow(); place(scale: (window?.interfaceDisplayScale).map { CGFloat($0) }) }
    #endif

    private func place(scale: CGFloat?) {
        guard let scale, bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.frame = bounds
        metal.contentsScale = scale
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        let changed = metal.drawableSize != size
        if changed { metal.drawableSize = size }
        CATransaction.commit()
        if changed { draw() }
    }

    func show(_ tunnel: LaunchTunnel, _ run: LaunchTunnelRun, _ frame: TunnelFrame, _ colours: TunnelColours, onCovered: @escaping @MainActor () -> Void) {
        self.onCovered = onCovered
        self.run = run
        if output?.tunnel != tunnel {
            output?.release()
            let output = TunnelRenderer.Output(tunnel: tunnel, layer: metal) { [weak self] in self?.arrived() }
            self.output = output
            late = false
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.lateAfter))
                guard let self, self.output === output, !output.ready else { return }
                late = true
                setOpacity(0)
            }
        }
        last = (frame, colours)
        draw()
    }

    private func draw() {
        #if !os(macOS)
        // Nothing may be drawn in the background
        guard UIApplication.shared.applicationState != .background else { return }
        #endif
        if let last { output?.draw(last.frame, last.colours) }
    }

    private func arrived() {
        guard run?.standsIn != true else { return setOpacity(0) }
        run?.seen = true
        let fade = late ? Motion.fade / 1000 : 0
        if late {
            setOpacity(1)
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 0
            animation.duration = fade
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
            metal.add(animation, forKey: "late")
        }
        Task { [weak self] in
            // The frame reaches the screen a refresh or two after the GPU finished it
            try? await Task.sleep(for: .seconds(fade + 0.05))
            self?.onCovered?()
        }
    }

    private func setOpacity(_ value: Float) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.opacity = value
        CATransaction.commit()
    }

    func release() {
        output?.release()
        output = nil
    }
}

#if DEBUG
/// `-DelosDemo YES -DelosScreen tunnel -DelosTunnel <name>`: one launch tunnel over a grey ground in the place of the video
/// (`TunnelPreview.kt`), at one moment (`-DelosTunnelTime` s, `-DelosTunnelProgress`, `-DelosTunnelOpening`; `-DelosTunnelSide playstation`)
/// or with `-DelosTunnelRun YES` as a whole start with its information, again and again.
struct TunnelPreview: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.delosPassageColors) private var passage
    @State private var started = LaunchDirector.now()
    @State private var run = LaunchTunnelRun()

    private static func number(_ key: String, _ standard: Double) -> Double {
        UserDefaults.standard.object(forKey: key) == nil ? standard : UserDefaults.standard.double(forKey: key)
    }

    static let grey = RGBA(red: 0x30 / 255, green: 0x34 / 255, blue: 0x3A / 255)
    /// The information's steps of a whole start: from this second, this progress.
    private static let steps = [(0.0, 0.3), (1.4, 0.45), (2.4, 0.62), (3.4, 0.8), (4.6, 1)]
    private static let opens = 6.0

    var body: some View {
        let tunnel = LaunchTunnel(rawValue: UserDefaults.standard.string(forKey: "DelosTunnel") ?? "") ?? .classic
        let playStation = UserDefaults.standard.string(forKey: "DelosTunnelSide") == "playstation"
        let theme = playStation ? DelosColors.playStation(dark: true) : passage
        let colours = playStation ? TunnelColours.playStation : TunnelColours(theme)
        ZStack {
            Self.grey.color
            if UserDefaults.standard.bool(forKey: "DelosTunnelRun") {
                TimelineView(.animation) { _ in
                    let time = LaunchDirector.now() - started
                    LaunchScene(
                        card: LaunchCard(title: "Skyward Echoes", parameters: "1920 × 1080 · HEVC · 60 FPS · SDR", greeting: "…", side: playStation ? .playStation : .pc),
                        line: nil, progress: Self.steps.last { time >= $0.0 }?.1 ?? 0,
                        opening: LaunchLook.unit((time - Self.opens) / LaunchLook.openingSeconds), time: time, run: run, tunnel: tunnel)
                }
            } else {
                let time = Self.number("DelosTunnelTime", 9), progress = Self.number("DelosTunnelProgress", 0.5)
                let opening = Self.number("DelosTunnelOpening", 0)
                TimelineView(.animation) { _ in
                    // Standing: a new flight at every frame, which has flown at this speed since the start
                    LaunchTunnelScene(tunnel: tunnel, run: LaunchTunnelRun(travel: time * LaunchTravel.speed(progress: progress), smoothed: progress),
                                      time: time, progress: progress, opening: opening, colours: colours)
                }
            }
        }
        .environment(\.delosColors, theme)
        .ignoresSafeArea()
    }
}
#endif

import DelosData
import DelosInput
import SwiftUI

/// Full-viewport media. Players and pictures share the swipe track; flight effects and browse crossfades apply only to
/// still images, while the dock stays independent of the moving native surfaces.
struct OverviewViewer: View {
    let session: OverviewSession
    /// The items as they were when the viewer opened (``OverviewSession/viewerMedia``).
    let media: [OverviewContent.Media]
    let index: Int
    var onControlsVisibilityChanged: (Bool) -> Void = { _ in }
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.duo) private var duo
    @Environment(\.delosOverVideoColors) private var overVideo
    /// 0: on the thumbnail, 1: fitted.
    @State private var zoom = 0.0
    @State private var ready = false
    @State private var drag = CGSize.zero
    /// How far a sideways swipe (a finger, a trackpad's two fingers) has moved the item (points): it follows them, and the
    /// next or previous item comes in from that side.
    @State private var track = ViewerSlideState()
    /// The item just changed by a finished swipe: the new one is already in place, so it swaps without its transition.
    @State private var slid = false
    @State private var origin = CGPoint.zero
    /// The item the viewer has settled on (no zoom, no browse running): a video's player exists only then.
    @State private var settled: Int?
    @State private var closing = false
    /// The overlay's one focus ring: close and the dock's stops share it.
    @Namespace private var ring

    private var video: OverviewVideo { session.video }

    /// Where [item] shows, stage pixels: the whole viewport, edge to edge, for screenshots (fitted inside it by their
    /// aspect) and videos (the player letterboxes) alike.
    static func frame(_ item: OverviewContent.Media, width: Double, height: Double) -> CGRect {
        CGRect(x: 0, y: 0, width: width, height: height)
    }

    var body: some View {
        let item = media[index]
        let target = target(item)
        let controls = video.controls
        ZStack(alignment: .topLeading) {
            // Flying to or from its tile, the page shows through as the picture leaves it (the tile takes over as it lands)
            Color.black.ignoresSafeArea()
                .opacity(flies(item, target: target) ? zoom : 1)
            ViewerTrack(state: track) { slide in
            if item.kind == .video, settled == index, !closing, video.error == nil, video.videoID == item.id, let stream = item.steam?.stream {
                // A Steam movie in AVPlayer: an ordinary view under the dock, whose glass blurs the video
                OverviewNativePlayer(url: stream, video: video)
                    .offset(x: slide)
                    .frame(width: target.width, height: target.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.identity)
                    .transaction { $0.animation = nil; $0.disablesAnimations = true }
                    // Its place in the viewer never animates, the viewer's own place does (iPhone Duo's picture unfolds): the two move as one
                    .geometryGroup()
            }
            picture(item, tall: stage.height > 1200, target: target)
                .offset(x: slide)
                .id(index)
                .transition(pictureTransition(width: target.width))
            // The item a swipe brings in, beside the current one
            if slide != 0, let next = neighbor(slide) {
                let beside = self.target(media[next])
                let side: CGFloat = slide < 0 ? 1 : -1
                neighbor(media[next], target: beside)
                    .offset(x: slide + side * (beside.width + stage.px(Self.slideGap)))
                    .transition(.identity)
            }
            if let frame = video.browseFrame {
                ViewerVideoStill(frame: frame, reduced: reduced) {
                    if video.browseFrame?.serial == frame.serial { video.browseFrame = nil }
                }
                .frame(width: target.width, height: target.height)
                .id(frame.serial)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            if item.kind == .video, video.error != nil {
                OverviewVideoError().frame(width: target.width, height: target.height).offset(x: slide)
            }
            }
            #if !os(tvOS)
            tapLayer(item)
            #endif
            if let flash = controls.flash, playable(item) {
                SeekFlashView(flash: flash) { controls.endFlash($0) }
                    .id(flash.direction)
                    .position(x: target.width * (flash.direction > 0 ? 0.78 : 0.22), y: target.height * 0.42)
                    .transition(.opacity.animation(.easeOut(duration: 0.18)))
            }
            if ready, controls.visible, !closing {
                ui(item, target: target)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .animation(OverviewViewerMotion.animation(reduced: reduced), value: index)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin = $0 }
        #if !os(tvOS)
        .sureDrag(minimumDistance: 12, simultaneous: true, onChanged: {
            controls.onInput()
            // A slider's drag is not a swipe
            guard !controls.dragging, !video.slideCommitting else { return }
            let t = $0.translation
            if track.offset != 0 || (abs(t.width) > abs(t.height) && drag == .zero) {
                follow(t.width)
            } else {
                drag = t
            }
        }, onEnded: { value in
            controls.onInput()
            guard !controls.dragging, !video.slideCommitting else { return }
            if track.offset != 0 {
                endSlide(value.translation.width, predicted: value.predictedEndTranslation.width, width: target.width)
                return
            }
            guard drag != .zero else { return }
            let t = value.translation
            withAnimation(reduced ? nil : Motion.spring(400)) { drag = .zero }
            if t.height > stage.px(120), abs(t.height) > abs(t.width) { close() }
        }, onCancelled: { _ in
            controls.onInput()
            withAnimation(reduced ? nil : Motion.spring(400)) {
                if !video.slideCommitting { track.offset = 0 }
                drag = .zero
            }
        })
        .onContinuousHover { _ in controls.onInput() }
        .onKeyPress(phases: [.down, .up, .repeat]) { _ in controls.onInput(); return .ignored }
        #endif
        #if os(macOS)
        // The pointer hides with the overlay (iPadOS hides an idle pointer by itself)
        .pointerVisibility(controls.visible ? .automatic : .hidden)
        #endif
        // A video that is not playing (paused, ended, loading) keeps the overlay up
        .onChange(of: holds(item), initial: true) { _, now in
            controls.paused = now
            controls.onInput()
        }
        .onChange(of: session.viewerClosing) { _, now in if now { close() } }
        .onChange(of: scenePhase) { _, now in video.setActive(now == .active) }
        // A page that opened by itself (a report's code): as in the background
        .onScreenCovered { video.setActive(!$0 && scenePhase == .active) }
        .onChange(of: controls.visible, initial: true) { _, visible in onControlsVisibilityChanged(visible) }
        .onChange(of: reduced, initial: true) { _, now in video.reducedBrowse = now }
        .onChange(of: duo?.pose) { _, _ in
            // Above the fold the picture has its half to itself: the controls below stay
            controls.paused = holds(item)
            controls.onInput()
        }
        .onChange(of: controlStage.width, initial: true) { _, width in
            controls.muteOnly = OverviewDockFit.muteOnly(width)
            controls.focus = controls.focus.surviving(playable: video.error == nil && media[index].kind == .video, muteOnly: controls.muteOnly)
        }
        .task(id: controls.visible) {
            while controls.visible {
                do { try await Task.sleep(for: controls.remaining()) } catch { return }
                controls.hideIfIdle()
            }
        }
        .task(id: index) {
            let playable = item.kind == .video && video.error == nil
            // A video's dock starts on Play whenever the viewer pages onto a video (Android OverviewViewer.kt `dockFocus`)
            controls.focus = controls.focus.dockFocus(playable: playable, shown: controls.visible)
            settled = nil
            video.reset(nil)
            controls.onInput()
            do { try await Task.sleep(for: .milliseconds(reduced ? 200 : 600)) } catch { return }
            #if DEBUG && canImport(UIKit)
            OverviewFrameLog.shared.stop()
            #endif
            guard !Task.isCancelled, session.viewer == index, !closing else { return }
            video.reset(item.kind == .video ? item.id : nil)
            settled = index
        }
        .task {
            do { try await Task.sleep(for: .milliseconds(reduced ? 0 : 300)) } catch { return }
            ready = true
        }
        .task(id: closing) {
            guard closing else { return }
            do { try await Task.sleep(for: .milliseconds(reduced ? 240 : 440)) } catch { return }
            guard session.viewer == index, session.viewerClosing else { return }
            session.viewer = nil
            session.viewerClosing = false
        }
        .onAppear {
            session.viewerClosing = false
            video.setActive(scenePhase == .active)
            controls.onInput()
            withAnimation(reduced ? .easeOut(duration: 0.28) : .timingCurve(0.2, 0.9, 0.25, 1, duration: 0.56)) { zoom = 1 }
        }
        .onDisappear {
            video.setActive(false)
            video.browseTask?.cancel()
            video.browseFrame = nil
            video.reset(nil)
            onControlsVisibilityChanged(true)
        }
    }

    /// Where the close button, the caption and the dock stand and their stage: the whole viewport; on iPhone Duo never in the active fold
    /// (``OverviewViewerDuo``).
    private var controlArea: CGRect? { duo.map(OverviewViewerDuo.controls) }
    private var controlStage: Stage {
        guard let duo, let area = controlArea else { return stage }
        let stage = duo.stage(in: area)
        // The lower half is theirs alone: larger, for a device that stands on a table
        return duo.lower == nil ? stage : stage.zoomed(by: OverviewViewerDuo.lowerZoom)
    }

    /// [item]'s place on the screen, points.
    private func target(_ item: OverviewContent.Media) -> CGRect {
        // Half open with the fold across: the picture above it
        if let duo, duo.pose == .clamshell { return duo.column }
        let fit = Self.frame(item, width: stage.width, height: stage.height)
        return CGRect(x: stage.px(fit.minX), y: stage.px(fit.minY), width: stage.px(fit.width), height: stage.px(fit.height))
    }


    /// Whether [item]'s picture flies to and from its tile (the tile is on screen and motion is not reduced).
    private func flies(_ item: OverviewContent.Media, target: CGRect) -> Bool {
        guard !reduced, let tile = session.tileFrame(item) else { return false }
        return tile.offsetBy(dx: -origin.x, dy: -origin.y).intersects(target)
    }

    private func picture(_ item: OverviewContent.Media, tall: Bool, target: CGRect) -> some View {
        let thumb = session.tileFrame(item).map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
        let from = thumb.flatMap { $0.intersects(target) ? $0 : nil }
        let z = reduced || from == nil ? 1 : zoom
        // The tile shows the picture filling it, enlarged by its parallax rim: the flight starts and ends at that size, so
        // nothing grows or shrinks as the tile takes over; the whole picture fades over the flight's quarter at the tile,
        // so the rim that overhangs the tile is gone as it lands
        let startScale = from.map { OverviewMotion.viewerFlightScale(tile: $0.size, target: target.size, fills: item.kind == .video) } ?? 1
        let scale = Motion.lerp(startScale, 1, z)
        let dx = from.map { ($0.midX - target.width * startScale / 2) * (1 - z) } ?? 0
        let dy = from.map { ($0.midY - target.height * startScale / 2) * (1 - z) } ?? 0
        let playing = item.kind == .video && video.videoID == item.id && video.started && video.error == nil && !closing
        // A trailer's thumbnail fills the viewer like the video, blurred 16 px while the player loads; it fades out over
        // the sharp video once the player plays
        return ViewerImage(item: item, tall: tall, maxPixels: max(1920, Int(max(target.width, target.height))))
            .frame(width: target.width, height: target.height)
            .softBlur(radius: item.kind == .video ? stage.px(16) : 0, opaque: true)
            .clipped()
            // A screenshot's letterbox fades with the flight: at the tile only the picture is left
            .background(Color.black.opacity(from == nil ? 1 : z))
            .scaleEffect(scale, anchor: .topLeading)
            .offset(x: dx, y: dy + (item.kind == .video || reduced ? 0 : max(drag.height, 0)))
            .opacity(playing ? 0 : (from == nil ? zoom : min(max(z * 4, 0), 1)))
            .animation(reduced ? nil : .easeOut(duration: 0.28), value: playing)
            .allowsHitTesting(false)
    }

    private func playable(_ item: OverviewContent.Media) -> Bool { item.kind == .video && video.error == nil }

    /// A video that can play and is not playing, or controls that cover no picture (iPhone Duo's clamshell): the overlay stays.
    private func holds(_ item: OverviewContent.Media) -> Bool { playable(item) && !video.playing || duo?.pose == .clamshell }

    #if !os(tvOS)
    /// Over the picture, under the dock. Touch: a tap shows or hides the overlay, a double tap in the left or right third
    /// seeks ``OverviewViewerControls/seekStep``. Pointer: a click shows or hides the overlay as a tap does (Play is the
    /// dock's button); a trackpad's two-finger swipe sideways or a tilt-wheel notch moves exactly one item (``WheelPaging``).
    private func tapLayer(_ item: OverviewContent.Media) -> some View {
        let controls = video.controls
        return GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture(count: 2).onEnded { value in
                    controls.onInput()
                    guard playable(item), ControllerGlyphs.shared.kind != .pointer else { return }
                    let third = proxy.size.width / 3
                    if value.location.x < third { video.seek(by: -OverviewViewerControls.seekStep); controls.seekFlash(-1) }
                    else if value.location.x > 2 * third { video.seek(by: OverviewViewerControls.seekStep); controls.seekFlash(1) }
                }.exclusively(before: SpatialTapGesture().onEnded { _ in
                    if controls.visible {
                        controls.hide()
                    } else {
                        controls.onInput()
                    }
                }))
                #if os(iOS)
                .gesture(ViewerWheelGesture(onFollow: { wheelFollow($0) }, onPage: { wheelPage($0, width: proxy.size.width) }))
                #elseif os(macOS)
                .background(ViewerWheelMonitor(onFollow: { wheelFollow($0) }, onPage: { wheelPage($0, width: proxy.size.width) }))
                #endif
        }
        .accessibilityHidden(true)
    }
    #endif

    /// The dock's layout on this stage (``OverviewDockFit``): the title's room from the count as drawn.
    private var fit: OverviewDockFit {
        let stage = controlStage
        if let duo {
            let hints = ControllerGlyphs.shared.kind != .touch
            return OverviewDockFit.fit(
                stageWidth: stage.width, bottom: OverviewViewerDuo.dockBottom(duo, stage: stage, hints: hints), closeTop: OverviewViewerDuo.closeTop(duo, stage: stage),
                forwardToSound: OverviewDockFit.forwardToSound(stage.width),
                nameRoom: OverviewDockFit.titleColumn(stage.width, items: media.count) - OverviewDockTitle.width(index: index, count: media.count, stage: stage) - 10)
        }
        return OverviewDockFit.fit(
            stageWidth: stage.width,
            bottom: OverviewDockFit.bottom(stageHeight: stage.height, safeTop: stage.safe.top, safeBottom: stage.safe.bottom),
            closeTop: OverviewDockFit.closeTop(stageHeight: stage.height, safeTop: stage.safe.top,
                                               safeBottom: stage.safe.bottom, closeSize: 76),
            forwardToSound: OverviewDockFit.forwardToSound(stage.width),
            nameRoom: OverviewDockFit.titleColumn(stage.width, items: media.count) - OverviewDockTitle.width(index: index, count: media.count, stage: stage) - 10)
    }

    private func ui(_ item: OverviewContent.Media, target: CGRect) -> some View {
        let rise: AnyTransition = reduced ? .opacity.animation(.easeOut(duration: 0.2)) : .asymmetric(
            insertion: .modifier(active: DockRise(y: 18, opacity: 0), identity: DockRise(y: 0, opacity: 1)).animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.42)),
            removal: .opacity.animation(.timingCurve(0.4, 0, 1, 1, duration: 0.24)))
        let drop: AnyTransition = reduced ? .opacity.animation(.easeOut(duration: 0.2)) : .asymmetric(
            insertion: .modifier(active: DockRise(y: -14, opacity: 0), identity: DockRise(y: 0, opacity: 1)).animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.42).delay(0.092)),
            removal: .opacity.animation(.timingCurve(0.4, 0, 1, 1, duration: 0.24)))
        let stage = controlStage, area = controlArea, tight = OverviewViewerDuo.tight(stage.width), railed = duo?.rail != nil
        return ZStack(alignment: .topLeading) {
            // Soft shades under the close button and the dock; each panel fades by its own opacity (the blur stays whole)
            LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: stage.px(220))
                .allowsHitTesting(false)
                .opacity(duo?.pose == .clamshell ? 0 : 1)
                .transition(.opacity.animation(.easeOut(duration: 0.24)))
            OverviewDock(session: session, media: media, index: index, playable: playable(item), title: name(item), go: go, ring: ring,
                         caption: fit.layout == .caption, muteOnly: fit.muteOnly, tight: tight)
                .padding(.horizontal, stage.px(tight ? Duo.margin : 64))
                // The dock's bottom is the content area's above the hint bar, Play's ring counted (OverviewDock.kt `dockBottom`)
                .frame(width: stage.px(stage.width), height: stage.px(stage.height - fit.bottom), alignment: .bottom)
                .transition(rise)
            if fit.layout == .caption {
                // The caption (variant B): the count and the name in a glass pill in Close's row, as wide as the row allows
                let start = railed ? Duo.margin : 56, room = stage.width - start - 76 - 24 - (railed ? (Duo.railWidth - 76) / 2 : 56)
                let need = OverviewDockTitle.width(index: index, count: media.count, stage: stage) + 10
                    + Double(DelosFonts.width(name(item), DelosFonts.figtreeFont(stage.tpx(28), weight: 700))) / stage.scale + 2 * 30
                OverviewDockTitle(index: index, count: media.count, title: name(item))
                    .padding(.horizontal, stage.px(30))
                    // On iPhone Duo as wide as it is drawn: measured, a name that fits came out a few points short and scrolled
                    .frame(width: duo == nil ? stage.px(min(need, room)) : nil, height: stage.px(76), alignment: .leading)
                    .background { DockGlass(radius: stage.px(38)) }
                    .frame(maxWidth: duo == nil ? nil : stage.px(room), alignment: .leading)
                    .padding(.leading, stage.px(start))
                    .padding(.top, stage.px(fit.closeTop))
                    // The open device's dock says it itself: with the new display it is gone at once
                    .transition(duo == nil || reduced ? drop : AnyTransition(ViewerCaptionDrop()))
            }
            closeButton(stage)
                // At the content area's top (no status bar here: the rule's gap under the edge and the cutout, its focus growth and
                // ring counted; OverviewDock.kt `dockCloseTop`)
                // Beside iPhone Duo's camera: in the rail's column, under it, where Back is on every screen
                .position(x: stage.px(stage.width - (railed ? Duo.railWidth / 2 : 56 + 38)), y: stage.px(fit.closeTop + 38))
                .transition(drop)
            // The focused timeline has none: its knob wears the ring (Android `ringRect`, 5454f876e)
            if OverviewDock.ringShown, video.controls.focus != .timeline {
                // One ring for close and the dock, as on Android (`OverviewDock.kt:715`, `OverviewViewer.kt:208-215`): it
                // sits on the focused stop's place at once, also while the dock morphs (owner, 2026-11-21: it does not glide)
                ViewerDockRing(inflate: stage.px(OverviewDock.ringInflate(video.controls.focus)))
                    .matchedGeometryEffect(id: video.controls.focus, in: ring, properties: .frame, isSource: false)
                    .transaction { $0.animation = nil }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(reduced ? .opacity.animation(.easeOut(duration: 0.2)) : .asymmetric(
                        insertion: .opacity.animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.42)),
                        removal: .opacity.animation(.timingCurve(0.4, 0, 1, 1, duration: 0.24))))
            }
        }
        .environment(\.stage, stage)
        // On iPhone Duo the controls lie on black more than on the picture: always the dark colours, as over a stream
        .overVideoColors(duo != nil)
        .frame(width: area?.width, height: area?.height, alignment: .topLeading)
        .offset(x: area?.minX ?? 0, y: area?.minY ?? 0)
    }

    private func closeButton(_ stage: Stage) -> some View {
        let focused = video.controls.focus == .close && OverviewDock.ringShown
        return Button { close() } label: {
            InkSymbol(symbol: Symbols.close, size: DockButton.glyph(76), color: (duo == nil ? colors : overVideo).text, filled: focused)
                .frame(width: stage.px(76), height: stage.px(76))
                .background {
                    DockGlass(radius: stage.px(38))
                    if focused { Circle().fill(Color.white.opacity(0.26)) }
                }
                .contentShape(Circle())
                .scaleEffect(focused && !reduced ? 1.08 : 1)
                .animation(reduced ? nil : .spring(response: 0.42, dampingFraction: 0.6), value: focused)
        }
        .buttonStyle(.plain)
        .stop(.close, in: ring)
        .accessibilityLabel(L("shell_hint_close"))
    }

    private func name(_ item: OverviewContent.Media) -> String {
        switch item.kind {
        case .video: item.name ?? L("overview_video")
        case .screenshot: L("overview_screenshot", (media.filter { $0.kind == .screenshot }.firstIndex(of: item) ?? 0) + 1)
        }
    }

    /// Goes to item [k]; past either end the picture nudges instead.
    func go(_ k: Int) {
        video.controls.onInput()
        guard media.indices.contains(k), k != index else { return }
        Self.browse(to: k, session: session, media: media)
    }

    /// How a picture enters and leaves as the item changes: it slides 4 % with a fade, a fade alone with reduced motion,
    /// and not at all after a swipe brought it in already.
    private func pictureTransition(width: CGFloat) -> AnyTransition {
        if slid { return .identity }
        if reduced { return .opacity }
        let shift = session.viewerDirection * width * 0.04
        return .asymmetric(insertion: .offset(x: shift).combined(with: .opacity), removal: .offset(x: -shift).combined(with: .opacity))
    }

    /// The gap between an item and the one a swipe brings in beside it (stage pixels).
    static let slideGap = 40.0

    /// The item a sideways swipe of [x] brings in: the next one when the item moves left, the previous one when it moves
    /// right; nil past either end.
    private func neighbor(_ x: CGFloat) -> Int? {
        let next = index + (x < 0 ? 1 : -1)
        return media.indices.contains(next) ? next : nil
    }

    /// The picture of an item a swipe brings in (a video's still, blurred as before it plays).
    private func neighbor(_ item: OverviewContent.Media, target: CGRect) -> some View {
        ViewerImage(item: item, tall: stage.height > 1200, maxPixels: max(1920, Int(max(target.width, target.height))))
            .frame(width: target.width, height: target.height)
            .softBlur(radius: item.kind == .video ? stage.px(16) : 0, opaque: true)
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The item follows a sideways swipe [x] points; past either end only a quarter of it, a rubber band.
    private func follow(_ x: CGFloat) {
        video.controls.onInput()
        guard !video.slideCommitting, !closing, !session.viewerClosing else { return }
        track.offset = ViewerSlide.follow(x: x, hasNeighbor: neighbor(x) != nil)
    }

    /// The pointer's wheel paging (``ViewerWheelDriver``) follows [forward] points: the item stands off by them, and not at
    /// all towards a side without an item (the first and last items stop hard, no rubber band).
    private func wheelFollow(_ forward: Double) {
        video.controls.onInput()
        guard !video.slideCommitting, !closing, !session.viewerClosing else { return }
        let x = -forward
        track.offset = ViewerSlide.wheelFollow(x: x, hasNeighbor: neighbor(x) != nil)
    }

    /// The pointer's wheel paging moves one item in [direction] (1 forward, -1 back) or, with 0 or past the first or last
    /// item, springs back; [width] as in ``endSlide(_:predicted:width:)``.
    private func wheelPage(_ direction: Int, width: CGFloat) {
        video.controls.onInput()
        guard !video.slideCommitting, !closing, !session.viewerClosing else { return }
        guard let next = ViewerSlide.wheelTarget(index: index, count: media.count, direction: direction) else {
            withAnimation(reduced ? nil : Motion.spring(400)) { track.offset = 0 }
            return
        }
        slide(to: next, x: direction > 0 ? -1 : 1, width: width)
    }

    /// A sideways swipe let go at [x], heading for [predicted]: past 90 px or half the width ([width]) the item slides
    /// out and the one beside it in (then they swap places without a transition); otherwise it springs back.
    private func endSlide(_ x: CGFloat, predicted: CGFloat, width: CGFloat) {
        video.controls.onInput()
        guard !video.slideCommitting, !closing, !session.viewerClosing else { return }
        guard let next = neighbor(x),
              ViewerSlide.outcome(x: x, predicted: predicted, width: width, px: stage.px(90), hasNeighbor: true) != 0 else {
            withAnimation(reduced ? nil : Motion.spring(400)) { track.offset = 0 }
            return
        }
        slide(to: next, x: x, width: width)
    }

    /// The item slides out towards the side of [x] (negative: left) and [next] in, then they swap places.
    private func slide(to next: Int, x: CGFloat, width: CGFloat) {
        let distance = (x < 0 ? -1 : 1) * (width + stage.px(Self.slideGap))
        let capturedIndex = index
        video.slideCommitting = true
        let commit = {
            defer { video.slideCommitting = false }
            guard ViewerSlide.canCommit(capturedIndex: capturedIndex, currentIndex: session.viewer,
                                        closing: session.viewerClosing || closing) else {
                track.offset = 0
                return
            }
            slid = true
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { track.offset = 0 }
            Self.browse(to: next, session: session, media: media, slid: true)
            Task { @MainActor in slid = false }
        }
        if reduced { commit(); return }
        // Where nothing animates, SwiftUI may commit before it makes the change
        withAnimation(.spring(response: 0.34, dampingFraction: 0.92)) { if video.slideCommitting { track.offset = distance } } completion: { commit() }
    }

    /// Both pointer and controller browsing use one transaction, including focus migration. [slid]: a swipe has already
    /// brought the item in, so no still of the leaving video crossfades over it.
    private static func browse(to next: Int, session: OverviewSession, media: [OverviewContent.Media], slid: Bool = false) {
        guard !session.viewerClosing, slid || !session.video.slideCommitting,
              let index = session.viewer, media.indices.contains(next), next != index else { return }
        let video = session.video
        let generation = video.generation
        video.browseTask?.cancel()
        func finish(_ image: CGImage?) {
            guard video.generation == generation, session.viewer == index, !session.viewerClosing,
                  slid || !video.slideCommitting else { return }
            let direction = next > index ? 1.0 : -1.0
            if let image {
                video.browseFrame = .init(image: image, direction: direction, serial: generation)
            }
            session.viewerDirection = direction
            video.reset(nil)
            withAnimation(OverviewViewerMotion.animation(reduced: video.reducedBrowse)) {
                video.controls.focus = video.controls.focus.dockFocus(playable: media[next].kind == .video, shown: video.controls.visible)
                session.viewer = next
            }
            #if DEBUG && canImport(UIKit)
            OverviewFrameLog.shared.start("viewer-browse")
            #endif
        }
        if slid {
            finish(nil)
        } else if video.started, let snapshot = video.snapshot {
            video.browseTask = Task { @MainActor in
                let image = await snapshot()
                guard !Task.isCancelled else { return }
                finish(image)
            }
        } else {
            finish(nil)
        }
    }

    func close() {
        guard !closing else { return }
        video.browseTask?.cancel()
        video.controls.onInput()
        closing = true
        session.viewerClosing = true
        ready = false
        settled = nil
        video.setActive(false)
        video.reset(nil)
        withAnimation(reduced ? .easeIn(duration: 0.24) : .timingCurve(0.16, 1, 0.3, 1, duration: 0.44)) { zoom = 0 }
    }

    /// A command while the viewer is open, always taken. The dock's focus starts on Play of a video (Left and Right on
    /// the hidden dock or the timeline seek ``OverviewViewerControls/seekStep``, A plays or pauses) or on next; elsewhere the D-pad walks the rows. Y (or M) mutes, L1 and R1 (only
    /// they) browse, B closes. A press while the overlay is hidden shows it with the focus back home, and acts.
    static func handle(_ command: MenuCommand, session: OverviewSession, media: [OverviewContent.Media]) {
        guard let index = session.viewer, media.indices.contains(index) else { return }
        let video = session.video
        let controls = video.controls
        let playable = media[index].kind == .video && video.error == nil
        let muteOnly = controls.muteOnly
        let rows = OverviewDockFocus.rows(playable: playable, muteOnly: muteOnly)
        let hidden = !controls.visible
        if !controls.visible || !rows.contains(where: { $0.contains(controls.focus) }) {
            controls.focus = OverviewDockFocus.home(playable: playable)
        }
        controls.onInput()
        func browse(_ step: Int) {
            Self.browse(to: index + step, session: session, media: media)
        }
        let focus = controls.focus
        switch command {
        case .left, .right:
            let step = command == .left ? -1 : 1
            // On a hidden video dock Left / Right seek at once, and the key's repeats seek on while the dock shows (Android
            // f9f67417d, `dockSeeksAtOnce`); a new press on the shown dock walks the focus from Play
            if OverviewViewerControls.seeksAtOnce(hidden: hidden, held: controls.seekHeld(command), video: playable) {
                controls.seekedAtOnce(command)
                video.seek(by: OverviewViewerControls.seekStep * Double(step))
                controls.seekFlash(step)
                return
            }
            switch focus {
            case .timeline:
                video.seek(by: OverviewViewerControls.seekStep * Double(step))
                controls.seekFlash(step)
            case .volume: video.setVolume(video.volume + Double(10 * step))
            // Mute alone (the volume folded into it): Left / Right change the volume
            case .mute where muteOnly: video.setVolume((video.muted ? 0 : video.volume) + Double(10 * step))
            default: if let next = focus.moved(command, playable: playable, muteOnly: muteOnly) { controls.focus = next }
            }
        case .up, .down:
            if let next = focus.moved(command, playable: playable, muteOnly: muteOnly) { controls.focus = next }
        case .previousTab: browse(-1)
        case .nextTab: browse(1)
        case .accept:
            switch focus {
            case .timeline, .play: if playable { video.toggle() }
            case .back:
                video.seek(by: -OverviewViewerControls.seekStep)
                controls.seekFlash(-1)
            case .forward:
                video.seek(by: OverviewViewerControls.seekStep)
                controls.seekFlash(1)
            case .previous: browse(-1)
            case .next: browse(1)
            case .mute, .volume: video.toggleMute()
            case .close: session.viewerClosing = true
            }
        case .toastAction, .mute: if playable { video.toggleMute() }
        case .back: session.viewerClosing = true
        default: break
        }
    }
}

@MainActor
@Observable
private final class ViewerSlideState {
    var offset: CGFloat = 0
}

/// Only the moving media observes the per-event offset; the viewer and its dock do not.
private struct ViewerTrack<Content: View>: View {
    let state: ViewerSlideState
    @ViewBuilder var content: (CGFloat) -> Content

    var body: some View {
        ZStack(alignment: .topLeading) { content(state.offset) }
    }
}

/// The viewer on iPhone Duo (docs/ARCHITECTURE.md, "iPhone Duo"): the picture has the whole window, and the controls keep out of the active
/// fold: right of it with the fold upright, in the lower half with the fold across, where they stay on.
enum OverviewViewerDuo {
    /// Where the controls stand, points of the window.
    static func controls(_ duo: Duo) -> CGRect {
        if let lower = duo.lower { return lower }
        guard let fold = duo.fold, !(fold.width > fold.height) else { return duo.window }
        return CGRect(x: fold.maxX, y: 0, width: duo.window.maxX - fold.maxX, height: duo.window.height)
    }

    /// The dock with its gaps closed up: the transport and Mute side by side in one display's width.
    static func tight(_ width: Double) -> Bool { width < 1000 }

    /// The dock's bottom from the area's (stage px): over the button hints while there are any ([hints]). In the clamshell it stands in the
    /// middle of the room under the caption.
    static func dockBottom(_ duo: Duo, stage: Stage, hints: Bool) -> Double {
        if duo.lower != nil { return stage.safe.bottom + max((stage.height - stage.safe.bottom - closeTop(duo, stage: stage) - 76 - dock) / 2, 24) }
        if duo.rail == nil {
            return OverviewDockFit.bottom(stageHeight: stage.height, safeTop: stage.safe.top, safeBottom: stage.safe.bottom)
        }
        return stage.safe.bottom + OverviewDockFit.ringReach(124) + (hints ? Duo.contentBottom : 0)
    }

    static let dock = 248.0
    /// How much larger the controls are in the clamshell's lower half.
    static let lowerZoom = 1.25

    /// Close's top and the caption's: beside the rail under the camera, where the rail begins.
    static func closeTop(_ duo: Duo, stage: Stage) -> Double {
        if duo.lower != nil { return 48 }
        if duo.rail != nil { return Duo.railTop }
        return OverviewDockFit.closeTop(stageHeight: stage.height, safeTop: stage.safe.top, safeBottom: stage.safe.bottom, closeSize: 76)
    }
}

/// Sideways travel in points: +1 browses forward, -1 backward, zero springs back.
enum ViewerSlide {
    static func outcome(x: CGFloat, predicted: CGFloat, width: CGFloat, px: CGFloat, hasNeighbor: Bool) -> Int {
        guard x != 0, hasNeighbor, abs(x) > px || abs(predicted) > width / 2 else { return 0 }
        return x < 0 ? 1 : -1
    }

    static func follow(x: CGFloat, hasNeighbor: Bool) -> CGFloat { hasNeighbor ? x : x * 0.25 }

    /// A wheel's follow of [x] (as ``follow(x:hasNeighbor:)``): none towards a side without an item, the ends stop hard.
    static func wheelFollow(x: CGFloat, hasNeighbor: Bool) -> CGFloat { hasNeighbor ? x : 0 }

    /// The item a wheel's page in [direction] (1 forward, -1 back, 0 none) brings in, or nil past the first or last item.
    static func wheelTarget(index: Int, count: Int, direction: Int) -> Int? {
        let next = index + direction
        return direction != 0 && (0..<count).contains(next) ? next : nil
    }

    static func canCommit(capturedIndex: Int, currentIndex: Int?, closing: Bool) -> Bool {
        !closing && currentIndex == capturedIndex
    }
}

/// A stop of the viewer's dock for the controller and the keyboard.
enum OverviewDockFocus: Hashable, Sendable {
    case close, timeline, previous, back, play, forward, next, mute, volume

    /// The dock's rows, top to bottom: close, then (a video that can play) the timeline and the transport with the sound,
    /// or (anything else) previous and next around the page indicator, which is no stop: only L1 and R1 browse.
    static func rows(playable: Bool, muteOnly: Bool = false) -> [[OverviewDockFocus]] {
        playable ? [[.close], [.timeline], [.previous, .back, .play, .forward, .next, .mute] + (muteOnly ? [] : [.volume])]
            : [[.close], [.previous, .next]]
    }

    /// Where the focus starts: Play / Pause on a video (owner, 2026-12-15; the timeline is a step Up), else next (Android
    /// `dockDefault`).
    static func home(playable: Bool) -> OverviewDockFocus { playable ? .play : .next }
    /// The focus once the dock shows another item or comes back ([shown]: the dock stays on screen; Android `dockFocus`): a
    /// video's dock always starts on ``home(playable:)`` (Play), as does a dock coming back; a screenshot's keeps its shared stops
    /// (``surviving(playable:muteOnly:)``).
    func dockFocus(playable: Bool, shown: Bool) -> Self {
        playable || !shown ? Self.home(playable: playable) : surviving(playable: playable)
    }

    /// Keep shared stops in place; a disappearing video stop hands the focus to the nearer edge of the transport: the
    /// timeline and back to previous, play, forward and the sound to next (Android `OverviewDock.kt · dockFocus`).
    func surviving(playable: Bool, muteOnly: Bool = false) -> Self {
        if Self.rows(playable: playable, muteOnly: muteOnly).contains(where: { $0.contains(self) }) { return self }
        if self == .volume && playable { return .mute }
        switch self {
        case .timeline, .back: return .previous
        default: return .next
        }
    }

    /// The stop a direction leads to from [self]; nil: none that way. Up lands on the first stop of the row above; Down
    /// from close lands on the home stop and from the timeline on play (its row's middle, the main control; Android
    /// `dockStep`, `OverviewDock.kt:112-128`).
    func moved(_ command: MenuCommand, playable: Bool, muteOnly: Bool = false) -> OverviewDockFocus? {
        let rows = Self.rows(playable: playable, muteOnly: muteOnly)
        guard let r = rows.firstIndex(where: { $0.contains(self) }), let c = rows[r].firstIndex(of: self) else { return nil }
        switch command {
        case .left: return c > 0 ? rows[r][c - 1] : nil
        case .right: return c + 1 < rows[r].count ? rows[r][c + 1] : nil
        case .up: return r > 0 ? rows[r - 1][0] : nil
        case .down:
            guard r + 1 < rows.count else { return nil }
            // From close: the timeline on a video (a step above Play), next on a screenshot
            if self == .close { return playable ? .timeline : Self.home(playable: false) }
            return rows[r + 1].contains(.play) ? .play : rows[r + 1][0]
        default: return nil
        }
    }
}

/// The viewer's overlay: shown, its 3 s idle deadline (monotonic, allocation-free; pointer motion does not invalidate the
/// view while it shows), the hold while a video is paused, ended or a slider is dragged, the dock's focus and the seek flash.
@MainActor
@Observable
final class OverviewViewerControls {
    private(set) var visible = true
    var focus = OverviewDockFocus.timeline
    /// The volume folds into Mute on this stage (``OverviewDockFit/muteOnly(_:)``): Left / Right on Mute change it.
    var muteOnly = false
    /// The running total of seekStep presses in one direction (B's arc flash); nil: none showing.
    private(set) var flash: SeekFlash?
    /// A video that is paused, ended or not started: the overlay does not hide.
    @ObservationIgnored var paused = false
    /// A slider is dragged: the overlay does not hide, and the viewer's swipe does not run.
    @ObservationIgnored var dragging = false
    var held: Bool { paused || dragging }
    @ObservationIgnored private var lastInput: ContinuousClock.Instant
    @ObservationIgnored private var flashAt: ContinuousClock.Instant?

    struct SeekFlash: Equatable {
        /// -1 back, 1 forward.
        let direction: Int
        /// Seconds, a multiple of seekStep.
        let total: Int
        let serial: Int
    }

    /// One seek: the ± buttons, a double tap at a side, Left and Right on the timeline (seconds; owner, 2026-11-21).
    static let seekStep = 5.0

    /// Whether Left / Right on a [video] seeks ``seekStep`` s at once instead of moving the dock's focus: the dock was [hidden]
    /// when the press came (owner, 2026-12-15), or the key that did so is still [held] (its repeats seek on). Up, Down and A on
    /// the hidden dock act on its first stop (Play) as on the shown dock (Android `dockSeeksAtOnce`).
    static func seeksAtOnce(hidden: Bool, held: Bool, video: Bool) -> Bool { video && (hidden || held) }

    /// The direction that seeked at once and when it last did (the menu commands carry no key-up: a held key is the same direction
    /// again within ``heldWindow``, past the pad's repeat delay).
    @ObservationIgnored private var seekCommand: MenuCommand?
    @ObservationIgnored private var seekAt = ContinuousClock.now
    static let heldWindow = Duration.milliseconds(PadRepeat.delay + 150)

    /// Whether [command] is the held key that seeked at once (its repeat).
    func seekHeld(_ command: MenuCommand, now: ContinuousClock.Instant = .now) -> Bool {
        seekCommand == command && now - seekAt < Self.heldWindow
    }

    func seekedAtOnce(_ command: MenuCommand, now: ContinuousClock.Instant = .now) {
        seekCommand = command
        seekAt = now
    }

    /// How long a flash stays and how soon a repeated press adds to it.
    static let flashHold = Duration.milliseconds(900)

    init(now: ContinuousClock.Instant = .now) { lastInput = now }

    func onInput(at now: ContinuousClock.Instant = .now) {
        lastInput = now
        if !visible { visible = true }
    }

    func remaining(at now: ContinuousClock.Instant = .now) -> Duration {
        max(.zero, .seconds(3) - lastInput.duration(to: now))
    }

    /// Hides the overlay 3 s after the last input; while [held] the 3 s start over.
    func hideIfIdle(at now: ContinuousClock.Instant = .now) {
        if held { lastInput = now; return }
        if remaining(at: now) == .zero { visible = false }
    }

    /// A tap on the picture while the overlay shows (touch): it goes at once.
    func hide() {
        if !held, visible { visible = false }
    }

    /// A seek of ``seekStep`` in [direction]: the flash on that side counts up while the presses come within ``flashHold``.
    func seekFlash(_ direction: Int, at now: ContinuousClock.Instant = .now) {
        let adds = flash?.direction == direction && flashAt.map { $0.duration(to: now) < Self.flashHold } == true
        let step = Int(Self.seekStep)
        flash = SeekFlash(direction: direction, total: adds ? (flash?.total ?? 0) + step : step, serial: (flash?.serial ?? 0) + 1)
        flashAt = now
    }

    func endFlash(_ serial: Int) {
        if flash?.serial == serial { flash = nil }
    }
}

/// Viewer-specific aspect fit, sharing the overview's decoded-image cache and download store.
private struct ViewerImage: View {
    let item: OverviewContent.Media
    let maxPixels: Int
    let tall: Bool
    @Environment(GameMetadataModel.self) private var metadata
    @State private var image: CGImage?

    init(item: OverviewContent.Media, tall: Bool, maxPixels: Int) {
        self.item = item
        self.tall = tall
        self.maxPixels = maxPixels
        _image = State(initialValue: Self.cached(item, tall: tall, maxPixels: maxPixels))
    }

    private static func cached(_ item: OverviewContent.Media, tall: Bool, maxPixels: Int) -> CGImage? {
        if let still = item.steam?.still {
            return OverviewImageMemory.image("\(still.absoluteString)#\(tall ? 900 : 600)")
                ?? OverviewImageMemory.image("\(still.absoluteString)#\(maxPixels)")
        }
        if let full = OverviewImageSizes.full(item, tall: tall),
           let cached = OverviewImageMemory.image("\(full.absoluteString)#\(maxPixels)") { return cached }
        guard let thumb = OverviewImageSizes.thumb(item, tall: tall) else { return nil }
        return OverviewImageMemory.image("\(thumb.absoluteString)#\(tall ? 900 : 600)")
    }

    var body: some View {
        ZStack {
            Color.black
            if let image {
                if item.kind == .video {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                }
            }
        }
        // A larger file of the same picture may come while it shows
        .task(id: [item.id, item.steam?.full?.absoluteString]) {
            image = Self.cached(item, tall: tall, maxPixels: maxPixels)
            // Keep the tile's own still through the flight; the poster is only a failed-still fallback.
            if let still = item.steam?.still {
                if let own = await load(still, pixels: maxPixels), !Task.isCancelled {
                    image = own
                    return
                }
                guard !Task.isCancelled else { return }
                if image != nil { return }
            }
            if image == nil, let url = OverviewImageSizes.thumb(item, tall: tall) {
                image = await load(url, pixels: tall ? 900 : 600)
            }
            guard !Task.isCancelled, let url = OverviewImageSizes.full(item, tall: tall) else { return }
            if let full = await load(url, pixels: maxPixels), !Task.isCancelled { image = full }
        }
    }

    private func load(_ url: URL, pixels: Int) async -> CGImage? {
        let key = "\(url.absoluteString)#\(pixels)"
        if let cached = OverviewImageMemory.image(key) { return cached }
        guard let data = await metadata.images.data(url), !Task.isCancelled else { return nil }
        let decoded = await HomeArt.decode(data, maxPixels: pixels)
        guard !Task.isCancelled else { return nil }
        if let decoded { OverviewImageMemory.store(decoded, key) }
        return decoded
    }
}

/// The caption's way in and out (``DockRise``), at once where iPhone Duo's pose is (``DuoMotion/still``).
private struct ViewerCaptionDrop: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(DockRise(y: phase == .willAppear ? -14 : 0, opacity: phase.isIdentity ? 1 : 0))
            .animation(DuoMotion.still ? nil : phase == .didDisappear ? .timingCurve(0.4, 0, 1, 1, duration: 0.24)
                : .timingCurve(0.16, 1, 0.3, 1, duration: 0.42).delay(0.092), value: phase.isIdentity)
    }
}

private struct DockRise: ViewModifier {
    let y: Double
    let opacity: Double
    @Environment(\.stage) private var stage
    func body(content: Content) -> some View { content.offset(y: stage.px(y)).opacity(opacity) }
}

/// The one spring used by the media layers and all dock geometry: Android's `ViewerSpring` (`OverviewDock.kt:729`, the
/// overview's settle family: response 0.6 s, damping 0.8); with reduced motion Compose's `tween(200)` (FastOutSlowIn,
/// `OverviewViewer.kt:165, 237`).
enum OverviewViewerMotion {
    static func animation(reduced: Bool) -> Animation {
        reduced ? Motion.fastOutSlowIn(200) : .spring(response: 0.6, dampingFraction: 0.8)
    }
}

/// The released player's last frame participates in the transition, not its native surface.
private struct ViewerVideoStill: View {
    let frame: OverviewVideo.BrowseFrame
    let reduced: Bool
    let finished: () -> Void
    @State private var leaving = false

    var body: some View {
        GeometryReader { proxy in
            Image(decorative: frame.image, scale: 1).resizable().scaledToFit()
                .frame(width: proxy.size.width, height: proxy.size.height)
                .background(Color.black)
                .offset(x: leaving && !reduced ? -frame.direction * proxy.size.width * 0.04 : 0)
                .opacity(leaving ? 0 : 1)
        }
        .onAppear {
            withAnimation(OverviewViewerMotion.animation(reduced: reduced)) { leaving = true }
        }
        .task {
            do { try await Task.sleep(for: .milliseconds(reduced ? 200 : 600)) } catch { return }
            finished()
        }
    }
}

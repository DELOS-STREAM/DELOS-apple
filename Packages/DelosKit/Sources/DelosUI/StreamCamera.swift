import SwiftUI

struct StreamCamera: View {
    let focus: FocusModel
    let screenshot: StreamScreenshot
    let returnID: String
    /// The menu has the input; else its button wears no focus.
    var live = true
    /// Without its word, as large as ``StreamMenuButton``, whose mirror it is in iPhone Duo's clamshell. Between the statistics there it does not
    /// grow with the focus; its ring reaches ``roundReach`` out.
    var round = false
    static let roundReach = 11.0
    /// The menu's place on what ``ScreenshotEffect`` lies on, points.
    var origin = CGPoint.zero
    let action: @MainActor @Sendable () -> Void
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.duo) private var duo
    @State private var check = 0.0

    var body: some View {
        FocusItem(id: StreamScreenshot.focusID, model: focus, moves: [
            .up: AnyHashable(StreamScreenshot.focusID), .left: AnyHashable(StreamScreenshot.focusID),
            .right: AnyHashable(StreamScreenshot.focusID), .down: AnyHashable(returnID)
        ], clickCue: nil, action: action) { focused in
            let focused = focused && live
            TimelineView(.animation(paused: screenshot.started == nil || reduced)) { clock in
                let elapsed = screenshot.started.map { clock.date.timeIntervalSince($0) } ?? 1
                HStack(spacing: stage.px(18)) {
                    ZStack {
                        SymbolView(symbol: Symbols.streamScreenshot, size: 44, color: colors.text, filled: focused)
                            .opacity(screenshot.saved ? 0 : 1)
                            .scaleEffect(screenshot.saved ? 0.6 : 1)
                        CameraCheck().trim(from: 0, to: check)
                            .stroke(colors.accent.color, style: StrokeStyle(lineWidth: stage.px(5.5), lineCap: .round, lineJoin: .round))
                            .frame(width: stage.px(44), height: stage.px(44))
                            .opacity(screenshot.saved ? 1 : 0)
                    }
                    if !round {
                        ZStack(alignment: .leading) {
                            word("stream_menu_screenshot", visible: !screenshot.saved, rise: screenshot.saved ? -28 : 0)
                            word("stream_menu_screenshot_saved", visible: screenshot.saved, rise: screenshot.saved ? 0 : 28)
                        }
                    }
                }
                .padding(.leading, stage.px(round ? 0 : 30)).padding(.trailing, stage.px(round ? 0 : 36))
                .frame(width: round ? stage.px(StreamMenuButton.size) : nil, height: stage.px(round ? StreamMenuButton.size : 96))
                // Between its two forms on iPhone Duo the word stays in the button
                .clipShape(Capsule().inset(by: duo == nil ? -stage.px(200) : 0))
                .background {
                    ZStack {
                        Capsule().fill(Color(red: 5 / 255, green: 7 / 255, blue: 15 / 255).opacity(0.28))
                        GlassShape(Capsule(), tint: colors.surface2)
                        Capsule().fill(LinearGradient(colors: [.white.opacity(0.4), .white.opacity(0.16), .white.opacity(0.22)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing)).opacity(focused ? 1 : 0)
                    }
                }
                .overlay { Capsule().stroke(focused ? colors.accent.color : .clear, lineWidth: stage.px(4)).padding(-stage.px(9)) }
                .shadow(color: focused ? colors.accent.opacity(0.22).color : .clear, radius: stage.px(30))
                .shadow(color: .black.opacity(0.28), radius: stage.px(20), y: stage.px(18))
                .scaleEffect((focused && !round ? 1.04 : 1) * (reduced ? 1 : Self.pulse(elapsed)), anchor: .topTrailing)
                .animation(reduced ? nil : Motion.spring(Motion.focus), value: focused)
                .animation(reduced ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.38), value: screenshot.saved)
            }
        }
        .accessibilityLabel(L(screenshot.saved ? "stream_menu_screenshot_saved" : "stream_menu_screenshot"))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stream-menu")) } action: { frame in
            screenshot.origin = CGPoint(x: origin.x + (round ? frame.midX : frame.minX + stage.px(52)), y: origin.y + frame.midY)
        }
        .onChange(of: screenshot.saved, initial: true) { _, saved in
            withAnimation(reduced ? nil : .easeOut(duration: saved ? 0.36 : 0.16).delay(saved ? 0.12 : 0)) {
                check = saved ? 1 : 0
            }
        }
    }

    private func word(_ key: String, visible: Bool, rise: Double) -> some View {
        Text(L(key)).font(DelosFonts.figtree(stage.tpx(28), .semibold))
            .foregroundStyle(colors.text.color).fixedSize()
            .shadow(color: .black.opacity(0.6), radius: stage.px(6), y: stage.px(2))
            .opacity(visible ? 1 : 0).offset(y: reduced ? 0 : stage.px(rise))
            .blur(radius: reduced || visible ? 0 : stage.px(4))
    }

    static func pulse(_ elapsed: Double) -> Double {
        if elapsed < 0 || elapsed >= 0.52 { return 1 }
        let points: [(Double, Double)] = [(0, 1), (0.094, 0.93), (0.286, 1.07), (0.52, 1)]
        for i in 1..<points.count where elapsed <= points[i].0 {
            let a = points[i - 1], b = points[i]
            let p = (elapsed - a.0) / (b.0 - a.0)
            let eased = p * p * (3 - 2 * p)
            return a.1 + (b.1 - a.1) * eased
        }
        return 1
    }
}

private struct CameraCheck: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.width * 10 / 48, y: rect.height * 25 / 48))
            path.addLine(to: CGPoint(x: rect.width * 20 / 48, y: rect.height * 35 / 48))
            path.addLine(to: CGPoint(x: rect.width * 38 / 48, y: rect.height * 14 / 48))
        }
    }
}

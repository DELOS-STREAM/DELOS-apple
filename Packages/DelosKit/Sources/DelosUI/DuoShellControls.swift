import DelosData
import DelosHost
import DelosInput
import SwiftUI

#if os(iOS)
/// The clamshell's lower half outside a stream: DELOS Geranos drives DELOS itself, a virtual controller of [input]
/// (``MenuInput/virtualController(_:id:)``). While a real controller is connected it is in the hands, so the half shows the time and the
/// PC instead (``DuoSeatedPanel``).
struct DuoShellControls: View {
    let input: MenuInput?
    let store: StreamSettingsStore
    let profile: String
    /// The profile's palette: the controls' pressed colour.
    let palette: Palette
    let pc: SidePC?
    let clock: ClockFormat
    @State private var controls: GeranosControls?
    @State private var shown: GeranosSettings?
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let pad = ControllerGlyphs.shared.hasGamepad
        ZStack {
            if pad {
                DuoSeatedPanel(pc: pc, clock: clock).transition(.opacity)
            } else if let controls {
                ZStack {
                    GeranosCanvas(controls: controls, palette: palette)
                    GeranosTouchSurface(controls: controls)
                }
                .transition(.opacity)
                .onAppear { ControllerGlyphs.shared.virtualPad = true }
                .onDisappear {
                    controls.stop()
                    ControllerGlyphs.shared.virtualPad = false
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: Motion.fade / 1000), value: pad)
        .onAppear { if controls == nil { rebuild() } }
        // Settings are open above the fold: what is changed there counts at once
        .onChange(of: profile) { _, _ in rebuild() }
        .onReceive(NotificationCenter.default.publisher(for: StreamSettingsStore.didSave)) { note in
            // Not for every setting: it would let go of the button that is changing it
            guard note.object as? String == profile, GeranosPrefs.read(Self.interface(store.load(profile: profile))) != shown else { return }
            rebuild()
        }
    }

    private func rebuild() {
        let values = Self.interface(store.load(profile: profile))
        controls?.stop()
        shown = GeranosPrefs.read(values)
        controls = Self.controls(values, input: input)
    }

    /// The player's DELOS Geranos for the interface: always up, no button that stays down after a tap, no mouse, and at full strength,
    /// as there is no picture under it.
    static func interface(_ player: StreamSettings) -> StreamSettings {
        var values = player
        values.set(.geranos, .bool(true))
        values.set(.geranosToggles, .bool(false))
        values.set(.geranosCamera, .text(GeranosCamera.stick.rawValue))
        values.set(.geranosOpacity, .int(100))
        return values
    }

    /// [values]: the ``interface(_:)`` ones.
    static func controls(_ values: StreamSettings, input: MenuInput?) -> GeranosControls {
        let haptics = GeranosHaptics(), id = ObjectIdentifier(haptics)
        return GeranosControls(values: values, output: GeranosOutput(send: { [weak input] in input?.virtualController($0, id: id) },
                                                                     tick: { haptics.tick() }))
    }
}

/// The seated device with a controller: the time, large enough to read from the sofa, the date and the PC with what runs on it.
struct DuoSeatedPanel: View {
    let pc: SidePC?
    let clock: ClockFormat
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        VStack(spacing: 0) {
            TimelineView(.everyMinute) { context in
                VStack(spacing: stage.px(20)) {
                    Text(verbatim: StatusClock.text(context.date, format: clock, locale: .autoupdatingCurrent))
                        .font(DelosFonts.unbounded(stage.tpx(168), .semibold).monospacedDigit())
                        .foregroundStyle(colors.text.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text(context.date, format: .dateTime.weekday(.wide).day().month(.wide))
                        .font(DelosFonts.figtree(stage.tpx(34), .medium))
                        .foregroundStyle(colors.text2.color)
                }
            }
            HStack(spacing: stage.px(16)) {
                if let pc {
                    SidePCDot(state: pc.state)
                    Text(pc.name).foregroundStyle(colors.text.color)
                    Text(verbatim: "·").foregroundStyle(colors.text3.color)
                    Text(pc.state.label).foregroundStyle(colors.text2.color)
                } else {
                    SymbolView(symbol: Symbols.desktopWindows, size: 30, color: colors.text2)
                    Text(L("shell_side_not_connected")).foregroundStyle(colors.text2.color)
                }
            }
            .font(DelosFonts.figtree(stage.tpx(28), .semibold))
            .lineLimit(1)
            .padding(.horizontal, stage.px(34))
            .frame(height: stage.px(76))
            .background { ChromeGlass(Capsule()) }
            .padding(.top, stage.px(56))
        }
        .padding(.horizontal, stage.px(Compact.margin))
        .padding(.bottom, stage.px(stage.safe.bottom / 2))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
#endif

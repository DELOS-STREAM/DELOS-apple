import DelosData
import SwiftUI

/// The touch controls without a stream (`OscPreviewScreen` of DELOS for Android, Settings → Controls → Preview on-screen controls; Android has it in Debug
/// info): DELOS Geranos as the profile has it over a dark backdrop like a game, reacting to touch, nothing sent anywhere. B goes back; a finger, which
/// has no B, has the back arrow beside the note.
struct OnScreenControlsPreview: View {
    let profileID: String
    let onBack: @MainActor () -> Void
    @State private var geranos: GeranosControls?
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.duo) private var window
    /// iPhone Duo's window divided as a stream does it: the controls stand where they will be.
    private var duo: StreamDuo? { window.map { StreamDuo($0, aspect: 16.0 / 9, touch: true) } }

    var body: some View {
        ZStack {
            RadialGradient(
                colors: [Color(.sRGB, red: 0x2A / 255, green: 0x34 / 255, blue: 0x46 / 255), Color(.sRGB, red: 0x07 / 255, green: 0x09 / 255, blue: 0x0E / 255)],
                center: .center, startRadius: 0, endRadius: stage.px(1600))
            .ignoresSafeArea()
            if let geranos {
                GeranosCanvas(controls: geranos, apart: duo?.canvas != nil, fold: duo?.foldX)
                    .streamPart(duo?.canvas, of: duo)
                #if os(iOS)
                GeranosTouchSurface(controls: geranos)
                    .ignoresSafeArea(edges: duo?.canvas == nil ? .all : [])
                    .streamPart(duo?.canvas, of: duo)
                #endif
            }
            VStack {
                HStack(spacing: stage.px(24)) {
                    #if os(iOS) || os(macOS)
                    Button(action: onBack) {
                        SymbolView(symbol: Symbols.arrowBack, size: 34, color: colors.text)
                            .frame(width: stage.px(68), height: stage.px(68))
                            .background(GlassShape(Circle(), tint: colors.surface))
                            .overlay(Circle().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                    }
                    .pressButton()
                    .accessibilityLabel(L("shell_hint_back"))
                    .inputKindVisibility(.withoutController)
                    #endif
                    Text(L("settings_osc_preview_note", "B"))
                        .font(DelosFonts.figtree(stage.tpx(20)))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .multilineTextAlignment(.center)
                }
                // The top of DELOS Geranos has buttons of its own
                .padding(.top, stage.px(150))
                Spacer()
            }
        }
        .onAppear(perform: start)
        .onDisappear { geranos?.stop() }
    }

    /// The profile's [settings] with the controls on: Debug info shows them whatever the switch says.
    static func shown(_ settings: StreamSettings) -> StreamSettings {
        var settings = settings
        settings.set(.geranos, .bool(true))
        return settings
    }

    private func start() {
        guard geranos == nil else { return }
        var output = GeranosOutput()
        #if os(iOS)
        let ticks = GeranosHaptics()
        output.tick = { ticks.tick() }
        #endif
        geranos = GeranosControls(values: Self.shown(StreamSettingsStore().load(profile: profileID)), output: output)
    }
}

import DelosData
import Foundation
import SwiftUI
import Testing
@testable import DelosUI

/// Settings → Appearance → Theme → Auto (AutoThemeTest.kt of DELOS for Android): what it shows, and how it follows the system. The system's
/// mode is one for the process, so the tests run one after the other and leave it dark.
@MainActor @Suite(.serialized) struct AutoThemeTests {
    private func system<T>(dark: Bool, _ body: () throws -> T) rethrows -> T {
        SystemTheme.shared.update(dark: dark)
        defer { SystemTheme.shared.update(dark: true) }
        return try body()
    }

    private func look(_ theme: ThemeChoice) -> Appearance {
        var look = Appearance()
        look.theme = theme
        return look
    }

    @Test func autoShowsTheSystemsModeAndAFixedThemeDoesNot() {
        for dark in [true, false] {
            system(dark: dark) {
                #expect(DelosColors(look(.auto)).dark == dark)
                #expect(DelosColors(look(.light)) == DelosColors(palette: .delos, dark: false))
                #expect(DelosColors(look(.dark)) == DelosColors(palette: .delos, dark: true))
            }
        }
    }

    /// Settings, its help beside iPhone Duo's list and the side menu name the same three, Auto first and by default.
    @Test func everyPlaceOffersAutoLightAndDark() throws {
        let row = AppearanceForm(appearance: Appearance()).rows(.appearance)[0]
        let quick = try #require(QuickSettings.rows(Appearance()).first)
        for value in [row.value, quick.value] { #expect(value == .choice(label: "Auto", options: ["Auto", "Light", "Dark"], selected: 0)) }
        #expect(AppearanceForm(appearance: look(.auto)).rows(.appearance)[0].help == "Auto\n" + L("settings_native_help_theme_auto"))
        #expect(AppearanceForm(appearance: Appearance()).explanations(AppearanceForm.theme)
            == [L("settings_native_help_theme_auto"), L("settings_native_help_theme_light"), L("settings_native_help_theme_dark")])
        #expect(QuickSettings.step(AppearanceForm.theme, by: 1, from: look(.dark))?.theme == .auto)
        #expect(QuickSettings.step(AppearanceForm.theme, by: -1, from: look(.auto))?.theme == .dark)
    }

    @Test func theSearchFindsAutoWhileAnotherThemeIsChosen() {
        let row = AppearanceForm(appearance: Appearance()).rows(.appearance)[0]
        let text = SettingsSearch.folded(row, place: "", language: "en")
        for word in ["auto", "system", "night"] { #expect(text.contains(SettingsSearchText.Word(word)), "\(word)") }
    }

    @Test func aChangeInSightCrossFadesAndOneMadeOutOfSightIsThereAtOnce() async throws {
        let light = DelosColors(palette: .delos, dark: false), dark = DelosColors(palette: .delos, dark: true)
        SystemTheme.shared.update(dark: false)
        defer {
            SystemTheme.shared.update(dark: true)
            Returning.shared.inSight(true)
        }
        let drawn = Drawn()
        let host = ScreenHost(size: CGSize(width: 200, height: 100)) { ThemeProbe(appearance: look(.auto), drawn: drawn) }
        #expect(await host.until { drawn.colors == [light.bg] })

        // A busy machine may draw no frame within one fade: then the next one shows it
        for (now, bg) in [(true, dark.bg), (false, light.bg), (true, dark.bg), (false, light.bg), (true, dark.bg)] {
            SystemTheme.shared.update(dark: now)
            #expect(await host.until { drawn.colors.last == bg })
            if now, LightLook.on || drawn.colors.contains(where: { $0 != light.bg && $0 != dark.bg }) { break }
        }
        #expect(LightLook.on || drawn.colors.contains { $0 != light.bg && $0 != dark.bg }, "no cross-fade: \(drawn.colors)")
        #expect(drawn.colors.last == dark.bg)
        #expect(drawn.starts == 1)

        Returning.shared.inSight(false)
        drawn.colors = []
        SystemTheme.shared.update(dark: false)
        #expect(await host.until { !drawn.colors.isEmpty })
        #expect(drawn.colors == [light.bg])
    }

    #if os(macOS)
    /// The window has DELOS's own scheme, and the reading above it still tells the system's mode.
    @Test func theWindowsThemeIsNotTakenForTheSystems() async {
        let system = SystemTheme.shared.dark
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        for dark in [!system, system] {
            window.contentView = NSHostingView(rootView: Color.clear.windowTheme(DelosColors(palette: .delos, dark: dark), streaming: false))
            window.contentView?.layoutSubtreeIfNeeded()
            for _ in 0..<100 where window.appearance?.name != (dark ? .darkAqua : .aqua) { try? await Task.sleep(for: .milliseconds(5)) }
            #expect(window.appearance?.name == (dark ? .darkAqua : .aqua))
            #expect(SystemTheme.shared.dark == system)
        }
    }
    #endif

    /// Halfway every token lies between the two themes; what is no token is the new theme's from the start.
    @Test func halfwayTheTokensLieBetweenTheThemes() {
        let light = DelosColors(palette: .delos, dark: false), dark = DelosColors(palette: .rose, dark: true)
        let console = DelosColors.playStation(dark: true)
        var fade = ThemeFade(targets: sides(dark, console), side: .pc)
        #expect(fade.shown(.pc) == dark)
        var way = dark.tokens - light.tokens
        way.scale(by: 0.5)
        fade.animatableData = ColorTokens(values: sides(light, console).enumerated().flatMap { ($0 == 0 ? light.tokens + way : $1.tokens).values })
        #expect(abs(fade.shown(.pc).text.red - (light.text.red + dark.text.red) / 2) < 1e-9)
        #expect(abs(fade.shown(.pc).onAccent3.blue - (light.onAccent3.blue + dark.onAccent3.blue) / 2) < 1e-9)
        #expect(fade.shown(.pc).dark && fade.shown(.pc).baseHue == dark.baseHue)
        #expect(dark.tokens + .zero == dark.tokens && ColorTokens.zero + dark.tokens == dark.tokens)
    }
}

/// The colors of every side: the PC side's [pc], [console] for the others.
private func sides(_ pc: DelosColors, _ console: DelosColors) -> [DelosColors] { PlatformSide.allCases.map { $0 == .pc ? pc : console } }

@MainActor private final class Drawn {
    var colors: [RGBA] = []
    var starts = 0
}

private struct ThemeProbe: View {
    let appearance: Appearance
    let drawn: Drawn

    var body: some View { Leaf(drawn: drawn).themeColors(sides(DelosColors(appearance), .playStation(dark: true)), side: .pc) }

    private struct Leaf: View {
        let drawn: Drawn
        @Environment(\.delosColors) private var colors

        var body: some View {
            let _ = drawn.colors.last == colors.bg ? () : drawn.colors.append(colors.bg)
            colors.bg.color.onAppear { drawn.starts += 1 }
        }
    }
}

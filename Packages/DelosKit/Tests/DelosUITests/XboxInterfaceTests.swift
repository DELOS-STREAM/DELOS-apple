#if DELOS_XBOX
import CoreGraphics
import DelosCore
import DelosData
import Foundation
import Metal
import SwiftUI
import Testing
@testable import DelosUI
@testable import DelosXbox

/// The XBOX side of the interface (the tests of `shell/xbox` in DELOS for Android).
@MainActor @Suite struct XboxInterfaceTests {
    private let signedIn = XboxAccountState(signedIn: true)

    private func entry(_ status: XboxStatus, _ warnings: Set<XboxWarning> = []) -> XboxEntry {
        XboxEntry(console: XboxKept(id: "a", given: "a", type: "XboxSeriesX"), status: status, warnings: warnings)
    }

    // MARK: Lines (XboxLinesTest.kt)

    @Test func aConsolesLineSaysWhatMattersMost() {
        #expect([XboxStatus.on, .asleep, .off, .unreachable, .unknown].map { XboxLine.of(entry($0), signedIn) } == [.on, .asleep, .off, .unreachable, .checking])
        let both: Set<XboxWarning> = [.wireless, .away]
        #expect(XboxLine.of(entry(.asleep, both), signedIn) == .away)
        #expect(XboxLine.of(entry(.on, [.wireless]), signedIn) == .wireless)
        // A console that cannot be played needs no warning
        #expect(XboxLine.of(entry(.off, both), signedIn) == .off)
    }

    @Test func anUnknownStateSaysWhetherAnAnswerIsStillComing() {
        var account = XboxAccountState(signedIn: true, failure: .noNetwork)
        #expect(XboxLine.of(entry(.unknown), account) == .unknown)
        account.loading = true
        #expect(XboxLine.of(entry(.unknown), account) == .checking)
        account.failure = .signedOut
        #expect(XboxLine.of(entry(.unknown), account) == .signedOut)
    }

    @Test func onlyAConsoleThatIsOnHasAFullGlyph() {
        #expect(glyphAlpha(.on) > glyphAlpha(.asleep) && glyphAlpha(.asleep) > glyphAlpha(.off))
        // A state on its way is no fault of the console
        #expect(glyphAlpha(.unknown) == 1)
        #expect(["XboxSeriesS", "XboxSeriesX", "Next"].map(xboxIcon) == [Symbols.consoleXboxS, Symbols.consoleXbox, Symbols.consoleXbox])
    }

    @Test func theListOfConsolesIsBelievedEmptyOnlyByAnAnswer() {
        let console = XboxConsole(id: "a", name: "a", type: "XboxSeriesX", power: "On", awayWarning: false, wirelessWarning: false)
        #expect(XboxListPage.of(signedIn) == .searching)
        #expect(XboxListPage.of(XboxAccountState(signedIn: true, loading: true, listed: [])) == .searching)
        #expect(XboxListPage.of(XboxAccountState(signedIn: true, listed: [])) == .none)
        // A list that is there stays
        #expect(XboxListPage.of(XboxAccountState(signedIn: true, loading: true, listed: [console], failure: .noNetwork)) == .consoles([console]))
        #expect(XboxListPage.of(XboxAccountState(signedIn: true, failure: .noNetwork)) == .failed(.service))
        #expect(XboxListPage.of(XboxAccountState(signedIn: true, failure: .signedOut)) == .failed(.signIn))
    }

    @Test func theCodeIsReadInTwoHalvesAndItsTimeInMinutes() {
        #expect(codeHalves("ABCD-1234") == ["ABCD", "1234"] && codeHalves("ABCD123") == ["ABCD", "123"] && codeHalves("-").isEmpty)
        #expect([900, 59, 0].map(codeTime) == ["15:00", "0:59", "0:00"])
    }

    /// The address opens the page that holds the code, and only a secure one.
    @Test func theAddressOpensThePageWithTheCode() {
        func page(_ qr: String) -> URL? { signInPage(XboxDeviceCode(deviceCode: "d", userCode: "ABCD1234", page: "p", qr: qr, expiresAt: 0, intervalMs: 0)) }
        #expect(page("https://microsoft.com/link?otc=ABCD1234")?.absoluteString == "https://microsoft.com/link?otc=ABCD1234")
        #expect(page("http://microsoft.com/link") == nil && page("tel:123") == nil && page("") == nil)
    }

    #if DEBUG
    /// The code can be copied while there is one; its button stands whole beside the page's two. iPhone Duo's narrow columns have room
    /// for the two only.
    @Test(arguments: LongRowTests.places) func theCodesPageCanCopyItWhole(place: LongRowTests.Place) async throws {
        let two = [XboxPages.first, XboxPages.second], three = [XboxPages.first, XboxPages.copy, XboxPages.second]
        let narrow = place.duo.map { [.closed, .open, .book].contains($0.pose) } ?? false
        for (state, pills) in [("code", narrow ? two : three), ("asking", two)] {
            let fx = ShellFixture(), focus = FocusModel()
            let host = ScreenHost(size: place.size, safeArea: place.safe, sizing: place.sizing) {
                fx.environment(XboxPages(step: .code(.console), focus: focus, actions: fx.actions)).environment(world(state)).environment(ShellSide())
                    .environment(\.duo, place.duo).environment(\.stage, place.stage)
            }
            let frames = await host.settle(focus, atLeast: pills.count)
            #expect(Set(frames.keys) == Set(pills.map { AnyHashable($0) }), "\(state)")
            let places = try pills.map { try #require(frames[$0]) }, room = CGRect(origin: .zero, size: place.size)
            #expect(places.allSatisfy { room.contains($0) }, "\(state): \(places)")
            for (i, one) in places.enumerated() { #expect(places.dropFirst(i + 1).allSatisfy { !$0.intersects(one) }, "\(state): \(places)") }
        }
    }
    #endif

    #if DELOS_XBOX_CLOUD
    @Test func theAccountSaysOnlyWhatIsKnownAndOffered() {
        var player = XboxPlayer(gamertag: "name")
        // Only an answer of the service says that there is no Game Pass
        #expect(player.pass == .unknown)
        (player.plan, player.playtime) = ("Ultimate", XboxPlaytime(left: 680, total: 900))
        for subscribed in [true, nil] {
            player.subscribed = subscribed
            let facts = XboxAccountFacts(player, cloud: true)
            #expect(facts.plan == "Ultimate" && facts.playtime == player.playtime && !facts.withoutPlan)
        }
        #expect(XboxAccountFacts(player, cloud: false).plan == nil && XboxAccountFacts(player, cloud: false).playtime == nil)
        player.subscribed = false
        let without = XboxAccountFacts(player, cloud: true)
        #expect(without.plan == nil && without.playtime == nil && without.withoutPlan && player.pass == .none)
        #expect(!XboxAccountFacts(player, cloud: false).withoutPlan)
        #expect([XboxPlaytime(left: 5, total: 0), XboxPlaytime(left: 900, total: 600)].map(\.share) == [0, 1])
    }
    #endif

    // MARK: Focus (XboxStartFocusTest.kt)

    private typealias F = XboxStartFocus
    private func focus(_ account: XboxAccountState? = nil, consoles: [String] = ["a", "b"], cloud: Bool = false, offered: Bool = true, tv: Bool = false) -> XboxStartFocus {
        let account = account ?? signedIn
        let kept = consoles.map { XboxKept(id: $0, given: $0, type: "XboxSeriesX") }
        return XboxStartFocus(XboxStartContent(account, kept: kept, cloud: offered), halves: offered && account.signedIn == true, cloud: cloud, tv: tv)
    }
    private let a = XboxStartFocus.console("a"), b = XboxStartFocus.console("b")

    @Test func theLineIsTheConsolesThenAddConsole() {
        #expect(focus().line == [a, b, F.add])
        #expect(focus().beside(a, -1) == nil && focus().beside(a, 1) == b && focus().beside(F.add, -1) == b && focus().beside(F.add, 1) == nil)
        // The settings are not in the line, and a handheld switches the halves with L2 and R2
        #expect(focus().beside(F.settings, 1) == nil && focus().over == nil)
    }

    @Test func withoutAnAccountTheCirclesAreTheWaysToSignIn() {
        let out = XboxAccountState(signedIn: false)
        #expect(focus(out).line == [F.entry, F.entryCloud] && focus(out, offered: false).line == [F.entry])
        #expect(focus(out, tv: true).always == [F.settings])
    }

    @Test func theFocusComesBackToWhereItWas() {
        let focus = focus()
        #expect(focus.first(b, "a") == b && focus.first(F.settings, nil) == F.settings)
        #expect(focus.first("gone", b) == b && focus.first(nil, "gone") == a)
        // The account is on the other half
        #expect(focus.first(F.card, nil) == a && self.focus(cloud: true).first(a, a) == F.card)
    }

    @Test func whileTheListLoadsTheFocusWaitsOnTheSettings() {
        let loading = XboxAccountState(signedIn: true, loading: true), focus = focus(loading, consoles: [])
        #expect(focus.waiting && focus.line.isEmpty && focus.first(nil, nil) == F.settings && focus.fromSettings(nil, nil) == nil)
        #expect(!self.focus(loading, consoles: [], cloud: true).waiting)
    }

    @Test func onlyAnElementOfNeitherHalfIsGone() {
        let focus = focus()
        #expect(focus.gone(F.console("removed")) == F.console("removed"))
        // The profile's chip and the tabs share the start screen's focus: a tap on them must not send it back into the line
        #expect(["profile", "side-pc", "pc-1", "ps-pair"].allSatisfy { focus.gone($0) == nil })
        #expect([a, F.settings, F.card, nil].allSatisfy { focus.gone($0) == nil })
        #expect(self.focus(offered: false).gone(F.card) == F.card)
    }

    @Test func upGoesToTheSwitchOnATelevisionAndBackIntoTheLineFromTheSettings() {
        #expect(focus(tv: true).over == F.halfConsoles && focus(cloud: true, tv: true).over == F.halfCloud)
        #expect(focus().fromSettings(b, a) == b && focus().fromSettings(F.card, a) == a && focus(cloud: true).fromSettings(b, b) == F.card)
    }

    // MARK: The switch (XboxHalvesFitTest.kt)

    @Test func theSwitchKeepsItsAirAndGivesWayInHeightBeforeIt() {
        #expect(XboxSwitchFit.segment(140, text: 27) == 46)
        for room in 85...98 { #expect(XboxSwitchFit.segment(Double(room), text: 27) + XboxSwitchFit.track + 2 * XboxSwitchFit.air <= Double(room), "\(room)") }
        // Never lower than its text
        #expect(XboxSwitchFit.segment(60, text: 34) == 38)
    }

    // MARK: Starting a console (XboxHandOverTest.kt)

    @Test func whatKeepsAConsoleFromStarting() {
        #expect(XboxHandOver.problem(.on, signedIn) == nil && XboxHandOver.problem(.asleep, signedIn) == nil && XboxHandOver.problem(.unknown, signedIn) == nil)
        #expect(XboxHandOver.problem(.off, signedIn) == .off && XboxHandOver.problem(.unreachable, signedIn) == .unreachable)
        #expect(XboxHandOver.problem(.unknown, XboxAccountState(signedIn: true, failure: .serviceDown)) == .service)
        let out = XboxAccountState(signedIn: false, failure: .signedOut)
        #expect([XboxStatus.on, .asleep, .off, .unreachable, .unknown].allSatisfy { XboxHandOver.problem($0, out) == .signIn })
    }

    /// What the settings ask for reaches the stream: H.264 without HDR, at the chosen size.
    @Test func aStreamStartsFromTheXboxSettings() {
        let target = ConsoleStreamTarget.xbox(.console("id"), name: "Living room")
        #expect(target.side == .xbox && target.settings.codec == .h264 && !target.settings.hdr && target.name == "Living room")
    }

    // MARK: The sides, the settings and the side menu

    @Test func threeSidesGoRound() {
        guard PlatformSide.shown.count == 3 else { return }
        #expect(ShellSide(.pc).beside(-1) == .xbox && ShellSide(.xbox).beside(1) == .pc && ShellSide(.playStation).beside(1) == .xbox)
    }

    private func world(_ state: String) -> XboxWorld { XboxWorld(XboxFakes(state, walk: false), preview: true, cloud: true) }

    @Test func theSettingsLeaveOutWhatAnXboxCannotDo() throws {
        let suite = "xbox-settings-test-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixture = ShellFixture(), settings = PlayStationSettings(defaults: defaults)
        let form = StreamSettingsForm(settings: settings.streamSettings, device: .current)
        let kind = XboxSettings.kind(world("ready"), settings, defaults, fixture.actions, form)
        #expect(SettingsTab.on(.xbox) == [.stream, .display, .audio, .controls, .appearance, .devices, .account, .about])
        for id in ["list_resolution", "video_format", "checkbox_enable_hdr", "ps_unlock_bitrate", "ps_touchscreen_touchpad", "ps_internet_play"] {
            #expect(SettingScopes.of(id, .xbox) == nil, "\(id)")
        }
        let console = ConsoleSettings(.xbox, settings: settings, actions: fixture.actions, supportsHDR: false) { _ in kind }
        let rows = console.rows(console.form(device: .current), status: StatusInks())
        #expect(rows.rows(.stream).map(\.id).prefix(4) == ["xbox_resolution", "list_fps", "seekbar_bitrate_kbps", "ps_auto_bitrate"])
        #expect(!SettingsTab.on(.xbox).flatMap(rows.rows).contains { $0.id == "ps_microphone" })
        let screen = StreamDevice(pixelWidth: 1920, pixelHeight: 1080, maxFramesPerSecond: 60, decodable: [.h264])
        #expect(XboxPrefs.sizes.map { XboxSettings.sizeName($0, console.form(device: screen)) } == ["Automatic", "720p", "Native (1920 × 1080)", "1440p"])
        // The slider ends at 30 Mbit/s, locked or not, and its zones lie within it
        #expect(kind.bitrate.most(false) == 30_000 && kind.bitrate.most(true) == 30_000)
        for lines in [720, 1080, 1440] {
            #expect(kind.bitrate.sure(lines) <= kind.bitrate.reported(lines) && kind.bitrate.reported(lines) <= 30_000, "\(lines)")
        }
        // Signed in there is the player and the way out, else only the way in
        #expect(kind.own[XboxSettings.who] != nil && kind.own[XboxSettings.signOut] != nil && kind.own[XboxSettings.signIn] == nil)
        let out = XboxSettings.kind(world("setup"), settings, defaults, fixture.actions, form)
        #expect(out.own[XboxSettings.who] == nil && out.own[XboxSettings.signOut] == nil && out.own[XboxSettings.signIn] != nil)
        #if DELOS_XBOX_CLOUD
        #expect(kind.own[XboxSettings.hours]?.progress != nil && out.own[XboxSettings.plan] == nil)
        #endif
    }

    /// Signing in or out is the last row.
    @Test func theSideMenuOffersTheAccountsOwnActions() {
        let fixture = ShellFixture()
        #expect(XboxSideMenu.content(world("ready"), fixture.actions).rows.map(\.id) == ["xbox-side-refresh", "xbox-side-settings", "xbox-side-sign-out"])
        #expect(XboxSideMenu.content(world("setup"), fixture.actions).rows.map(\.id) == ["xbox-side-settings", "xbox-side-sign-in"])
    }

    @Test func theSideMenusCardHasOnlyWhatTheServiceGave() {
        func readings(_ state: String) -> (time: [String]?, score: String?) {
            let stats = XboxSideMenu.header(world(state)).stats
            return (stats.lead?.amount.map(\.number), stats.aside?.text)
        }
        let score = groupedNumber(48_250)
        #if DELOS_XBOX_CLOUD
        #expect(readings("ready") == (["11", "20"], score))
        #expect(readings("no_score") == (["11", "20"], nil))
        #endif
        #expect(readings("no_hours") == (nil, score))
        #expect(readings("no_plan") == (nil, score), "no plan, no hours")
        #expect(readings("bare") == (nil, nil))
        #expect(readings("setup") == (nil, nil), "nobody is signed in")
        #expect(XboxSideMenu.header(world("setup")).line.state == nil && XboxSideMenu.header(world("bare")).line.state == .online)
        #expect(XboxSideMenu.amounts("45 min") == [.init(number: "45", unit: "min")])
        #expect(XboxSideMenu.amounts("11時間20分") == [.init(number: "11", unit: "時間"), .init(number: "20", unit: "分")])
    }

    #if DELOS_XBOX_CLOUD
    @Test func theSideMenusWidthIsForTheReadingsThatAreThere() {
        let stage = Stage(size: CGSize(width: 1376, height: 1032))
        func need(_ state: String) -> Double { XboxSideMenu.header(world(state)).stats.need(stage) }
        #expect(need("bare") == 0)
        // The card's margins once, the gap between the readings once
        #expect(abs(need("ready") - (need("no_hours") + need("no_score") - 80 + 28)) < 0.01)
    }
    #endif

    /// The letter keeps its share of the disc where the smallest text size raises small texts, and stands in its middle.
    @Test(arguments: [0.0, 40.0]) func theScoreMarksLetterStandsInItsDisc(smallest: Double) throws {
        _ = DelosFonts.register()
        let stage = Stage(size: CGSize(width: 1920, height: 1080), minimumText: smallest)
        let colors = DelosColors.xbox(dark: true), renderer = ImageRenderer(content: XboxScoreMark(size: 26).environment(\.stage, stage).environment(\.delosColors, colors))
        renderer.scale = 8
        let image = try #require(renderer.cgImage), side = image.width
        var data = [UInt8](repeating: 0, count: side * side * 4)
        let context = try #require(CGContext(data: &data, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        // The letter is far darker than the disc
        let half = (colors.accent.red + colors.onAccent.red) / 2 * 255
        var xs: [Int] = [], ys: [Int] = []
        for y in 0..<side { for x in 0..<side where data[(y * side + x) * 4 + 3] == 255 && Double(data[(y * side + x) * 4]) < half { xs.append(x); ys.append(y) } }
        let box = (try #require(xs.min()), try #require(xs.max()), try #require(ys.min()), try #require(ys.max())), whole = Double(side)
        #expect(abs(Double(box.0 + box.1) / 2 / whole - 0.5) < 0.015 && abs(Double(box.2 + box.3) / 2 / whole - 0.5) < 0.015, "\(box) of \(side)")
        #expect(abs(Double(box.3 - box.2) / whole - 0.53) < 0.03, "\(box) of \(side)")
    }

    // MARK: The stream menu

    @Test func theMenuSpeaksOfThisConsole() {
        let variant = StreamMenuVariant.xbox
        #expect(variant.isConsole && variant.side == .xbox && PlatformSide.xbox.menuVariant == variant)
        #expect(variant.quitKey(leavingQuits: false) == "xbox_menu_sleep" && variant.tourKey(.more, leavingQuits: false) == "stream_tour_more_xbox")
        #expect(variant.gyroAimHeld == L("xbox_settings_gyro_aim_lt") && variant.extraButton.label == L("xbox_button"))
        #if DELOS_XBOX_CLOUD
        #expect(variant.quitKey(leavingQuits: true) == "xbox_menu_quit_game" && variant.tourKey(.quit, leavingQuits: true) == "xbox_tour_quit_game")
        #endif
        // The other sides keep their words
        #expect(StreamMenuVariant.playStation.quitKey(leavingQuits: false) == "ps_menu_rest" && StreamMenuVariant.pc.quitKey(leavingQuits: false) == "stream_menu_tile_quit")
        #expect(StreamMenuVariant.pc.help(.quit, leavingQuits: false) == nil && StreamMenuVariant.playStation.backKey == "stream_result_back_to_library")
    }

    @Test func everyStepOfTheStartHasItsLines() {
        var stages: [XboxConnectionStage] = [.session, .wake, .connection]
        #if DELOS_XBOX_CLOUD
        stages += [.cloudSignIn, .cloudQueue, .cloudMachine, .cloudConnection]
        #endif
        var seen: Set<StageLines.Group> = []
        for stage in stages {
            let group = StageLines.group(ConsoleStage.named(stage.rawValue))
            #expect(seen.insert(group).inserted, "\(stage) has lines of its own")
            for line in StageLines.options(group, pcName: "Living room") { #expect(!line.contains("stream_loader") && !line.contains("%"), "\(line)") }
        }
        #expect(StageLines.group(ConsoleStage.named(XboxConnectionStage.video.rawValue)) == .videoStream)
    }

    #if DELOS_XBOX_CLOUD
    @Test func theSettingsSayWhatThePlanGivesAndANeutralSentenceWithoutOne() {
        #expect(XboxSettings.planHelp(.of("Game Pass Starter Edition")) == L("xbox_settings_resolution_plan", 1080))
        #expect(XboxSettings.planHelp(.of("Game Pass Ultimate")) == L("xbox_settings_resolution_best_plan", 1440), "nothing better to point at")
        #expect(XboxSettings.planHelp(nil) == L("xbox_settings_resolution_any_plan"))
    }
    #endif

    // MARK: Texts and colours

    @Test func everyTextIsThereInEveryLanguage() {
        let english = XboxTexts.texts("en")
        #expect(english.count >= 100)
        func places(_ text: String) -> [String] { text.matches(of: /%(\d\$)?[@d]/).map { String($0.output.0) }.sorted() }
        func name(_ key: String) -> String { String(key.prefix { $0 != "#" }) }
        for language in DockLabelsTests.languages {
            let texts = XboxTexts.texts(language)
            // A language has plural forms of its own, `name#form`
            #expect(Set(texts.keys.map(name)) == Set(english.keys.map(name)), "\(language)")
            for (key, text) in texts {
                #expect(!text.isEmpty && !text.contains("Xbox"), "\(language) \(key): \(text)")
                #expect(places(text) == places(english[key] ?? english["\(name(key))#other"] ?? ""), "\(language) \(key): \(text)")
            }
        }
    }

    @Test func theSideReadsInBothThemes() {
        func ratio(_ color: RGBA, _ under: RGBA) -> Double { Legibility.contrast(Legibility.luminance(color), Legibility.luminance(under)) }
        for dark in [true, false] {
            let c = DelosColors.xbox(dark: dark)
            #expect(c.dark == dark)
            for text in [c.text, c.text2, c.text3, c.accentText, StatusColors.warnText(dark)] { #expect(ratio(text, c.bg) >= Legibility.minContrast, "\(text) on \(c.bg)") }
            #expect(ratio(c.onFill, c.fill) >= Legibility.minContrast && ratio(c.onAccent, c.accent) >= Legibility.minContrast)
        }
    }

    // MARK: The background (XboxWavePictureTest.kt, XboxWaveSceneTest.kt)

    /// The prototype's picture at one moment, as its page drew it: 32 columns of points of 1920 x 1080.
    private struct Moment {
        let seconds: Double
        let dark: Bool
        let colors: [Int]
    }

    private static let moments: [Moment] = {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/xbox-wave-prototype.txt")
        return try! String(contentsOf: url, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }.map { line in
            let parts = line.split(separator: " ")
            return Moment(seconds: Double(parts[0])!, dark: parts[1] == "dark", colors: parts.dropFirst(2).map { Int($0, radix: 16)! })
        }
    }()

    @Test func theWaveIsThePrototypesPicture() async throws {
        #expect(Self.moments.count == 6)
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let program = try #require(await XboxWaveProgram.shared.value)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: XboxWaveProgram.format, width: 1920, height: 1080, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        let texture = try #require(program.device.makeTexture(descriptor: descriptor))
        for moment in Self.moments {
            let buffer = try #require(program.queue.makeCommandBuffer())
            program.draw(XboxWave.uniforms(moment.seconds, dark: moment.dark, width: 1920, height: 1080, scale: 1), into: texture, buffer)
            await withCheckedContinuation { done in
                buffer.addCompletedHandler { _ in done.resume() }
                buffer.commit()
            }
            var bytes = [UInt8](repeating: 0, count: 1920 * 1080 * 4)
            texture.getBytes(&bytes, bytesPerRow: 1920 * 4, from: MTLRegionMake2D(0, 0, 1920, 1080), mipmapLevel: 0)
            var sum = 0, visible = 0
            for (i, expected) in moment.colors.enumerated() {
                let at = ((32 + i / 32 * 60) * 1920 + 32 + i % 32 * 60) * 4
                let apart = [16, 8, 0].enumerated().map { abs((expected >> $0.element & 0xFF) - Int(bytes[at + 2 - $0.offset])) }
                sum += apart.reduce(0, +)
                if apart.max()! > 3 { visible += 1 }
            }
            let mean = Double(sum) / 3 / Double(moment.colors.count)
            #expect(mean < 0.6 && Double(visible) <= Double(moment.colors.count) * 0.01, "\(moment.seconds) s, dark \(moment.dark): mean \(mean), \(visible) points visibly off")
        }
    }
}
#endif

#if DEBUG
import CoreGraphics
import DelosCore
import DelosData
import DelosHost
import DelosInput
#if DELOS_XBOX
import DelosXbox
#endif
import Foundation
import ImageIO
import QuartzCore
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

/// DEBUG only (compiled out of Release): the demo harness, `-DelosDemo YES`. A fake paired PC with games (one of them running),
/// generated artwork and fake SteamGridDB answers, fake game metadata and a command script that drives the real command
/// router, so every screen can be opened with real-looking content in a simulator. Nothing here touches the network, the
/// client identity or the real pairing data: the PC has no address, the stores are a separate suite, the artwork a temporary directory.
///   -DelosDemo YES                      the fake PC and its library (three of its games played, as Android's previews), a profile
///   -DelosScreen <name>                 (with -DelosDemo) start (default), home, devices, profile, pair, settings:<tab>, artwork, appsettings, osc, stats,
///                                       debuginfo (Debug info above Settings and the library),
///                                       pssettings (a PS5's settings, opened from the start screen as the console's menu does),
///                                       phonekey (Enter from phone: the SteamGridDB key by QR code),
///                                       xboxcloud (the XBOX side's cloud games, -DelosXboxLibrary <state>: ``XboxLibraryFake``),
///                                       reportcode, reportcode:log (a report's draft, a sent log for the phone, with a made-up link),
///                                       streampreview (the interface test's stream menu over its moving picture, ``StreamMenuPreview``),
///                                       stream (a stream of the demo PC that can be left, with its own arguments: ``DemoStreamSteps``),
///                                       remoteinput (the same with the PC's Remote Input: no picture, ``InputOnlyMessage``)
///                                       tunnel (one launch tunnel: ``TunnelPreview`` has its arguments)
///                                       tunnelbenchmark (measures every launch tunnel, then the start screen: ``TunnelBenchmark``)
///   -DelosStatsPreview compact|full     with the stats screen: offline warning/error figures, without a host connection
///   -DelosDemoCommands "w1 menu w1 down accept"   commands routed like a controller's: up down left right accept back menu options x toast prevtab nexttab smaller larger (L2, R2), w<seconds>;
///                                       over a stream: streammenu (opens or closes the stream menu, as a controller's Home tap; then
///                                       the directions, accept and back drive the dock, its pages and Quit game), share (a controller's Share: the screenshot);
///                                       over the library: startstream (the stream of -DelosScreen stream again, after leaving it);
///                                       over streampreview: streammenu too, and streampage (opens or closes the Statistics page);
///                                       every command waits until something can take it (the library loaded, no PC being woken);
///                                       input kinds: touch (a finger begins a touch, through the window's probe), click (the pointer's), pad (a controller's button);
///                                       rightclick (a secondary click at the middle of the focused item, through the router's pointer entry);
///                                       tap (the focused item's own tap, a click after `click`: its press and its action);
///                                       tap-left, tap-right, tap-up, tap-down (the same on the item beside the focused one that way,
///                                       which has no focus yet: a finger's first tap there);
///                                       hover-left, hover-right, hover-up, hover-down (the pointer moves onto the item beside
///                                       the focused one that way and focuses it; nothing scrolls)
///                                       hold-up, hold-down (the direction held 2 s, repeating at ``MenuInput``'s pace; on iOS the
///                                       frame times of the hold and its settling are logged under the category `OverviewMotion`)
///                                       fling-left, fling-right, fling-up, fling-down (on iOS the largest scroll view that scrolls that way
///                                       runs as after a flick of a finger, which SwiftUI hears at every frame, unlike a move of the focus)
///                                       frames-start, frames-stop (on iOS the frame times of the commands between them, logged
///                                       the same way as `frames`, and what the screen missed (``InterfaceTestMeter``) under `Frames` in the diagnostic log)
///                                       gamepass (opens the Game Pass library; also without -DelosDemo, over the signed-in account's own)
///                                       interface-test (Debug info's Interface test starts, as its row does)
///                                       bodies (logs what of Settings was drawn anew since the one before: ``BodyCount``)
///                                       duo-open, duo-book, duo-clamshell, duo-tall, duo-closed, duo-tent (iPhone Duo's window changes to that pose:
///                                       ``DemoDuo``)
///   -DelosDuoPose <pose>                iPhone Duo's layout in that pose at the top right of a larger simulator (an iPad), which cannot fold
///   -DelosDemoPCs <n>                   how many PCs are paired (default 2)
///   -DelosDemoApps <n>                  how many apps (default 16; 0 empty)
///   -DelosDemoFilm <folder>             the showcase film's world with the pictures of that folder (``DemoFilm``)
///   -DelosDemoSky YES                   every game background is a bright sky, for the signs and tags that stand on it
///   -DelosDemoCovers <folder>           covers for the demo's apps: <app id>.jpg in that folder (a simulator reads the Mac's files)
///   -DelosDemoLibraryDelay <seconds>    the PC's apps come this long after the start (the library still loads when Home shows)
///   -DelosDemoInput controller|touch|keyboard|pointer   the kind of input the hints and the back arrow start with (controller: a pad counts as connected)
///   -DelosDemoKeepArt YES               the games' pictures stay for the next start (else they are downloaded at every start, from the demo itself)
///   -DelosDemoProblem YES               the offer to report a crash of the last run (``ProblemOfferCard``) over the first screen
///   -DelosMuteMedia YES                 every trailer of the overview starts muted and the interface cues are silent: simulators stay silent
enum DemoHarness {
    static var on: Bool { UserDefaults.standard.bool(forKey: "DelosDemo") }
    static let hostID = "demo-pc"
    /// The cover of -DelosDemoCovers for [appID].
    static func cover(_ appID: Int) -> Data? {
        guard on, let folder = UserDefaults.standard.string(forKey: "DelosDemoCovers") else { return nil }
        return try? Data(contentsOf: URL(fileURLWithPath: folder).appending(path: "\(appID).jpg"))
    }
    static var appCount: Int { UserDefaults.standard.object(forKey: "DelosDemoApps") != nil ? UserDefaults.standard.integer(forKey: "DelosDemoApps") : 16 }

    static var apps: [HostApp] {
        if DemoFilm.on { return DemoFilm.apps }
        let titles = UserDefaults.standard.bool(forKey: "DelosDemoUtilities")
            ? ["Virtual Display", "Terminate", "Resume", "Disconnect Monitor", "Playnite", "Xbox Game", "Desktop", "Remote Input"]
            : ["Desktop", "Starfall Odyssey: Definitive Edition", "Hades", "Celeste", "Portal 2", "Hollow Knight: Silksong",
               "Stardew Valley", "Disco Elysium - The Final Cut", "Control", "Outer Wilds", "Tunic", "Cyberpunk 2077",
               "Doom Eternal", "Baldur's Gate 3", "Elden Ring", "Remote Input"]
        // More than there are titles: the games again, numbered, for a library as long as a player's
        return (0..<max(appCount, 0)).map { index in
            let title = titles[index % titles.count], round = index / titles.count
            return HostApp(id: index + 1, title: round == 0 ? title : "\(title) \(round + 1)",
                           uuid: round == 0 && title == "Remote Input" ? "8CB5C136-DA67-4F99-B4A1-F9CD35005CF4" : nil, isHDRSupported: index % 3 == 0)
        }
    }

    struct Secrets: SecretStorage {
        func read(account: String) throws -> Data? { Data("fake-key".utf8) }
        func write(_ data: Data, account: String) throws {}
        func delete(account: String) throws {}
    }

    /// Each start makes a folder of its own, and the one before left it: 26 GB on one simulator. Once, before this start's is made.
    @MainActor private static let leftArtworkRemoved: Void = {
        let files = FileManager.default
        for old in (try? files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
            where old.lastPathComponent.hasPrefix("delos-demo-art-") { try? files.removeItem(at: old) }
    }()

    @MainActor static func artwork() -> ArtworkStore {
        // -DelosDemoKeepArt YES: the pictures stay for the next start, so a measurement does not run beside their download
        let dir = UserDefaults.standard.bool(forKey: "DelosDemoKeepArt")
            ? URL.cachesDirectory.appending(path: "delos-demo-art", directoryHint: .isDirectory)
            : FileManager.default.temporaryDirectory.appending(path: "delos-demo-art-\(UUID().uuidString)", directoryHint: .isDirectory)
        _ = leftArtworkRemoved
        let defaults = UserDefaults(suiteName: "delos-demo-art-\(UUID().uuidString)")!
        return ArtworkStore(secrets: Secrets(), defaults: defaults, matches: dir,
                            cache: DiskCache(directory: dir.appending(path: "cache"), budget: 256 << 20, maxEntryBytes: 32 << 20),
                            transport: DemoFilm.on ? DemoFilm.transport : transport)
    }

    struct Providers: MetadataProviders {
        let available = true
        static let genres = [GameGenre(id: 5, name: "Shooter"), GameGenre(id: 31, name: "Adventure"), GameGenre(id: 12, name: "RPG"),
                             GameGenre(id: 9, name: "Puzzle")]
        func search(_ title: String) async throws -> [MetadataCandidate] {
            let n = abs(title.hashValue % 7)
            return [MetadataCandidate(id: Int64(n + 1), name: title, year: 2018 + n, steamAppIDs: [], genres: [Self.genres[n % 4]],
                                      summary: "A fake game.", platformIDs: [6], ratingCount: 100,
                                      themes: [GameGenre(id: 1 + n % 3, name: ["Fantasy", "Sci-fi", "Horror"][n % 3])])]
        }
        func game(_ id: Int64) async throws -> MetadataCandidate? { nil }
        func hdr(steamAppIDs: [Int64], name: String) async throws -> HDREvidence { HDREvidence(support: name.count % 2 == 0 ? .hdr : .sdr) }
        func completion(steamAppIDs: [Int64], name: String) async throws -> CompletionTime? {
            CompletionTime(id: 1, name: name, seconds: Int64(name.count) * 3600, url: "")
        }
        func steamTags(_ steamAppIDs: [Int64]) async throws -> [String] { [] }
        func details(_ id: Int64) async throws -> GameDetails? { DemoOverview.details(id: id) }
    }

    static func metadataStore() -> MetadataStore {
        let dir = FileManager.default.temporaryDirectory.appending(path: "delos-demo-meta-\(UUID().uuidString)", directoryHint: .isDirectory)
        return MetadataStore(providers: DemoFilm.on ? DemoFilm.Providers() : Providers(), cache: DiskCache(directory: dir, budget: 1 << 20, maxEntryBytes: 1 << 16))
    }

    /// The overview's images: generated pictures for IGDB's and Steam's image URLs, in a temporary cache.
    static func imageStore() -> IGDBImageStore {
        let dir = FileManager.default.temporaryDirectory.appending(path: "delos-demo-igdb-\(UUID().uuidString)", directoryHint: .isDirectory)
        return IGDBImageStore(cache: DiskCache(directory: dir, budget: 64 << 20, maxEntryBytes: 8 << 20),
                              http: MetadataHTTP(transport: DemoOverview.ImageTransport()))
    }

    /// The separate suite the demo's profiles and PCs live in: the app's own data is never read or written.
    /// `-DelosSettingsPage <key>`: Settings opens the subpage with that row, its advanced rows shown when it is one of them.
    static var settingsPage: String? { UserDefaults.standard.string(forKey: "DelosSettingsPage") }

    static let suite = "io.github.meitoncz.delos.demo"

    @MainActor static func seed(hosts: HostStore, profiles: ProfileStore) {
        if DemoFilm.on { return DemoFilm.seed(hosts: hosts, profiles: profiles) }
        if profiles.isFirstRun { _ = profiles.create(name: "Player", avatar: 3) }
        let running = apps.count > 3 ? apps[3].id : 0, delay = UserDefaults.standard.double(forKey: "DelosDemoLibraryDelay")
        hosts.demoInstall(id: hostID, name: "Meiton-PC", online: true, apps: delay > 0 ? nil : apps, running: running)
        if delay > 0 {
            Task {
                try? await Task.sleep(for: .seconds(delay))
                hosts.demoInstall(id: hostID, name: "Meiton-PC", online: true, apps: apps, running: running)
            }
        }
        hosts.demoInstall(id: "demo-pc-2", name: "Living room PC", online: false,
                          // Never loaded, so its library says that the PC is offline
                          apps: UserDefaults.standard.string(forKey: "DelosScreen") == "homeoffline" ? nil : [], running: 0)
        // -DelosDemoPCs 6: more paired PCs, for a start row that scrolls
        for index in 2..<max(UserDefaults.standard.integer(forKey: "DelosDemoPCs"), 2) {
            hosts.demoInstall(id: "demo-pc-\(index + 1)", name: "PC \(index + 1)", online: index % 2 == 0, apps: [], running: 0)
        }
        // Those of an earlier start stay stored
        for host in hosts.hosts where host.id.hasPrefix("demo-pc-") {
            if let number = Int(host.id.dropFirst(8)), number > max(UserDefaults.standard.integer(forKey: "DelosDemoPCs"), 2) { hosts.remove(host.id) }
        }
        profiles.setDefaultPC(hostID)
        seedPlayed(profile: profiles.current?.id)
    }

    /// The played games of Android's previews (`PreviewFixtures.PLAYED_IDS`: Hades, Cyberpunk 2077, DOOM Eternal, most recent first,
    /// an hour apart), so the tablet start card's "Last played" and Home's played order match them.
    @MainActor private static func seedPlayed(profile: String?) {
        guard let profile else { return }
        let played = PlayedGames(suiteName: suite)
        played.remove(profile: profile)
        let now = Date()
        for (i, title) in ["Hades", "Cyberpunk 2077", "Doom Eternal"].enumerated() {
            guard let app = apps.first(where: { $0.title == title }) else { continue }
            played.markStarted(profile: profile, hostID: hostID, appID: app.id, at: now.addingTimeInterval(Double(-i) * 3600))
        }
    }

    /// -DelosDemoInput: the kind of input the hints are drawn for at launch. Once only: the root view is made again whenever
    /// the app's body is (and that body, having read the kind here, is when the kind changes), and forcing it again would
    /// undo every touch or key after it.
    @MainActor static func forceInput() {
        guard !inputForced, let name = UserDefaults.standard.string(forKey: "DelosDemoInput") else { return }
        inputForced = true
        let kinds: [String: InputKind] = ["controller": .controller, "touch": .touch, "keyboard": .keyboard, "pointer": .pointer]
        if name == "remote" { ControllerGlyphs.shared.debugForceRemote() } else if let kind = kinds[name] { ControllerGlyphs.shared.debugForce(kind) }
    }

    @MainActor private static var inputForced = false

    /// Opens the screen named by -DelosFakeScreen.
    @MainActor static func navigate(_ navigator: Navigator, actions: ShellActions) {
        if UserDefaults.standard.bool(forKey: "DelosDemoProblem") {
            // Not in the root's init: it would observe what it changes here and be made again for ever (a white window)
            Task {
                ProblemOffers.shared.showDemo(Problem(id: "demo-crash", kind: .crash, atMs: Int64(Date().timeIntervalSince1970 * 1000),
                                                      subject: "Fatal error: Index out of range", detail: ""))
            }
        }
        // The start screen's cards show the covers of a library that was open before
        if DemoFilm.on { Task { for host in [hostID, "demo-pc-2"] { await actions.downloadArtwork(hostID: host, refresh: false, quiet: true) } } }
        let screen = UserDefaults.standard.string(forKey: "DelosScreen") ?? "start"
        switch screen {
        case "stats", "tidedock", "tunnel", TunnelBenchmark.screen: navigator.openStream(hostID: hostID, appID: 1)
        // A stream of the demo PC over its library (``DemoStreamSteps``)
        case "stream":
            navigator.openHome(hostID: hostID)
            navigator.openStream(hostID: hostID, appID: 4)
        // The demo PC's Remote Input, a stream without a picture
        case "remoteinput":
            navigator.openHome(hostID: hostID)
            if let app = apps.first(where: \.isInputOnly) { navigator.openStream(hostID: hostID, appID: app.id) }
        case "psdock":
            if UserDefaults.standard.bool(forKey: "DelosPlayStationDemo"), UserDefaults.standard.bool(forKey: "DelosPlayStationDock") {
                navigator.openStream(hostID: hostID, appID: 1)
            }
        case "home": navigator.openHome(hostID: hostID)
        // Home of the offline PC (its message; Android `preview_screen home --es preview_state offline`)
        case "homeoffline": navigator.openHome(hostID: "demo-pc-2")
        // Home without a paired PC
        case "homenopc": navigator.openHome(hostID: "")
        // The interface test's stream menu, without a stream (commands streammenu, streampage)
        case "streampreview":
            navigator.openHome(hostID: hostID)
            actions.interfaceTest.demoStreamMenu()
            navigator.push(.streamMenuPreview)
        case "devices": navigator.openHome(hostID: hostID); navigator.openFromNavigation(.devices, focus: actions.devicesFocus())
        // The device benchmark (with -DelosBenchmarkCannot YES: the page of a device that cannot run it)
        case "benchmark": navigator.openHome(hostID: hostID); navigator.push(.deviceBenchmark)
        case "profile": navigator.openHome(hostID: hostID); navigator.openFromNavigation(.profile, focus: "change-avatar")
        case "debuginfo":
            navigator.openHome(hostID: hostID)
            navigator.openFromNavigation(.settings, focus: SettingsScreen.firstRow(.about))
            navigator.push(.debugInfo)
        case "hapticstrial":
            navigator.openHome(hostID: hostID)
            navigator.openFromNavigation(.settings, focus: SettingsScreen.firstRow(.about))
            navigator.push(.hapticsTrial)
        case "pair": navigator.push(.pair, focus: "address")
        // Start without the welcome (with -DelosPSPreview find / account / pin: the PlayStation pairing steps over it)
        case "startscreen": navigator.reset(to: .start, focus: actions.startFocus())
        // The one-time code dialog over pairing (layout screenshots with the keyboard: -DelosDemoCommands "w2 tap")
        case "otp": navigator.push(.pair, focus: "address"); actions.pairWithCode(hostID: hostID)
        #if DELOS_XBOX_CLOUD
        // The cloud's page with the invented games of -DelosXboxLibrary <state>
        case "xboxcloud": navigator.reset(to: .start, focus: actions.startFocus()); navigator.push(.xboxCloud, focus: XboxCloudOpening.first)
        #endif
        #if DELOS_XBOX
        // -DelosScreen xbox-notice, xbox-code, xbox-consoles, xbox-problem (-DelosXboxProblem <name>), xbox-settings
        case "xbox-notice": navigator.push(.xbox(.notice(.console)), focus: XboxPages.first)
        case "xbox-code": navigator.push(.xbox(.code(.console)), focus: XboxPages.first)
        case "xbox-consoles": navigator.push(.xbox(.consoles))
        case "xbox-problem":
            let name = UserDefaults.standard.string(forKey: "DelosXboxProblem")
            navigator.push(.xbox(.problem(XboxProblemPage.allCases.first { "\($0)" == name } ?? .off, console: "Obývák", details: "session · CONSOLE_OFFLINE")), focus: ResultFocus.retry)
        case "xbox-settings": navigator.push(.xboxSettings, focus: XboxSettings.firstRow)
        // A stream without a console (``XboxStreamDemo``)
        case "xbox-stream":
            #if DELOS_XBOX_CLOUD
            if UserDefaults.standard.bool(forKey: "DelosXboxStreamCloud") {
                navigator.push(.xboxStream(target: XboxTarget(.cloud, "GAME").text, name: "Skyward Echoes"))
                break
            }
            #endif
            navigator.push(.xboxStream(target: XboxTarget.console("DEMO").text, name: "Obývák"))
        #endif
        case "pssettings": navigator.push(.playStationSettings(ps5: true), focus: ConsoleSettings.firstRow)
        case "phonekey": navigator.push(.phoneKey)
        case "reportcode", "reportcode:log":
            let link = "https://reports.example/r/AbCdEfGhIjKlMnOpQrStUv"
            let draft = screen == "reportcode"
            navigator.push(.debugInfo)
            navigator.push(.reportCode(ReportCode(
                url: draft ? IssueURL.forCode("?title=Crash%3A%20Fatal%20error&area=Other", link: link) : link, draft: draft)))
        // The SteamGridDB key dialog over Settings → Covers (layout screenshots with the keyboard: -DelosDemoCommands "w2 tap")
        case "sgdbkey":
            navigator.openHome(hostID: hostID)
            navigator.openFromNavigation(.settings, focus: SettingsScreen.firstRow(.covers))
            actions.openSteamGridDBKeyDialog()
        case "artwork":
            navigator.openHome(hostID: hostID)
            navigator.push(.artwork(hostID: hostID, appID: 2), focus: ArtworkScreen.firstFocus)
        case "appsettings":
            navigator.openHome(hostID: hostID)
            navigator.push(.appSettings(hostID: hostID, appID: 2), focus: GameSettingsScreen.firstFocus())
        case "osc":
            // The on-screen controls' preview, as Settings → Controls opens it
            navigator.openHome(hostID: hostID)
            navigator.openFromNavigation(.settings, focus: SettingsScreen.firstRow(.controls))
            navigator.push(.oscPreview)
        default:
            if screen.hasPrefix("settings"), let tab = SettingsTab.allCases.first(where: { "\($0)" == screen.split(separator: ":").last.map(String.init) }) {
                navigator.openHome(hostID: hostID)
                SettingsSession.shared.tab = tab
                navigator.openFromNavigation(.settings, focus: SettingsScreen.firstRow(tab))
            }
        }
    }

    /// The commands of -DelosFakeCommands, with the seconds to wait before each.
    @MainActor static var script: [(wait: Double, command: String)] {
        guard let text = UserDefaults.standard.string(forKey: "DelosDemoCommands") else { return [] }
        var wait = 1.0
        var out: [(Double, String)] = []
        for token in text.split(separator: " ") {
            if token.hasPrefix("w"), let seconds = Double(token.dropFirst()) { wait = seconds; continue }
            out.append((wait, String(token)))
            // The stream menu ignores what comes before it has been open a moment (``StreamController/menuGrace``)
            wait = token == "streammenu" ? StreamController.menuGrace + 0.2 : 0.4
        }
        return out
    }

    /// The input commands of the script: `touch` and `click` begin a touch of a finger or of the pointer through the
    /// recognizer the window holds (``TouchKindRecognizer``, so it also shows that the probe is installed), `pad` is a
    /// controller's button press as ``MenuInput`` notes it. True when [name] was one.
    @MainActor static func input(_ name: String) -> Bool {
        switch name {
        case "touch", "click":
            #if os(iOS)
            TouchKindRecognizer.debugBegin(indirect: name == "click")
            #endif
            return true
        case "pad":
            ControllerGlyphs.shared.padUsed()
            ControllerGlyphs.shared.note(.controller)
            return true
        default:
            return false
        }
    }

    /// `fling-<direction>`: where the content goes, as the finger does. True when [name] was one.
    @MainActor static func fling(_ name: String) async -> Bool {
        #if os(iOS)
        guard name.hasPrefix("fling-"), let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return false }
        let horizontal = name == "fling-left" || name == "fling-right", back = name == "fling-right" || name == "fling-down"
        func scrollViews(_ view: UIView) -> [UIScrollView] {
            (view.isHidden || view.alpha == 0 ? [] : (view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
        }
        func room(_ view: UIScrollView) -> Double { horizontal ? view.contentSize.width - view.bounds.width : view.contentSize.height - view.bounds.height }
        guard let view = scrollViews(window).filter({ room($0) > 1 && $0.window != nil && $0.convert($0.bounds, to: nil).intersects(window.bounds) })
            .max(by: { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }) else { return true }
        let from = horizontal ? view.contentOffset.x : view.contentOffset.y
        let to = min(max(from + (back ? -1 : 1) * 1.6 * (horizontal ? view.bounds.width : view.bounds.height), 0), room(view))
        let began = CACurrentMediaTime(), frames = DisplayFrames()
        // The pace of `UIScrollView.DecelerationRate.normal`
        guard let ticks = frames.frames(rate: AmbientSchedule.displayRefresh) else { return true }
        for await _ in ticks {
            let t = CACurrentMediaTime() - began, at = from + (to - from) * (1 - pow(0.998, t * 1000))
            if horizontal { view.contentOffset.x = at } else { view.contentOffset.y = at }
            if t > 1.6 { break }
        }
        return true
        #else
        return false
        #endif
    }

    /// `swipe-open` (a drag in from the edge to 70 % of the panel, released slowly), `swipe-peek` (to 30 %: springs back) and
    /// `swipe-close` (to the left by 70 %): a finger's drag of the side menu fed to the router's drag handling at 60 Hz, as
    /// the edge strip and the open menu give it (the simulator has no scripted touch drag). True when [name] was one.
    @MainActor static func sideDrag(_ name: String, router: ShellRouter) async -> Bool {
        let (opening, share): (Bool, Double)
        switch name {
        case "swipe-open": (opening, share) = (true, 0.7)
        case "swipe-peek": (opening, share) = (true, 0.3)
        case "swipe-close": (opening, share) = (false, -0.7)
        default: return false
        }
        let travel = router.sideWidth * share, steps = 30
        router.beginSideDrag(opening: opening)
        for step in 1...steps {
            try? await Task.sleep(for: .milliseconds(16))
            router.moveSideDrag(travel: travel * Double(step) / Double(steps))
        }
        router.endSideDrag(opening: opening, travel: travel, velocity: 0)
        return true
    }

    /// `rightclick`: a right click (or a two-finger click) at the middle of the focused item of whoever has the pointer
    /// (``ShellRouter/secondaryClick(at:)``), as the window's probe sends it. True when [name] was one.
    @MainActor static func secondaryClick(_ name: String, router: ShellRouter) async -> Bool {
        guard name == "rightclick" else { return false }
        ControllerGlyphs.shared.note(.pointer)
        if let focus = router.pointerFocus, let id = focus.focused, let frame = focus.registeredFrames[id] {
            await router.secondaryClick(at: CGPoint(x: frame.midX, y: frame.midY))
        }
        return true
    }

    /// Posted by `tap` with the tapped item's id (`userInfo["id"]`): that ``FocusItem`` runs its own tap, as a finger's or
    /// the pointer's (after `touch` or `click`) would.
    static let tapNotification = Notification.Name("DelosDemoTap")

    /// `tap`: a tap (a click after `click`) on the focused item of whoever has the commands: an open layer or the side menu,
    /// else the screen. `tap-<direction>`: on the item beside it that way, which keeps no focus until the tap. True when
    /// [name] was one.
    @MainActor static func tap(_ name: String, navigator: Navigator, router: ShellRouter) -> Bool {
        let directions: [String: FocusDirection] = ["tap-left": .left, "tap-right": .right, "tap-up": .up, "tap-down": .down]
        guard name == "tap" || directions[name] != nil else { return false }
        let focus = router.modalFocus ?? navigator.focus
        guard let focused = focus.focused else { return true }
        var target = focused
        if let direction = directions[name] {
            var frames = focus.reachableFrames
            guard let current = frames.removeValue(forKey: focused),
                  let beside = FocusGeometry.nearest(from: current, direction: direction, candidates: frames) else { return true }
            target = beside
        }
        NotificationCenter.default.post(name: tapNotification, object: nil, userInfo: ["id": target])
        return true
    }

    /// Posted by `hover-<direction>` with the direction (`userInfo["direction"]`): the focused ``FocusItem`` hands the focus
    /// to the item beside it that way as the pointer moving onto it does (``FocusModel/point(to:)``: nothing scrolls).
    static let hoverNotification = Notification.Name("DelosDemoHover")

    /// `hover-left`, `hover-right`, `hover-up`, `hover-down`: the pointer moves onto the item beside the focused one that
    /// way (the simulator has no scripted pointer). True when [name] was one.
    @MainActor static func hover(_ name: String) -> Bool {
        let directions: [String: FocusDirection] = ["hover-left": .left, "hover-right": .right, "hover-up": .up, "hover-down": .down]
        guard let direction = directions[name] else { return false }
        ControllerGlyphs.shared.note(.pointer)
        NotificationCenter.default.post(name: hoverNotification, object: nil, userInfo: ["direction": direction])
        return true
    }

    /// Waits (up to 15 s) until the router has a target for a command: a stream's input over a stream, else no PC being
    /// woken (its portal holds every command) and a focused item on the screen. A command sent before the library has
    /// loaded would be lost.
    @MainActor static func waitForTarget(navigator: Navigator, actions: ShellActions) async {
        for _ in 0..<300 {
            if navigator.commandCapture != nil { return }
            if !actions.connection.isActive, navigator.focus.focused != nil { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// `share` over a stream: a controller's Share, set by the running stream.
    @MainActor static var share: (@MainActor () -> Void)?

    /// `streammenu` over a stream: the stream menu opens (or closes) through the stream's own input path, as the Siri
    /// Remote's menu command does there, the same ``StreamController/openMenu()`` a controller's Home tap calls.
    /// `startstream` over the library: the demo stream again, as a tap on a game starts it. True when [name] was one.
    @MainActor static func streamMenu(_ name: String, navigator: Navigator, router: ShellRouter) -> Bool {
        if let preview = router.actions.interfaceTest.streamMenu, navigator.current == .streamMenuPreview {
            switch name {
            case "streammenu": preview.setOpen(!preview.open)
            case "streampage": preview.setPage(!preview.controller.menu.isOpen)
            default: return false
            }
            return true
        }
        if name == "startstream" {
            if !navigator.current.isStream { navigator.openStream(hostID: hostID, appID: 4) }
            return true
        }
        if name == "share" {
            share?()
            return true
        }
        guard name == "streammenu" else { return false }
        if navigator.current.isStream { router.route(.options, repeatCount: 0, fromRemote: true) }
        return true
    }

    /// `hold-<direction>`: the direction held for two seconds and let go, its repeats routed at ``MenuInput``'s pace (the
    /// press, a repeat after ``MenuInput/repeatAfter``, then every ``MenuInput/repeatEvery``). On iOS the frame times of the
    /// hold and the second after it (the scroll settling) are logged as `hold-<direction>` (``OverviewFrameLog``). True
    /// when [name] was one.
    @MainActor static func hold(_ name: String, router: ShellRouter) async -> Bool {
        guard name.hasPrefix("hold-"), let command = command(String(name.dropFirst(5))) else { return false }
        #if canImport(UIKit)
        OverviewFrameLog.shared.start(name)
        #endif
        let end = ContinuousClock.now + .seconds(2)
        let pace = HoldPace.shared
        _ = pace.drops(command, repeatCount: 0)
        router.route(command, repeatCount: 0)
        try? await Task.sleep(for: MenuInput.repeatAfter)
        var count = 1
        while ContinuousClock.now < end {
            if !pace.drops(command, repeatCount: count) { router.route(command, repeatCount: count) }
            count += 1
            try? await Task.sleep(for: MenuInput.repeatEvery)
        }
        pace.release()
        try? await Task.sleep(for: .seconds(1))
        #if canImport(UIKit)
        OverviewFrameLog.shared.stop()
        #endif
        return true
    }

    @MainActor private static let meter = InterfaceTestMeter()

    /// `frames-start` and `frames-stop`: the frame times of the commands between them are logged as `frames`
    /// (``OverviewFrameLog``; iOS only, elsewhere they do nothing). True when [name] was one.
    @MainActor static func frames(_ name: String) -> Bool {
        guard name == "frames-start" || name == "frames-stop" else { return false }
        #if canImport(UIKit)
        if name == "frames-start" { OverviewFrameLog.shared.start("frames") } else { OverviewFrameLog.shared.stop() }
        #endif
        if name == "frames-start" {
            meter.start()
            meter.begin()
        } else {
            let sample = meter.end(.none).sample
            meter.stop()
            DiagLog.i("Frames", "\(InterfaceTestLog.figures(sample)) busy=\(Int(sample.busyShare))% screen=\(String(format: "%.1f", sample.hitchRate))ms/s app=\(String(format: "%.1f", sample.main.hitchMs / max(sample.seconds, 0.1)))ms/s")
        }
        return true
    }

    /// `bodies`: from the first one on, what was drawn anew since the one before goes to the diagnostic log (``BodyCount``). True when
    /// [name] was it.
    @MainActor static func bodies(_ name: String) -> Bool {
        guard name == "bodies" else { return false }
        let counts = BodyCount.take()
        BodyCount.start()
        DiagLog.i("Bodies", counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))
        return true
    }

    /// `duo-<pose>`: iPhone Duo is folded or turned; from the outer display the picture is held first, as the device does. True when [name] was one.
    @MainActor static func duo(_ name: String) async -> Bool {
        guard name.hasPrefix("duo-"), let next = DemoDuo.window(String(name.dropFirst(4))) else { return false }
        if DemoDuo.window?.pose.outer == true, !next.pose.outer {
            var held = next
            held.unfolded = false
            DemoDuo.window = held
            DuoDevice.shared.report(held)
            try? await Task.sleep(for: .seconds(1))
        }
        DemoDuo.window = next
        DuoDevice.shared.report(next)
        return true
    }

    static func command(_ name: String) -> MenuCommand? {
        switch name {
        case "up": .up
        case "down": .down
        case "left": .left
        case "right": .right
        case "accept": .accept
        case "back": .back
        case "menu": .menu
        case "options", "x": .options
        case "smaller": .previousSubTab
        case "larger": .nextSubTab
        case "toast": .toastAction
        case "prevtab": .previousTab
        case "nexttab": .nextTab
        default: nil
        }
    }

    static let transport: SteamGridDB.Transport = { request in
        let url = request.url!
        let ok = { (data: Data) in (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!) }
        if url.host() == "cdn.example" {
            let seed = Int(url.lastPathComponent.split(separator: ".")[0]) ?? 1
            let kind = url.pathComponents[1]
            // The animated choices, and every image of about a third of the games (so the library plays some), are APNGs
            let animated = url.pathExtension == "apng" || (seed / 100) % 3 == 0
            return ok(animated ? apng(seed: seed, kind: kind) : png(seed: seed, kind: kind))
        }
        let path = String(url.path().dropFirst("/api/v2/".count))
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func param(_ name: String) -> String? { query.first { $0.name == name }?.value }
        if path.hasPrefix("search/autocomplete/") {
            let name = path.dropFirst("search/autocomplete/".count).removingPercentEncoding ?? ""
            return ok(Data(#"{"success":true,"data":[{"id":\#(1000 + abs(name.hashValue % 900)),"name":"\#(name)","release_date":1600000000}]}"#.utf8))
        }
        let game = Int(path.split(separator: "/").last ?? "1") ?? 1
        let kind = path.hasPrefix("heroes") ? "hero" : path.hasPrefix("logos") ? "logo" : "cover"
        let styles = kind == "logo" ? ["official", "white", "black", "custom"] : ["alternate", "blurred", "white_logo", "material", "no_logo"]
        let sizes = kind == "hero" ? ["1920x620", "3840x1240"] : ["600x900", "660x930", "342x482"]
        var list: [String] = []
        let animated = param("types") == "animated"
        for id in 1...(animated ? 6 : 24) {
            let style = styles[id % styles.count]
            if let wanted = param("styles"), wanted != style { continue }
            if param("styles") == "material" { continue }
            let size = sizes[id % sizes.count]
            if let wanted = param("dimensions"), !wanted.split(separator: ",").contains(Substring(size)) { continue }
            let gid = game * 100 + id + (animated ? 1000 : 0)
            let parts = size.split(separator: "x")
            let file = "\(gid).\(animated ? "apng" : "png")"
            list.append(#"{"id":\#(gid),"url":"https://cdn.example/\#(kind)/\#(file)","thumb":"https://cdn.example/\#(kind)/\#(file)","width":\#(parts[0]),"height":\#(parts[1]),"style":"\#(style)","score":\#(id * 3 % 40),"author":{"name":"Author \#(id % 7)"},"date":\#(1_700_000_000 + id * 86400),"mime":"image/png"}"#)
        }
        return ok(Data(#"{"success":true,"data":[\#(list.joined(separator: ","))]}"#.utf8))
    }

    static func png(seed: Int, kind: String) -> Data {
        encode([frame(seed: seed, kind: kind, phase: 0.25)], type: .png, delay: nil)
    }

    /// An animated PNG of 16 frames, 120 ms each (a 1.92 s loop, long enough for a game background's cross-faded loop): the
    /// light circle of ``png(seed:kind:)`` travels across the picture.
    static func apng(seed: Int, kind: String) -> Data {
        encode((0..<16).map { frame(seed: seed, kind: kind, phase: Double($0) / 16) }, type: .png, delay: 0.12)
    }

    private static func frame(seed: Int, kind: String, phase: Double) -> CGImage {
        let (w, h) = kind == "hero" ? (960, 310) : kind == "logo" ? (500, 250) : kind == "shot" ? (960, 540) : (400, 600)
        let space = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let hue = Double(seed * 37 % 360) / 360
        func color(_ h: Double, _ b: Double) -> CGColor {
            CGColor(red: min(1, abs(h * 6 - 3) - 1) * b, green: min(1, 2 - abs(h * 6 - 2)) * b, blue: min(1, 2 - abs(h * 6 - 4)) * b, alpha: 1)
        }
        func bright(_ light: Double) -> CGColor {
            let c = hsl(hue * 360, 40, light)
            return CGColor(red: c.red, green: c.green, blue: c.blue, alpha: 1)
        }
        // A bright sky in the picture's hue, for what stands on it
        let sky = kind == "hero" && UserDefaults.standard.bool(forKey: "DelosDemoSky")
        let gradient = CGGradient(colorsSpace: space, colors: (sky ? [bright(88), bright(72)]
            : [color(hue, 0.9), color((hue + 0.3).truncatingRemainder(dividingBy: 1), 0.5)]) as CFArray, locations: nil)!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: w, y: h), options: [])
        context.setFillColor(CGColor(gray: 1, alpha: 0.35))
        let size = min(w, h) / 2
        context.fillEllipse(in: CGRect(x: Double(w - size) * phase, y: Double(h) / 4, width: Double(size), height: Double(size)))
        return context.makeImage()!
    }

    private static func encode(_ frames: [CGImage], type: UTType, delay: Double?) -> Data {
        let out = NSMutableData()
        let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString, frames.count, nil)!
        if delay != nil {
            CGImageDestinationSetProperties(destination, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
        }
        for frame in frames {
            let properties = delay.map { [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: $0]] as CFDictionary }
            CGImageDestinationAddImage(destination, frame, properties)
        }
        CGImageDestinationFinalize(destination)
        return out as Data
    }
}
#endif

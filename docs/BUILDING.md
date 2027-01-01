# Building DELOS for Apple

## Requirements

| What | Version |
|---|---|
| macOS | 26 or newer, on Apple silicon |
| Xcode | 27.2 or newer, with the iOS and tvOS simulators and the Metal toolchain (`xcodebuild -downloadComponent MetalToolchain`) |
| Python | 3, for the repository tools |

The repository path must not contain spaces.

## First setup

```sh
git clone --recurse-submodules https://github.com/DELOS-STREAM/DELOS-apple.git
cd DELOS-apple
git config core.hooksPath tools/hooks
cp Config/Local.example.xcconfig Config/Local.xcconfig   # only for a real device: put your team id there
```

## Optional game metadata

Set `DELOS_METADATA_URL` only in the untracked `Config/Local.xcconfig`. Leave it empty to disable every metadata
request, including direct HowLongToBeat access. `Config/Shared.xcconfig` defaults it to empty, and `Config/Info.plist`
expands it as `DelosMetadataURL`; `MetadataConfiguration.bundled()` reads that key. No endpoint or provider credential
is in tracked configuration. An xcconfig treats `//` as a comment: write the URL as `https:/$()/host/path`, as shown in
`Config/Local.example.xcconfig`. HTTPS is required except for localhost, 127.0.0.1 and Android's 10.0.2.2 development
bridge. The endpoint must implement the DELOS metadata Worker's `/v1/igdb/games`, `/v1/pcgw/*` and `/v1/steam/tags`
routes. Provider credentials stay at the Worker; no new Apple Keychain item is needed.

With the address empty the app starts no metadata lookup and shows no metadata entry anywhere. With it, the library asks
for the focused game ([Game metadata](ARCHITECTURE.md#game-metadata)). Fixture tests use injected fake
transports/providers, never the configured endpoint or the owner's paired PC.

## Building and running

| Command | What it does |
|---|---|
| `open DELOS.xcodeproj` | Opens the app in Xcode; the scheme `DELOS` runs on iPhone, iPad, Apple TV and My Mac |
| `sh tools/sim.sh iphone /tmp/shot.png` | Builds, installs and starts DELOS in the iPhone 18 Pro Max simulator and saves a screenshot (`ipad`, `tv` or a simulator UDID work too) |
| `sh tools/mac.sh /tmp/shot.png` | Builds DELOS for this Mac (ad-hoc signed), starts it and saves a screenshot of its window (`sh tools/mac.sh build` only builds) |
| `sh tools/test.sh` | The package tests, the core's video packet counter test, the app build for the iOS and tvOS simulators and for the Mac, and the repository checks |
| `cd Packages/DelosKit && swift test` | Only the package tests, on the Mac |
| `sh tools/tv-focus.sh` | Where the Siri Remote takes the focus, in the Apple TV simulator (about 3 minutes) |
| `sh tools/touch.sh [ipad\|iphone\|<pose>]` | What real fingers do in the Game Pass library and on the start screen: scrolling, swipes, the pinch, taps (about 5 minutes a shape) |
| `python3 tools/effects/check_effects.py` | Every costly effect has a decided light look for Apple TV ([ARCHITECTURE.md](ARCHITECTURE.md#the-light-look)); part of `tools/test.sh` |
| `python3 tools/l10n/import_android.py ../Delos` | Regenerates the String Catalog from a DELOS for Android checkout (after editing `tools/l10n/keys.txt`) |
| `python3 tools/icon/generate_app_icon.py` | Redraws the app icon catalog (`App/Shared/Assets.xcassets`): iOS, iPadOS and macOS icons from the numbers of the Android icon's vector, the tvOS layered icons and top shelf from the approved artwork in `tools/icon/tvos/` (needs Pillow) |

## The C core in debug builds

Debug builds are the ones played on devices, so the streaming core and libopus are compiled for speed (`-O2`) and without the
core's own checks in every configuration (`Package.swift`). The checks (`LC_DEBUG`: assertions, and a test of the error correction
for which every frame waits for a parity packet and rebuilds a dropped one, which costs latency) are an explicit choice:

```sh
cd Packages/DelosKit && DELOS_CORE_CHECKS=1 swift test
```

The same variable works for `xcodebuild`; Xcode itself must be started from a shell that has it (`DELOS_CORE_CHECKS=1 xed .`).

`DELOS_XBOX` and `DELOS_XBOX_CLOUD` work the same way: they choose whether a build has XBOX play and its cloud ([XBOX.md](XBOX.md)).
SwiftPM reads it when it loads the package, so resolve the packages again after changing it. Never measure latency with it.

## The main thread's stack in simulators

A device gives the main thread 1 MB of stack, a simulator 8 MB. The Swift runtime decodes the nested type of a view's body on that stack, so a body nested
too deep works in the simulator and ends DELOS at launch on the device. Debug builds for simulators therefore get the device's size
(`Config/Debug.xcconfig`, `-stack_size`). A crash with `KERN_PROTECTION_FAILURE` in a stack guard and `swift_getTypeByMangledName` in the
backtrace is such a body: cut it with `.erased()` (`Erased.swift`). `sh tools/stack-sweep.sh` opens every
screen on half that stack; run it before a build goes to a device or to TestFlight.

A backtrace with `DelosRoot.body` in it twice is another defect: a body asked UIKit for something that needs the interface's own answer
(`UIWindow.safeAreaInsets` asks for the status bar), and SwiftUI ran every body again inside the first one. No `.erased()` helps there: a body
reads what the layout reported (`AppScene.safeArea`), never the window's insets.

## Launch arguments of debug builds

Debug builds read launch arguments for screenshots of each background, theme and palette: `-DelosBackground <kind>`
(`aurora`, `tide`, `silk`, `contour`, `nebula`, `plasma`, `lava`, `caustics`, `bokeh`, `orbit` or `still`),
`-DelosTheme <auto|light|dark>`, `-DelosPalette <name>` (`delos`, `ember`, `rose`, `orchid`, `dusk`, `iris`, `graphite` or `mint`),
`-DelosScale <percent>` (the interface scale, 80 to 120), `-DelosBarZoom <factor>` (the status and hint bars' zoom, 0.8 to 1.6, default 1.15; debug builds), `-DelosClock <format>` (`system`, `h12` or `h24`),
`-DelosBattery <percent>` (a battery for the status bar, which a simulator lacks; `c` after the number: charging, such
as `40c`) and, once a profile exists, `-DelosSettings <tab>` (`stream`, `audio`, `controls` or `appearance`), which
opens Settings on that tab, focused on its first row or on `-DelosFocus <row id>` (Android's key, such as
`ui_palette`). `-DelosScreen create` (or `profile` or `benchmark`, the device benchmark, once a profile exists) opens that screen, to look at its layout, and `-DelosStage <width>x<height>` lays the interface out in a window of that many points
(`-DelosStage 400x700`: a compact stage) centered on the screen, without the screen's own safe area. With an installed app:

```sh
xcrun simctl launch <UDID> io.github.meitoncz.delos.debug -DelosBackground nebula -DelosTheme light -DelosSettings appearance
```

`-DelosDemo YES` (debug builds only, compiled out of Release) is the demo harness: a fake paired PC "Meiton-PC" with 16 games (one
running) and a second, offline PC, generated covers, backgrounds and logos from a fake SteamGridDB, fake game metadata (genre,
theme, HDR, length), and its own profile "Player", all in a separate defaults suite and a temporary directory: no network, no
client identity, none of the app's own data. `-DelosScreen <name>` then opens `start` (default), `home`, `homeoffline`, `homenopc`, `devices`, `profile`,
`pair`, `create`, `artwork`, `appsettings`, `phonekey`, `reportcode`, `reportcode:log` or `settings:<tab>` (with `-DelosSettingsPage <key>`: the subpage with that row);
`-DelosDemoApps <n>` sets the number of games (0: an empty library; 64: as long as a player's, for the interface test);
`-DelosDemoInput controller|touch|keyboard` sets the kind of input the hints and the back arrow start with (`controller` also
counts a pad as connected, which the simulator lacks); `-DelosDemoProblem YES` shows the offer to report a crash of the last run;
`-DelosScreen streampreview` is the interface test's stream menu over its moving picture, without a stream: the command `streammenu` opens
and closes it, `streampage` its Statistics page;
`-DelosScreen stream` starts a stream of the demo PC: the real stream screen, controller, renderer, sound output and navigation with a
picture made in the app, so leaving a stream can be checked without a PC (`-DelosDemoCommands "w6 streammenu w1 left w1 accept"` quits
the app, one more `left` is Disconnect; the first menu shows its tips, which `back` ends). `-DelosDemoStreamStop <seconds|never>` and
`-DelosDemoStreamQuit <seconds|never|fail>` say how long the connection's stop and the PC's answer to Quit app take,
`-DelosDemoStreamEnds <seconds>` lets the PC end the stream itself, `-DelosDemoStreamFails <seconds>` ends it with an error, `-DelosDemoStreamSettings "checkbox_geranos=true"` sets stream settings by key, `-DelosDemoStreamStats off|compact|full` shows its statistics, `-DelosDemoStreamLuma <16...235>` sets how bright the picture is (235: white); the command `startstream` starts it again from the library;
`-DelosLook light` draws the light look of Apple TV,
`-DelosLook full` the full look on such an Apple TV (with or without the demo, [ARCHITECTURE.md](ARCHITECTURE.md#the-light-look));
`-DelosMuteMedia YES` starts every trailer of the overview muted, so a simulator stays silent (`tools/sim-walkthrough.sh` always
passes it; pass it whenever a simulator may play a video);
`-DelosDemoCommands "w3 menu w1 down accept"` routes commands through the real router like a controller would (`up down left right
accept back menu options toast toast-undo prevtab nexttab`, `wN` waits N seconds): `menu` opens the side menu, `options` a game's menu,
`toast` (Y) the filter sheet. `swipe-open`, `swipe-peek` and `swipe-close` drag the side menu as a finger would through the
router's drag handling (to 70 % of the panel's width and released, to 30 % so it springs back, 70 % to the left), since the
simulator takes no scripted touch drag. The input commands change only the kind of input: `touch` and `click` begin a touch of a finger or of
the pointer through the recognizer the window holds (`InputKindProbe`), `pad` is a controller's button press (`-DelosDemoInput
controller -DelosDemoCommands "w4 touch"` shows a touch with a pad connected). `sh tools/sim-walkthrough.sh ipad home /tmp/home.png -DelosDemoCommands "w3 menu"` builds, creates a
fresh simulator, launches the demo on that screen, saves an upright screenshot and deletes the simulator.
`-DelosDuoPose closed|tent|open|book|clamshell|tall` lays DELOS out in that window of iPhone Duo on a larger simulator (an iPad), for `simctl` folds no
device; the commands `duo-closed` … `duo-tall` change the pose on the way, so the travel between two layouts can be filmed.
`-DelosDemoSky YES` makes every game background of the demo a bright sky, to look at the signs and tags on it.
`-DelosDemoFilm <folder>` is the showcase film's world (`DemoFilm`): profile Alex, three PCs, a PS5, eight invented games with the pictures `<n>-cover.png` and
`<n>-hero.png` of that folder, 9:41, a full battery, no first-use hints and no XBOX side; the waits of `-DelosDemoCommands` keep their beat in it.
`-DelosDemoCovers <folder>` gives the demo's apps real covers (`<app id>.jpg` there, 3 is Hades), to look at small pictures magnified.
`-DelosScreen tutorial` opens the tutorial, `-DelosTutorialPage intro|input|lesson_<name>|end` on one page (`lesson_open`, `lesson_book` and
`lesson_clamshell` are iPhone Duo's) and `-DelosTutorialInput controller|touch|keyboard|remote` for one input.
`-DelosScreen pssettings` opens a PS5's settings as the console's menu does. The script's `hold-up` and `hold-down` hold a
direction for two seconds at the controller's repeat pace; on iOS the frame times of the hold are logged under the category
`OverviewMotion` (`hitches=` counts frames over 1.5 refreshes), the measure for a held D-pad's smoothness.
`-DelosScreen remoteinput` opens the demo PC's Remote Input: a stream without a picture, with its message and its short menu.
The offline stream dock is `-DelosScreen psdock -DelosPlayStationDemo YES -DelosPlayStationDock YES`.
Add `-DelosCameraDemo YES` for the PC camera layout over a generated picture; `-DelosCameraFrame 0.03`, `0.2`, or `0.65`
freezes the capture effect at that fraction of its run. These are visual fixtures, not a claimed capture or Photos save.
The real video decoder and loader still require a running stream.

Real touches (taps, holds, swipes with their speed, a pull of a scroll view) come from [AXe](https://github.com/cameroncooke/AXe)
(`brew tap cameroncooke/axe && brew install axe`), which drives a simulator's touch input: for example
`axe swipe --start-x 330 --start-y 800 --end-x 330 --end-y 600 --duration 0.25 --udid <UDID>` swipes the focused cover up, and
`axe touch -x 330 -y 800 --down --up --delay 1 --udid <UDID>` holds it. The touch checks of game info (#25) run with it on the
demo in touch mode (`-DelosDemoInput touch -DelosMuteMedia YES`) while `xcrun simctl io <UDID> recordVideo` records the frames.

The same arguments work on the Mac: `sh tools/mac.sh /tmp/shot.png 5 -DelosBackground nebula` ([below](#a-mac)).
Apple TV: `sh tools/sim.sh tv /tmp/shot.png` shows the start screen in the Apple TV 4K simulator. The simulator has no remote
input from `simctl`; an XCUITest bundle that calls `XCUIRemote.shared.press(.select)` and the like (and
`XCUIScreen.main.screenshot()`) drives the real focus engine, Menu and Play/Pause against the installed debug app. `sh
tools/tv-focus.sh` runs the one in `tools/ui/tv-focus`: where the Siri Remote takes the focus on Home, in the artwork grid and in
a dialog. `-DelosDemoLibraryDelay <seconds>` lets the demo PC's games come that long after the start.

## Project layout

The app target is thin: `App/` holds the entry point and is a folder-synchronized group, so a new file there needs no
change of `DELOS.xcodeproj`. Everything else lives in the Swift package `Packages/DelosKit`; see
[ARCHITECTURE.md](ARCHITECTURE.md). Build settings are in `Config/*.xcconfig`, not in the project file. The second target,
`DELOSTopShelf` (`TopShelf/`, also folder-synchronized), is the Apple TV Top Shelf extension; the app embeds it only when it
is built for tvOS (`Config/TopShelf.xcconfig`, [ARCHITECTURE.md](ARCHITECTURE.md#top-shelf)). The third,
`DELOSKishiDriver` (`Driver/`), is the Razer Kishi haptics driver, a DriverKit extension the app embeds only when it is
built for iPhone and iPad (`Config/KishiDriver.xcconfig`, [ARCHITECTURE.md](ARCHITECTURE.md#kishi-haptics-driver)).

## A real device

A free Apple ID is enough for Apple TV and the Mac: sign in to Xcode (Settings → Accounts), turn on Developer Mode on the
device, put the team id into `Config/Local.xcconfig` and run the `DELOS` scheme on the device. An app signed this way stops
starting after seven days and has to be installed again. An iPhone or iPad build embeds the Kishi driver, whose DriverKit
entitlements need a team in the Apple Developer Program; Xcode then makes the driver's profile itself (automatic signing).

## A Mac

The scheme `DELOS` also runs on My Mac (macOS 15 or later): choose the destination in Xcode, or run
`sh tools/mac.sh [/tmp/shot.png]`. The script builds into `/tmp/delos-dd-mac` without a team (an ad-hoc signature, no
Developer ID), turns the hardened runtime on, quits the copy it started before, starts the new one and saves a
screenshot of its window; `DELOS_PROFILE=<name>` first puts a profile into the app's container, because Settings and
the start screen need one:

```sh
DELOS_PROFILE=Player sh tools/mac.sh /tmp/mac.png 5 -DelosSettings stream -AppleLanguages "(en)"
```

The screenshot needs the Screen Recording permission of the terminal. The app is sandboxed: its preferences and caches
are in `~/Library/Containers/io.github.meitoncz.delos.debug`. An ad-hoc build gets a new signature identity at every
build, so the first read of the client identity after a rebuild can make macOS ask for the login password to let the
build use the keychain item (Always Allow); running from Xcode with the team of `Config/Local.xcconfig` keeps one
identity. The entitlements are in `Config/DELOS-macOS.entitlements` (sandbox, network client and server for the stream
and Bonjour); the ad-hoc copy adds `Config/DELOS-macOS-adhoc.entitlements`' library-validation exception, since an
ad-hoc signature has no team and the hardened runtime would not load the app's own `OpenSSL.framework`.

## Privacy manifest

`App/Shared/PrivacyInfo.xcprivacy` is the app's privacy manifest, which App Store Connect asks for: no tracking, the one kind of data DELOS
collects (the cleaned log of a problem report the user sends) and the reasons for the system functions Apple lists (preferences, time since
the start of the device, dates of files). A new function of that list or a new kind of collected data needs its entry here, in
[SECURITY.md](../SECURITY.md) and in App Store Connect's App Privacy answers.

## Releases: TestFlight and the Mac disk image

Only the owner's Mac releases; since 2026-12-27 the lead agent runs the Mac release there itself. One command each:

| What | Command | Result |
|---|---|---|
| iPhone, iPad and Apple TV to TestFlight | `sh tools/release-testflight.sh` | both builds uploaded to App Store Connect, then, once processed, added to the external group "DELOS testers" (`tools/testflight-distribute.py`; the first build of a version is submitted for Beta App Review); a background process then tells the DELOS bot when the build is public ("Telling the bot"); the ipas stay in `~/Releases/DELOS-apple-<build>/` |
| Mac disk image | `sh tools/release-mac.sh <version> [notes.md]` | `~/Releases/DELOS-<version>/DELOS-<version>-mac.dmg`, Developer ID signed, notarized, stapled, Gatekeeper accepted, and `appcast.xml` (Sparkle's feed: the image signed with the update key, the notes from `notes.md` embedded); upload both to the release `v<version>`, so installed copies update themselves |

**Telling the bot.** The DELOS bot announces a version on Discord once, when Android, Linux and TestFlight are all public. A
build in the external group is not: Beta App Review can take a day. So `release-testflight.sh` ends with
`python3 tools/testflight-distribute.py <build> --watch-public`: a background process that survives the terminal, asks App Store
Connect every five minutes and, once the build is in testing in "DELOS testers" on iOS **and** tvOS, runs
`DELOS_ANNOUNCE_COMMAND` with `<version> --testflight <build>` added, until that succeeds. Then it ends. The version is the build's
own `MARKETING_VERSION`. Only one watch runs; a newer build replaces it. It does not survive a restart of the Mac: start it again
(a launchd agent would, but macOS keeps agents off the local network until the user allows it, Apple TN3179). The App Store
Connect key never leaves the Mac. The command is a line in `~/.appstoreconnect/delos.env` (its value is in the bot's own README);
without it `release-testflight.sh` stops before it builds.

| You want to | Command |
|---|---|
| See whether a build is public (tells nobody) | `python3 tools/testflight-distribute.py <build> --check-public` |
| Follow the watch | `tail ~/Library/Logs/DELOS/testflight-public.log` |
| Start it again after a restart, or for a build uploaded by hand | `python3 tools/testflight-distribute.py <build> --watch-public` |
| Wait in the terminal instead | `python3 tools/testflight-distribute.py <build> --wait-public` |
| Stop it | `kill $(cat ~/Library/Logs/DELOS/testflight-public.pid)` |

A rejected review does not end the watch (the build can be sent again); the log names the state, and Apple writes an e-mail.

**Mac update key** (once, on the owner's Mac): DELOS for Mac updates itself with Sparkle, which installs only updates signed
with an EdDSA key. `sh tools/release-mac.sh keys` downloads Sparkle's tools, makes the key, keeps its private half in the login
keychain (account `DELOS`) and prints the public half; put that into `DELOS_SPARKLE_PUBLIC_KEY` in `Config/Shared.xcconfig` and
commit it (it is not a secret). Back the private key up (`generate_keys --account DELOS -x <file>` from
`~/Library/Caches/DELOS/Sparkle-2.11.0/bin`, kept somewhere safe and never in a repository): without it no installed copy
can be updated again. Until the public key is set, builds never check for updates and `release-mac.sh` refuses to run.

**Internal TestFlight from CI** (owner, 2026-12-18): a push to the `release/testflight` branch runs `.github/workflows/testflight-internal.yml`
on a GitHub macOS runner: `tools/ci-testflight-internal.sh` builds iOS and tvOS, signs with the Apple Distribution certificate,
re-signs (`resign-ipa.sh`) and uploads with the API key, build number `<base>.<1000 + run number>`. The builds go to the internal
testers only (the internal group's automatic distribution); external testers and releases stay with `release-testflight.sh`.
Secrets of the `testflight` environment (only the `release/testflight` branch may use them): `DIST_P12_BASE64`, `DIST_P12_PASSWORD`,
`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`, `DELOS_METADATA_URL`. A team member without a Mac starts a build with a merge
commit whose message has no `[skip ci]` (GitHub skips a push whose head commit has it, and every ordinary commit carries it):
`git switch release/testflight && git merge --no-ff <branch> -m "build: internal TestFlight of <branch>" && git push`. Step by
step for team members: [INTERNAL_TESTFLIGHT.md](INTERNAL_TESTFLIGHT.md).

**Build number.** Every upload of one version needs a new `CURRENT_PROJECT_VERSION` in `Config/Version.xcconfig`: the release's
`MAJOR*10000 + MINOR*100 + PATCH` (10700), then 10700.1, 10700.2 for later builds of the same version.

**One-time setup on the owner's Mac** (done 2026-12-16; certificates valid to 2028):
- *Apple Distribution* and *Developer ID Application* certificates in the login keychain. Xcode cannot create them for this team
  (it shows the Account Holder as Admin and refuses), so they come from the web: a CSR made with openssl
  (`~/Releases/developer-id/`, private key kept there), the certificate made at developer.apple.com → Certificates, then
  imported into the keychain together with the key.
- An App Store Connect API key (Users and Access → Integrations → Team Keys, App Manager): its `.p8` in
  `~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8` and `~/.appstoreconnect/delos.env` with `ASC_KEY_ID` and `ASC_ISSUER_ID`.
- notarytool credentials in the keychain under the profile `DELOS-notary` (`xcrun notarytool store-credentials`).
- dmgbuild (`pip install dmgbuild`, or `DMGBUILD=` pointing at it).

**What went wrong, and why the scripts work around it:**
- *Upload from Xcode or `-exportArchive` with `destination upload` fails* ("Unexpected nil property at path:
  'Actor/relationships/providerId'"), a fault of the Xcode account for this team. The scripts upload with the API key
  (`xcrun altool --upload-package`), which does not use the Xcode account. Transporter works too, but by hand.
- *App Store Connect rejects the signature (90035):* codesign writes the Š of "MICHAL ŠALATI" decomposed into the default designated
  requirement while the certificate holds it composed, so the signature does not satisfy its own requirement.
  `tools/resign-ipa.sh` signs every framework, extension and the app again with a requirement on the team id (OU).
- *Rejected with 90179* (the provisioning profile names another certificate): the export must use the local Apple
  Distribution certificate (`signingCertificate` in the export options), not Xcode's cloud signing, so the profile and the
  re-signature use the same certificate.
- *tvOS archive asks for a development profile* (no registered Apple TV): the tvOS archive is unsigned
  (`CODE_SIGNING_ALLOWED=NO`); the export signs it for distribution.
- *Release archive copied the missing `.debug` Kishi driver:* the driver is embedded by a script phase (`Embed Kishi driver`),
  not a copy phase. *TestFlight refuses the driver's DriverKit entitlements* until Apple approves them (request 62JGPA4H8M,
  DELOS-apple#89): archives pass `DELOS_EMBED_KISHI_DRIVER=NO` until then.
- *Hiding the app's `.app` extension in the DMG* adds a FinderInfo attribute that the strict signature check rejects: the app
  goes into the DMG unchanged. Finder windows can always be resized: the DMG background runs on to 1440 x 900 pt.

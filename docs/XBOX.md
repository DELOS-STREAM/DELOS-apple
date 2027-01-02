# XBOX console and cloud play

DELOS streams an XBOX console of the player's own Microsoft account, and XBOX Cloud Gaming, with a transport core and a package of their
own. Releases have both from 1.8.0. DELOS is not affiliated with Microsoft; "XBOX" is a trademark of the Microsoft
group of companies.

## The switches

| Variable | `1` | `0` | Not set |
|---|---|---|---|
| `DELOS_XBOX` | The part is built in every configuration | Not even its targets are in the package | In Debug builds only |
| `DELOS_XBOX_CLOUD` | With `DELOS_XBOX`: the cloud too | The console alone: no cloud code, text or address | In Debug builds only |

Every release has both: the App Store build (`tools/release-testflight.sh`) and the disk image for the Mac (`tools/release-mac.sh`).
`DELOS_XBOX_CLOUD=0 sh tools/release-testflight.sh` leaves the cloud out, should App Review refuse it (guideline 5.2.2 may ask for Microsoft's permission).

They are read from the environment when SwiftPM loads `Packages/DelosKit/Package.swift` (`DELOS_XBOX=1 xcodebuild …`; Xcode itself must
be started from a shell that has them), and reach the code as `#if DELOS_XBOX` and `#if DELOS_XBOX_CLOUD`.

In a Release build without the variable the C targets are still compiled, since SwiftPM cannot leave out a target by configuration.
Nothing calls them, and the package has the linker drop them (`-dead_strip`); what stays is a handful of libdatachannel's constants and their
initializers, no address, and of DELOS the module's name alone. A build without XBOX play therefore sets `DELOS_XBOX=0`, and
`tools/xbox/check_absent.py` reads every file of the product: a release that holds the module, one of the
libraries, an address of the service or a text key that starts with `xbox_` fails. `--present` checks the other way round that a Debug build
has all of them, so the list cannot go out of date unnoticed.

## Layers

Names, numbers and tests are those of DELOS for Android (`com.limelight.xbox`); a file has the name it has there.

| Target | Types | Role |
|---|---|---|
| `CJuice`, `CSrtp`, `CUsrsctp`, `CDataChannel` | | ICE, SRTP, SCTP and the peer connection over them, from the submodule `ThirdParty/libdatachannel`, with the app's OpenSSL for DTLS |
| `CDelosXbox` | `xs_transport.h` | DELOS's C core: RTP to whole H.264 pictures, repeated packets, keyframe requests, the bitrate asked for, the input channel. Byte for byte the files of DELOS for Android |
| `DelosXbox` | `XboxHttp`, `XboxClock`, `XboxStop`, `XboxJob`, `XboxJson`, `XboxLog` | Calls, time, stopping, JSON and the log that hides what is personal |
| | `XboxSignIn`, `XboxTokens`, `XboxTokenStore`, `XboxRecords`, `XboxAccount`, `XboxProfile` | Sign-in with a code, the token chain, the kept account |
| | `XboxApi`, `XboxConsoles`, `XboxCommands`, `XboxRegions` | The account's consoles, sleep, opening a game and what is installed, the cloud's regions and the one that plays |
| | `XboxSession`, `XboxLeftSessions` | One session from its start to its end; those the service was not yet told to end |
| | `XboxRun`, `XboxSdp`, `XboxCandidates`, `XboxChannels`, `NativeXboxTransport` | The connected stream: offer and answer, the way to the console, the channels |
| | `XboxConnection`, `XboxInput`, `XboxVideo`, `XboxSound`, `XboxRumblePlayer` | The stream with the app's decoder, sound, controllers and motors |
| | `XboxPrefs`, `XboxStreamSettings`, `XboxQuality` | What the player chose and what is asked for |
| | `XboxSource`, `XboxService` | What the interface sees of the account (`LiveXbox`), and the parts a stream shares with it |
| | `Cloud/` | The cloud: `XboxCloud` and `XboxCatalog` ask, `XboxLibraryStore` keeps, `XboxLiveLibrary` (`XboxLibrary` for the interface) brings both together; `XboxPlayTime`, `XboxHours`, `XboxGameFacts`, `XboxPlayed`; `XboxConsoleGames`: what is on the player's consoles; `XboxServers`: the cloud's servers, the way to them and the player's choice |
| | `Fakes/` | Debug builds only: invented accounts and games for previews, no network |

`DelosUI` depends on `DelosXbox`; nothing below it does.

## The interface

`Sources/DelosUI/Xbox` holds the screens, ported from `com.limelight.shell.xbox`. The start screen has a third side then (`PlatformSide`): three
sides go round with L1 and R1 and with a swipe, two end at each other as before. Without the switch there are two and nothing here is built.

| Types | Role |
|---|---|
| `XboxWorld` | What the side shows: the account (`XboxSource`), the half on show, the demo in place of the service |
| `XboxStartSide`, `XboxStartFocus`, `XboxAccountCircle`, `XboxLines` | The consoles and the account, the switch between the halves (L2, R2; it takes the focus on Apple TV only), where the focus goes, what a line says |
| `XboxPages` | Signing in by code and QR, the account's consoles, the page of a problem (`XboxProblemPage`) |
| `XboxSettings`, `XboxSideMenu` | XBOX's own rows of the settings screen (`ConsoleSettingsKind`); the side menu's header (the player, his plan, the cloud's time left and the Gamerscore, only what the service gave) and own rows: refresh, XBOX settings, sign in or out |
| `XboxServerRow`, `LiveList`, `ReadingView` | The row Server, a list whose entries change while it is open, a value that is still measured |
| `XboxHandOver`, `XboxLauncher` | Everything that starts a console or opens the library goes through here |
| `XboxLiveStream`, `ConsoleStreamTarget` | A stream as `StreamSteps` for `StreamScreen`, with the menu's Sleep mode or Quit game (`StreamMenuVariant.xbox`) |
| `XboxWave`, `XboxBackground` | The wave behind the side at 30 pictures a second in a layer of its own; one still picture with reduced motion and in the light look |
| `Cloud/XboxCloudScreen`, `XboxCloudModel`, `XboxCloudState` | The cloud's page: the player, the games played last, the tabs and the covers; what the commands and the focus do; the filter, the list and the focus while the app runs |
| `Cloud/XboxCloudLayout`, `XboxCloudCatalog` | Where everything stands on a stage, from its content area; the lists, the filter, the search and what a check changed |
| `Cloud/XboxCloudHead`, `XboxCloudCovers`, `XboxCloudPictures` | The page's parts and the decoded pictures. Another number of covers a row zooms the grid as one sheet (`SheetTurn`) |
| `Cloud/XboxCloudBackdrop`, `XboxCloudTint` | The background of the library and of a game's page: the start tab's wave, and the focused game's picture faintly over it |
| `Cloud/XboxCloudOpening`, `XboxCloudSheets`, `XboxCloudInfo` | The first opening with its real counts, the filter and the start card, a game's own page (Game info's parts) |
| `Cloud/XboxCloudWays` | From the cloud or on a console: the rows of the start card and the buttons of a game's page (`CloudWay`) |
| `Cloud/XboxStreamHours` | The plan's hours over the game's name in the stream menu |
| `XboxTexts`, `XboxGlyphs`, `XboxWave.program` | Texts, icons and the shader as Swift source: SwiftPM cannot leave a resource out by configuration, so a resource would be in every product |

`XboxTexts.swift` is written by `python3 tools/l10n/import_xbox.py <DELOS-android>` from its ten languages and `XboxGlyphs.swift` by
`python3 tools/fonts/xbox_glyphs.py <DELOS-android>`; `--check` compares them. `L()` looks for a text there first.

A console's options are Rename, Refresh and Remove (with Undo). Rename is the PlayStation side's dialog (`ShellActions.renameConsole`): the name stays
in DELOS on this device, for this account and console (`XboxKept.own`), and shows wherever the console is named. Microsoft's name goes on being followed
underneath and comes back with an empty name. Undo brings the name back too; signing out, or another account, forgets it.

A console is asked to sleep before its stream ends: one that refuses keeps it. A game of the cloud has no Disconnect, since leaving quits it. A
start that fails, or a stream that ends by itself, opens the page that explains it where there is one, else the stream's general result. The button
of that page starts the same console or game again; a game that runs elsewhere leads to its start card, which says what ends there first.

A controller and a keyboard move only between the games played last and the covers: Up from the first row goes to the nearest card, Down back to the
cover left last. L1 and R1 turn the tabs, and Y opens the filter, whose title line has the search. On Apple TV the tabs and the tools take the focus.

The cloud's page shows what is on the device at once and checks the service behind it. A check changes no list under the player's hand: the hint
bar says what came or goes, and it settles when the page is at its top and no game's page is open over it. The covers move in one scroll view with the head, so on Apple TV, whose
focus engine looks inside the scroll view of the focus first, the tabs are in it too. An active fold of iPhone Duo has the covers on one half, the
player and the games played last on the other. Their pictures in sight are asked for first.

The filter counts what each of its answers would leave in one pass over the catalogue, once for a filter (`XboxCloudState.answers`), and makes its
chips a few a frame (`CloudFilterQuestions`). Counted for each chip anew and made in one frame, they held an iPhone 14 Pro Max for up to 117 ms as the
filter opened; now no frame takes longer than 50 ms.

The covers in sight and two rows on each side are made, one cover a frame (`CloudBuild`); a whole row in one frame held an iPhone 14 Pro Max for up
to 83 ms. While the page moves its edges only fade; the covers blur there again once it has stood for 200 ms (`XboxCloudScroll.moving`,
`EdgeFadeMask.blur`). Measured on that iPhone with a real library of 69 games, the time frames were late in a scroll: 82 to 96 ms a second before,
36 to 44 after, 28 in the PC's library. To measure again: launch with `-DelosDemoCommands "w3 gamepass w5 touch frames-start w1 fling-up w2
fling-down w2 frames-stop w1"` and read `Frames` in the diagnostic log.

A start asks the service first what runs and how long the wait is. A session that runs, also one of the same game, is only ended after the card said
so and the player pressed again.

Where the account has consoles, the start card has a row and a game's page a button for each way to play: the cloud first, then every console.
What does not go stays in its place, says why and takes no focus. The focus begins on what was used last for the game (`CloudWayMemory` keeps a
hash of the console, not its id), else on the first way that goes. The form is chosen for every answer a console can give, so nothing moves
when it comes. A console is only said to lack a game when it answered so: without an answer the way says "Play from the console". The console opens the
game once the connection stands (`XboxTarget.open`), behind the loader; a start that failed before has sent nothing, and Try again after
that only connects. On iPhone Duo's narrow parts the rows stand under the cover and the name, in the tent beside them, where more of them show. The
buttons of a game's page stand under its cover where the column beside it is too narrow for them or the stage too low.

The plan's hours are DELOS's own count while a game runs (`XboxHours`): what Microsoft said last, less what was played since. Opening the stream menu
asks Microsoft, at most every three minutes. After a game the count stays until Microsoft has counted it as well: the library and the start
screen ask 30 s after the end and once more after 90 s, while they are on the screen (`awaitCount`). An answer that names the same moment of
counting as before does not know the game yet and never sets the time back; after half an hour the service's word stands.

The cloud is asked for 720 lines as "720" and then as "720HQ", because some regions ignore the second (`XboxQuality.requests`); a picture that stays
larger for six seconds is asked for as "720" once more, on a console too.

The row Server of the settings (tab Stream) has Automatic, which is the server Microsoft gives, or one of those the login lists. The way to them is
measured while the settings are open, once the page has come in: the server in use first, then the likely nearest, eight at once, five seconds at
most for each. The number is the shortest of three connections to Azure in the same region, there and back; nothing is sent over them. The page
does the measuring, so closing the list cuts nothing off; leaving the settings or the start of a stream does, and the numbers go with the settings.
The list is sorted once, when all numbers are in, and the focused entry stays where it is on the screen. Numbers older than a minute are measured
again in their places when the list opens. The choice is kept for each account and stands in the list without a network too. A server that is not
offered any more, or that refused a start, does not play: Automatic does, and the row's help says why. A refusal counts, for 30 minutes, only once
Automatic started the same game (`XboxSession.start`); the stream then says it. A game that runs elsewhere is looked for on the chosen server and
on Microsoft's own. Where the chosen one refuses, the start card asks Microsoft's own what runs and how long the wait is, since the start goes there.

A session belongs to the account that started it: its last grant is kept in memory and ends it, also after that account signed out. A console's start
that the player leaves goes on without him, and the session it makes is ended.

What Debug builds take (with `-DelosDemo YES`; [BUILDING.md](BUILDING.md) has the arguments of every screen):

| Argument | What it shows |
|---|---|
| `-DelosXboxPreview <state>` | The side with the invented account of `XboxFakes.states` |
| `-DelosXboxHalf cloud`, `-DelosXboxCloud NO`, `-DelosXboxWalk YES` | The cloud's half; a build without the cloud; a sign-in that goes on by itself |
| `-DelosXbox NO` | The two sides of a build without this part |
| `-DelosScreen xbox-notice`, `xbox-code`, `xbox-consoles`, `xbox-settings`, `xbox-problem` | One page (`-DelosXboxProblem <case>`) |
| `-DelosXboxServers <state>` | The servers of the settings: `later` (measured one after another), `gone`, `refused`, `chosen` |
| `-DelosScreen xboxcloud` | The cloud's page, `-DelosXboxLibrary <state>` its library (`XboxLibraryFake`: `ready`, `opening`, `failed`, `offline`, `no_plan`, `hours_none`, `wait_long`, `other_game`, `same_game`, …), `-DelosXboxInstalled <answer>` what the consoles have (`yes`, `no`, `unknown`, `late`, `mixed`) |
| `-DelosScreen xbox-stream` | A stream without a console (`XboxStreamDemo`: `-DelosXboxStream`, `-DelosXboxStreamCloud`, `-DelosXboxStreamRests`; a cloud game shows the hours of `-DelosXboxLibrary` in its menu) |

## Threads

The code blocks, as its original does, on threads of its own: `xbox-stream` runs a stream from the sign-in to the end of the session.
`XboxStop` ends the waits and calls of such a thread; what has to be done on every way out (ending the session, freeing the decoder) runs in
`XboxStop.uncancelled`. `blocking` runs a call for a Swift task, whose cancellation stops it. The core's events and pictures come from its own
threads under its lock: they are handed on to a queue and never wait for a thread that may be calling the core.

## Time

The core's times are C++'s `steady_clock`, which is `CLOCK_MONOTONIC_RAW` here and runs on while the device sleeps; the renderers use the
uptime clock, which does not. `XboxVideoOutput` converts by the picture's age.

## A picture that stands still

`XboxStandstill` looks once a second at a stream whose pictures arrive while none comes out of the decoder. Ten seconds in which the
decoder got pictures are the decoder's failure; 15 in which the core held them back for a whole keyframe are the connection's. A game that
shows one picture for long sends nothing and is neither.

## The core and its tests

`Sources/CDelosXbox/core` is changed in DELOS for Android and copied: `python3 tools/xbox/check_core.py --android <clone> --update <commit>`
writes the files and their checksums, `python3 tools/xbox/check_core.py` compares them. `sh tools/xbox/test-transport.sh` runs the core's tests
on the Mac with the address and undefined-behaviour sanitizers, a whole stream over loopback among them.

## Limits

- No real console and no cloud session has been streamed to an Apple device yet.
- The app carries the licence texts of the libraries and the addresses of their sources (`DelosKit_DelosXbox.bundle/Licenses`), as it carries
  those of its fonts, but has no screen that shows either.
- The cloud's page was tried with invented libraries only, not with a real account.
- An asleep iPhone, iPad or Apple TV ends the stream; there is no kept session in the background as with a PlayStation.
- Video is H.264 without HDR, sound is stereo: the service offers nothing else to this kind of client.

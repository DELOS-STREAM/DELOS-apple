# XBOX console and cloud play

DELOS streams an XBOX console of the player's own Microsoft account, and XBOX Cloud Gaming, with a transport core and a package of their
own. This part is being developed; no release contains it. DELOS is not affiliated with Microsoft; "XBOX" is a trademark of the Microsoft
group of companies.

## The switches

| Variable | `1` | `0` | Not set |
|---|---|---|---|
| `DELOS_XBOX` | The part is built in every configuration | Not even its targets are in the package | In Debug builds only |
| `DELOS_XBOX_CLOUD` | With `DELOS_XBOX`: the cloud too | The console alone: no cloud code, text or address | In Debug builds only |

They are read from the environment when SwiftPM loads `Packages/DelosKit/Package.swift` (`DELOS_XBOX=1 xcodebuild …`; Xcode itself must
be started from a shell that has them), and reach the code as `#if DELOS_XBOX` and `#if DELOS_XBOX_CLOUD`.

In a Release build without the variable the C targets are still compiled, since SwiftPM cannot leave out a target by configuration.
Nothing calls them, and the package has the linker drop them (`-dead_strip`); what stays is a handful of libdatachannel's constants and their
initializers, no address and nothing of DELOS. A build for anybody else therefore sets `DELOS_XBOX=0`, as the release scripts and the
release job of the CI do, and `tools/xbox/check_absent.py` reads every file of the product: a release that holds the module, one of the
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
| | `XboxApi`, `XboxConsoles`, `XboxCommands`, `XboxRegions` | The account's consoles, sleep, the cloud's regions |
| | `XboxSession`, `XboxLeftSessions` | One session from its start to its end; those the service was not yet told to end |
| | `XboxRun`, `XboxSdp`, `XboxCandidates`, `XboxChannels`, `NativeXboxTransport` | The connected stream: offer and answer, the way to the console, the channels |
| | `XboxConnection`, `XboxInput`, `XboxVideo`, `XboxSound`, `XboxRumblePlayer` | The stream with the app's decoder, sound, controllers and motors |
| | `XboxPrefs`, `XboxStreamSettings`, `XboxQuality` | What the player chose and what is asked for |
| | `XboxSource`, `XboxService` | What the interface sees of the account (`LiveXbox`), and the parts a stream shares with it |
| | `Cloud/` | The cloud: `XboxCloud` and `XboxCatalog` ask, `XboxLibraryStore` keeps, `XboxLiveLibrary` (`XboxLibrary` for the interface) brings both together; `XboxPlayTime`, `XboxGameFacts`, `XboxPlayed` |
| | `Fakes/` | Debug builds only: invented accounts and games for previews, no network |

`DelosUI` depends on `DelosXbox`; nothing below it does.

## Threads

The code blocks, as its original does, on threads of its own: `xbox-stream` runs a stream from the sign-in to the end of the session.
`XboxStop` ends the waits and calls of such a thread; what has to be done on every way out (ending the session, freeing the decoder) runs in
`XboxStop.uncancelled`. `blocking` runs a call for a Swift task, whose cancellation stops it. The core's events and pictures come from its own
threads under its lock: they are handed on to a queue and never wait for a thread that may be calling the core.

## Time

The core's times are C++'s `steady_clock`, which is `CLOCK_MONOTONIC_RAW` here and runs on while the device sleeps; the renderers use the
uptime clock, which does not. `XboxVideoOutput` converts by the picture's age.

## The core and its tests

`Sources/CDelosXbox/core` is changed in DELOS for Android and copied: `python3 tools/xbox/check_core.py --android <clone> --update <commit>`
writes the files and their checksums, `python3 tools/xbox/check_core.py` compares them. `sh tools/xbox/test-transport.sh` runs the core's tests
on the Mac with the address and undefined-behaviour sanitizers, a whole stream over loopback among them.

## Limits

- No real console and no cloud session has been streamed to an Apple device yet.
- The licence texts of the libraries ([THIRD_PARTY.md](THIRD_PARTY.md)) are not shown in the app. A build that ships this part has to show
  them: libdatachannel and libjuice are under MPL-2.0, the others under BSD and MIT licences.
- An asleep iPhone, iPad or Apple TV ends the stream; there is no kept session in the background as with a PlayStation.
- Video is H.264 without HDR, sound is stereo: the service offers nothing else to this kind of client.

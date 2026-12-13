# DELOS for Apple

DELOS is a controller-first game streaming client for [Vibepollo](https://github.com/Nonary/Vibepollo),
[Apollo](https://github.com/ClassicOldSong/Apollo) and [Sunshine](https://github.com/LizardByte/Sunshine), and for a
PlayStation 5 through Remote Play. This repository is the app for iPhone, iPad, Apple TV and Mac; the website is
[delos-stream.com](https://delos-stream.com). DELOS has one version number on every system it runs on.

> 1.7.0 is the first release of DELOS for Apple. It is made by the small DELOS team and tested on a few devices, mostly
> an iPad Pro and a Mac with Vibepollo on Windows and one PS5. Reports from other devices are welcome.

## Works with

| Area | Details |
|---|---|
| Hosts | Vibepollo (recommended, the host DELOS is tested with, on Windows). Apollo and Sunshine use the same protocol and are expected to work, but are not tested yet. |
| PlayStation | A PlayStation 5 through Remote Play on the home network. A PS4 and play over the internet are not tested on a console yet. |
| Devices | iPhone and iPad with iOS / iPadOS 18 or newer, Apple TV with tvOS 18 or newer, Mac with macOS 15 or newer. |

## Highlights

| Area | What you get |
|---|---|
| Library | A console-like shelf of your games with covers, backgrounds, logos and animated artwork from SteamGridDB, game info with trailers and screenshots, filters by genre, theme, HDR and length. Every screen works with a controller, the Siri Remote, touch, keyboard and mouse. On a 4:3 iPad the row of games stays at the bottom and the background fills the screen. |
| PlayStation Remote Play | Your PS5 next to your PCs, with the DualSense's motion, touchpad, rumble, adaptive triggers and light bar, voice chat and gyro aiming. Play over the internet through PSN, with a lower bitrate on mobile data, is not verified on a console yet. |
| DELOS Pearl | Our own upscaler, guided by Nacre 1.2, a small neural network trained by the DELOS team: it keeps edges, text and fine detail sharp while calming compression blocks and noise. Sharpen only and supersampling are there too. |
| DELOS Tide | Frame generation: 2×, 3× or 4× extra frames between the game's pictures, in PC and PlayStation streams. |
| PyroWave | Vibepollo's low-latency codec, decoded on the GPU with Metal, with sharper colour (4:4:4) as an option. Needs an iPhone 12, iPad Air 4, Apple TV 4K (3rd generation), an M1 Mac or newer. In Picture in Picture on iPhone and iPad the PyroWave picture pauses until you return. |
| Ambient mode | The black bars around the picture show a soft background made from the game, blurred or glowing, and Remove letterboxing cuts off the bars a game draws inside its own picture, such as in cutscenes. |
| HDR and sound | HDR10 streams on screens that show HDR. 5.1 and 7.1 with spatial audio on AirPods, virtual surround on the speakers and real channels on HDMI or AirPlay; Auto picks what your output plays. |
| Controllers | Rumble feels and strength, motion and touchpad to the PC, and short haptic taps in the menus. A wired Razer Kishi V3 Pro or Pro XL rumbles on a Mac and on an iPad with an M-series chip (on the iPad through DELOS's own driver, turned on once in Settings → DELOS → Drivers), and the Pro XL plays PS5 and PC DualSense haptics as detailed vibration. A wired DualSense's own haptic motors are not reachable on Apple systems; its rumble and adaptive triggers work. |
| Every screen | Layouts for iPhone, iPad, Mac windows and the TV; the Camera cutout setting keeps the game beside a notch or the Dynamic Island; Picture in Picture and external displays on iPhone and iPad; the Apple TV Top Shelf shows your recent games. Until you pick a resolution, iPad, Apple TV and Mac stream at 1080p and iPhone at 720p, in the screen's own shape. |
| Settings and statistics | Per-game settings, help for every option and a search; a full statistics panel with a frame-time chart or a slim glass notch at the top. |
| Look and languages | Eight palettes, animated backgrounds, profiles with avatars, interface sounds, VoiceOver and ten languages. |

The full list is in [CHANGELOG.md](CHANGELOG.md).

## Get DELOS

- **iPhone, iPad and Apple TV:** through the App Store, once Apple approves the app. Until then, build it from source:
  [docs/BUILDING.md](docs/BUILDING.md).
- **Mac:** a notarized DMG from the [releases page](https://github.com/DELOS-STREAM/DELOS-apple/releases) and the
  [website](https://delos-stream.com), outside the Mac App Store.

DELOS is only the client. Install Vibepollo, Apollo or Sunshine on the PC; a PlayStation 5 needs nothing installed:
turn on Remote Play on the console and sign in to PlayStation Network once while pairing.

## Technology

The app is written in Swift 6 with SwiftUI, SwiftData, async/await and Metal. The streaming protocol comes from the C
core [DELOS-STREAM/DELOS-common-c](https://github.com/DELOS-STREAM/DELOS-common-c), shared by every DELOS app.
The documentation starts at [docs/README.md](docs/README.md).

## Lineage and credits

DELOS for Apple is a fork of [Moonlight for iOS/tvOS](https://github.com/moonlight-stream/moonlight-ios). The app is
written anew in Swift; the Moonlight code it was forked from is gone from `main`, and the `master` branch mirrors that
project. DELOS as a whole started from Artemis by [ClassicOldSong](https://github.com/ClassicOldSong), a fork of
[Moonlight](https://moonlight-stream.org), and stands on the work of the Moonlight authors,
ClassicOldSong (Artemis and Apollo) and Nonary (Vibepollo). DELOS is made by the DELOS team, led by
[@Meitoncz](https://github.com/Meitoncz). More: [docs/CREDITS.md](docs/CREDITS.md).

## Contributing and security

- How to take part: [CONTRIBUTING.md](CONTRIBUTING.md)
- Reporting a vulnerability: [SECURITY.md](SECURITY.md)
- Third-party code and binaries: [docs/THIRD_PARTY.md](docs/THIRD_PARTY.md)
- Changes: [CHANGELOG.md](CHANGELOG.md)
- Help, ideas and release news: the [Discord server](https://discord.gg/XabhKyw4w6) and the
  [issues](https://github.com/DELOS-STREAM/DELOS-apple/issues)

## License

DELOS is free software under the GNU General Public License v3.0: [LICENSE.txt](LICENSE.txt). It is free of charge.

## PlayStation notice

The PlayStation Remote Play support in DELOS is an unofficial, community-made feature. DELOS is not affiliated with,
endorsed, sponsored or approved by Sony Interactive Entertainment Inc. or any of its affiliates. "PlayStation", "PS5",
"PS4", "DualSense" and "Remote Play" are trademarks of Sony Interactive Entertainment Inc.; DELOS uses these names only to
say what it works with.

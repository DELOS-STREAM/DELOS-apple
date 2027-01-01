<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/DELOS-STREAM/DELOS-android/main/docs/readme/logo-dark.png">
  <img src="https://raw.githubusercontent.com/DELOS-STREAM/DELOS-android/main/docs/readme/logo-light.png" alt="DELOS" width="420">
</picture>

**Game streaming for iPhone, iPad, Apple TV and Mac**, with a controller-first interface you can drive entirely with a gamepad.

[![Latest release](https://img.shields.io/github/v/release/DELOS-STREAM/DELOS-apple?display_name=tag&sort=semver&color=4fd2ee&labelColor=151b2b&label=release)](https://github.com/DELOS-STREAM/DELOS-apple/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/DELOS-STREAM/DELOS-apple/total?color=4fd2ee&labelColor=151b2b&label=downloads)](https://github.com/DELOS-STREAM/DELOS-apple/releases)
[![License: GPL v3](https://img.shields.io/github/license/DELOS-STREAM/DELOS-apple?color=fbbd44&labelColor=151b2b)](LICENSE.txt)
[![Apple](https://img.shields.io/badge/Apple-iOS%2018%2B%20%C2%B7%20tvOS%2018%2B%20%C2%B7%20macOS%2015%2B-4fd2ee?logo=apple&logoColor=white&labelColor=151b2b)](docs/BUILDING.md)
[![Stars](https://img.shields.io/github/stars/DELOS-STREAM/DELOS-apple?style=flat&color=fbbd44&labelColor=151b2b)](https://github.com/DELOS-STREAM/DELOS-apple/stargazers)
[![Open issues](https://img.shields.io/github/issues/DELOS-STREAM/DELOS-apple?color=e8639a&labelColor=151b2b)](https://github.com/DELOS-STREAM/DELOS-apple/issues)
[![Last commit](https://img.shields.io/github/last-commit/DELOS-STREAM/DELOS-apple?color=4fd2ee&labelColor=151b2b)](https://github.com/DELOS-STREAM/DELOS-apple/commits/main)

[![Discord](https://img.shields.io/badge/Discord-join-5865f2?logo=discord&logoColor=white&labelColor=151b2b)](https://discord.gg/XabhKyw4w6)
[![Support on Ko-fi](https://img.shields.io/badge/Ko--fi-support-ff5e5b?logo=kofi&logoColor=white&labelColor=151b2b)](https://ko-fi.com/meiton)
[![Website](https://img.shields.io/badge/website-delos--stream.com-fbbd44?logo=googlechrome&logoColor=white&labelColor=151b2b)](https://delos-stream.com)

</div>

DELOS for Apple is a controller-first game streaming client for iPhone, iPad, Apple TV and Mac. It streams from a PC, built and tested with [Vibepollo](https://github.com/Nonary/Vibepollo) ([Apollo](https://github.com/ClassicOldSong/Apollo) and [Sunshine](https://github.com/LizardByte/Sunshine) use the same protocol and are expected to work; they are not tested yet), from a PlayStation 5 through Remote Play on the home network or, not yet tested on a console, over the internet, and from an XBOX console or the Game Pass cloud. DELOS has one version number on every system it runs on.

> DELOS for Apple is made by the small DELOS team and tested on a few devices, mostly an iPad Pro and a Mac with Vibepollo on Windows and one PS5. Reports from other devices are welcome.

## ✨ What is DELOS for Apple?

DELOS streams games from your PC, your PlayStation 5 or your XBOX to your iPhone, iPad, Apple TV or Mac. It is built controller-first: a console-like interface that works with a gamepad, the Siri Remote, touch, keyboard and mouse. DELOS for Apple is a fork of [Moonlight for iOS/tvOS](https://github.com/moonlight-stream/moonlight-ios) written anew in Swift; DELOS as a whole started from Artemis by [ClassicOldSong](https://github.com/ClassicOldSong), a fork of [Moonlight](https://moonlight-stream.org), and has since gone its own way.

## 🔌 Works with

| | Area | Details |
|---|---|---|
| 🖥️ | **Hosts** | [Vibepollo](https://github.com/Nonary/Vibepollo) (recommended, and the host DELOS is tested with, on Windows). [Apollo](https://github.com/ClassicOldSong/Apollo), [Sunshine](https://github.com/LizardByte/Sunshine) use the same protocol and are expected to work, but are not tested yet. |
| 🎮 | **PlayStation** | A PlayStation 5 through Remote Play on the home network, with the DualSense's motion, touchpad, rumble, adaptive triggers and light bar, voice chat and gyro aiming. A PS4 and play over the internet are not tested on a console yet. |
| 🎮 | **XBOX** | An XBOX console of your Microsoft account, and games from the cloud with a Game Pass subscription. New in 1.8.0: a cloud game was played on an iPad; a stream from a console is not tested on an Apple device yet. |
| 📱 | **Devices** | iPhone and iPad with iOS / iPadOS 18 or newer, Apple TV with tvOS 18 or newer, Mac with macOS 15 or newer. |
| 🤖 | **Other systems** | [DELOS for Android](https://github.com/DELOS-STREAM/DELOS-android) (Android handhelds, phones, tablets and TVs) and [DELOS for Linux](https://github.com/DELOS-STREAM/DELOS-linux) (Steam Deck and Linux desktops) share the version number and most features. |

## 🎮 Highlights

| | Area | What you get |
|---|---|---|
| 🎮 | **PlayStation Remote Play** | Your PS5 next to your PCs: pair once with the console's PIN, then play in the same stream screen with the DualSense's motion, touchpad, rumble, adaptive triggers and light bar, voice chat and gyro aiming. Play over the internet through PSN, with a lower bitrate on mobile data, is not verified on a console yet. |
| 🎮 | **XBOX and Game Pass** | Sign in with a code on Microsoft's page, then play from your console or, with a Game Pass subscription, straight from the cloud, in the same stream screen with the stream menu. The library shows the games you can play, what you played last and the hours your plan has left. XBOX sends H.264 video without HDR and stereo sound. |
| 📚 | **Library** | A console-like shelf of your games with covers, backgrounds, logos and animated artwork from SteamGridDB, game info with trailers and screenshots, filters by genre, theme, HDR and length. Every screen works with a controller, the Siri Remote, touch, keyboard and mouse. On a 4:3 iPad the row of games stays at the bottom and the background fills the screen. |
| 🔍 | **DELOS Pearl** | Our own upscaler, guided by Nacre 1.2, a small neural network trained by the DELOS team: it keeps edges, text and fine detail sharp while calming compression blocks and noise. Sharpen only and supersampling are there too. |
| 🎞️ | **DELOS Tide** | Frame generation: 2×, 3× or 4× extra frames between the game's pictures, in PC and PlayStation streams. |
| 🌊 | **PyroWave** | Vibepollo's low-latency codec, decoded on the GPU with Metal, with sharper colour (4:4:4) as an option. Needs an iPhone 12, iPad Air 4, Apple TV 4K (3rd generation), an M1 Mac or newer. In Picture in Picture on iPhone and iPad the PyroWave picture pauses until you return. |
| 🌅 | **Ambient mode** | The black bars around the picture show a soft background made from the game, blurred or glowing, and Remove letterboxing cuts off the bars a game draws inside its own picture, such as in cutscenes. |
| 📺 | **HDR and sound** | HDR10 streams on screens that show HDR. 5.1 and 7.1 with spatial audio on AirPods, virtual surround on the speakers and real channels on HDMI or AirPlay; Auto picks what your output plays. |
| 🕹️ | **Controllers** | Rumble feels and strength, motion and touchpad to the PC, and short haptic taps in the menus. A wired Razer Kishi V3 Pro or Pro XL rumbles on a Mac and on an iPad with an M-series chip (on the iPad through DELOS's own driver, turned on once in Settings → DELOS → Drivers), and the Pro XL plays PS5 and PC DualSense haptics as detailed vibration. A wired DualSense's own haptic motors are not reachable on Apple systems; its rumble and adaptive triggers work. |
| 📐 | **Every screen** | Layouts for iPhone, iPad, Mac windows and the TV; the Camera cutout setting keeps the game beside a notch or the Dynamic Island; Picture in Picture and external displays on iPhone and iPad; the Apple TV Top Shelf shows your recent games. Until you pick a resolution, iPad, Apple TV and Mac stream at 1080p and iPhone at 720p, in the screen's own shape. |
| 🎚️ | **Settings and statistics** | Per-game settings, help for every option and a search; a full statistics panel with a frame-time chart or a slim glass notch at the top. |
| 👆 | **DELOS Geranos (beta)** | Touch controls over the stream on iPhone and iPad: the stick appears under your left thumb and a swipe on the right turns the camera. They leave while a controller is connected. |
| 🎨 | **Look and languages** | A dark or light theme that follows your device (Auto), eight palettes, eleven DELOS backgrounds, profiles with avatars, interface sounds, VoiceOver and ten languages. |

The full list is in [CHANGELOG.md](CHANGELOG.md).

## ❓ Quick answers

- **Is it free?** Yes, free of charge and open source under GPL-3.0. PlayStation pairing requires a PlayStation Network account, XBOX play a Microsoft account, and games from the cloud a Game Pass subscription.
- **What host do I need?** Vibepollo (recommended, and the host DELOS is tested with, on Windows); Apollo and Sunshine use the same protocol and are expected to work. A PlayStation 5 needs nothing installed: turn on Remote Play on the console and sign in to PlayStation Network once while pairing. An XBOX needs nothing installed either: sign in to your Microsoft account.
- **Which controllers work?** A gamepad, the Siri Remote, touch, keyboard and mouse. A wired Razer Kishi V3 Pro or Pro XL rumbles, and a wired DualSense's rumble and adaptive triggers work.
- **What about my data?** It stays on your device. The [privacy page](https://delos-stream.com/privacy.html) lists what the app keeps and which services it contacts.
- **Where is the changelog?** [CHANGELOG.md](CHANGELOG.md), with the full feature list.

## 📥 Get DELOS

- **iPhone, iPad and Apple TV:** free on the [App Store](https://apps.apple.com/app/id6848021636).
- **Mac:** a notarized DMG from the [releases page](https://github.com/DELOS-STREAM/DELOS-apple/releases) and the [website](https://delos-stream.com), outside the Mac App Store.
- **From source:** [docs/BUILDING.md](docs/BUILDING.md).

## 🛠️ Technology

The app is written in Swift 6 with SwiftUI, SwiftData, async/await and Metal. The streaming protocol comes from the C core [DELOS-STREAM/DELOS-common-c](https://github.com/DELOS-STREAM/DELOS-common-c), shared by every DELOS app. The documentation starts at [docs/README.md](docs/README.md).

## 🤝 Community and contributing

The goal is to maintain DELOS for the long term, build a community around it and keep improving it from your feedback. Join the [Discord server](https://discord.gg/XabhKyw4w6) for help, ideas and release news. Found a problem or have an idea? Open an [issue](https://github.com/DELOS-STREAM/DELOS-apple/issues/new/choose) or post in the Discord help forums. Code contributions are welcome too: see [CONTRIBUTING.md](CONTRIBUTING.md); building from source is described in [docs/BUILDING.md](docs/BUILDING.md). Security problems are reported privately: [SECURITY.md](SECURITY.md). Third-party code and binaries are listed in [docs/THIRD_PARTY.md](docs/THIRD_PARTY.md).

## 📜 License and credits

DELOS for Apple is a fork of [Moonlight for iOS/tvOS](https://github.com/moonlight-stream/moonlight-ios). The app is written anew in Swift; the Moonlight code it was forked from is gone from `main`, and the `master` branch mirrors that project. DELOS as a whole started from Artemis by [ClassicOldSong](https://github.com/ClassicOldSong), a fork of [Moonlight](https://moonlight-stream.org), and stands on the work of the Moonlight authors, ClassicOldSong (Artemis and Apollo) and Nonary (Vibepollo). DELOS is made by the DELOS team, led by [@Meitoncz](https://github.com/Meitoncz), and is free software under the [GNU General Public License v3.0](LICENSE.txt). More: [docs/CREDITS.md](docs/CREDITS.md).

## ™️ PlayStation notice

The PlayStation Remote Play support in DELOS is an unofficial, community-made feature. DELOS is not affiliated with, endorsed, sponsored or approved by Sony Interactive Entertainment Inc. or any of its affiliates. "PlayStation", "PS5", "PS4", "DualSense" and "Remote Play" are trademarks of Sony Interactive Entertainment Inc.; DELOS uses these names only to say what it works with. The feature is an independent implementation written from a protocol description. It contains no Sony source code and no Sony SDK. Details are in [docs/THIRD_PARTY.md](docs/THIRD_PARTY.md).

## ™️ XBOX notice

XBOX support in DELOS is an unofficial, community-made feature. DELOS is not affiliated with or endorsed by Microsoft. "XBOX" and "Game Pass" are trademarks of the Microsoft group of companies; DELOS uses these names only to say what it works with. How it works: [docs/XBOX.md](docs/XBOX.md).

# Changelog

All notable changes to DELOS for Apple are documented in this file.

The format is based on [Keep a Changelog 1.0.0](https://keepachangelog.com/en/1.0.0/), and this project adheres to
[Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html). The first version will be 1.7.0: DELOS uses one version number on every platform.

## [Unreleased]

The first version of DELOS for iPhone, iPad, Mac and Apple TV.

### Added

- **PC streaming**: Find PCs on your network or add one by address, pair with a PIN or a one-time code and stream their
  games with a controller, keyboard, mouse or touch. DELOS wakes a sleeping PC when it knows how.
- **PlayStation Remote Play**: Pair a PS5 or PS4 on the PlayStation side of the start screen and stream it like a PC game,
  with the DualSense's motion, touchpad, rumble, adaptive triggers and light bar. Swipe or press L1 and R1 to switch sides.
- **PlayStation internet play (not verified on a console yet)**: Turn on Play over the internet in the PlayStation
  settings to play your PS5 from anywhere through PSN; both networks must allow a direct connection. The start screen
  shows whether it is on. (based on work by [@Seth-0](https://github.com/Seth-0))
- **Sign in to PSN once**: Turning Play over the internet off and on again does not ask you to sign in. The sign-in stays
  on your device, encrypted, until you choose Sign out of PSN under the switch.
- **Internet play while pairing**: When you pair a PS5, tick Also play over the internet and the same Sony sign-in turns on
  internet play too, so you sign in only once.
- **PlayStation bitrate on mobile data**: On mobile data and hotspots a console stream keeps to a lower bitrate you set,
  and Automatic bitrate on metered networks lets the console adapt it while you keep a fixed bitrate at home.
- **PlayStation streams that hold on**: When the picture stops for 10 seconds, DELOS reconnects by itself and keeps your
  resolution. Leave DELOS for a few seconds and the same stream is still there when you come back.
- **PlayStation voice chat and gyro aiming**: Your microphone can talk in the console's party chat, and gyro aiming adds
  the controller's turn to the right stick. A tap on Select clicks the touchpad and a hold presses Create.
- **PlayStation 4 and PlayStation 5 settings**: Each console type has its own settings, from resolution and bitrate (up
  to 100 Mbit/s unlocked) to sound and controls, and a PS4 only shows what it can stream.
- **Profiles**: Each player gets a profile with an avatar, its own look, stream settings and default PC. Deleting one
  can be undone.
- **Welcome film and tutorial**: A short film with an original soundtrack by [@Meitoncz](https://github.com/Meitoncz)
  welcomes you, and a controls tutorial follows the first profile. Settings → About plays both again.
- **Library**: Your games show with covers, backgrounds, logos, play times and badges, and you can filter them by genre,
  theme, HDR and length. Hide games you do not want to see and show them again from the side menu.
- **Game info**: Press Down or swipe up on a cover for a page about the game with its story, ratings, screenshots, Steam
  trailers and similar games. Trailers start in the best quality and step down only when the connection cannot keep up.
- **Screenshot and trailer viewer**: Screenshots and trailers open full-screen with a glass dock for playback, seeking
  and volume. A swipe, L1 and R1, a trackpad swipe or the mouse wheel moves exactly one item.
- **Artwork**: Choose a game's cover, wide cover, background and logo from SteamGridDB, animated ones too. Add your
  SteamGridDB key by scanning a QR code with your phone instead of typing it.
- **Per-game settings**: App settings in a game's menu can change any stream setting for that game only, with Reset all
  and Undo.
- **Settings**: Settings cover the stream, display, audio, controls and the look of the app, with help for every option
  and a search. Dark and light themes, eight palettes and eleven animated backgrounds set the look.
- **Aspect ratio and resolutions**: Pick the stream's shape first (your screen's own, 16:9, 16:10, 21:9, 32:9, 4:3 or
  3:2), and the resolution list shows sizes of that shape by their exact numbers. Frame rates up to 240 FPS appear on
  screens that reach them. Until you pick a resolution, iPad, Apple TV and Mac stream at 1080p and iPhone at a lighter 720p, in your screen's shape.
- **Camera cutout**: On an iPhone with a notch or the Dynamic Island, the Camera cutout setting under Display → Picture
  can keep the game beside the cutout, or draw it under the cutout with Whole screen. (requested on Discord)
- **DELOS Pearl upscaler**: Our own upscaler, guided by Nacre 1.2, a small neural network we trained ourselves, keeps edges,
  text and fine detail sharp while calming the blocks and noise of compression. It sharpens edges a little less than before,
  with less halo, and keeps the fine texture of surfaces, on small and big screens alike. Sharpen only and supersampling
  are there too.
- **Neural model**: A Neural model setting, in Settings and on the stream menu's upscaler page, shows which neural
  network guides DELOS Pearl. Nacre 1.2 is the only one for now; new models will be added there to choose from.
- **DELOS Pearl cleans compression ringing and flicker better**: Pearl calms the ringing next to edges, keeps still parts
  of the picture steady from frame to frame, and with DELOS Tide on keeps fine detail across frames. A repeated frame
  shows the last picture again instead of being worked on twice.
- **DELOS Tide frame generation**: DELOS Tide makes extra frames between two real pictures, so motion looks much
  smoother on a fast screen for a slightly later picture. Choose 2×, 3× or 4× in Settings or the stream menu. Turning
  DELOS Tide or DELOS Pearl on and off during a stream no longer stops the picture for a moment, and neither does a still
  scene every few seconds. When the iPad slows its graphics chip down during play, DELOS Tide shows its frames a moment
  later but evenly, instead of stuttering; a 60 fps game on a 120 Hz screen keeps all its frames even and on time.
- **DELOS Pearl and DELOS Tide only where they fit**: Settings quickly tests your device's graphics chip and greys out
  DELOS Pearl or DELOS Tide when it can't keep up at your resolution and frame rate, and tells you why. DELOS Tide is also
  greyed out when the screen is too slow for extra frames, such as 60 fps on a 90 Hz screen. The test runs in the
  background soon after start, and a green, red or pulsing yellow dot with a "Tested on this device" note shows the result
  in Settings, the PlayStation settings and a game's settings. The stream menu follows the same result, and one that is
  on can always be turned off. Sharpen only can't switch back to a DELOS Pearl that doesn't fit while the upscaler is on,
  and PyroWave streams are checked the same way. Choosing a higher resolution or frame rate that DELOS Pearl or DELOS
  Tide can't keep up with turns them off, and the result names both ("1080p, 60 fps").
- **Ambient mode**: The black bars around the game can show a soft background made from the game itself, blurred or
  glowing. Turn it on in Settings → Appearance or in the stream menu under More → Visuals.
- **Remove letterboxing**: With Ambient mode on, DELOS can cut off the black bars a game draws inside its own picture,
  such as in film-style cutscenes, and fill that space with the ambient background instead.
- **HDR**: Screens that show HDR10 can play HDR streams from a PC or a PlayStation.
- **PyroWave**: Choose PyroWave as the codec for a sharp, low-latency picture from a Vibepollo PC on a fast network, with
  sharper colour (4:4:4) as an option. Needs an iPhone 12, iPad Air 4, Apple TV 4K (3rd generation), an M1 Mac or newer.
  In Picture in Picture on iPhone and iPad the PyroWave picture pauses until you return.
- **Surround and spatial audio**: 5.1 and 7.1 streams keep every channel: spatial audio on AirPods, clean virtual
  surround with little delay on the built-in speakers and real channels on HDMI or AirPlay. Auto picks 7.1, 5.1 or
  stereo for your output and shows what you get.
- **Frame pacing**: Choose how frames reach the screen: Lowest latency (the default), Balanced, Balanced with FPS limit,
  Smoothest video, Fast V-Sync, or Phase lock for PC streams.
- **Stream statistics**: The Overlay tile shows a full glass panel with every step from the network to the screen and a
  frame-time chart, or a slim frosted notch at the top with frame rate, ping, total latency and frame loss. Readings that
  need attention change colour. The notch's moving row takes very little from your device while you play.
- **Launch and exit scenes**: A tunnel with the game's logo shows each step while the stream connects, with the codec
  and whether it is SDR or HDR, and a short scene plays when you leave.
- **Stream menu**: A glass dock holds Resume, Disconnect, Quit, bitrate, the upscaler, frame generation and the
  statistics, with more pages for the display, controller, input and PC. Open it with the Home button, a swipe, Select +
  Start on Apple TV or a button combination you choose.
- **Screenshots**: The stream menu's camera saves the game picture to Photos, or to Pictures/DELOS on a Mac.
- **Controllers**: Controllers send their motion, touchpad and battery to the PC, with rumble feels you can pick and a
  strength from 0 to 100 %; both halves of a Joy-Con pair rumble. A gamepad that is not a PlayStation controller stays an
  Xbox pad on the PC unless you turn on Gyroscope on other gamepads. Rumble comes back by itself when a controller's
  vibration fails for a moment, and on an iPad the rumble tests in Debug info play on your controller.
- **Razer Kishi V3 Pro / Pro XL vibrate in DELOS**: Plugged in by cable, these controllers rumble in your games on a Mac
  and on an iPad with an M-series chip. On the iPad, turn on the DELOS driver once in Settings; DELOS shows you the way.
  If the controller pauses after you change its own vibration strength, the rumble comes back when it wakes up. With
  Interface haptics on, the Kishi also answers in the menus with short clicks.
- **PS5 haptics on the Razer Kishi V3 Pro XL**: In PS5 games the Kishi V3 Pro XL now plays the DualSense's detailed
  vibration, with its own rhythm and pitch, and a deep rumble underneath it. PC games with DualSense haptics do the same
  when Vibepollo sends them. The controller vibration strength still applies; the rumble feel choices are hidden there, as
  they do not change this vibration.
- **Touch, keyboard and mouse**: iPhone and iPad offer touch modes, on-screen game controls and Apple Pencil, and every
  device has a full on-screen keyboard. A hardware keyboard, mouse and trackpad work in the app and in the stream.
- **Volume dial**: On iPhone and iPad the volume buttons show a round glass dial with the level and the output, in the
  app and during a stream.
- **Sound on this device**: On iPhone and iPad a DualSense plugged in by cable no longer takes the game's sound. Turn it
  off in Settings → Audio to hear the game on the controller.
- **Mac app**: DELOS runs as a Mac app in a window or full screen, with its own language choice in Settings → About.
- **Apple TV**: The Siri Remote and controllers drive the whole app with matching button hints, and the Top Shelf shows
  your recent games to start them at once. The icon shows the island of DELOS at sunset.
- **Picture in Picture and external displays**: On iPhone and iPad a stream can keep playing in Picture in Picture when
  you leave DELOS, or move to an attached monitor or TV.
- **iPhone Duo**: DELOS fills both displays and lays itself out again when you fold or unfold, even during a stream.
  Unfolded it uses the larger iPad layouts, and Automatic resolution matches the display you start the stream on.
- **Network help**: Test link measures your connection and recommends a bitrate, and a line under the status bar warns
  about mobile data or Wi-Fi drops.
- **Clipboard and live bitrate**: Smart Clipboard Sync carries your clipboard to the PC and back, and the bitrate can
  change during a stream.
- **Links and shortcuts**: `art://` links and `.art` shortcut files can pair a PC, open its library or start a game,
  always after asking you.
- **Problem reports**: After a crash, a freeze or a failed stream DELOS offers to report it with a log cleaned of
  addresses, names, keys and your PSN account; a report after a freeze shows where DELOS got stuck. Nothing is sent
  without you.
- **Sounds and haptics**: Every action has its own interface sound, and the iPhone or your controller answers with its
  own clearly different feel: a short sharp tick when you move, a firm thunk when you select, a gentle low swell when you
  go back, a double buzz on an error and a rising sweep when you switch tabs.
- **VoiceOver**: Buttons, settings and menus are read out with their names and values.

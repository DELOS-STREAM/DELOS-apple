# Changelog

All notable changes to DELOS for Apple are documented in this file.

The format is based on [Keep a Changelog 1.0.0](https://keepachangelog.com/en/1.0.0/), and this project adheres to
[Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html). The first version will be 0.1.0.

## [Unreleased]

### Added

- **Camera cutout**: On an iPhone with a notch or the Dynamic Island, the new Camera cutout setting under Display →
  Picture can keep the game beside the cutout with a black strip along it; Native resolution then streams exactly the part
  you see. Whole screen draws the game under it as before. (requested on Discord)
- **Spatial audio for surround games**: A 5.1 or 7.1 PC stream now keeps all its channels, so your iPhone, iPad, Apple
  TV or Mac plays real spatial audio on AirPods (Off, Fixed or Head Tracked in Control Center), virtual surround on the
  built-in speakers, and every channel on HDMI or an AirPlay receiver.
- **Auto surround**: The new Auto choice in Settings → Audio → Surround sound picks 7.1, 5.1 or stereo for the output
  you use when the stream starts, and shows what you will get, for example "Auto (7.1 · spatial audio)".
- **Audio in the statistics**: The statistics show the sound's channels, whether it is spatial, and its delay.
- **DELOS Pearl upscaler**: The upscaler is now called DELOS Pearl, and its Pearl mode is the default next to Sharpen
  only. Pearl is our own sharp upscaler: it enlarges
  the picture with crisp edges, brings out fine texture and surface detail, smooths out the blocky patches of compression
  and leaves noise in flat areas alone instead of sharpening it. Pearl adapts to each part of the picture: a small network
  trained on gameplay footage decides where to calm compression noise and where to bring out detail, and it adjusts to
  how much data your stream carries and how much the picture is enlarged, so small text and fine texture stay sharp. It
  is crisp already at Sharpness 0; Sharpness adds more detail on top that still skips that noise. Pearl and DELOS Tide have their own
  icons, also on their stream menu tiles.
- **Recent games on the Apple TV home screen**: The Top Shelf above DELOS shows the last ten games you played on each PC,
  newest first, with their wide covers (or their name on their colors when they have none). Select one to start it right
  away. Removed games and PCs leave it.
- **Screenshots on Mac**: The Screenshot button in the stream menu now works on Mac too. Pictures go to the DELOS folder
  in your Pictures.
- **Sound on this device for PC games**: On iPhone and iPad, a DualSense plugged in by cable no longer takes the game's
  sound; you hear it on the device. Turn it off in Settings → Audio to hear the game on the controller.
- **Removing a PlayStation console**: Select Undo in the removal message to get your console back without pairing again.

- **Volume dial**: On iPhone and iPad the volume buttons show a round glass dial with the level and the output (speaker,
  headphones or Bluetooth) instead of the system's volume display, in the app and during a stream, in PlayStation colours
  on the PlayStation side.
- **Fast V-Sync frame pacing**: A new choice in Video frame pacing. When the stream runs at the
  screen's rate it shows every frame on an even beat without extra buffering.
- **Lowest latency frame pacing is back**: Video frame pacing offers Lowest latency again. It shows the newest frame at
  the next screen refresh it can still make, without the skips it had on iPad before.
- **Ambient mode**: The black bars around the game can show a soft background made from the game itself: a blurred copy
  of the picture, or a glow from its bright edges. Turn it on in Settings → Appearance (also in the PlayStation
  settings) or in the stream menu under More → Visuals.
- **App language on Mac**: Choose a language in Settings → About. It takes effect the next time you open the app.
- **PlayStation reconnects by itself**: When the console's picture stops for 10 seconds (Wi-Fi gone for a moment),
  DELOS opens a new connection on its own and the game comes back, instead of ending the stream. If the connection
  drops again right away, it comes back at 720p, which a weak connection carries more easily.
- **Two more PlayStation settings**: Prevent packet loss (Network) keeps the Wi-Fi awake between frames, and on iPhone and
  iPad, Sound on device (Audio) can be turned off to hear the game on a DualSense plugged in by cable.
- **PlayStation internet play (not verified on a console yet)**: Turn on Play over the internet in the PlayStation
  settings to play your PS5 from anywhere through PSN. On mobile data the stream keeps to a lower bitrate you can set, and
  an optional switch keeps a home stream going when Wi-Fi drops. Both networks must allow a direct connection.
- **Internet play at a glance**: With a PS5 paired, the PlayStation side of the start screen shows under the greeting
  whether internet play is on: a green dot when it is, a dim one with a note on where to turn it on when it is not.
- **PlayStation automatic bitrate on mobile data**: Automatic bitrate on metered networks lets the console adapt the
  bitrate on mobile data and hotspots while you keep a fixed bitrate at home. It is on by default and never goes above
  your bitrate for metered networks.
- **PlayStation stream waits for a moment**: Leave DELOS for a few seconds during a console stream (to check a message,
  say) and come back: the same stream continues instead of ending. iPhone, iPad and Apple TV let an app stay connected
  in the background only for about half a minute, so after that the stream still ends. Back on another network, or when
  the console no longer answers, DELOS starts a new stream right away instead of waiting.
- **SteamGridDB key from your phone**: Settings → Covers → Scan QR code (or "Use your phone" in the key dialog) shows a
  code. Scan it, paste the key on your phone and DELOS checks and saves it, with no typing on a TV remote.

- **Aspect ratio setting**: A new first row in Stream settings picks the shape of the stream: the device's own shape,
  16:9, 16:10, 21:9, 32:9, 4:3 or 3:2. Video resolution then lists four sizes of that shape, and changing the shape picks
  the closest size for you.
- **Siri Remote button hints**: On Apple TV the button hints show the Siri Remote's own buttons: Select, Back and
  Play/Pause. Hints for buttons the remote does not have are hidden. When a game controller connects or is used, the
  hints switch to its buttons, and pressing the remote switches them back.

### Changed
- **PlayStation bitrate unlock up to 100 Mbit/s:** Unlock bitrate now goes up to 100 Mbit/s instead of 200, because a PS5 does not send more than about that. Its description now says so.

- **No more "too heavy" message during a stream**: The warning that DELOS Pearl was too much for your device is gone: it
  also appeared when the stream ran smoothly. If your device really drops frames with DELOS Pearl, supersampling or DELOS
  Tide, Settings now tells you afterwards in the help of those settings, with what to lower. The note goes away once a
  stream with the same settings runs smoothly.
- **MetalFX Spatial is gone**: DELOS Pearl replaces it. If you had chosen MetalFX Spatial, the upscaler now uses Pearl.
- **DELOS Pearl and DELOS Tide help**: The help now says plainly that both are made by the DELOS team: Pearl is an
  upscaler steered by a small network the team trained, Tide makes frames in between two real ones.
- **Smoother media viewer**: Moving between a video and a screenshot with L1 and R1 now reshapes the controls at the
  bottom in one smooth motion. One gold focus ring now covers both the close button and the controls.
- **Xbox and other gamepads stay Xbox pads**: A gamepad that is not a PlayStation controller no longer sends its
  gyroscope by default, so the PC keeps it as an Xbox controller with Xbox button prompts, the game's sound and rumble.
  To use its gyroscope, turn on Settings → Controls → Gyroscope on other gamepads; the PC then sees it as a PlayStation
  controller.
- **PC settings on the start screen:** The PC side of the start screen now has a PC settings button under your PCs, just like the PlayStation side, with a word about DELOS under it, and both sides line up. The side menu no longer has a settings item, and Settings show which settings they are at the top instead of a PC. The focus starts on the first circle from the left and comes back to where you were.
- **PlayStation 4 and PlayStation 5 settings:** PlayStation settings first ask which console, and each keeps its own settings. A PS4 only shows what it can stream, and a paired PS4 is now labelled PS4.
- **Smoother DELOS Tide:** DELOS Tide now makes its extra frames between two real pictures of the game instead of
  guessing ahead, so motion is much smoother and steadier. Each picture shows a little later for it (about 17 ms at
  30 fps). Fast camera turns no longer bend the surroundings as much, characters the camera follows and the HUD no
  longer get dragged along, and edges inside moving scenery stay cleaner. With DELOS Tide the statistics' game frame
  rate counts every new picture of the game.

- **New stream statistics**: The Overlay tile shows a clearer glass panel with every step from the network to the screen,
  a frame-time graph, jitter and judder, measured the way Moonlight measures them, and the total latency next to the frame
  rate. Compact keeps frame rate, ping, total latency and frame loss visible and runs the other readings past in one
  endless row you can swipe; with DELOS Tide the frame rate shows the game's and the shown rate, like 60 / 120. Readings
  that do not apply to your stream are hidden. Statistics appear once the game is on screen and stay at the top while the
  stream menu is open.
- **Screenshot button**: In the stream menu it now sits just above the last tile and steps aside when something would
  cover it.
- **Quicker, steady frame pacing**: Balanced now shows the newest picture at every screen refresh and waits a moment for
  a frame that is just late, so the game reaches the screen sooner without skipped frames. Smoothest video and Balanced
  with FPS limit show every frame in turn without an extra wait.
- **Lowest latency by default**: New players start with Lowest latency frame pacing for PC and PlayStation streams. A
  frame pacing you already chose stays.
- **PlayStation consoles**: PS4 and PS5 now have distinct icons in the console picker.
- **PlayStation frame pacing**: Phase lock is no longer offered for PlayStation streams, because it needs help from the
  host that a console cannot give. If you had it chosen, the console streams with Lowest latency; Fast V-Sync stays available.
- **TV remote**: The tutorial shows a remote control icon when you use a TV remote.
- **Apple TV home screen**: A new app icon and top shelf picture: the island of DELOS at sunset with the sun and the
  moon of the logo. The icon moves in layers when you hover over it.
- **Clearer settings help**: Every option now explains what it does and when to pick it, in all ten languages. Each palette
  has its own description too.
- **Resolutions by their numbers**: Resolutions show their exact size, such as 1920 × 1080, instead of names like 1080p.
- **Trailer quality**: Steam trailers always start in the best quality, whatever the screen. Only if your connection
  cannot keep up does the picture drop one step at a time.
- **Small touches**: A Back hint in the library, and units next to typed values (FPS, Mbps).

### Fixed

- **PC that no longer accepts this device**: When the PC refuses to start a game because it no longer recognizes this
  device's pairing (error 401), DELOS now says so and tells you to check the device in the host's web UI or pair again,
  instead of a general launch error.
- **PlayStation details out of problem reports**: Your consoles' names, addresses and keys and your PSN account are now
  removed from diagnostic and problem reports.
- **Streaming time in Chinese, Japanese and Korean**: The streaming time and last streamed day are no longer cut off
  in these languages.
- **Focus after a game**: When the game you started has left the library by the time the stream ends, the game next
  to where it was takes the focus, so the controller always has something to move.
- **Full-screen screenshots and videos with a trackpad or mouse**: In the full-screen viewer, a swipe on a trackpad or a
  tilt of the mouse wheel now moves to exactly the next or previous screenshot or video, on iPad and now also on Mac. It
  stops at the first and last one instead of stretching past them.
- **Game info only opens on purpose**: Scrolling with a trackpad or a mouse wheel over a game's cover on iPad no longer
  opens its game info; the swipe up is for touch screens. Click the Game info label on the cover instead.
- **Clipboard errors**: When sending or getting the clipboard fails, the message no longer shows technical details,
  which could include the copied text.
- **Stream menu buttons on PlayStation**: The buttons you set in Settings → Controls to open the stream menu (for
  example a back button of your controller) and the swipe setting there now work on PlayStation streams too, not only
  on PC streams.
- **Quitting a game without a name**: The message now says "Successfully quit the app" or "Failed to quit" instead of an empty game name.

- **X on Apple TV**: A controller's X opens the context menu once and keeps it open, and during a stream it goes to the
  game instead of opening the stream menu. The Siri Remote's Play/Pause works as before.
- **Smooth Balanced and Lowest latency on iPad**: Frames that arrived just as the screen asked for a picture could miss
  their refresh, so the picture skipped in short bursts. They are now shown on time, without giving up the shorter delay.
- **PlayStation streaming**: Fixed a crash that could interrupt a stream when audio and video arrived close together.
- **Leaving a PlayStation stream**: Disconnect could freeze on the exit screen until the app was closed. The library now
  comes back as it should.

- **PlayStation sound and Network value in busy scenes**: At a high bitrate a console stream no longer falls behind, so
  the sound no longer stutters and the picture no longer lags. The Network value in the statistics shows the real
  network delay instead of jumping to about 200 ms.
- **PlayStation HDR on a screen without HDR**: The PlayStation settings show the HDR switch only where the screen shows
  HDR, and a console is no longer asked for HDR on such a screen. HDR also needs a screen that shows HDR10.
- **Starting a game right after Quit game**: A game started while the previous one is still being quit waits on its
  loader until the quit is done, so the late quit can no longer close the new game. (by
  [@waspsoton](https://github.com/waspsoton))
- **Black stream**: A stream that connects but never shows a picture now ends after 10 seconds with "This device
  couldn't start the video decoder" instead of staying black. (by [@waspsoton](https://github.com/waspsoton))
- **Settings with a controller**: A switch such as Ambient mode now turns on and off every time you press A, not only
  the first time. The rows under it, like the Ambient style, opacity and blur, stay reachable with the D-pad after you
  flip it, in Settings, the PlayStation settings and the stream menu.
- **PlayStation sign-in on Mac**: The sign-in sheet is large enough to display Sony's page.
- **Stream menu on Apple TV**: Press Select + Start on a controller to open it, since Apple TV keeps the controller's
  Home button for itself. You can change or turn off this shortcut in Settings → Controls.
- **Ethernet**: A device on a cable now shows an Ethernet icon in the status bar instead of a crossed-out Wi-Fi icon or
  none.
- **Interface haptics**: The switch is hidden where nothing can vibrate, such as an Apple TV with only the Siri Remote or
  an iPad without a controller with rumble. It comes back when such a controller connects.
- **PC | PlayStation tabs**: L1 on the PC tab and R1 on the PlayStation tab no longer move the focus to the first circle;
  the shoulder buttons only switch the tabs.
- **App settings on narrow screens**: On an iPhone held upright or a narrow iPad window, App settings puts the name, tabs
  and Reset all on one line, uses the full width for the list and shows the help under it, like Settings does.
- **Launch screen codec**: Once the stream is set up, the launch screen shows the codec and resolution the PC actually
  chose instead of "Auto".
- Focus rings now enter with their focused items, including the start screen's PC / PlayStation switch, settings tabs,
  menus and staggered lists. The shared ring takes over only after the item's entrance finishes, without a second fade;
  reduced motion keeps the existing fade without the rise.
- Rumble intensity in Settings now runs from 0 to 100 %, as in the stream menu, and shows on every device: it scales the
  controller's rumble, not the device's vibration.
- Gyro smoothing changed in the stream menu of a PlayStation stream is now kept in the PlayStation settings.
- During an interruption by another app, the stream's audio no longer takes the sound back after a second; it returns
  when the interruption ends or DELOS becomes active again.
- The PlayStation settings' Stream tab is ordered as on PC: resolution, frame rate, bitrate with Automatic bitrate right
  under it, codec, HDR, higher bitrate, then frame pacing in its own Timing section. Every PlayStation settings tab now
  groups its rows under the same section headings as the main Settings (for example Picture, Enhancement, Displays and
  Statistics); Picture-in-Picture moves from Network to Picture → Displays.
- A console that refuses a stream for its Remote Play version now says the version is not supported yet and to update
  the console's system software or DELOS. PlayStation texts, the rumble intensity help and other help texts use the latest
  wording, and Korean texts use the polite 해요 style.

### Added

- **Every stream setting per app**: App settings now shows every row of the Stream, Display, Audio and Controls tabs,
  with the sections and order of Settings and a custom count on each tab. Sounds, haptics, how the stream menu opens and
  Use external display (it describes the device, not a game) stay app-wide. Stream menu changes are saved where the
  value comes from: the app's own setting when it has one, otherwise your profile.
- **Stream menu categories**: More opens Display, Controller, Input and PC subpages,
  or Console, Display, Controller and Input for PlayStation. Empty categories disappear;
  Back returns to the category that opened the page, with controller focus restored.
- **Interface sound cues**: the interface uses synthesized Csound sounds with four random takes per action, without
  repeating the previous take. Switches, slider steps, tabs, popups, notifications, controllers and stream transitions
  have dedicated sounds. Popup closing and the returning focus mix instead of cutting one another off; automatic
  notifications, Undo and the end of a stream do not vibrate.
- **Interface haptics on controllers**: with interface haptics on, each interface cue (moving, selecting, going back, an
  error) now gives a short pulse on every connected game controller that can vibrate; the iPhone itself vibrates only
  when no such controller is connected. Toasts and announcements stay silent as before. A wired DualSense is reached
  only where the system offers its haptics to apps; not verified on a real controller.
- **Rumble on both Joy-Con halves**: when a left and a right Joy-Con play as one controller, each half now gets the
  stronger of the game's two motor values, so both hands feel the rumble; before, a game that used mostly one motor
  shook only one half. A single Joy-Con and other controllers are unchanged. Not verified with real Joy-Cons.
- **Statistics health**: the compact line and full panel warn when network delay, frame loss or frame rate need attention.
  Only the figures change colour, leaving labels and units easy to read.
- **Stream end messages**: when the host ends a stream, the message names the PC or PlayStation console.
  If its name is unavailable, the message uses the ordinary PC label.
- **Settings glass and help**: the focused settings row now uses Liquid Glass to blur the background.
  Help in Settings, App settings, Debug info and the stream menu can be scrolled by finger at any time; automatic
  reading resumes from that position after a 2.5-second pause, unless motion is reduced.
- **Stream screenshots**: the camera pill at the top right of the stream menu saves only the game picture to Photos on
  iPhone and iPad, at the decoded picture's resolution. HDR highlights roll off softly into an SDR PNG. A lens wave,
  flash and motes accompany the capture, and the camera becomes a check with “Saved” after Photos accepts it; reduced
  motion keeps only the immediate check and label. Apple TV does not show the camera.
- **DELOS Tide (beta)**: frame generation predicts extra pictures from the motion in the latest video frames on the
  Metal renderer, in SDR and HDR, without holding a frame back. Choose 2×, 3× or 4× in Settings or App settings, or
  change it live from the stream menu; the display's refresh rate limits how many pictures can be shown. Smoothness and
  image quality are not verified on a real device yet.
- **Stream menu and beta labels**: the PC dock now has Bitrate, Upscaler and Frame generation together, and screen
  brightness moved to More. Tide and the upscaler carry an outlined BETA label, and the statistics show the game's and
  the shown frame rate while Tide is on.
- **Welcome film**: glowing dust gathers into the DELOS mark on black, then a shockwave opens the animated background
  and the welcome line. The original soundtrack by Meitoncz drives the animation; interface sounds off keeps it silent,
  and reduced motion shows the finished welcome without the film. Existing installations see it once after updating;
  Settings → About → Replay the welcome plays it again without changing profiles or paired PCs.
- **Host utility artwork**: Virtual Display, Terminate, Resume, Disconnect, Playnite and Xbox now have bundled covers and
  backgrounds. Fixed host identifiers keep renamed utilities out of online game-art searches.
- **Windows Back shortcuts**: an optional Controls switch makes a Back/View tap open Game Bar and a 0.3-second hold open
  Task View. Guide opens the stream menu on a tap and reaches the PC while held; PlayStation controls are unchanged.
- **Network warning**: a debounced line below the status bar warns about mobile data, a missing route or repeated Wi-Fi
  drops. On iPhone and cellular iPad, the status cluster also shows the available mobile network technology.
- **Apple TV first look**: the first profile starts with a still background, no hero blur and reduced motion.
  Later profiles inherit the current profile's appearance, including any changes you have made.
- **PlayStation Remote Play**: a PC | PlayStation switch on the start screen (L1 and R1) opens the PlayStation side with its
  own blue look and starfield. Pairing finds the console on the home network or at a typed address, signs in to PlayStation
  Network for the account and takes the 8-digit PIN the console shows; on Apple TV the account ID is typed in. The keys are
  kept in the Keychain. Not verified with a real console yet.
- **PlayStation streams**: a paired console streams in the same stream screen as a PC game, in HEVC up to 1080p at 60 fps
  with HDR where the display supports it, or H.264. DELOS wakes the console, measures the network first and recovers lost
  video with the console's error correction; after a loss it shows no broken pictures and asks for a fresh keyframe. A
  connection that goes quiet shows the poor-connection notice after 2.5 s and ends the stream after 10 s, and leaving the
  app ends a console stream cleanly instead of freezing it. The controller works as a DualSense, with motion, the touchpad,
  rumble from the console's haptics, adaptive trigger effects and the light bar. Not verified with a real console yet.
- **PlayStation settings and stream menu**: PlayStation streams have settings of their own (resolution, frame rate, codec,
  HDR, automatic or fixed bitrate up to 50 or, unlocked, 200 Mbit/s with a slider coloured by what the resolution needs,
  audio buffer, gyro aiming, microphone). The stream menu of a console has Rest mode and, on More, Create, the microphone
  and gyro aiming; changes there are kept for the next stream.
- **PlayStation voice chat and gyro aiming**: with the microphone on in the PlayStation settings, your voice goes to the
  console's party chat and the stream menu mutes it (not on Apple TV). Gyro aiming adds the controller's turn to the right
  stick, always or while L2 is held, with a sensitivity per axis.
- **Game info**: press Down on a game's cover, swipe it up or tap Game info to continue from the dashboard into a page
  about the game. The cover flies into a header with its logo or title, ratings, age rating, Play, App settings and your
  streaming time; below are the summary and story, screenshots and trailers, details, links and similar games.
  Animated covers, logos and backgrounds keep playing, and the background blurs deeper as you scroll.
  Back, Up from the header or pulling down at the top returns to the dashboard; choosing a similar game you own opens its info.
- **Steam trailers and screenshots**: games with Steam media use its trailers and full-size screenshots first.
  Trailers play inside DELOS without ads, including on Apple TV, and each gets its own preview frame rather than sharing
  one poster; a preview that cannot be made falls back to the game's screenshot. Games without Steam trailers show only
  their screenshots (IGDB's when Steam has none); there are no YouTube videos. Nothing opens a browser.
- **Screenshot and trailer viewer**: open a media tile for a full-screen picture with a glass dock, a timeline, play/pause,
  5 s back and forward, previous/next, mute and volume; screenshots show page dots instead.
  L1/R1 browse with a controller, while Left/Right on a video's timeline seek and Down reaches the playback buttons.
  Swipe sideways with a finger, or with two fingers on an iPad trackpad, to bring the next item in; double-tap either side
  to seek 5 s, with repeated seeks adding to the on-screen total. A tap shows or hides the dock, which hides after
  3 s while playing but stays while paused or a slider is being dragged.
- **PC discovery and pairing**: find PCs on the local network or add one by address, then pair with a PIN or a one-time
  code and passphrase from the PC's web interface. The library lists the paired PC's apps and cached box art, and subsequent
  connections trust that PC's certificate. The Devices screen lets you connect, choose a default PC, rename, wake,
  unpair or remove it; the default PC is kept per profile and focused first on the start screen.
- **Wake and connect**: connecting to a sleeping PC opens a progress portal, sends Wake-on-LAN when its address is known
  and waits for the PC to answer. Without the information needed to wake it, the portal asks you to turn it on yourself;
  B, a tap or a click cancels, and a PC that stays offline ends with an explanation. Real Wake-on-LAN and a real sleeping PC are not verified.
- **Profiles and first run**: create a named profile with one of sixteen avatars, then switch, rename or delete profiles
  from the profile menu. Each profile keeps its own appearance, stream settings and default PC, and deleting one offers
  a 10 s Undo toast. The start screen shows the current profile and its greeting, while the profile chip opens the switching menu.
- **Settings and appearance**: set resolution, frame rate, bitrate, codec and PC audio in the Stream and Audio tabs.
  Appearance offers dark and light themes, eight palettes, eleven animated backgrounds, reduced motion, clock format
  and interface scale; sound and haptics have their own controls. Changes apply immediately and are kept per profile,
  while the status bar shows the connected PC, Wi-Fi, battery, charging state and clock.
- **Game metadata**: when a metadata service is configured, the library shows HDR support, HowLongToBeat times and
  genre and theme badges in the game's colors, with Steam tags preferred where available.
  A game's Metadata menu lets you search, change its match, refresh or reset it, and About lists the data providers;
  built-in DELOS entries are excluded. Game details are cached for seven days, and without a configured service the
  app makes no metadata requests; live provider lookups are not verified.
- **Library filter**: Y, the keyboard's F or the Filter hint opens genre, theme, HDR and duration choices, including
  the number of games in each group. Choose several values in a row to match any of them, while all selected rows must
  match, then confirm with Show N apps; B closes without applying and Reset clears the choices.
  Filters are kept per PC, the hint counts selected values, and an empty result offers a reset.
  Physical-device and Apple TV presentation are not verified.
- **Artwork selection**: a game's Artwork screen lets you choose its cover, wide cover, background and logo from
  SteamGridDB's still and animated images, narrow the choices with filters, or search and match another game.
  Your choices survive automatic refreshes, and the library can use the game's colors, background and logo alongside
  its streaming time, Running and Last played badges. Desktop, Remote Input, Remote Monitor and Steam Big Picture
  have bundled artwork and are not looked up on SteamGridDB; their Artwork screen explains why it cannot be changed.
- **Animated artwork**: WebP, GIF and APNG covers, logos and backgrounds play in the library, game info and Artwork
  choices, with a download bar while an animation loads. Playback pauses off screen, under covering screens, in the
  background and with reduced motion; a game's background starts after focus settles and loops with a crossfade.
  Large artwork downloads go straight to disk, with support for files and a cache up to 2 GB.
  Physical-device playback and its cost are not verified.
- **Per-game settings and hidden apps**: App settings in a game's menu override resolution, frame rate, bitrate, codec,
  frame pacing and host audio for that app and profile, with CUSTOM labels, Reset all and Undo.
  Hide app and Show app keep library visibility per profile and PC, and Show hidden apps in the side menu reveals them
  with an eye-slash badge. Future streams use the game's overrides without changing the rest of the library.
- **Native Mac app**: DELOS runs in a resizable, full-screen-capable window on macOS 15 or later, with the same library,
  settings and profiles, a mouse back button and the Mac's battery in the status bar.
  During a stream, the keyboard, relative mouse and controllers go to the PC; holding Escape or pressing
  Control + Option + Shift + M opens the menu and frees the pointer. Quit, Command-Q and closing the window disconnect
  the stream first; real Mac streaming is not verified.
- **Apple TV controls**: the Siri Remote and game controllers navigate the app through the system focus engine,
  with Menu for Back and Play/Pause for context menus and the stream menu. Screens respect title-safe margins and
  readable text sizes, use system keyboard fields and keep artwork matches in their caches.
- **Mouse and trackpad in the interface**: hover focuses the item under the pointer without scrolling it into view,
  a click activates it, and a right click or two-finger click opens its menu; Mac also accepts Control-click.
  Lists and the library row scroll with the wheel or trackpad and retain momentum, and the hints show the last-used
  pointer's controls. On iPad, scrolling down over a focused cover opens game info, while upward and sideways scrolling
  remain available to the library; wheel-to-open and trackpad media browsing are not implemented on Mac.
- **Hardware keyboard**: the hint bar shows keys for every shell action, including arrows, Return, Escape, Tab for the
  side menu, O for a context menu, F for filtering or search, and [ / ] for tabs.
  Held directions repeat, while text fields and Command, Control or Option shortcuts remain available to the system.
  During a stream, Control + Alt + Shift with Z releases or grabs input, Q disconnects and C toggles the local pointer,
  with Command accepted instead of Control; right Option can act as the Windows key and mouse navigation buttons as X1/X2.
- **Full on-screen keyboard**: the stream menu's Keyboard tile opens a full keyboard on every device.
  Touch and pointer users can press several keys together; controllers move the focus with the D-pad or stick, use
  A to press, B to close, L3 for Shift, X for Backspace and Y for Space, while Apple TV accepts the Siri Remote.
  Sticky modifiers, Caps Lock, character previews and the profile's keyboard size, alignment, opacity and vibration
  settings apply. Controllers type instead of playing while it is open, and iPhone and iPad also offer the system
  keyboard under More → Open system keyboard.
- **Touch modes and Apple Pencil**: iPhone and iPad offer Multi touch, Mouse, Mouse with swapped buttons, Trackpad natural,
  Trackpad gaming and touch off, with the corresponding drag, scroll, acceleration and sensitivity options.
  Three-, four- and five-finger taps open the system keyboard, full keyboard and stream menu.
  The stream menu can change touch mode, pan and zoom the picture, and retain those choices when their Remember options
  are enabled; Apple Pencil can send pen pressure, tilt and hover or act as a mouse. These paths are not verified on a device or real PC.
- **On-screen game controls**: iPhone and iPad have a D-pad, face buttons, bumpers, triggers, sticks and menu buttons
  that accept multiple fingers and send input as controller 0.
  Use the gear to enable, move or resize controls, preview them in Settings → Controls, and toggle them or adjust opacity
  from the stream menu. They hide during controller use, support configured press vibration and controller-0 rumble
  on iPhone, and are not shown on Mac or Apple TV.
- **Controller features**: supported controllers send motion sensors, battery status and touchpad input to the PC and
  accept its light color, with gyro smoothing and optional iPhone or iPad sensors for player 1.
  Settings cover dead zone, face-button swaps, multiple controllers, touchpad-as-mouse and button combinations for
  controllers without Select or Guide; holding Start enables mouse emulation and a quick double Start opens the menu.
  Original, Soft, Kick-start and Pulsing rumble feels support live strength changes and optional device vibration,
  while DualSense feedback and trigger effects release unsupported resistance. Physical motion, light, touchpad,
  trigger and vibration behavior is not verified.
- **Controller Home button**: tapping Home opens the stream menu, while holding it sends Guide to the PC.
  Settings → Controls records an alternative menu combination, and iPhone and iPad can open the menu by swiping up
  from the bottom-edge band without sending that gesture to the game. On OS 27, a one-time notice explains when the
  system owns Home and links to the controller setting that lets DELOS use it; this is not verified on a device.
- **HDR and surround sound**: supported HDR displays and hardware decoders can request a 10-bit HDR stream through
  Settings → Stream or a game's App settings, including HEVC Main10 and AV1 Main 10 where available.
  Settings → Audio offers stereo, 5.1 and 7.1, with channels mapped to supported HDMI or AirPlay receivers and mixed down
  for fewer speakers. Streams also honor resolution scaling and the full-range video option; real HDR displays and
  surround receivers are not verified.
- **Metal renderer and upscaling**: an optional Metal renderer complements the default display-layer renderer, using
  VideoToolbox decoding, frame pacing and up to 120 Hz presentation.
  MetalFX Spatial and Sharpen only offer contrast-adaptive sharpening and optional supersampling, with fallback to
  Sharpen only when MetalFX is unavailable. Spatial is the default.
  The renderer can warn when upscaling cannot keep up; real-stream quality and GPU cost on devices are not verified.
- **Frame pacing and recovery**: Phase lock provides a low-latency choice alongside Balanced, Smoothest video and
  Balanced with FPS limit, with Balanced remaining the default.
  Warp Drive and Warp 2 request higher host frame rates rather than generating frames, and display settings control
  fit, fill, stretch and refresh-rate selection. HEVC and AV1 recover damaged references where possible, and a decoder
  that stops presenting while video still arrives requests a fresh frame; real-device pacing and recovery are not verified.
- **Launch and exit scenes**: connecting shows a hyperspace tunnel with the game's logo or title, stream format,
  connection steps and progress, then opens onto the live picture with a short arrival effect.
  B, Escape or Cancel stops only this client's attempt, even while the scene opens over the stream, and never quits
  the PC's game. Disconnecting or quitting shows an exit scene before the library returns, and reduced motion uses
  simpler fades; physical-device presentation is not verified.
- **Statistics overlays**: the stream menu's Overlay tile cycles through Off, the full panel and a compact top-center
  line, and the profile remembers its choice.
  The panel reports stream format, frame rates, bandwidth, network and host delay, missing frames, renderer and frame
  queue information, with additional latency, GPU and upscaling measurements where available.
  Unavailable measurements are omitted rather than estimated; live statistics on real streams are not verified.
- **Picture in Picture**: enable observer mode under Settings → Appearance on iPhone or iPad to keep a stream playing
  with sound in the system's Picture in Picture window when you leave DELOS.
  Held inputs are released and no input is sent to the PC while observing; restoring the window returns control, while
  closing it disconnects. Mac keeps streaming in its regular window and Apple TV has no automatic observer setting;
  physical-device behavior is not verified.
- **External displays**: Fully External Display Mode in Settings → Display moves a stream and its menu to an attached
  monitor or TV, or another Mac screen. The iPhone or iPad screen turns black and remains a touch surface for the stream;
  ending the stream brings it back, and unplugging the display disconnects. Real external-display behavior is not verified.
- **Link test and bitrate recommendation**: Settings → Stream offers Test link under bitrate to measure the PC
  connection with Vibepollo's network probe, with progress and B to cancel.
  Results are kept per PC and network type, and the bitrate help and App settings explain the recommendation.
  Nothing changes until you choose Use recommended bitrate; this is not verified against a real PC.
- **Live bitrate and clipboard support**: the streaming connection can request another bitrate from Vibepollo or Apollo
  and report whether the PC accepted it.
  Smart Clipboard Sync sends this device's clipboard at stream start and fetches the PC's on Disconnect, with feedback
  and a Hide clipboard content option. Dedicated stream-menu rows for bitrate changes and clipboard actions are not
  present, and these paths are not verified against a real PC.
- **Diagnostics and problem reports**: Settings → About can keep a rolling diagnostic log and show debug information
  about the device, displays and controllers, plus vibration tests and a rumble laboratory whose edits become a Custom feel.
  After a crash, hang or failed stream, a card offers to report it using a log cleaned of addresses, names, IDs and keys,
  then opens a prefilled GitHub draft; nothing is sent without you.
  Logs can be previewed, shared, copied, cleared or saved to Files on iPhone and iPad and Downloads on Mac, with upload
  when the build supplies a report service. Apple TV cannot save, share or copy the log or open the draft, and real-device reporting is not verified.
- **Links and shortcut files**: opening an `art://` link can pair a PC, open its library or start a game, and an `.art`
  shortcut can start its game. External requests ask for confirmation, wait for a sleeping PC and never quit another
  running game; unknown PCs or games get an explanation instead. Requests arriving before profile setup wait for it
  to finish, and physical-device handling is not verified.
- **App identity and languages**: DELOS has its own icon for iPhone, iPad, Mac and Apple TV, including dark and tinted
  variants where supported, and interface text in ten languages.
  iPhone and iPad offer a Language action in About that opens system Settings, while missing translations fall back to
  English. Controller hints use the complete Xbox, DualSense, DualShock 4 and Joy-Con symbols, and keyboard, mouse
  and trackpad hints have matching symbols; physical-device language switching and glyph rendering are not verified.
- **Development and troubleshooting tools**: debug builds record stream and animated-artwork performance in diagnostic
  logs so frame delivery, decoding, GPU work, thermal state and artwork playback can be investigated.
  An offline demo supplies sample games and artwork for simulator walkthroughs without touching real PCs, pairing or user data.
  The repository includes contribution, security and third-party records, commit checks and release-tag-only CI.
  Automated checks also cover missing translations, platform-specific wording, glass surfaces and documentation links.
- **Background progress**: artwork downloads and game-info lookups show a glass progress pill above the button hints,
  with the current task, completed count and progress bar. You can see what is still loading without leaving the library.
- **Streaming and stream menu**: starting or resuming an app opens a full-screen stream with controller, keyboard,
  mouse and touch input, and a failure offers Retry or a return to the library.
  The stream menu groups Resume, Disconnect, Quit and other actions in a glass dock, with additional pages and popovers
  for controls that need them. Opening the menu releases captured input, and closing it returns control to the game;
  real-stream behavior is not verified.
- **Swipe between PC and PlayStation**: on the start screen a finger can drag the PC and PlayStation pages sideways like
  the game info gallery. The pages follow the finger, the PlayStation background fades in with the drag and the colors and
  tab switch halfway; letting go settles on the nearer page, or on the one a quick flick points to.

### Changed

- **Touch settings in Settings**: on iPhone and iPad, Settings → Controls shows the touchscreen settings: Mouse and touch
  has the touchscreen mode, trackpad and touch sensitivity and zoom memory, and an On-screen controls section has the
  virtual gamepad options. Apple TV and Mac, which have no touchscreen, hide them; the Mac keeps the trackpad rows, which
  tune its trackpad's scrolling. A touchscreen mode picked in the stream menu now stays for the next streams; the
  "Remember mouse mode" switch is gone.
- **Higher frame rates**: Frame rate also offers 144, 165 and 240 FPS on a display that reaches them, or on any display
  with Show all frame rates. A 144, 165 or 240 Hz display's own rate keeps its Native label.
- **Settings grouped by topic**: every Settings tab now lists its rows in sections of related items: for example
  Controls has Controllers, Rumble, Motion sensors, Mouse and touch, Physical keyboard,
  On-screen keyboard, Send keys and Clipboard, and About puts the language next to the version. HDR sits in Stream →
  Video right under the codec, as part of the stream's format. No setting changed its value or behavior.
- **Focus-first touch**: the first tap on an unfocused library cover selects it and shows its background and info;
  tapping the focused cover starts or resumes it. Settings rows likewise use the first tap for focus and help, with
  switches and choice arrows keeping their own actions. Pointer clicks still activate immediately because hover
  already focused the item; physical-device behavior is not verified.
- **Navigation and spacing**: Up and Down go to the first visible item of the new row rather than the nearest item,
  while returning to the library restores the cover you left.
  Artwork grids, avatars and search letters keep their column, and a missing or empty library leaves focus on the
  navigation rather than nowhere. Rings, glows and enlarged items keep clear of their neighbors, including wrapped
  tags, badges, links and filter rows.
- **Glass surfaces**: translucent panels, badges and pills blur what is behind them, including cover badges, search
  keys, popovers and stream-menu cards.
  Game info uses tinted surfaces where its background is already blurred, avoiding a separate glass blur on every chip.
  The viewer's dock remains real glass over screenshots and moving video.
- **Press, hover and motion**: taps, clicks and controller activation share one squeeze and feedback cue that starts
  as soon as you press, with no duplicate sound on Back or Cancel.
  Small pointer targets without a focus ring brighten and lift on hover, while other items take the normal ring.
  Covers have a light sweep, icons change between outline and fill, values and chevrons respond to changes, and reduced
  motion keeps the interface still or uses fades.
  Interface sounds follow media volume without changing an active stream's audio mode; hardware mixing and silent-switch behavior are not verified.
- **Game info motion** ([#27](https://github.com/DELOS-STREAM/DELOS-apple/issues/27)): the cover and page settle with
  gentler springs, with one positional overshoot instead of the cover's size stretching.
  Rating arcs ease past their final position once while the numbers count up without passing the score, and tags and
  age badges appear in sequence. Read the story fades the text at its expanding edge, and reduced motion replaces
  the flights with fades.
- **Game info background** ([#32](https://github.com/DELOS-STREAM/DELOS-apple/issues/32)): scrolling zooms and drifts the
  game's background and animated lines together while a deeper, darker and more saturated blur fades over them.
  Text shading stays in place, and media browsing keeps the game's background instead of swapping in full-screen
  media images. Returning to the top restores the original dashboard appearance.
- **Side menu**: its header shows the connected PC's live state and the profile's total streaming time and last stream.
  Dragging in from the left edge brings the menu, shade and blur with your finger; release far enough or flick to open,
  and drag left to close. On iPad and Apple TV the floating glass panel keeps equal safe-area gaps and enters from the
  left, while reduced motion uses simpler transitions; physical-device presentation is not verified.
- **Settings choices and search**: tapping a choice opens its complete value list, while a slider opens arrows, a
  draggable track and a value you can type; entered values are checked and kept within range.
  Settings remembers its last tab, long labels and help scroll when needed, and reduced motion leaves help manually scrollable.
  Search has its own screen, keeps results in Settings order and returns to the previously focused row when you go Back.
- **Display-shaped resolutions and upscaler sizes**: non-widescreen displays offer familiar resolution levels in the
  panel's own shape alongside 16:9, Native and Custom choices, so a stream can fill the display without black bars.
  On iPad, Native means the whole panel; iPhone keeps a separate fullscreen variant where its cutout requires one.
  Settings, App settings, the stream menu and statistics show the stream and upscaled sizes, and supersampling choices
  remain available even when the current level cannot fit.
- **Network and decoding settings**: metered bitrate applies on expensive networks and in Low Data Mode, with a lower
  default unless you set it yourself, and Wi-Fi keep-alive maintains traffic during a stream.
  Asynchronous decoding controls whether VideoToolbox decodes ahead, and fractional custom frame rates are sent to the
  PC exactly as selected. Physical-device and real-PC behavior is not verified.
- **Picture placement and text input**: Top center display places an unfitted picture at the top and keeps touch
  mapping aligned, whether you use Fit or Fill.
  Commit-text input sends system-keyboard text as text; turning it off sends individual US-layout key presses for
  games that expect them. These options are not verified on a device or real PC.
- **VoiceOver**: interactive items are announced as labeled buttons rather than stray icon characters, settings read
  their values and adjustable controls respond to VoiceOver swipes.
  Selected items announce selection, open menus and dialogs keep accessibility focus inside, and the escape gesture
  goes Back. Toasts announce their localized messages with error priority, without changing their appearance;
  physical-device VoiceOver delivery is not verified.
- **Compact layouts and long text**: narrow windows lay out the library top-down, keep another cover visible and move
  streaming-time information above badges when necessary.
  Profile names truncate before the status cluster, placeholder cover titles fit their space, and overflowing titles,
  badges, menu rows and values scroll with a faded edge rather than disappearing into an ellipsis.
  The problem-report card is wider and centered.
- **Clearer choices and wording**: familiar frame-pacing and codec choices come first, with Warp modes at the end and
  the GPU-impact badge using a chip symbol.
  System prompts, the Mac copyright and per-app CUSTOM labels are localized, and setting help describes the actual
  decoder and upscaler behavior. Stored legacy pacing and upscaler choices migrate to supported modes, and streams
  no longer ask GeForce Experience to optimize the game's settings.

### Removed

- **MetalFX Temporal and Neural upscaling**: the upscaler offers MetalFX Spatial and Sharpen only. Temporal and Neural
  cost much more GPU time and are gone; a stored Temporal or Neural choice becomes Spatial.
- **Settings that do not apply**: options without a working meaning on these devices have been removed, including
  orientation toggles, unused decoder controls, layout-dependent keyboard choices and unported virtual-key import/export.
  Supported on-screen controls remain available, and old Fast V-Sync selections become Balanced.
- **Redundant second-display choice**: the old Automatic, External display and Part of the device selector has been
  removed because it did not change behavior. Use Fully External Display Mode for a connected monitor or TV.
- **Legacy reference app and dependencies**: the old Moonlight reference app, its legacy interface and unused prebuilt
  media libraries and submodules have been removed. DELOS uses its current Swift app and streaming stack, with inherited
  per-push workflows and bot configuration removed in favor of release-tag-only CI.

### Fixed

- **PlayStation HDR brightness**: a console sends HDR video without mastering information, which reached the screen
  unmapped and far too bright. Such pictures are now treated as a 1,000-nit HDR10 master, so the system maps them to
  the screen's brightness range; this applies to any host that sends no HDR metadata.
- **PlayStation stream smoothness**: a console sends no capture time with its frames, so frame pacing used their
  arrival times and passed the network's jitter to the screen. Console frames now follow an even clock built from
  their frame numbers, and pacing absorbs the jitter as it does for a PC.
- **PlayStation connection loader**: the loader froze on one line for the whole console start. It now tells waking
  the console and opening the Remote Play session as separate steps, and the launch tunnel shows the four PlayStation
  button shapes while a console connects.
- **DELOS Tide on PlayStation and 60 fps games**: Tide judged every other frame of some 60 fps games an encoder repeat
  and replaced real frames with predicted ones, costing GPU time without smoother motion. Only pictures that almost
  did not change count as repeats now, and the statistics log how many were set aside.
- **PlayStation controller rumble**: during a console stream the DualSense never vibrated, while the adaptive triggers
  worked, because the controller's vibration engine failed to start next to the stream's sound. It now starts for
  vibration only. Console rumble also uses the strongest level of each haptic unit, a felt minimum and an 80 ms hold per
  level. Over Bluetooth this is rumble, not the controller's fine haptics.
- **PlayStation stutter after a lost frame**: one frame lost on the network froze the picture for about a second,
  until the console sent a fresh keyframe. The following frames now refer to an older picture that already arrived and
  the stream continues while the keyframe is on its way; only when that is impossible does the picture wait.
- **Sound after a notification**: a notification or another interruption could silence a stream for good when the
  system never reported its end. Sound now comes back when the app is active again or the interruption ends, and a
  stopped audio engine is restarted within a second unless a call holds the audio. A console stream's sound buffer
  also starts over cleanly after a gap.
- **DELOS Tide on fast camera pans**: Tide lost track of motion faster than about 30 pixels per frame and the extra
  picture looked like a copy of the last one. It now searches a wider range first, so pans move half way between real
  frames while the HUD stays still.
- **Cover swipes and flights** ([#24](https://github.com/DELOS-STREAM/DELOS-apple/issues/24),
  [#25](https://github.com/DELOS-STREAM/DELOS-apple/issues/25)): horizontal finger drags scroll the library again, and
  a cover focused by a tap can immediately be swiped up. The cover follows a rubber band without being clipped, and
  opening or pulling game info closed continues from the finger's position, appearance and speed instead of jumping.
  The flight back lands on the resting card, with badges already in place and a held finger showing the pressed state.
- **Matching cover and media pictures** ([#28](https://github.com/DELOS-STREAM/DELOS-apple/issues/28)): opening game info
  keeps the card's actual picture in flight instead of briefly showing placeholder art while the portrait cover loads.
  Media tiles retain their picture proportions and parallax rim when entering or leaving the viewer, so they no longer
  grow at landing. A Steam trailer now starts with its tile's own still, and cached incoming pictures are available
  immediately instead of waiting for a task that could leave a black frame.
- **Viewer browsing stability**: finishing a swipe no longer commits a stale destination after another browse or
  a close, and further browse input waits until a committed slide lands.
  An iPad trackpad scroll locks its axis at the start, so a vertical scroll cannot suddenly jump sideways; cancellation
  returns the picture instead of browsing. Native-video snapshots render away from the main thread, and swipe movement,
  dock hints and synchronized background scrolling do less work in the surrounding interface; device smoothness is not verified.
- **Viewer dock and header** ([#28](https://github.com/DELOS-STREAM/DELOS-apple/issues/28)): the dock keeps round corners
  when changing between video and screenshot controls, and its focus ring is immediately on the selected control.
  Long galleries show a manageable window of page dots without overlaps, long trailer titles scroll while focused,
  and the timeline's white playhead stays visible.
  The top bar stays out of the full-screen viewer, duplicate back buttons are gone, and game info's remaining back
  button enters and leaves with the brand.
- **Trailer preview failures**: a trailer whose preview cannot be made is remembered for the rest of the app session,
  rather than downloading the same stream segments whenever a carousel or viewer asks.
  Changing carousel items also clears the previous item's preview state, so a reused tile cannot display another trailer's still.
- **Game info focus and backdrop** ([#23](https://github.com/DELOS-STREAM/DELOS-apple/issues/23),
  [#32](https://github.com/DELOS-STREAM/DELOS-apple/issues/32)): the page's ring follows the real layout instead of
  drifting outward as the focused item grows, and it stays aligned when the row scrolls.
  The background no longer remains darkened or shrunk after returning from media, and both background layers use the
  same scroll position. Play's focus treatment appears with its button, while touch shows the swipe-up cue on the focused cover.
- **Touch and pointer distinction**: a finger tap on iPad no longer occasionally opens a context menu as though it
  were a secondary pointer click. Touch menus require a hold, the first cover tap selects it and pointer clicks still
  activate immediately. Hints and the back arrow follow the last actual input again, even with a controller connected.
- **Menu focus and layering**: a leaving screen no longer steals commands or hints from the next screen.
  On Apple TV, navigation and covers cannot take focus behind an open filter, value list, search or game menu, and
  tapping the side-menu panel does not close it. Filter sheets dim and blur the whole underlying screen and top bar,
  while the hint bar stays crisp above menus and dialogs; tapping outside the stream menu closes its popover first
  and never sends the tap to the game.
- **Popovers and entrances**: first opening a Settings, context-menu or stream-menu popover does less initial glass
  work, reducing the pauses observed in simulator checks.
  Screens and menu rows enter in their intended top-down order, with focus plates staying aligned rather than jumping
  after the text lands. Items arriving later appear in place, long value lists stay below the header and reduced
  motion avoids unnecessary movement; physical-device performance is not verified.
- **Artwork playback and downloads**: animated backgrounds avoid expensive per-frame image work and decode ahead,
  allowing the tested artwork to retain its intended pace in local benchmarks.
  Busy or temporarily unreachable SteamGridDB requests retry before failing, and removed images are hidden from
  artwork choices unless they are currently in use. Physical-device playback improvements are not verified.
- **Focus scrolling and keyboard navigation**: held directions retarget scrolling smoothly instead of repeatedly
  restarting it, and only the items whose focus changed need updating.
  Lists fade only at edges with hidden content, without cutting off focused rings or chip text, and Down from the top
  navigation restores the cover you came from. Directional focus stays within the intended row or column rather than
  jumping to unrelated items; real-device smoothness is not verified.
- **iPad controller and keyboard input**: controller directions are no longer also handled as system-interface input,
  which could leave the D-pad stuck in the library.
  Hardware keyboard arrows and scrolling keys no longer scroll lists independently of focus or count repeats twice.
  The system keyboard stays open when requested, returns interface keys when dismissed and does not duplicate
  hardware keystrokes at the PC; these fixes still need verification on a physical iPad.
- **Pointer capture during streaming**: iPad hides and, where the system allows it, locks its pointer so mouse and
  trackpad motion control the PC's cursor relatively.
  The pointer returns for menus, loading and result screens, after the stream and in the background; Mac also releases
  capture while loading. This keeps local interface actions separate from input sent to the game.
- **Layout consistency**: App settings no longer widens as its banner appears and pushes the status bar off screen.
  Circular controls keep correctly sized rings and glass, without doubled growth, excessive glow or extra row gaps.
  Search hides unrelated navigation, keeps the correct hints and restores the previous setting on Back.
- **Connection errors and retry**: pairing waits for the trusted paired state, and manual-address entry explains when
  a PC could not be added.
  Unpaired and offline libraries point to Devices, missing addresses and unavailable virtual displays get clear
  feedback, and Retry checks that the PC answers and still has the game before reconnecting.
  The start screen updates its initial focus as discovery changes, and the app includes the framework needed to start reliably.
- **Frame delivery and latency**: Phase lock no longer risks freezing a stream while releasing a frame for presentation.
  Decoding runs separately from network reception, and frame handling avoids unnecessary scanning so receiving packets
  is not held up by decoding. Metal statistics use actual presentation feedback and distinguish CPU and GPU deadlines,
  while the scheduler preserves a bounded jitter reserve. Sustained 120 fps and the effect on physical-device latency are not verified.
- **Frame-rate limits**: Balanced with FPS limit now paces against the refresh rate the display actually uses, including
  Low Power Mode or a lower-refresh display mode. The PC's cap and the presentation scheduler therefore use the same
  rate instead of disagreeing about how often a frame can be shown.
- **Returning to the library**: coming back from Settings or another screen keeps the game background, logo and cover row
  in place instead of fading the background in twice, sliding the logo in again and gliding the row from its first cover.
  Pictures are now refreshed per game, so the bulk artwork download no longer redraws every other game's pictures.
  A failed library refresh keeps the games already shown, and a list change no longer pulls the focus from the top bar back to a cover.
- **Persistent top bar**: the brand, PC name, clock, battery and network pill stay put when the screen changes; only the
  navigation buttons belong to each screen. Previously the whole bar faded out and in on every change.
- **Game info after App settings**: game info that was open before App settings or a stream opens again on return, already
  in place and without its opening sound. Input pressed while game info closes no longer reaches the screen beneath it,
  and a Similar game hidden by the library filter is ignored instead of focusing an invisible cover.
- **Settings navigation**: Manage devices, Pair a PC, the on-screen controls preview, PlayStation settings and Artwork's Back
  use the screen transition and start on their first item. Touching a Settings tab moves the focus to its first row;
  Apple TV keeps the focus on the tab with a single sound. Unavailable App settings rows no longer change with Left or
  Right.
- **Controller focus on iPhone and iPad**: Up and Down remember the item left in each row and return to it when the
  direction is reversed; the nearest item is chosen by the same beam and distance rules on every screen, and a row
  partly scrolled out of view starts at its visible edge. A second tap during a press no longer queues another action.
  Apple TV keeps the system focus engine.
- **Disconnected controllers and keyboards**: removing a controller or keyboard stops menu repeats and releases its held
  buttons, keys, sticks and emulated mouse buttons, also during a stream. Every deliberate controller input, including
  the triggers and the right stick, switches the hints to controller buttons.
- **Stream menu input and motion**: a recorded menu shortcut opens and closes the menu, and buttons still held when it
  closes stay with the menu until they are released. Reopening the dock while it closes restarts its entrance on
  Resume, and Disconnect and Quit finish the dock's exit before leaving. The console More page uses the regular row
  order, shows gyro sensitivities only when gyro aiming is on and names the microphone row correctly.
- **Frame generation in the stream menu**: changing Tide from a PC stream's menu applies to that stream only and no longer
  overrides the game's setting at the next launch; PlayStation keeps its saved choice. The tile shows Off or the
  multiplier, and the multiplier row can be changed while frame generation is off.
- **Reconnect and Try again**: Try again after a console stream fails retries the console, and a dismissed retry can no
  longer navigate later. A stream ended because DELOS went to the background shows no "host closed" message, each
  attempt waits for its own first frame, and a reconnect discards the previous attempt's bitrate results.
- **PlayStation settings and pairing**: the settings respect the screen's safe areas, use the same help panel as Settings
  with the current choice in all ten languages and offer only resolutions a console streams. Pairing keeps the saved
  account first and highlighted, and searching is a circle beside the consoles with a status dot for awake consoles.
  Video queue, packet-loss prevention, sound on device and the DualSense USB option are not offered yet.
- **Leaving the library**: the game background now fades out in place over the whole screen instead of jumping to a
  hard-edged block in the lower right and fading there. A "Still" animated background regains its full brightness after
  the library, and only the screen transition animates a screen change, so hints and the top bar keep their own timing.
- **Game info timing**: Back pressed right after opening game info is no longer undone by the opening, and the sections
  fade in after the cover lands instead of appearing at once. Artwork shows its loading state instead of a brief "no game"
  message for a game that is already matched.
- **Pairing and start**: Pair a new PC uses the add-device icon, the PIN screen tries a PC whose last known state is
  offline instead of refusing it, and Skip to home connects to the PC as a choice on the start screen does, waking a
  sleeping PC. The network warning appears on the start screen only. Looking for PCs stops after Start, Devices and
  Pair are left, saving battery and network.
- **Settings sliders and values**: a dragged slider saves its value once, when the finger lifts; the game background's
  blur and opacity still follow the finger. The blur preview stays visible while the new blur renders, a manual bitrate
  outside the allowed range shows the value actually used, and App settings works out its rows once per update.
- **Clipboard on app switching**: with Smart Clipboard Sync, switching away from a stream brings the PC's clipboard to
  this device, and returning sends what was copied meanwhile to the PC.
- **Stream details**: the stream menu no longer opens on a stream that ended while the connection test runs, popovers keep
  their content while they close, and the PlayStation microphone state belongs to the current session. Native trailers
  restore the previous audio session, the full keyboard's edge bump is not cut short, input encryption keys always come
  from the system's secure random source, and a cover animation no longer goes blank when another copy of it stops.
- **Welcome film sound**: the soundtrack resumes after Control Center or a notification interrupted it.
- **Finding a PlayStation**: on iPhone and iPad the console search no longer fails at once with a system error. The system
  refuses the network broadcast to apps without a special permission, so the search message now goes to every address of
  the device's own Wi-Fi or Ethernet network instead; a typed console address is still searched directly.
- **PC and PlayStation tabs**: switching between them cross-fades the PlayStation background over the usual one and back
  instead of cutting at once; the colors still change immediately.
- **Back from the dashboard**: with touch, a mouse or a trackpad the dashboard shows the back arrow before the DELOS logo
  and returns to the start screen; with a controller the B button does the same and the arrow stays hidden.
- **Welcome film**: the shockwave no longer shows black at the screen edges while it bends the background, and the dust
  and the film advance with every frame of the display, up to 120 per second on ProMotion screens.
- **Settings search**: the Search button sits level with the Settings title, centred between the status bar and the tabs,
  instead of right on top of the tab row.
- **Returning to the library**: coming back from Settings (or Profile, Devices) focuses the game that was focused before,
  instead of the cover nearest to the top bar's button, which was usually two games further right.
- **Gallery parallax**: in game info the pictures of the screenshots and videos row now shift with their distance from the
  middle of the screen on every tile; before, only the two tiles on the right moved and the others stayed pinned.
- **Circle labels**: the label under a focused circle on the start screen, Devices and pairing sits further down, so the
  enlarged circle's ring no longer almost touches the text.
- **PlayStation logo**: the PlayStation tab and the sign-in button show the original PlayStation logo instead of the
  earlier three-ribbon mark.
- **PlayStation settings**: rows follow the same touch rules as Settings: the first tap focuses a row and shows its help,
  a second flips a switch or opens the choices or the slider. Left and Right (controller or keyboard) change the focused
  row again, a held arrow speeds a slider up, and Options opens the row's popover; before, the arrows wrote the change
  without showing it, so for example the upscaler mode seemed stuck.
- **Resolution names**: the resolution list names the common sizes by their 16:9 shape ("1080p · 16:9") and the sizes
  fitted to the device's screen by it ("1080p · iPad aspect ratio") instead of a bare width and height.
- **PlayStation tab switch**: switching back to the PC tab fades the PC background in again instead of cutting, and the
  PlayStation page's heading and circles enter one after the other like the PC page's.
- **Connecting to a PlayStation**: a paired console could not be streamed at all: the connection ended as soon as the PS5
  sent its login message on the control channel, and the error then named a PC firewall port. Messages the stream does not
  use are now ignored, and a console failure no longer lists PC ports.
- **PIN pad focus**: the focused key of the PlayStation PIN pad is its blue fill with the key's own rounded corners; the
  bent pill-shaped ring around it is gone.

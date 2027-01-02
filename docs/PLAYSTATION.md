# PlayStation Remote Play

DELOS streams a PlayStation 5 (and, untested, a PlayStation 4) on the home network with the console's own Remote Play
protocol. The protocol is described in `docs/research/ps-remote-play-constants.md` (interoperability constants) and covered by
the cross-platform test vectors in `Packages/DelosKit/Tests/DelosPlayStationTests/Fixtures/`.

## Layers

| Target | Types | Role |
|---|---|---|
| `DelosPlayStation` | `PSCrypt`, `PSStreamCipher`, `PSECDH` | RP crypt (AES-CFB, HMAC IVs), stream keystream and GMAC, ECDH on secp256k1 (`CSecp256k1`) |
| | `PSWire`, `PSTakionPacket`, `PSFEC`, `PSFeedback` | Protobuf messages, Takion packets, Reed-Solomon FEC, controller feedback |
| | `PSDiscovery`, `PSRegistration`, `PSAccount` | Search and wake, PIN registration, PSN account id |
| | `PSControlSession`, `PSSenkusha`, `PSStream`, `PSSession` | ctrl session, network test, Takion stream, the session from wake to stream |
| | `PSVideoAssembler`, `PSHEVCReferences` | Frames from units with FEC, keyframe detection, HEVC references |
| | `Remote/` (`PSRemoteSession`, `PSNApi`, `PSNPush`, `PSStun`, `PSHolePunch`, `PSRudp`, `PSNTokenStore`), `PSRoutes` | Internet play: PSN session and signalling, STUN, hole punching, RUDP, the kept sign-in; the LAN or internet route |
| `DelosData` | `PSConsoleStore`, `PlayStationSettings` | Consoles (secrets in the Keychain), PlayStation settings |
| `DelosMedia` | `VideoOutput.submit(annexB:)`, `MicrophoneCapture` | The console's access units into the decoder, the microphone as Opus |
| `DelosUI` | `PlayStationLiveStream`, `PlayStationInput`, PlayStation shell, settings and menu | The stream steps, input mapping and screens |

## Takion UDP receive

The stream uses a connected BSD UDP socket on port 9296 with Android's `0x19000 * 4` receive buffer, marked as
interactive video (`SO_NET_SERVICE_TYPE` `NET_SERVICE_TYPE_VI`, as moonlight-common-c marks the PC stream's video socket).
A dedicated user-interactive reader drains datagrams into the serial protocol queue without waiting for FEC, video
submission, audio decoding or haptics callbacks. Sends use the same socket/source port. Stopping shuts down the socket to
wake the reader; the reader owns the final close and queued packets are discarded. A receive error (an ICMP "unreachable" of an
earlier datagram, a network that went away) is logged and reading goes on: only the silence below decides about the session.

An unacknowledged message is sent again every 200 ms for 15 s (`PSStream.maxResends`; chiaki-ng: 5 s), longer than the silence that
opens a new session: the console delivers in order, so a message given up in a shorter outage holds back every later one, keyframe
requests too. A video unit of a frame behind the newest one (16-bit distance) is dropped and counted as late: it is no loss, and it
does not change the profile. A frame that came in part counts as lost once.

Waiting datagrams form two lanes (`PSUDPSocket`): control and audio (Takion types 0 and 3: acks, messages, sound,
haptics) go ahead of video (type 2), each lane in arrival order, and every handoff block takes the most urgent one. The
protocol queue still runs one datagram per block, between its timers and controller input. The sound then leaves the
protocol queue: `Receiver` runs the jitter buffer, Opus decoding and the output ring's writer on its own `delos.ps.audio`
queue, Android's `PsConnection.AudioSource` thread. Decryption, start-code search and header parsing touch every byte of
every video datagram; they work a word at a time or through `memchr` and read only the header bytes they need, so the
queue keeps up with the console's bitrate in a debug build too. Before this, a debug build on an iPad Pro M5 spent about
330 µs per video datagram (a byte-wise keystream XOR and a full unescape of every picture), so from about 33 Mbps the
queue fell behind by up to 1 s: the picture lagged and dropped frames, the sound came in bursts the 60 ms output ring
could not hold, and acks waited behind the video.

The `PlayStation` log records the requested and effective receive buffer at startup. Every ten seconds it reports
datagrams received, maximum packet-processing time, current and peak queue depth, the longest any datagram waited in
the queue (`queue-wait-max-ms`) and the longest a control or audio datagram waited (`audio-control-wait-max-ms`).
`socket-drops=unavailable` is explicit: Darwin has no public per-socket UDP overflow counter.
Periodic frame losses alone do not prove socket overflow. Compare these counters with video-loss, audio-gap and
assembly-time lines in a device capture; a processing stall can grow the handoff queue without stopping reads. Silences
over 20 ms between datagrams, timed on the reader, are listed too: they belong to the Wi-Fi or the console, not the app.

The `Audio` log reports every five seconds while sound comes (`PS audio 5 s`): units received, units that came after
their turn (`late`), single missing units concealed, missing units jumped over, restarts after a 200 ms gap, output
underruns (gaps heard), and sound the output dropped as stale (a burst over what its ring holds) or for a full ring.

A packet may repeat earlier Opus units behind its new ones. A copy is used only for a unit that is missing and still to be played
(`ConsoleAudioJitter.offerRepeat`, counted as `repaired`); before playback starts copies are ignored, because they would fill the
start depth with older sound. The number of repeats is logged once per stream (`Audio packets: …`). Sound a stall left waiting is
caught up to the chosen start depth ([ARCHITECTURE.md](ARCHITECTURE.md), `AudioCatchUp`).

A new button event is sent again 20, 50 and 100 ms after it, with the same sequence number, until a newer event replaces it
(`PSHistoryRepeats`), besides the 200 ms timer: the console does not acknowledge button packets.

## Network figure

The statistics' Network value is the smoothed round trip of the stream's reliable messages (`PSRoundTrip`, Android's
`PsStream.onRttSample`: RFC 6298 weights, no sample from a message sent again; it starts from Senkusha's measurement). A
sample ends when the ack reached the socket, the reader's clock, as Android reads its clock on the receive thread
straight after `socket.receive`; the time the ack then waits in the protocol queue is the app's, not the network's.
A sample over 100 ms in all is logged with its source (`Round trip over 100 ms: source=network|stream-queue`, the
network part and the queue wait). A PC stream's Network value is ENet's round trip on the control stream's own socket
and thread, which video does not delay.

## Silence and reconnect

As Android's `PsConnection.watchdog` and `reconnect` (`PsConnection.kt:188-229,341-355`), `PSStream`'s 500 ms watchdog
shows the poor-connection notice after 2.5 s without a packet and, after 10 s, closes the stream and reports
`psStreamSilent`. `PlayStationLiveStream` then closes the session, forgets the console's address and Senkusha result
(`PSSession.forgetPath`) and opens a new session (3 ctrl tries) for up to 20 s, keeping the stream screen, decoder and
audio; the microphone is connected again and the console told whether it is muted. A reconnect that brings no video or audio
packet counts as quiet: the fourth quiet reconnect in a row ends the stream (`PSReconnect`). The resolution stays the player's
choice (owner, 2026-12-12). The constants are Android's `POOR_MS`, `SILENCE_MS`, `RECONNECT_MS` and `MAX_QUIET_RECONNECTS`.
The silence stops the controller's motors: a motor command holds until the next one, which a new session does not send.

A ctrl connection that ends fails a start, but not a stream that runs (`PSSession.read`): a broken network shows as silence, and
the console says on the stream when it ends it. That end (DISCONNECT after STREAMINFO) is a normal one
(`psStreamEnded(reason:byConsole:)`): the stream closes with the notice that the host closed it. A login PIN the console asks for
and a DISCONNECT before STREAMINFO are failures.

## Stop

As Android's `PsConnection.stop`, which `DelosStreamActivity`'s stop thread runs, `PlayStationLiveStream.stop` keeps its
blocking steps off the main thread: the microphone's engine and, after the session is closed, the decoder and the audio
output (`Receiver.cleanup`), whose stop waits for a restart of its engine in progress. Each step is logged with its time
(`Stop: <step> in N ms`, tag `PlayStation`), and a stop that takes longer than 2 s is logged while it hangs
(`slowStopWarning`, Android's `STOP_WARN_MS`). On the main thread, the microphone's engine stopping changed the audio
route, the audio output's restart then waited for the main thread, which waited for that restart, and the Disconnect hung
until the system ended the app (owner's iPad, 2026-12-12).

## Platform limits

| Area | Apple | Reason |
|---|---|---|
| Broadcast search | Needs Apple's multicast networking entitlement; without it (`EHOSTUNREACH`) the search message goes to every address of the device's Wi-Fi or Ethernet subnet (/22 or smaller, `PSDiscovery.searchLocalNetwork`), and a typed address is searched directly | Platform policy |
| PSN sign-in on Apple TV | The account ID is typed in | tvOS has no web view |
| Session in the background | Kept only for the system's background time (about 30 s), less 5 s, instead of Android's 5 minutes (`PsSessionPark.KEEP_MS`): heartbeats and controller state go on, pictures and sound are dropped, the microphone is muted; a return in time plays the same session again from a keyframe (`StreamController.parkConsole`, `SystemBackgroundGrace`); otherwise the session is closed cleanly and the end shows on return | iOS, iPadOS and tvOS suspend the app; a background task (`beginBackgroundTask`) is the only time granted. The Mac keeps streaming behind other windows |
| Wi-Fi channel hopping (AWDL) | Not controllable: with AirDrop, Handoff, Sidecar or Universal Control listening, the Wi-Fi radio briefly leaves the router's channel for Apple's peer-to-peer channel unless the router uses one of the channels AWDL prefers (6 on 2.4 GHz, 44 or 149 on 5 GHz). It shows as rhythmic silences of tens of milliseconds in the `UDP silences` line and as jumps of the Network value. Tip for users: put the router's 5 GHz Wi-Fi on channel 44 or 149, or turn off AirDrop (Receiving Off) and Handoff while streaming | No public API turns AWDL off or keeps the radio on one channel; the interactive-video service type is the only socket setting, and it is set ([RIPE 91 talk on AWDL](https://www.theregister.com/on-prem/2025/10/23/apples-airdrop-makes-weird-latency-spikes-for-wi-fi-wonks/1422197), [moonlight-ios #627](https://github.com/moonlight-stream/moonlight-ios/issues/627)) |
| USB DualSense settings | Not offered | GameController owns the DualSense over USB and Bluetooth; no raw USB transport is exposed here |
| Sound on device | iPhone and iPad only | A USB DualSense is an audio output only there; Apple TV has no USB and the Mac plays on the output chosen in macOS |
| Video queue | Not offered | Android's `VideoFeeder` waits up to 2, 4 or 8 frames for its decoder thread (`PsConnection.kt:697-725`); here each frame goes from the stream's receive queue straight into VideoToolbox (`Receiver.psStreamVideo` → `VideoOutput.submit`), so no frame waits and there is no queue to size |
| Frame generation | Not part of this port | Its own work item |
| Microphone on Apple TV | Not offered | No microphone input for apps |

Nothing here has been verified with a real console yet. For the reconnect that includes which errors the system reports when the
Wi-Fi goes, a connection that breaks for 5 to 10 s, and the console put into rest mode during a stream; the tests use a scripted
console (`StreamLoopbackTests`, `UDPSocketTests`).

## Controller vibration

DualSense PCM units on audio marker 2 are reduced to each channel's peak (gain 4, capped at 255). Unlike Android's USB
voice-coil path, Apple uses GameController's Core Haptics engines. Console strengths therefore have their own 25% motor
floor and an 80 ms level hold; rapid updates change the intensity of a running continuous player, not its pattern.
The PC rumble translator and presets are unchanged. Console vibration still obeys the rumble enable switch and device
fallback strength, but does not use the PC feel presets. Classic type-7 rumble takes the same console motor path.
Missing PCM units stop rumble after 100 ms (checked by the stream's existing 50 ms timer); an explicit stream/controller
stop cancels any held level immediately.

With diagnostic logging enabled, category `PlayStation` records the first valid unit of each session (even if silent),
then at most one peak-strength line per second with nonzero haptics. A short burst is included at the next timer flush.
No first-unit line means no valid PCM unit reached the reducer; classic rumble and adaptive triggers do not prove PCM
arrival. Real-device feel still needs checking on an iPad with a DualSense; these tests do not exercise physical motors.

### Raw DualSense haptics: the GameController limit

Android plays the console's haptic PCM on a USB DualSense's voice coils (`PsStream.kt:151-178`: `listener.onHaptics`
returns true and the motor fallback is skipped). GameController cannot do that on any Apple platform: a controller's
haptics are only `GCDeviceHaptics.createEngine(withLocality:)` (the installed SDK's
`GameController.framework/Headers/GCDeviceHaptics.h:37,56`), a Core Haptics engine that plays haptic events
(continuous or transient, with intensity and sharpness). It has no PCM input or path to the controller's haptic audio
channels. So on Apple the console's PCM drives the controller through that engine as strengths, Android's own fallback
for a controller without the USB path. The only other route is the DualSense's USB audio interface, whose limits on iPad
follow. Decision recorded in DELOS-apple #38 (2026-12-05).

### USB voice-coil routing constraints on iPad

Android's `DualSenseHaptics.kt:12–15,62–82,95–112` opens a device-specific 48 kHz, four-channel audio output.
It linearly interpolates signed 16-bit stereo console PCM from 6 kHz into USB channels 3–4, leaving channels 1–2
silent at unity gain. `PsConnection.kt:301–302,354–367` accepts the PCM only when that output opens;
`PsStream.kt:165–167` then skips the motor-strength fallback.

An iPad implementation must also keep a separate, audible stream-sound output. Apple's documented
[`multiRoute` category](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/multiroute)
can expose USB and wired headphones together, but **not USB and the built-in speaker**. The installed Apple
27.2 SDK's `AVFAudio.framework/Headers/AVAudioSessionTypes.h:119–128` explicitly allows the built-in speaker only
when no other eligible output is connected. The same header at lines 551–561 disallows Bluetooth A2DP in
`multiRoute`, so it does not preserve an AirPods music route either. Apple's
[audio-session guide](https://developer.apple.com/library/archive/documentation/Audio/Conceptual/AudioSessionProgrammingGuide/AudioSessionBasics/AudioSessionBasics.html)
lists USB plus headphones, HDMI plus headphones, and line-out plus headphones as supported combinations.

Apple documents an actual
[engine output channel map](https://developer.apple.com/documentation/avfaudio/routing-audio-to-specific-devices-in-multidevice-sessions):
flatten the *current* route's ports in order, silence unused destinations with `-1`, and set
`kAudioOutputUnitProperty_ChannelMap` on the output Audio Unit. That map selects channels of already active ports;
it cannot activate a speaker or AirPods port that the session category excludes. A second engine shares the same
app-wide audio session and does not remove these restrictions.

The iPadOS 26.2
[`dualRoute` mode](https://developer.apple.com/documentation/avfaudio/avaudiosession/mode-swift.struct/dualroute)
adds built-in speaker plus a secondary bidirectional route, but its supported secondary types explicitly exclude
USB. Conversely,
[`overrideOutputAudioPort(.speaker)`](https://developer.apple.com/documentation/avfaudio/avaudiosession/overrideoutputaudioport(_:))
requires `playAndRecord` and replaces the output route with the built-in speaker; it does not preserve an
independently writable USB output.

The chosen behavior is therefore **audible stream sound, with GameController rumble**. On iOS, the PlayStation
session (`PlayStationAudioRoutePolicy.setup`) uses `playAndRecord` with `defaultToSpeaker` and `allowBluetoothA2DP`
only where it is needed: with the microphone (`voiceChat` mode) or when the output is a DualSense to escape, because
Apple's speaker override requires that category (a controller plugged in during a stream switches to it). Otherwise it
plays back (`playback`, `moviePlayback`) as a PC stream does: play-and-record has a volume of its own, and in a
console stream set up that way iOS showed its own volume display next to DELOS's volume dial (owner's iPad,
2026-12-05), which the playback session of the shell keeps away. The microphone is still opened only when requested.
If the current output is USB audio whose name contains `DualSense` (case-insensitive, regardless of its channel
count), `overrideOutputAudioPort(.speaker)` moves sound to the iPad and recording to its built-in microphone.
Route changes, interruption recovery, and media-services resets recheck the *current* output. An already selected
AirPods/A2DP, Bluetooth, wired-headphones, or other non-controller output is left alone, including when selected in
Control Center after plugging in the controller. No Bluetooth input is selected to force an HFP route.

The output renderer emits silence while a rejected DualSense route is active; it does not play the game sound or
haptic PCM into the controller. The existing audio watchdog restarts playback on the corrected route. Logs in
category `Audio` record the decision, USB port channel count, and resulting route. USB voice-coil output and the
6 kHz → 48 kHz conversion are intentionally not implemented: that output conflicts with the required sound route.
With **Sound on device** off (`ps_sound_on_device`, Android's `PsPrefs.SOUND_ON_DEVICE`) the DualSense output is kept and
not silenced: the stream's sound plays on the controller, as on Android (`AndroidAudioRenderer.java:158-166`).

**Prevent packet loss** (`checkbox_prevent_packet_loss`) sends an empty datagram to the console every 20 ms from 1 s after
the start (`PSStream.ping`, Android's `PsStream.ping` and `DelosStreamActivity.backgroundPing`), through a reconnect too.

## Settings and pairing

The console resolution choices are 360p, 720p and 1080p, with console-specific help for resolution, frame rate, codec and HDR.
Choice help starts with the current value. Settings use the same safe-area spacing and help components as PC settings.
They are on the same screen as a PC's, with the same tabs, sections and pages ([ARCHITECTURE.md](ARCHITECTURE.md#one-settings-screen-for-every-platform)).
Network and internet play are sections of Stream. Android rows without a setting here (`ps_video_queue`, `ps_dualsense_usb`) are left out; see the platform limits.
Frame pacing never uses Phase lock in a console stream (owner, 2026-12-05; Android `PsPrefs.FRAME_PACING`): it needs
frame timing (a pacing timer) on the host as well, and a console has none. Warp Drive, Warp 2 and Balanced with FPS limit ask a PC for
another frame rate, and a console takes 30 or 60. `PlayStationSettings.framePacingChoices`, which the XBOX settings share, therefore offers
Fast V-Sync, Lowest latency, Balanced and Smoothest video. A stored mode that is not offered becomes the one its stream ran as when the
settings open (`migratePacing`): the two Warps Lowest latency, Balanced with FPS limit Smoothest video, Phase lock the default, Lowest
latency. `StreamScreen` maps a debug A/B mode the same way (`PlayStationSettings.framePacing`). Fast V-Sync's time stamp is when the frame
was handed to the decoder on this device (`FrameQueue.push`, `enqueued`), for a console as for a PC, as on Android
(`docs/STREAM_QUALITY.md`, Fast V-Sync, in the Android repository).

A 30 fps game may arrive as 30 frames a second under the setting of 60. A console's stream is therefore paced at the rate its frames really
arrive at, 30 or 60 (`ArrivalRate`, `VideoRenderOptions.followsArrivalRate`): Fast V-Sync locks on it, Balanced keeps its slack against
jitter, and the Judder figure counts by it. The rate goes down only after ten seconds of a steady 30, so a loading screen does not count,
and up within about a second. The display layer, which Debug info can choose, paces at the setting.
Pairing keeps a saved account as the first, primary action. Local search remains in the console row, with awake consoles
marked by a green dot and pulse. Manual address entry is available separately. A found console's state is a sentence: it shows whole, on up
to three lines, with the dot before its first word (`CircleItem(sentence:)`).
On a compact stage the step gets smaller before it scrolls (`PlayStationPairingLayout.findVariants`): first the big and the normal circles
with and without the step line, then the labels beside the circles where the row fits so, else under smaller circles in wider places, last
with the least gaps. The heading and the address pill stay whole. On iPhone Duo the circles stand in rows while those fit, then all in one row that
scrolls, large again.

The PlayStation side follows the player's theme (owner, 2026-12-27); its loader and exit stay dark in both
([The PlayStation side's theme](ARCHITECTURE.md#the-playstation-sides-theme)).

During a console stream, **More → Picture scale mode** follows Rumble intensity. The existing choice row steps through
Fit, Fill and Stretch, applies the renderer geometry immediately (including a still frame), and keeps
`list_video_scale_mode` in the PlayStation settings for the next console stream. PC settings are unchanged.

## Internet play

A port of DELOS for Android's `ps/remote/` (docs/research/ps-remote-play-internet.md there; same steps, names and numbers).
Opt-in: PlayStation settings → Network → Play over the internet signs in to PSN with the pairing sign-in screen
(`Screen.playStationInternetSignIn`) and keeps the tokens in the Keychain (`PSNTokenStore`; see SECURITY.md). Sign in once
(owner, 2026-12-12, as Android): turning it off only switches it off (`ps_psn` `enabled`) and keeps the sign-in; turning it on
again reuses it (`PSNTokenStore.turnOn`, refreshed silently near the end of the access token) and opens the sign-in screen only
when none is kept or PSN refuses the refresh (`PlayStationSettingsHelp.switchInternetPlay`). **Sign out of PSN** under the
switch (shown while a sign-in is kept, after a confirmation) deletes it, and so does a sign-in with another PSN account
whose tokens are not kept (pairing while internet play is off, or no refresh token; `PSNTokenStore.signedIn`), so internet
play never comes back on with another account's sign-in. The Keychain outlives a deleted app: a record whose
account is missing from the `ps_psn` preferences was left by an earlier installation and is deleted at the first start. The
start screen's line follows the switch (`isOn`), not the kept sign-in (`isSignedIn`). Only a PS5 uses
it. `PSRoutes.plan` picks the routes of a start: a console found on this network takes the LAN alone; otherwise, with
internet play on, the stored address first when it is on this device's subnet, then the internet; off that subnet the
internet alone. A reconnect of a LAN session never takes the internet.

Pairing a PS5 while internet play is off offers **Also play over the internet** under the sign-in button (`CheckOption`,
`PlayStationPairInternet`, a port of DELOS for Android's `PsPairInternet`; off by default, only where Sony's page opens inside
DELOS): ticked, that one sign-in pairs and keeps the tokens, so internet play is on afterwards, with the switch's toast saying
whether PSN gave a sign-in that can be kept. A ticked box hides "Continue with this account": only a new sign-in gives the tokens.

`PSInternetRoute` runs the steps (`PSRemoteStep`, each with its own loader lines and its name on the failure screen):
sign-in (refresh near the end of the token), find the console on PSN (its duid is kept per console), the PSN session with
the push WebSocket (`PSNPush`, `PSNNotifications`), STUN from the hole's own socket (`PSStun`: Google's and Cloudflare's
servers, all at once, the NAT's port step), the start command that wakes the console, the ctrl hole (`PSHolePunch`: OFFER,
connectivity checks, ACCEPT), the registration made at every connection over RUDP (`PSRegistrationRequest(internet:)`),
ctrl over RUDP (`PSRudp`; a PS5 skips one crypt counter step), the data hole and the switch to stream on it. From there
the LAN stream code runs unchanged. `PSRemoteFailure` turns an error into the reason the player reads. Closing leaves the
PSN session; its id is kept until PSN confirms, so a session a crash left behind is left at the next start. Removing a
console forgets its PSN match, and removing the last one signs out.

On a metered network (`NetworkPath.isMetered`: expensive or constrained) the stream keeps to the metered bitrate and shows how much data an hour uses
at most; Automatic bitrate on metered networks lets the console adapt below that cap. With Keep the stream when Wi-Fi
drops, a home stream that loses its LAN path is handed over to internet play.

Verified only by the package tests (loopback console for RUDP, hole punching and STUN; the shared registration test
vectors; PSN bodies and notifications with PSN answered in place): no stream over the internet has run on an Apple device.

A console session kept in the background (`StreamController.parkConsole`, PsSessionPark of DELOS for Android, also over the
internet) is taken back only on the same network and while it still streams (`PlayStationLiveStream.notTakenBack`: the
device's address as when it opened, quiet at most 5 s, a packet within 2 s). Otherwise the same stream screen opens a new
session at once, LAN first.

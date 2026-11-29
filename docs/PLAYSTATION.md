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
| `DelosData` | `PSConsoleStore`, `PlayStationSettings` | Consoles (secrets in the Keychain), PlayStation settings |
| `DelosMedia` | `VideoOutput.submit(annexB:)`, `MicrophoneCapture` | The console's access units into the decoder, the microphone as Opus |
| `DelosUI` | `PlayStationLiveStream`, `PlayStationInput`, PlayStation shell, settings and menu | The stream steps, input mapping and screens |

## Platform limits

| Area | Apple | Reason |
|---|---|---|
| Broadcast search | Needs Apple's multicast networking entitlement; without it (`EHOSTUNREACH`) the search message goes to every address of the device's Wi-Fi or Ethernet subnet (/22 or smaller, `PSDiscovery.searchLocalNetwork`), and a typed address is searched directly | Platform policy |
| PSN sign-in on Apple TV | The account ID is typed in | tvOS has no web view |
| Session in the background | Not kept for minutes | iOS suspends the app shortly after it leaves the foreground |
| USB DualSense settings | Not offered | GameController owns the DualSense over USB and Bluetooth; no raw USB transport is exposed here |
| Sound on device | Not offered | The PlayStation audio output has no preference consumer for this setting |
| Video queue, prevent packet loss | Not offered | The PlayStation stream has no consumer for these preferences |
| Frame generation | Not part of this port | Its own work item |
| Microphone on Apple TV | Not offered | No microphone input for apps |

Nothing here has been verified with a real console yet.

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

## Settings and pairing

The console resolution choices are 360p, 720p and 1080p, with console-specific help for resolution, frame rate, codec and HDR.
Choice help starts with the current value. Settings use the same safe-area spacing and help components as PC settings.
Pairing keeps a saved account as the first, primary action. Local search remains in the console row, with awake consoles
marked by a green dot and pulse. Manual address entry is available separately.

# Security policy

## Supported versions

There is no release of DELOS for Apple yet. Reports against the current `main` are handled.

## Reporting a vulnerability

Report it privately through GitHub:
[Report a vulnerability](https://github.com/DELOS-STREAM/DELOS-apple/security/advisories/new) (repository → Security →
Advisories → Report a vulnerability). Do not open a public issue and do not post details in a discussion or a pull
request.

Include the commit, the device and system version, the host software and version, and the steps that show the problem.
Remove addresses, PC names and keys from logs.

DELOS is maintained by the small DELOS team. A report is answered as soon as the team can; there is no guaranteed response
time. A fix is published with a note in [CHANGELOG.md](CHANGELOG.md), and the reporter is credited unless they prefer
not to be.

## Scope

| In scope | Out of scope |
|---|---|
| This repository: the app, its packages and build files | The host software on the PC ([Vibepollo](https://github.com/Nonary/Vibepollo), [Apollo](https://github.com/ClassicOldSong/Apollo), [Sunshine](https://github.com/LizardByte/Sunshine)): report there |
| The streaming core fork [DELOS-STREAM/Delos-common-c](https://github.com/DELOS-STREAM/Delos-common-c) | DELOS for Android: report in [DELOS-STREAM/DELOS-android](https://github.com/DELOS-STREAM/DELOS-android/security/advisories/new) |

A problem inherited from Moonlight is in scope; it is also reported upstream.

## Security model

DELOS for Apple follows the security model of DELOS for Android
([SECURITY.md of DELOS-STREAM/DELOS-android](https://github.com/DELOS-STREAM/DELOS-android/blob/main/SECURITY.md#security-model)): pairing with a
PIN that is never sent, a pinned host certificate, encrypted input. The tables below list what the Apple app itself
listens on, keeps and sends.

| Local listener | When and where | Access and lifetime | Data |
|---|---|---|---|
| Discord status on the Mac (`DiscordPresence`, client of the local Discord app's `discord-ipc-N` Unix socket, no network) | While DELOS runs on a Mac, Discord runs and the profile's Discord status row is on (on by default); not on iPhone, iPad or Apple TV | Only Discord's own socket in the user's temp folder (`/var/folders/…/T/`); the App Sandbox allows the outbound connection to exactly `discord-ipc-0` to `-9` there (entitlement `com.apple.security.temporary-exception.sbpl`, `network-outbound` only). DELOS listens on nothing and sends no token or account data | Sent: the library state, or the streamed game's name, its Steam cover address and the stream's start time, shown on the player's Discord profile; cleared when DELOS quits or the row is turned off |
| SteamGridDB phone entry (HTTP, `PhoneKeyReceiver`) | While the **Scan QR code** screen (Settings → Covers) is open; a single site-local Wi-Fi/Ethernet IPv4 address and a port the system picks | Exact path with a random 48-bit token (8 URL characters), matching HTTP Host, no cross-site form submission; stops on Back, after five minutes, or after the first successful key | The submitted key is unencrypted on the LAN. Use a trusted network; the key is not echoed or logged, is checked over HTTPS with SteamGridDB, and only a valid key is saved, in the Keychain. |

| Stored data or entry point | Where and when | Protection | Data |
|---|---|---|---|
| Apple TV Top Shelf: recently played games (`RecentGamesStore`) | Apple TV only, written when a game starts or the PC's game list changes, in the App Group container shared with the Top Shelf extension (`Library/Caches`, tvOS may empty it) | App Group sandbox; removed with the PC | Game titles, the PC's name and id, the game's 16:9 card (drawn from its wide cover or box art) and its launch link |
| Signed launch links (`LaunchAuth`, as Android's `LaunchAuth.java`) | A Top Shelf item opens DELOS with a link that carries an HMAC-SHA256 token | A random 32-byte secret in this device's Keychain (this device only); a link without a valid token still asks before it starts a game | The PC id, the app id and the game title in the link |
| PSN sign-in of internet play (`PSNTokenStore`, as Android's `PsnTokenStore`) | From the first internet play sign-in (PlayStation settings → Play over the internet) until Sign out of PSN, a refused refresh, pairing a console with another PSN account, removing the last PlayStation or deleting the app; kept but not used while internet play is off, so turning it on again needs no new sign-in; used only to reach a PS5 that is not on the local network | Keychain item of this device only (`AfterFirstUnlockThisDeviceOnly`, never synced, no user authentication); never logged; a Keychain that cannot be used counts as signed out, never plain text. Sign out of PSN (under the switch, after a confirmation), a refused refresh, pairing a console with another PSN account, or removing the last paired PlayStation deletes the tokens, the account and the console matches; turning internet play off keeps them. The Keychain outlives a deleted app: at the first start after a reinstall, a record whose account is not in the app's `ps_psn` preferences (deleted with the app) is deleted | PSN access and refresh tokens (`psn:clientapp` scope: account credentials), the PSN account id, which PSN console each paired console is, and a PSN session id until its leave is confirmed (the last three in the `ps_psn` preferences) |
| This device's client identity for PCs (`ClientIdentityStore`) | Created at the first pairing | Keychain items of this device only (`AfterFirstUnlockThisDeviceOnly`, never synced; on the Mac the login keychain) | The client certificate and its private key |
| Paired PlayStation consoles (`PSConsoleStore`) | Created at pairing; removed with the console (an undo keeps them only in the removal message) | Registration credentials in Keychain items (`AfterFirstUnlock`, never synced); names and addresses in the app's preferences | Console names, addresses and models; the registration key and session credential |
| SteamGridDB key (`ArtworkStore`) | Saved when a valid key is entered | Keychain item, never synced; never logged | The SteamGridDB API key |
| Razer Kishi V3 Pro / Pro XL haptics interface (`KishiHIDHaptics`, macOS) | When a controller named Kishi V3 Pro is used; the Razer 1532:0724/0728/0729 interface with HID usage page 0x0E is opened while plugged in | Entitlement `com.apple.security.device.usb`; opened non-exclusively through IOKit, the gamepad stays with GameController | Out: only Razer's rumble frames (output report 2, command 0x0E), nothing while idle. In: the pad's echo of each frame, used only to see whether it still answers. No personal data, nothing stored |
| Razer Kishi haptics driver and its connection (`KishiDriver`, `KishiUserClient`, iPad) | A DriverKit extension inside the iPhone and iPad app; it runs only on an iPad with an M-series chip, after the user turned it on in Settings → DELOS → Drivers, while a Kishi is plugged in. DELOS opens its connection when a Kishi rumbles and in Debug info | Matches only the haptics interface of Razer 1532:0724/0728/0729 (the gamepad stays with the system); writes only frames that pass its own bit-by-bit check of Razer's rumble frame, nothing while idle, and the silent frame when a connection closes while its rumble plays. Development signing allows any USB vendor (`driverkit.transport.usb` `idVendor` `*`, matching is by the personalities) and a connection from any app (`allow-any-userclient-access`): another app could only make the pad vibrate | Out: only Razer's rumble frames (output report 2, command 0x0E). In: the pad's echoes, only counted; the device and interface descriptors (ids and names), shown in Debug info. No personal data, nothing stored |
| XBOX sign-in (`XboxTokenStore`), in builds with XBOX play only ([docs/XBOX.md](docs/XBOX.md)); no release has it | From the sign-in with a code on Microsoft's page until Sign out, a refusal by Microsoft or deleting the app | A Keychain item of this device only (`AfterFirstUnlockThisDeviceOnly`, never synced); an item an earlier installation left is deleted at the first look. Access tokens stay in memory. No token, name, id or address is logged (`XboxLog`). Sign out does not revoke the sign-in at Microsoft | Microsoft's refresh token |
| XBOX player (`XboxProfileCache`), in builds with XBOX play only | While signed in | Names and Gamerscore in the Keychain as above; the picture as a file in the app's cache | The player's gamertag, his real name where Microsoft gives it to his own account, Gamerscore and picture |
| XBOX consoles and sessions (`XboxRecords`), in builds with XBOX play only | The consoles until they are taken off or Sign out; a session's address until the service confirmed its end, a day at most | A file in the app's sandbox (`xbox/account.json`), not encrypted, left out of backups; on Apple TV, which has no device backup, the app's preferences | Console ids, names and types; a hash that stands for the account; a random installation id; the address of a session not ended yet |
| XBOX cloud library (`xbox-cloud`), in builds with XBOX cloud play only | While signed in; the covers and the play time stay (the covers until Delete pictures) | The app's sandbox, not encrypted; all files are left out of backups (on Apple TV they are in its caches, the play time in its preferences) | Which games the account may play and what was played last, the plan and its hours, a hash that stands for the account, the public catalogue with its covers, ratings and times to beat of the games that were looked at; how long each game was played, under a hash of the account and the game; the chosen cloud server, under a hash of the account |
| PSN sign-in page (`PlayStationSignIn`, a WKWebView in a sheet) | Pairing a PlayStation and turning on internet play | A non-persistent website data store: no cookies or site data outlive the sheet | What the user types reaches Sony only |
| Stream screenshots | The stream menu's Screenshot | Saved to Photos (the DELOS album with full access, add-only otherwise); on the Mac in `Pictures/DELOS` | The picture of the game |
| Problem reports (`DiagnosticsScrubber`, `ReportUploader`) | Only when the user reports a problem | Cleaned before they leave the device: PC and console names, addresses, keys and the PSN account are removed. Builds with `DELOS_REPORTS_URL` upload the cleaned text over HTTPS to the DELOS report service ([its description](https://github.com/DELOS-STREAM/DELOS-android/blob/main/SECURITY.md#the-report-service)); otherwise the file is saved for the user to share | The cleaned diagnostic log, device details and the problem's description and call stack (a hang's as binary names and offsets) |

| Network call | When | Data |
|---|---|---|
| The DELOS metadata service (HTTPS, `DELOS_METADATA_URL`) | Game facts and artwork are looked up, in builds that have its address | Game titles and store ids |
| `www.steamgriddb.com/api/v2` (HTTPS) | Covers are looked up with the user's SteamGridDB key | The key and the game title or id |
| `github.com/DELOS-STREAM/DELOS-apple/releases/latest/download/appcast.xml`, then the disk image it names on the same release (HTTPS, through GitHub's download host) | DELOS for Mac only (not a Mac App Store or TestFlight copy), while Settings → About → Check for updates is on (the default): at start, every 15 minutes while the window is in front (never during a stream) and at Check now; the disk image only after Update | GitHub sees the Mac's IP address and Sparkle's user agent with the app's name and version; no system profile is sent. Sparkle installs an update only when its EdDSA signature matches `SUPublicEDKey` (the private key is only in the owner's keychain) and its code signature matches the running app's; it installs through its own installer service outside the sandbox (mach-lookup exception `<bundle id>-spks`/`-spki`) |
| `auth.api.sonyentertainmentnetwork.com/2.0/oauth` (HTTPS) | PSN sign-in for pairing and internet play | The OAuth client, the authorization code and tokens; Sony receives the sign-in |
| `web.np.playstation.com/api/cloudAssistedNavigation` and `/api/sessionManager` (HTTPS) | Internet play of a PS5 not found on the local network | PSN access token, the console list request, a Remote Play session, the start command and session messages carrying this device's network addresses (local, public) and ports |
| `mobile-pushcl.np.communication.playstation.net` (HTTPS), then the push server it names (`wss://<host>/np/pushNotification`) | Internet play, for the length of the connection setup and the stream | PSN access token; Sony pushes the session's notifications |
| `stun.l.google.com`, `stun1.l.google.com` to `stun4.l.google.com` (UDP 19302), `stun.cloudflare.com` (UDP 3478) | Internet play, at every connection, all at once with one server per address: up to four for the control path, up to three for the stream path | STUN Binding requests; the servers see the public IP address and port |
| The PS5 over the internet (UDP, the address and port PSN signalling gives) | Internet play | Connectivity checks (hole punching, no relay), then registration, session and control over RUDP, Senkusha and the Takion stream, with the same encryption as on the LAN |
| **The rows below: only builds with XBOX play ([docs/XBOX.md](docs/XBOX.md)); no release has it.** All HTTPS calls refuse redirects and keep no cookies | | |
| `login.microsoftonline.com/consumers/oauth2/v2.0/devicecode` and `/token` (HTTPS) | XBOX sign-in and token renewal | Client id and scopes, then the device code or the refresh token |
| `login.live.com/oauth20_token.srf` (HTTPS) | Each XBOX session, when the service asks for it | The refresh token, for a transfer token |
| `user.auth.xboxlive.com` and `xsts.auth.xboxlive.com` (HTTPS) | After an XBOX sign-in or renewal | Microsoft's access token, then the user token |
| `xhome.gssv-play-prod.xboxlive.com` and the region hosts it names, only under `xboxlive.com` (HTTPS) | XBOX streaming login, console list, session | Streaming token, console id, language, time zone, the declared device (Microsoft's web client on Windows), the connection's offer and this device's local addresses |
| `xccs.xboxlive.com/lists/devices` (HTTPS) | When the streaming service lists no console | An XBOX Live token |
| `xccs.xboxlive.com/commands` (HTTPS) | Sleep mode of an XBOX stream | An XBOX Live token, the console id, the command, a random id |
| `profile.xboxlive.com/users/me/profile/settings` (HTTPS), and the picture address it names, only under `xboxlive.com` and `s-microsoft.com` | While signed in, when the XBOX side shows, at most every five minutes, after a sign-in and on Refresh | An XBOX Live token; the picture's address gets none |
| The XBOX console (UDP, the addresses the service gives) | An XBOX stream | Connectivity checks, DTLS with the certificate checked against the fingerprint the service gave over HTTPS, SRTP media, channel messages |
| `xgpuweb.gssv-play-prod.xboxlive.com`, `xgpuwebf2p.gssv-play-prod.xboxlive.com` and the region hosts they name, only under `xboxlive.com` (HTTPS); the cloud's servers (UDP) | With cloud play: the library, the wait for a game, a cloud stream, a cloud session left by a crash | As to `xhome` and to a console, with a title id |
| `<region>.handler.control.monitor.azure.com` (TCP 443), Azure in the regions the cloud login lists (19 in December 2026) | With cloud play: while the XBOX settings are open and an account is signed in, and again when the list of servers opens with numbers older than a minute; never at the app's start or beside a stream | Up to three connections each, opened and closed: no TLS, no data, no account |
| `catalog.gamepass.com/v3/products` and `/sigls/v2` (HTTPS), and the picture addresses it names, only under `s-microsoft.com` and `xboxservices.com` | With cloud play: the library's check (while it is shown, at most every ten minutes, and on Refresh); after it the full records and covers of the whole catalogue (not on a metered network, not during a stream); a game's pictures when it is looked at | Product ids, country, language, a random id; no account and no token |
| `contentaccess.exp.xboxservices.com/all/v1` (HTTPS) | With cloud play: the plan's hours, also after a cloud stream | A Store token of the account, the country, a random id |
| The DELOS metadata service and HowLongToBeat (HTTPS), as for a PC's games | With cloud play: for the one game the player opens or rests on | The game's English name; no account |

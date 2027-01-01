# Diagnostics: logging, crash capture and problem reports

## Purpose

DELOS keeps a small log of what it did, on the device, so a problem can be reported with facts. **Nothing leaves the device
unless the user starts it**: there is no analytics, no automatic upload, no account and no token. What the user can start is
**Report** (the cleaned log goes to the report service and a GitHub draft opens), **Save the log instead**, **Share** or
**Copy diagnostic summary**. Issue #71.

## What is logged

`DiagLog` (`DelosCore/DiagnosticsLog.swift`) writes to `Application Support/diagnostics/diag-0.log` and `diag-1.log` (on tvOS, the separate, purgeable `Caches/diagnostic-state` directory):

- Two files of at most 1 MiB each. When the current file would grow past that, the older one is deleted and the current one
  becomes the older one, so the log holds 1 to 2 MiB of the newest lines.
- INFO and above in a release build, DEBUG as well in a debug build. A line is
  `2026-11-10 12:34:56.789 I/Stream [main] message`, in the device's time zone; one message is cut at 8 KiB.
- `DiagLogWriter` does the disk work on a background queue. A call formats the line and offers it to a queue of 1024 lines; a
  full queue drops the line and a later line says how many were dropped. Nothing blocks the stream, the render or the input.
- **Switch:** Settings → About → Diagnostics → **Keep diagnostic logs** (on by default, device-wide, key `diag_logs_enabled` in
  the standard defaults). Off stops new lines and the crash file; what is on disk stays until **Clear diagnostic logs** is chosen.

| Source | Tag | What |
|---|---|---|
| Process start | `App` | version, build type, build, pid |
| The app's scene | `Scene` | the app came to the front, became inactive (Control Center, a notification, the app switcher) or went to the background |
| Streaming core | `Core` | the core's own log messages (connection stages, RTSP, errors), at most 60 a second |
| Stream session | `Stream` | started, negotiated video (codec, chroma, HDR, size, rate, bitrate), encryption, start failed or cancelled, stopped, a stop that takes longer than 2 s (while it hangs and when it ends), each step of leaving a stream with its time (a console stream's stop steps under `PlayStation`), the result of a failed stream, the PC closing it |
| Stream test | `Stream`, each line starting `[stream test]` | what a guided stream test measured ([ARCHITECTURE.md](ARCHITECTURE.md#stream-test)); only while one runs |
| Toasts | `Toast` | every warning and error toast |
| Displays | `Display` | each display at the start and whenever one connects, disconnects or changes mode: the system's name, role, size, scale, refresh rate |
| Interface test | `Interface` | only when the user starts it: how smoothly each step ran, lines starting `[interface test]`, under 25 KB |
| Problems and reports | `Problem`, `Report`, `Crash` | an offer, its handling, an upload's outcome (never the link or the text), an uncaught exception |

## What the scrubber removes

`LogScrubber` (`DelosData/DiagnosticsScrubber.swift`) runs over the whole text of every report, summary and draft address after
it is built; the file on disk stays raw (it is private to the app). It errs on the side of removing. Names and addresses get a
number, the same for the same value within one report (`<ip-1>`, `<pc-2>`).

| Rule | Replaced by |
|---|---|
| PC and PlayStation console names (their own, the names given in DELOS, the console's nickname), whole words, case-insensitive, at least 3 characters | `<pc-N>` |
| Addresses, host names and MAC addresses stored for the PCs and the paired consoles | `<host>` |
| Profile names, the device's name; on the Mac the computer name and the user's short and full name | `<name>` |
| The client id, profile ids, PC ids, console ids, the PSN account id (base64, hex and its number) | `<id>` |
| The SteamGridDB API key; each console's registration key and RP key (base64, hex, the key's text) | `<secret>` |
| IPv4 and IPv6 addresses (zones, brackets, IPv4-mapped) | `<ip-N>` |
| MAC addresses | `<mac-N>` |
| URLs: user info removed, host replaced (public services such as steamgriddb.com and github.com kept), every query value replaced except small numbers, resolutions and booleans, fragment dropped | the same URL with placeholders |
| `key=value` / `key: value` for ids, tokens, secrets, passwords, PINs, authorization, serials and host names; `Bearer` / `Basic` credentials | `<redacted>` |
| Wi-Fi names (`SSID`, `BSSID`) | `<redacted>` |
| UUIDs, hexadecimal runs of 16 or more, tokens of 32 or more letters, digits, `-` and `_` | `<uuid>`, `<hex>`, `<token>` |
| User names in paths (`/Users/x`, `/home/x`, `C:\Users\x`), external volume names | `<user>`, `<volume>` |
| E-mail addresses; host names ending in `.local`, `.lan`, `.home`, `.internal`, `.ts.net`, … | `<email>`, `<host>` |

The values known only to this install are read when the report is built (`ScrubFacts` in `DelosUI/DiagnosticsModel.swift`), so a
PC added a minute ago is covered. In a build with XBOX play the consoles on the start screen are among them: Microsoft's name, the player's own and the id.

## The device block

`DeviceInfo` (`DelosData/DiagnosticsReport.swift`): DELOS version, build type and build number; the kind of device and its model
identifier; system name, version and build; chip and architecture; the Metal GPU's name; the main display's size, refresh rate
and scale; the kind of network (Wi-Fi, Ethernet, cellular; never its name); locale; the UTC offset (not the region); and a fixed
list of stream settings (codec, resolution, frame rate, bitrate, PyroWave chroma, HDR, frame pacing, variable refresh rate,
upscaler). No PC names, addresses, keys or game list.
After them comes a line `An app's own settings` for each app of the profile that overrides one of these, without its name.

## The rows in About

Settings → About → Diagnostics has, on every side and in every build, **Keep diagnostic logs**, **Report a problem** and **Save the log … instead** (only with
the report service), **Share diagnostic log**, **Clear diagnostic logs** and the testers' **Full test**, **Interface test** and **Stream test**
(`DelosUI/DiagnosticsActions.swift`). Share puts the log together on the press; its
row says Reading… meanwhile.

## Debug info

Settings → About → Diagnostics → **Debug info** (`DelosUI/DebugInfoScreen.swift`), in a Debug build only; it has the rows of About too. The panel on the right (a dock under the list on a
compact stage) shows the focused row's description and its technical details.

| Section | Rows |
|---|---|
| Device | the system and its build, the Darwin kernel (full version line in the details), the model (identifier, chip, system build), the vibration motor |
| Displays | each display, main or external |
| Diagnostics | **Full test** (the interface test, then the next PC stream is a stream test); **Interface test** (measures the interface on this device, [ARCHITECTURE.md](ARCHITECTURE.md#the-interface-test)); **Stream test** (the next PC stream compares several settings, [ARCHITECTURE.md](ARCHITECTURE.md#stream-test)); **Diagnostic log** (size and line count of exactly what Share sends; the panel previews the header, the device block and the newest 40 lines of the scrubbed text, on an Apple TV the newest 8, cut at 160 characters); **Report a problem** (above the log, so a D-pad reaches it without scrolling the preview; an Apple TV shows the draft's [QR code](#on-an-apple-tv)) and **Save the log … instead** (only with the report service); **Share diagnostic log** (on an Apple TV above the log too); **Copy diagnostic summary** (device block and last 100 lines); **Clear diagnostic logs** (both files and the shared copy); **Stream encryption** of the last stream; **Video renderer**; **Trigger test crash** (debug builds only) |
| Device haptic capabilities, Vibration test, Rumble laboratory, Rumble patterns, Rumble advanced | the device's haptic engine and the rumble translation (`DelosUI/DebugRumbleLab.swift`); on a device without a motor (iPad, Apple TV, Mac) the patterns play on the first connected controller that vibrates, and with none the presets read **No device to vibrate**; advanced edits are stored as the profile's **Custom** rumble feel, which the stream then uses |
| On-screen controls | the preview (iPhone and iPad) |
| Controllers | each connected controller (vendor, product category, motion sensors, vibration test) and continuous vibration on all of them |

Platform differences:

| | iPhone, iPad | Mac | Apple TV |
|---|---|---|---|
| Save the log | Files app, DELOS folder (the app's Documents) | Downloads | not possible |
| Share | share sheet | sharing picker | uploaded, its address as a QR code (row dimmed without the report service) |
| Copy summary | pasteboard | pasteboard | not possible (row dimmed) |
| Open the GitHub draft | browser | browser | on the phone, by a QR code |

A shared copy is written to `Caches/diagnostics/delos-diagnostic-<time>.txt`; the earlier one is removed first.

### On an Apple TV

A TV has no browser and no app to share a log with, so in a build with the report service the log goes to the phone as a QR code, on
the same page as on an Android TV (`ReportNext`, `ReportCodeScreen`, both named as there):

- **Share diagnostic log** uploads the cleaned log (the same upload as a report) and shows the code and the address of the stored log.
- **Report a problem** and the card's **Report this problem** upload the log and show the code of a **short GitHub draft**: the form,
  the area, the title and the log's link (`IssueURL.forCode`, at most 400 characters, so the code stays readable from the sofa; only the
  title is ever cut). Device, build and settings are in the log.
- A failed upload says why in a toast and nothing opens: an Apple TV cannot save the log.

**Done** and Back return to the screen, and to the row, the report was started from. A code whose upload ends after its screen was left
is not shown; the card's waits until a stream started meanwhile is over. The texts of the card and of the rows say this before anything
is sent.

### Interface haptics trial

Settings → About → Diagnostics → **Interface haptics trial** (`DelosUI/HapticsTrial.swift`, drawn by `DebugInfoScreen`), beside Debug info, in an iPhone's Debug
build only; English only.

| Section | Rows |
|---|---|
| All cues | where the haptics go now; **Strength** (0–150 %); **Sharpness** (0–200 %); **Sound**; **Held direction** (a step, then the weaker run); **Back to the design** |
| Cues | every cue: a press plays its sound and haptics, whatever the settings and controllers say, and opens its variants below it; the details list the taps as they play |

A choice counts for the whole app at once and is kept in `UserDefaults` (`debug.cueHaptics`). Each change, and a start with a choice, writes one line to
the diagnostic log: `CueHaptics: strength=… sharpness=… sound=… move=… select=…`.

## Crash capture and the report offer

Markers in `Application Support/diagnostics` (on tvOS, `Caches/diagnostic-state`) (`DelosCore/DiagnosticsCrash.swift`):

- `crash.txt` + `crash.marker`: an uncaught Objective-C exception (`NSSetUncaughtExceptionHandler`, chained) logs it, flushes the
  log and writes the name, reason, call stack and the last 200 log lines. A fatal signal (SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT,
  SIGTRAP; a Swift runtime error traps with SIGTRAP) writes the signal and the raw stack with async-signal-safe calls only, on its
  own signal stack where the system has one, then restores the previous handler and raises the signal again. The marker is
  written last: a file without it is ignored. Frames are read back as `at <symbol> (<image>)`, Swift symbols demangled.
- `session.marker`: `foreground|background pid startedAt updatedAt`, updated when the app becomes active or leaves it.
- `exits.json`: MetricKit's crash and hang diagnostics of earlier runs (iPhone, iPad, Mac), at most 16, kept until offered. A
  hang also keeps the main thread's stack from its call stack tree (`MXHangDiagnostic.callStackTree`, `HangTrace` in
  `DelosData/DiagnosticsHangTrace.swift`; `AnrTrace` of DELOS for Android), cut when it is delivered, because the tree comes only
  then. MetricKit samples the main thread while it hangs and merges the samples into a tree; the stack the thread stood in for the
  most samples is kept, innermost frame first under `Main thread (N of M samples)`, at most 60 frames (the tree read up to 50,000
  frames). Frames are unsymbolicated as the system delivers them, `at <binary> + 0x<offset into its text segment>` (the build's
  dSYM and `atos` resolve them; `???` for a binary known only by its UUID); frames of no known binary, the kernel's mostly, are
  left out as Android leaves out the `native:` frames. The system records no locks, so unlike Android there is no second thread
  holding the main thread's lock. Apple TV has no MetricKit, so no hang record.

Detection (`ProblemDetector`, `DelosData/DiagnosticsProblems.swift`), at the start and again when MetricKit delivers diagnostics:

| Case | Result |
|---|---|
| crash file | `CRASH`, summary `NSInvalidArgumentException: reason (at DelosUI.Foo.bar)` or `SIGSEGV (signal 11) (at …)` |
| MetricKit crash of another process | `NATIVE_CRASH` with the system's description (`EXC_BAD_ACCESS, signal 11 (SIGSEGV)`) |
| MetricKit crash of the crash file's process | the same crash, never a second offer |
| MetricKit hang | `HANG` (`hang of 2.5 s`), its detail with the main thread's stack |
| Apple TV (no MetricKit): previous process ended in the foreground, no crash file | `UNCLEAN_EXIT` |
| several | one offer: crash, native crash, hang, unclean exit; the newest of a kind; all count as offered |
| older than 7 days | dropped |
| a failed stream | `STREAM_FAILED`, at most once per 30 minutes |

The ledger (`diag_problems_*` keys in the standard defaults) is written at detection, so a problem is never offered twice.

**The card** (`DelosUI/ProblemOfferCard.swift`): a Liquid Glass card, 936 stage px wide (48 px from the edges on a compact stage),
in the middle of the start and home screens, only with no layer, side menu or portal up. It shows what happened, the summary and a
note on what Report does. Focus starts on **Report this problem** (A, with the GitHub mark, `Symbols.reportIssue`); left and right
move to **Dismiss**; B dismisses; with the report service a second row saves the log instead. While it shows it takes the
controller's commands (the menu button still opens the side menu); touch reaches the screen under it. On Apple TV Report is offered
only with the report service.

**Report** (`ProblemOffers.report`): builds the scrubbed report with a Problem section (full stack), uploads it when the service is
configured (toast *Uploading the cleaned log…*), else or after a failed upload saves it, shows a toast that says where the log is
and why an upload failed (no connection, no answer in time, service busy, too large, not accepted), then after 0.9 s opens the
draft in the browser ([on an Apple TV](#on-an-apple-tv) its QR code). Dismiss and Report both delete the crash files.

## The draft and the report service

The draft is `https://github.com/DELOS-STREAM/DELOS-apple/issues/new?template=app_report.yml` with `title`, `what-happened`,
`area` (`Other` or `Pairing/connection`), `device`, `build`, `stream-settings` and `logs` (`IssueURL`,
`DelosData/DiagnosticsIssue.swift`). Every free-text field passes the scrubber; the address stays under 6000 characters (`logs`
cut first, then `what-happened`, never inside an escape); the log link (`Diagnostic log: <link>` first) and the note on where the
log is are added after the scrubber and never cut. There is no `labels` parameter: the form sets `bug`, `from-app` and
`needs-triage` itself, so these labels must exist in the repository.

**Field-id contract:** `.github/ISSUE_TEMPLATE/app_report.yml` and the ids `what-happened`, `area`, `device`, `build`,
`stream-settings`, `logs` and the two `area` options are never renamed or removed; a field the app fills keeps its type; new fields
are optional. `IssueFormContractTests` checks this.

The report service is used only when the build sets `DELOS_REPORTS_URL` (Info.plist `DelosReportsURL`, see
`Config/Local.example.xcconfig`); empty means Report saves the file. `ReportUploader` (`DelosData/DiagnosticsUpload.swift`):

| Fact | Value |
|---|---|
| Request | `POST <service>/v1/reports`, `text/plain; charset=utf-8`, gzip; HTTPS only (loopback in debug builds); redirects not followed; 20 s without an answer, 30 s in all |
| Size | 128 KiB; a larger report keeps its header, device block and Problem section and loses its oldest log lines |
| Accepted answer | 201 with `{id, url[, link], expires}` where `url` is exactly `<service>/r/<22-character id>`; the service may also name `link`, the page of the DELOS site that shows the report (`https://delos-stream.com/log/<22-character id>`), and that is then the link people get |
| Failures | offline, timeout, 429, 503 `daily_limit`, 413, other 5xx, other status, malformed answer: the log is saved instead |
| Kept | 30 days; anyone with the link can read it, so it is public once the issue is submitted |

## Code map

| Path (`Packages/DelosKit/Sources/`) | Role |
|---|---|
| `DelosCore/DiagnosticsLog.swift` | the log, its writer, `StreamLogLines` |
| `DelosCore/DiagnosticsCrash.swift` | crash file, session marker, exception and signal handlers |
| `DelosData/DiagnosticsScrubber.swift`, `DiagnosticsReport.swift` | scrubber, device block, report text |
| `DelosData/DiagnosticsProblems.swift`, `DiagnosticsMonitor.swift`, `DiagnosticsHangTrace.swift` | detection, ledger, MetricKit, the hang's stack |
| `DelosData/DiagnosticsIssue.swift`, `DiagnosticsUpload.swift` | draft address, upload, the choice between upload and save |
| `DelosUI/DiagnosticsModel.swift` | start-up, device facts, export, toasts, `ProblemOffers` |
| `DelosUI/DebugInfoScreen.swift`, `DebugRumbleLab.swift`, `DiagnosticsRows.swift` | Debug info |
| `DelosUI/HapticsTrial.swift` | Interface haptics trial |
| `DelosUI/ProblemOfferCard.swift` | the card |
| `DelosData/ReportCode.swift`, `DelosUI/ReportCodeScreen.swift` | where a finished report goes on; the QR code page of an Apple TV |

## Verification

Automated: `swift test` in `Packages/DelosKit` (`DiagnosticsLogTests`, `CrashFileTests`, `DiagnosticsScrubberTests`,
`DiagnosticsReportTests`, `ProblemDetectorTests`, `HangTraceTests` with a sample call stack tree, `IssueURLTests`,
`IssueFormContractTests`, `ReportCodeTests`, `ReportUploadTests` against a URLProtocol stand-in service, `RumbleLabTests`,
`AboutRowsTests`).

On a device with a debug build: Debug info shows a size and the preview; Share, Copy and Clear work; Keep diagnostic logs off keeps
the size; **Trigger test crash** closes DELOS and the next start shows the card once; Report saves the file and opens the draft
(with `DELOS_REPORTS_URL`: uploads, and the draft starts with the link); a failed stream offers the card after Back to library.

In the Apple TV simulator (2026-12-22, English and German): Report a problem, the card's Report and Share diagnostic log uploaded to
the deployed service, each code read back from a screenshot, Done and Back.

### Not verified

- None of the rest was run on a device or simulator: layout, focus and touch of Debug info and the card, the share sheet, saving
  to Files and Downloads, the browser draft, haptics and controllers.
- A real crash through the signal handler, MetricKit delivery (a real hang's call stack tree), the form rendered on GitHub.
- The scrubber does not remove game titles, and names shorter than three characters are not recognised.

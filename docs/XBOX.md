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

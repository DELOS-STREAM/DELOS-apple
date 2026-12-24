# Contributing to DELOS for Apple

Thanks for your interest. DELOS for Apple is at an early stage and is maintained by the small DELOS team, led by
[@Meitoncz](https://github.com/Meitoncz). The permanent rules are in [docs/ENGINEERING_RULES.md](docs/ENGINEERING_RULES.md);
this page says how to take part.

## Reporting bugs and ideas

Open an [issue](https://github.com/DELOS-STREAM/DELOS-apple/issues). Search existing issues first. Problems of the Android
app belong to [DELOS-STREAM/DELOS-android](https://github.com/DELOS-STREAM/DELOS-android/issues); problems on the PC side belong to
[Vibepollo](https://github.com/Nonary/Vibepollo), [Apollo](https://github.com/ClassicOldSong/Apollo) or
[Sunshine](https://github.com/LizardByte/Sunshine). Remove IP addresses, PC and account names from logs and screenshots.

## Security problems

Do not open a public issue for a vulnerability. Report it privately as described in [SECURITY.md](SECURITY.md).

## Tests

A bug fix comes with a regression test that fails without the fix; new logic comes with tests. Where a test cannot reach
the code (behaviour that needs a device), say so in the commit body with a line `No test: <reason>`.

| Command | What it checks |
|---|---|
| `python3 tools/docs/check_links.py` | Relative links and anchors of the Markdown files |
| `python3 -m unittest discover -s tools/docs` | The tests of the link check |
| `python3 tools/ui/check_glass.py` | Every translucent surface of the interface is Liquid Glass (docs/ARCHITECTURE.md, "Glass") |
| `python3 -m unittest discover -s tools/ui` | The tests of the glass check |
| `python3 tools/effects/check_effects.py` | Every costly effect of the interface has a decided light look for older Apple TVs (docs/ARCHITECTURE.md, "The light look") |
| `python3 -m unittest discover -s tools/effects` | The tests of the effects check |
| `sh tools/hooks/test-commit-msg.sh` | The tests of the commit message hook |

## Commit messages and branch names

The same convention as DELOS for Android, described in its
[CONTRIBUTING.md](https://github.com/DELOS-STREAM/DELOS-android/blob/main/CONTRIBUTING.md#commit-messages): Conventional Commits
with a subject of at most 72 characters, `[skip ci]` as the last line of the body on `main`, and Conventional Branch names
such as `feature/1-swift-skeleton`. Two hooks check both; enable them once per clone:

```sh
git config core.hooksPath tools/hooks
```

## Principles

- Controller first. Every screen must be usable with a game controller; touch works too.
- No confirmation dialogs in normal flows.
- Visual changes start as a prototype or a discussion in an issue, before code. DELOS for Android is the visual reference.
- The app is called DELOS in every language: the name is never translated or inflected.
- DELOS is GPL-3.0. By contributing you agree your work is released under the same license.

## Parity with Android and Linux

DELOS for Android, Apple and Linux share the organisation Project [DELOS Roadmap](https://github.com/orgs/DELOS-STREAM/projects/1).
A feature or fix is built and merged on Android first, then ported here 1:1. Parity is tracked per feature: one
`Parity: <feature>` issue in DELOS-android (label `parity`, view "Parity") with the Project fields Android, Apple and Linux
(Done, Missing, Partial, N/A). Every merged user-visible feature or fix on any platform creates or updates its Parity issue
in the same step: the fields are set, every Missing or Partial platform gets a task issue in its repository attached as a
sub-issue, and when an Apple port lands its sub-issue is closed with the commit and the Apple field flips to Done.

## Versions

DELOS has one version on every platform (owner, 2026-12-12): DELOS for Apple, Android and Linux release under the same
number, and Android sets it (DELOS-android `docs/VERSIONING.md` holds the policy). The first release of DELOS for Apple is
1.7.0. `Config/Version.xcconfig` holds `MARKETING_VERSION` (the version, for example `1.7.0`) and
`CURRENT_PROJECT_VERSION` (the build number, Android's `versionCode`: MAJOR × 10000 + MINOR × 100 + PATCH, so 1.7.0 is
`10700`). App Store Connect needs a higher build number for every upload; a second upload of the same version appends a
counter (`10700.1`, `10700.2`). A version bump happens only when the owner announces a release.

## Pull requests

Please discuss in an issue first: the app is being written from scratch, and most areas are not settled yet. Keep pull
requests small and focused. A new dependency or binary needs its origin, version, license and checksum recorded in
[docs/THIRD_PARTY.md](docs/THIRD_PARTY.md).

## AI tools

The maintainer works with AI coding agents and reviews all changes. If you use AI tools for a pull request, you are
still responsible for understanding and testing what you submit.

Team members test their branches on their own devices through internal TestFlight: [docs/INTERNAL_TESTFLIGHT.md](docs/INTERNAL_TESTFLIGHT.md).

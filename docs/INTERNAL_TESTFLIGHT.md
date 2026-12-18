# Internal TestFlight builds

How a DELOS team member (and the coding agent working for them, e.g. Codex) gets a build of their branch onto their own
iPhone, iPad and Apple TV through internal TestFlight, without a Mac and without the team's certificate. Owner's decision,
2026-12-18.

## Who can use it

| Need | Where |
|---|---|
| Internal tester | An App Store Connect user of the DELOS team (Users and Access), in the app's **Internal Testing** group with automatic distribution |
| Starting a build | Push access to `DELOS-STREAM/DELOS-apple` |
| Signing | Nothing on your side: the workflow signs with the team's Apple Distribution certificate from the `testflight` environment's secrets |

The team is an Individual Apple Developer account: its members cannot get certificates or profiles, so they cannot sign
or upload from their own Xcode. The CI workflow does it for them.

## One-time setup (tester)

1. Accept the App Store Connect invitation (the e-mail is valid for 3 days).
2. Install TestFlight on the iPhone, iPad and Apple TV and sign in with the Apple Account of the invitation.

## Getting a build

1. Work on your own branch as usual, named `<type>/<description>` (`feature/tvos-frame-pacing`), commits per
   [CONTRIBUTING.md](../CONTRIBUTING.md) with `[skip ci]` as the last body line.
2. Merge it into `release/testflight` with a merge commit whose message has **no** `[skip ci]`; GitHub skips a push whose
   head commit has it:

   ```sh
   git fetch origin
   git switch release/testflight
   git pull --ff-only
   git merge --no-ff origin/feature/tvos-frame-pacing -m "build: internal TestFlight of feature/tvos-frame-pacing"
   git push
   ```

3. The workflow **TestFlight (internal)** (`.github/workflows/testflight-internal.yml`) builds iOS and tvOS on a GitHub macOS
   runner, signs, re-signs (`tools/resign-ipa.sh`) and uploads with the App Store Connect API key
   (`tools/ci-testflight-internal.sh`). Its log is under the repository's Actions.
4. App Store Connect processes the build (usually 10–30 minutes); TestFlight then offers it on every device of the internal
   testers.

The build number is the version's base and 1000 + the workflow's run number (`10700.1003`), so it never collides with the
owner's manual uploads (`10700.1`, `10700.2`, …).

## Rules

- `release/testflight` is a build trigger, not a development branch: never commit on it directly, only merge into it.
- Builds go to internal testers only. External TestFlight and App Store releases stay with the owner
  (`tools/release-testflight.sh`, [BUILDING.md](BUILDING.md), "Releases").
- Never print, copy or change the `testflight` environment's secrets; only the owner manages them.
- The Kishi DriverKit driver is not embedded (`DELOS_EMBED_KISHI_DRIVER=NO`) until Apple approves its entitlements
  (DELOS-apple#89).
- A change to the app still follows the project's rules before it is merged into `main`: Android first, then the 1:1 port
  ([ENGINEERING_RULES.md](ENGINEERING_RULES.md)); an internal build is for testing, not a merge.

## When it fails

| Symptom | Cause |
|---|---|
| No run starts | The pushed head commit contains `[skip ci]`, or the push did not go to `release/testflight` |
| "Signing identity" step fails | The certificate secret expired or was replaced: tell the owner |
| Export fails: "No profiles for 'io.github.meitoncz.delos'" | The App Store profiles in the secrets `PROFILE_IOS_BASE64`, `PROFILE_TVOS_BASE64`, `PROFILE_TOPSHELF_BASE64` ("DELOS iOS / tvOS / TopShelf tvOS App Store CI", valid until 2027-12-16) expired or no longer match the certificate: the owner renews them and the secrets |
| Upload rejected 90035 | `resign-ipa.sh` did not run on that ipa (see [BUILDING.md](BUILDING.md), "What went wrong") |
| Upload rejected: build number used | Two runs uploaded the same number; push again (a new run number) |
| Build in TestFlight but not on your device | You are not in the Internal Testing group, or its automatic distribution is off: tell the owner |

# Play Store Release Runbook

## Secure Release Build Prerequisites

- Configure signing through one of these secure paths:
  - `android/key.properties` (local only, never committed)
  - `ANDROID_KEYSTORE_*` env vars (CI/CD)
- Configure release monetization/billing/security values through one of:
  - `android/release.properties` (local only, never committed)
  - release env vars in CI/CD
- Required release config keys:
  - `ADMOB_ANDROID_APP_ID`
  - `ADMOB_ANDROID_BANNER_AD_UNIT_ID`
  - `ADMOB_ANDROID_REWARDED_AD_UNIT_ID`
  - `ADMOB_ANDROID_APP_OPEN_AD_UNIT_ID`
  - `REMOVE_ADS_PRODUCT_ID`
  - `BILLING_BACKEND_BASE_URL` (HTTPS)
  - `BILLING_BACKEND_SIGNING_PUBLIC_KEY_B64`
  - `BILLING_BACKEND_TLS_PINS`
  - `PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER`
  - `EXPECTED_RELEASE_SIGNING_CERT_SHA256`
- Optional secure support backend keys (if support backend mode is enabled):
  - `ISSUE_REPORT_ENDPOINT` (HTTPS)
  - `ISSUE_REPORT_AUTH_SESSION_ENDPOINT` (HTTPS, same host/port as issue endpoint)
  - `ISSUE_REPORT_TLS_PINS`
- Optional secure sync backend keys (if cloud sync is enabled):
  - `SYNC_ENDPOINT` (HTTPS)
  - `SYNC_AUTH_SESSION_ENDPOINT` (HTTPS, same host/port as sync endpoint)
  - `SYNC_ALLOWED_ENDPOINTS` (optional extra HTTPS allowlist entries)
  - `SYNC_TLS_PINS`

`scripts/build_android_release.ps1` validates these values and forwards configured support/sync keys to Flutter via `--dart-define` for release builds.

Recommended local release command (from repo root):

```powershell
.\scripts\build_android_release.ps1
```

Equivalent manual Flutter commands:

```powershell
.\scripts\flutter_ascii.cmd build appbundle --release --obfuscate --split-debug-info=build/symbols/aab
.\scripts\flutter_ascii.cmd build apk --release --obfuscate --split-debug-info=build/symbols/apk
```

## Versioning Gate

- Source of truth: `pubspec.yaml` `version: <versionName>+<versionCode>`.
- `versionCode` must be incremented for every Play upload.
- Keep Android local Flutter version fields synchronized (`android/local.properties`) when running local release builds.
- Recommended command (`.\scripts\build_android_release.ps1`) now enforces version sync and injects explicit `--build-name`/`--build-number`.

## Internal Testing Gate

- Build a signed release `aab` with production `ADMOB_ANDROID_APP_ID`, `ADMOB_ANDROID_BANNER_AD_UNIT_ID`, `ADMOB_ANDROID_REWARDED_AD_UNIT_ID`, and `ADMOB_ANDROID_APP_OPEN_AD_UNIT_ID`.
- Upload to the Play internal track first, not production.
- Run one real-device purchase + restore smoke test against the internal track artifact before any wider rollout.
- Execute `docs/INTERNAL_TRACK_BILLING_SMOKE_TEST.md` and attach evidence.
- Required billing outcomes before public rollout:
  - same Google account restores Remove Ads on a second device
  - different Google account does not restore
  - owner remains ad-free after relaunch/foreground while non-owner still sees ad gate
- Confirm the in-app support email and issue reporting flow work on a physical Android device.
- Verify these flows on at least 3 real devices:
  - app-open ad appears once on true cold start
  - app-open ad does not repeat on quick app switch/resume
  - onboarding
  - permissions and protection enablement
  - create quiz
  - generate quiz
  - take a quiz
  - locked-app unlock flow
  - notes
  - statistics
  - source file quiz sets
  - Smart Quiz Preview
  - offline quiz review flows
- Export and review Play pre-launch report results before moving forward.

## Closed Testing Gate

- Expand testing to low-end, mid-range, and recent Android devices.
- Minimum recommended matrix:
  - Android 8/9 low-end device, 3 GB RAM
  - Android 11/12 mid-range device, 4-6 GB RAM
  - Android 13/14 recent device, 6 GB+ RAM
- Run a 30-minute soak session that includes:
  - repeated app background/foreground cycles
  - repeated locked-app launches
  - repeated quiz generation and preview edits
  - note creation, edit, deletion, and reopen
- Review crash, ANR, and support reports before opening staged rollout.

## Staged Rollout Gate

- Start at 5%.
- Hold for at least 24 hours while monitoring:
  - crash reports
  - ANRs
  - support reports
  - ad flow failures
  - locked-app unlock failures
- Increase only if the rollout remains stable:
  - 5% -> 20% -> 50% -> 100%
- Pause rollout immediately if:
  - crash-free sessions drop materially
  - unlock flow fails
  - ads block quiz generation incorrectly
  - pre-launch or support reports show repeated device-specific failures

## Physical Device QA Matrix

| Device class | Android | RAM | Status | Notes |
| --- | --- | --- | --- | --- |
| Low-end phone | 8/9 | 3 GB | Pending | Check lag, cold start, keyboard, locked-app flow |
| Mid-range phone | 11/12 | 4-6 GB | Pending | Check full daily usage path |
| Recent phone | 13/14 | 6 GB+ | Pending | Check notifications, overlay, accessibility |
| Small screen device | 11+ | Any | Pending | Check overflows and bottom navigation |
| Large screen device | 12+ | Any | Pending | Check spacing and list layouts |

## Release Configuration Checks

- Production signing configured
- Production AdMob app ID configured
- Production banner ad unit configured
- Production rewarded ad unit configured
- Production app-open ad unit configured
- Billing backend base URL configured
- Billing backend signing key configured
- Billing backend TLS pin set configured
- Play Integrity cloud project number configured
- Support backend endpoint/pins validated when configured
- Sync backend endpoint/pins validated when configured
- Privacy policy URL ready in Play Console
- Accessibility disclosure reviewed
- Usage Access and Overlay rationale reviewed
- Installed-app visibility scoped to launcher apps only
- Support inbox monitored

## Rollback Plan

- Keep previous production `aab` and version mapping available
- Pause staged rollout if major issues appear
- Publish a hotfix only after reproducing the issue on a physical device or Play pre-launch result

# Play Store Release Runbook

## Internal Testing Gate

- Build a signed release `aab` with production `ADMOB_ANDROID_APP_ID`, `ADMOB_ANDROID_REWARDED_AD_UNIT_ID`, and `ADMOB_ANDROID_APP_OPEN_AD_UNIT_ID`.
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
- Production rewarded ad unit configured
- Production app-open ad unit configured
- Privacy policy URL ready in Play Console
- Accessibility disclosure reviewed
- Usage Access and Overlay rationale reviewed
- Installed-app visibility scoped to launcher apps only
- Support inbox monitored

## Rollback Plan

- Keep previous production `aab` and version mapping available
- Pause staged rollout if major issues appear
- Publish a hotfix only after reproducing the issue on a physical device or Play pre-launch result

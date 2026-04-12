# Internal Track Billing Smoke Test

Use this runbook to execute and record the required Play internal-track billing validation before public rollout.

## Scope

Validate the one-time non-consumable Remove Ads flow in release builds for:
- purchase success
- restore success on same Google account across devices
- no false restore for different Google account
- ad suppression only for valid owners after relaunch/foreground

## Preconditions

- Internal-track release AAB uploaded and available in Play Internal Testing.
- Build version under test: `1.0.3+2026041103` (or newer).
- Testers installed app from Play Store internal track (not debug install).
- Network is stable.
- Remove Ads product is active in Play Console with matching `REMOVE_ADS_PRODUCT_ID`.

## Test Accounts

- Account A (owner): will purchase Remove Ads.
- Account B (non-owner): has never purchased Remove Ads.

## Device Matrix (minimum)

- Device 1: Android 10+
- Device 2: Android 12+
- Device 3: Android 14+

## Test Case 1: Purchase Flow (Account A)

1. Install internal-track build on Device 1 using Account A.
2. Open Trust Center -> Remove Ads (Google Play).
3. Verify status is not active before purchase.
4. Tap Buy Remove Ads.
5. Complete Google Play purchase.
6. Return to app and confirm status becomes active.
7. Start Create Quiz and Generate Quiz actions and confirm rewarded ad gate is skipped.

Expected result:
- Purchase completes with no crash.
- Remove Ads status is active.
- Rewarded ads are suppressed for Account A.

## Test Case 2: Restore on Same Account Across Device (Account A)

1. Install internal-track build on Device 2 using the same Account A.
2. Open Trust Center -> Remove Ads (Google Play).
3. Tap Restore Purchases.
4. Confirm Remove Ads becomes active.
5. Close app completely and relaunch.
6. Send app to background and resume 3 times.
7. Confirm Remove Ads remains active and rewarded ad gate remains skipped.

Expected result:
- Restore succeeds without repurchase.
- Entitlement remains active across relaunch/foreground.
- No rewarded gate for owner.

## Test Case 3: Different Account Must Not Restore (Account B)

1. Install internal-track build on Device 3 using Account B.
2. Open Trust Center -> Remove Ads (Google Play).
3. Tap Restore Purchases.
4. Confirm status remains not active.
5. Trigger Create Quiz/Generate Quiz and confirm rewarded ad gate appears.
6. Relaunch app and repeat one quiz action.

Expected result:
- No false entitlement for Account B.
- Rewarded ad gate remains enforced for non-owner.

## Evidence Capture (required)

Capture all of the following:
- Screenshot: Remove Ads status before and after purchase on Device 1.
- Screenshot: Restore success state on Device 2.
- Screenshot: Not active state on Device 3 after restore attempt.
- Screen recording: Owner relaunch/foreground sequence with ads suppressed.
- Screen recording: Non-owner relaunch/foreground sequence with ad gate enforced.
- Play order ID for Account A purchase.

## Signoff Table

| Check | Owner | Result | Evidence | Notes |
| --- | --- | --- | --- | --- |
| Purchase succeeds on Account A | QA | Pending | Pending | |
| Restore succeeds on Device 2 (same account) | QA | Pending | Pending | |
| Different account does not restore | QA | Pending | Pending | |
| Owner relaunch/foreground keeps ads suppressed | QA | Pending | Pending | |
| Non-owner relaunch/foreground keeps ad gate | QA | Pending | Pending | |

## Escalation

If any check fails:
- Capture device model, Android version, app version, account type (owner/non-owner), and timestamp.
- Export logs/diagnostics from Trust/Home support surfaces.
- File issue with severity `Release Blocker`.

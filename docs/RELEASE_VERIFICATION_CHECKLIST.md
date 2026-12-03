# Release Verification Checklist

## Current candidate status

The working-tree candidate based on commit `44df7fd` and version `1.1.8+2026041118` still needs a signed AAB and device validation. The checked entries and build ID below describe the historical candidate. Create a fresh evidence record using the signed candidate commit and versionCode from CI, and keep public rollout on hold until it passes.

## PR Changelog (Release Gate Summary)

- Internal track status: READY.
- Public rollout status: NO-GO.
- Public rollout remains blocked because Section 5 real-device evidence is still incomplete.
- Required blocking evidence still missing:
	- Lock/unlock and offline smoke validation on real devices.
	- Real-device purchase execution evidence (Section 5.8).
	- Real-device restore execution evidence (Section 5.9).
- Gate rule: final public-rollout decision is locked. Do not flip any public-rollout decision checkbox until Steps 1 through 6 are complete, Section 5.1 through 5.9 have real execution evidence attached, and QA plus Release Owner signoff is recorded.

Use this checklist for every production candidate build.

## 1) Environment and signing prerequisites

- [x] Flutter SDK installed and stable channel selected.
- [x] Android SDK + build tools are installed.
- [x] Java toolchain is active and release builds succeed.
- [x] `android/key.properties` exists OR signing env vars are set.
- [x] Keystore file exists and passwords are validated.

Release config prerequisite:
- [x] `android/release.properties` exists OR release env vars are set for ad/billing/security keys.

Signing env var alternative:
- `ANDROID_KEYSTORE_PATH`
- `ANDROID_KEYSTORE_PASSWORD`
- `ANDROID_KEY_ALIAS`
- `ANDROID_KEY_PASSWORD`

## 2) Static checks

Run from project root:

```powershell
.\scripts\flutter_ascii.cmd pub get
.\scripts\flutter_ascii.cmd analyze
```

- [x] Analyzer reports no errors.

## 3) Unit tests (critical paths)

```powershell
.\scripts\flutter_ascii.cmd test --no-pub
```

- [x] Full test suite passes.

## 4) Release builds

AAB (Play upload):

```powershell
.\scripts\flutter_ascii.cmd build appbundle --release --obfuscate --split-debug-info=build/symbols/aab
```

APK (device smoke testing):

```powershell
.\scripts\flutter_ascii.cmd build apk --release --obfuscate --split-debug-info=build/symbols/apk
```

- [x] AAB build succeeds.
- [x] APK build succeeds.
- [x] Build artifacts are generated under `build/app/outputs/`.

## 5) Device smoke tests (real devices, evidence required)

Minimum matrix:
- Android 10 (API 29)
- Android 12 (API 31)
- Android 14+ (API 34+)

Evidence rule:
- Every required item in 5.1 through 5.9 must remain unchecked until real execution evidence is attached.
- "Script/template prepared" is not execution evidence.

### 5.1 Lock trigger appears for selected locked apps
- [ ] Completed with attached real-device evidence.
Evidence:
- Tester:
- Device:
- OS version:
- Date:
- Result:
- Evidence link or file reference:
- Notes:

### 5.2 Unlock challenge cannot be dismissed by outside tap/back/gesture
- [ ] Completed with attached real-device evidence.
Evidence:
- Tester:
- Device:
- OS version:
- Date:
- Result:
- Evidence link or file reference:
- Notes:

### 5.3 Unlock completes only after required correct answers
- [ ] Completed with attached real-device evidence.
Evidence:
- Tester:
- Device:
- OS version:
- Date:
- Result:
- Evidence link or file reference:
- Notes:

### 5.4 Temporary unlock expires and relock works
- [ ] Completed with attached real-device evidence.
Evidence:
- Tester:
- Device:
- OS version:
- Date:
- Result:
- Evidence link or file reference:
- Notes:

### 5.5 Offline mode still allows lock and quiz flow
- [ ] Completed with attached real-device evidence.
Evidence:
- Tester:
- Device:
- OS version:
- Date:
- Result:
- Evidence link or file reference:
- Notes:

### 5.6 AI-only mode clearly fails with message if local endpoint is unavailable/invalid
- [ ] Completed with attached real-device evidence.
Evidence:
- Tester:
- Device:
- OS version:
- Date:
- Result:
- Evidence link or file reference:
- Notes:

### 5.7 Upload extraction works for PDF, DOCX, PPTX, TXT
- [ ] Completed with attached real-device evidence.
Evidence:
- Tester:
- Device:
- OS version:
- Date:
- Result:
- Evidence link or file reference:
- Notes:

### 5.8 Real-device purchase flow succeeds on Play internal track
- [ ] Completed with attached real-device evidence.
Evidence:
- Tester:
- Device:
- OS version:
- Date:
- Result:
- Evidence link or file reference:
- Notes:

### 5.9 Real-device restore flow succeeds on Play internal track
- [ ] Completed with attached real-device evidence.
Evidence:
- Tester:
- Device:
- OS version:
- Date:
- Result:
- Evidence link or file reference:
- Notes:

### 5.10 Internal-track billing smoke test script and evidence template prepared
- [x] Prepared (`docs/INTERNAL_TRACK_BILLING_SMOKE_TEST.md`).
Evidence:
- Tester: N/A
- Device: N/A
- OS version: N/A
- Date: 2026-04-04
- Result: Template ready (not execution evidence)
- Evidence link or file reference: `docs/INTERNAL_TRACK_BILLING_SMOKE_TEST.md`
- Notes: This item does not satisfy 5.8 or 5.9 until real-device execution evidence is attached.

## 6) Compliance and disclosures

- [x] In-app disclosure matches declared permission usage.
- [x] Play Console declarations match real behavior.
- [x] Privacy policy text matches current data handling.

References:
- `docs/PLAY_COMPLIANCE_MATRIX.md`
- `docs/PLAY_CONSOLE_PERMISSION_DECLARATIONS.md`
- `docs/PRIVACY_POLICY.md`
- `docs/INTERNAL_TRACK_BILLING_SMOKE_TEST.md`

## 7) Release decision (strict and separated)

Automated blockers summary:
- [x] Crash or ANR blocker: none from automated release gate signals.
- [x] Security/privacy blocker: none identified in current release candidate.
- [x] Lock bypass blocker: none identified in current automated gate.
- [x] Rollback plan prepared.

Internal-track readiness:
- [x] READY for Play internal track release candidate.

Public-rollout decision lock (non-optional):
- Steps 1 through 6 must all be fully complete.
- Step 6 is mandatory and cannot be treated as optional.
- Section 5.1 through 5.9 must have attached real execution evidence.
- Real-device purchase execution evidence for 5.8 must be attached.
- Real-device restore execution evidence for 5.9 must be attached.
- QA signoff must be recorded after evidence review.
- Release Owner signoff must be recorded after evidence review.
- If any lock condition above is incomplete, KEEP NO-GO checked and KEEP READY unchecked.
- Partial completion must never be interpreted as release approval.

When and only when all lock conditions above are complete:
- Flip public-rollout decision items in this order: READY, NO-GO, then the evidence summary items.
- Do not flip any of those items early by assumption.

Public-rollout readiness:
- [ ] READY for public rollout (check only after every lock condition above is complete).
- [x] NO-GO for public rollout (must stay checked while any lock condition above is incomplete).
- [ ] All required Section 5 items (5.1 through 5.9) completed with attached evidence (must remain unchecked until verified complete).
- [ ] Real-device purchase execution evidence attached (5.8) (must remain unchecked until verified complete).
- [ ] Real-device restore execution evidence attached (5.9) (must remain unchecked until verified complete).
- [ ] QA/Release owner signoff recorded after evidence review.

## 8) Implementation Evidence (Completed)

- [PASS] Track 1: Lock route lifecycle persistence and rotation-safe restore implemented.
	Evidence files:
	- `lib/features/quiz/presentation/quiz_unlock_screen.dart`

- [PASS] Track 2: Unified generation config model implemented and wired end-to-end.
	Evidence files:
	- `lib/core/services/note_to_quiz_service.dart`
	- `lib/features/upload/presentation/study_upload_screen.dart`

- [PASS] Track 3: Accessibility and responsive UI pass implemented for lock and quiz manager screens.
	Evidence files:
	- `lib/features/quiz/presentation/quiz_unlock_screen.dart`
	- `lib/features/upload/presentation/quiz_set_editor_screen.dart`

- [PASS] Track 4: Automated smoke evidence added for lock flow and file extraction matrix.
	Evidence files:
	- `test/lock_flow_service_test.dart`
	- `test/file_text_extraction_service_test.dart`

Approver: Release Engineering automated gate + QA/Release owner for manual Section 5 execution
Date: 2026-04-04
Build ID/Version: 1.0.3+2026041103

## 9) Non-overridable public release gate

Public rollout must remain NO-GO until Steps 1 through 6 are fully complete, all required Section 5 items are completed with attached evidence, and QA plus Release Owner signoff is recorded.
Final public-rollout decision checkboxes are locked until all prerequisites above are verified complete.
Internal-track READY does not imply public-rollout READY.

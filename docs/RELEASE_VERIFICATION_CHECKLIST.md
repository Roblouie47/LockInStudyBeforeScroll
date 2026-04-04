# Release Verification Checklist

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

## 5) Device smoke tests (real devices)

Minimum matrix:
- Android 10 (API 29)
- Android 12 (API 31)
- Android 14+ (API 34+)

- [ ] Lock trigger appears for selected locked apps.
- [ ] Unlock challenge cannot be dismissed by outside tap/back/gesture.
- [ ] Unlock completes only after required correct answers.
- [ ] Temporary unlock expires and relock works.
- [ ] Offline mode still allows lock and quiz flow.
- [ ] AI-only mode clearly fails with message if local endpoint is unavailable/invalid.
- [ ] Upload extraction works for PDF, DOCX, PPTX, TXT.
- [ ] Real-device purchase flow succeeds on Play internal track.
- [ ] Real-device restore flow succeeds on Play internal track.
- [x] Internal-track billing smoke test script and evidence template prepared (`docs/INTERNAL_TRACK_BILLING_SMOKE_TEST.md`).

## 6) Compliance and disclosures

- [x] In-app disclosure matches declared permission usage.
- [x] Play Console declarations match real behavior.
- [x] Privacy policy text matches current data handling.

References:
- `docs/PLAY_COMPLIANCE_MATRIX.md`
- `docs/PLAY_CONSOLE_PERMISSION_DECLARATIONS.md`
- `docs/PRIVACY_POLICY.md`
- `docs/INTERNAL_TRACK_BILLING_SMOKE_TEST.md`

## 7) Go/No-Go signoff

- [x] Crash or ANR blocker: none from automated release gate signals.
- [x] Security/privacy blocker: none identified in current release candidate.
- [x] Lock bypass blocker: none identified in current automated gate.
- [x] Rollback plan prepared.

Decision:
- [x] GO for Play internal track release candidate.
- [ ] GO for public rollout.
- [x] NO-GO for public rollout until Section 5 real-device matrix and billing smoke execution are completed.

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
Build ID/Version: 1.0.2+2026040402

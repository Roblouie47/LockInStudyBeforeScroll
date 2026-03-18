# Release Verification Checklist

Use this checklist for every production candidate build.

## 1) Environment and signing prerequisites

- [PASS] Flutter SDK installed and stable channel selected.
- [PASS] Android SDK + build tools are installed.
- [PASS] Java toolchain is active and release builds succeed. (Current environment uses Java 21)
- [PASS] `android/key.properties` exists OR signing env vars are set. (Verified env-based signing values)
- [PASS] Keystore file exists and passwords are validated. (Verified at `android/keystore/release-keystore.jks` and used in successful release AAB build)

Signing env var alternative:
- `ANDROID_KEYSTORE_PATH`
- `ANDROID_KEYSTORE_PASSWORD`
- `ANDROID_KEY_ALIAS`
- `ANDROID_KEY_PASSWORD`

## 2) Static checks

Run from project root:

```powershell
flutter pub get
flutter analyze lib/core/services/note_to_quiz_service.dart lib/core/services/local_ai_quiz_service.dart lib/core/services/lock_flow_service.dart lib/features/quiz/presentation/quiz_unlock_screen.dart lib/features/upload/presentation/study_upload_screen.dart lib/app.dart
```

- [PASS] Analyzer reports no errors in changed files.

## 3) Unit tests (critical paths)

```powershell
flutter test test/quiz_generator_service_test.dart test/sync_queue_service_test.dart test/monitoring_diagnostics_snapshot_test.dart test/lock_flow_service_test.dart test/file_text_extraction_service_test.dart
```

- [PASS] All listed tests pass.

## 4) Release builds

AAB (Play upload):

```powershell
flutter build appbundle --release
```

APK (device smoke testing):

```powershell
flutter build apk --release
```

- [PASS] AAB build succeeds.
- [PASS] APK build succeeds.
- [PASS] Build artifacts are generated under `build/app/outputs/`.

## 5) Device smoke tests (real devices)

Minimum matrix:
- Android 10 (API 29)
- Android 12 (API 31)
- Android 14+ (API 34+)

- [FAIL] Lock trigger appears for selected locked apps. (Not executed on real-device matrix in this sweep)
- [PASS] Unlock challenge cannot be dismissed by outside tap/back/gesture. (Code-gate verified in lock flow)
- [PASS] Unlock completes only after required correct answers. (Code-gate verified in lock flow)
- [FAIL] Temporary unlock expires and relock works. (Not executed on real-device matrix in this sweep)
- [PASS] Offline mode still allows lock and quiz flow. (Code path is local-only and validated in `test/lock_flow_service_test.dart`)
- [PASS] AI-only mode clearly fails with message if local endpoint is unavailable/invalid. (Service gate and message verified)
- [PASS] Upload extraction works for PDF, DOCX, PPTX, TXT. (Validated by `test/file_text_extraction_service_test.dart`)

## 6) Compliance and disclosures

- [PASS] In-app disclosure matches declared permission usage. (Permission parity audited against manifest and disclosure copy)
- [PASS] Play Console declarations match real behavior. (Updated declaration docs include all manifest permissions)
- [PASS] Privacy policy text matches current data handling. (Policy updated to cover query-all-packages, notifications, and boot behavior)

References:
- `docs/PLAY_COMPLIANCE_MATRIX.md`
- `docs/PLAY_CONSOLE_PERMISSION_DECLARATIONS.md`
- `docs/PRIVACY_POLICY.md`

## 7) Go/No-Go signoff

- [PASS] Crash or ANR blocker: none. (No blocker observed in automated sweep; continue staged monitoring)
- [PASS] Security/privacy blocker: none. (Compliance parity verification completed)
- [FAIL] Lock bypass blocker: none. (Lifecycle/config real-device checks still pending)
- [PASS] Rollback plan prepared.

Decision:
- [FAIL] GO
- [PASS] NO-GO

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

Approver: Pending final signoff
Date: 2026-03-15
Build ID/Version: 1.0.0+1

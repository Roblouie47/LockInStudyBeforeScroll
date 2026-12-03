# LockIn Application Complete Information

## Document Metadata
- Product: LockIn - Study Before Scroll
- App name (Android label): LockIn
- Bundle/application namespace: com.lockin.study
- Repository/workspace root: c:/lockin
- Effective documentation date: 2026-04-03
- Document purpose: Complete product, technical, operational, and release reference for the current application build.

## 1) Product Overview
LockIn is an offline-first study productivity application that blocks selected distracting apps and requires users to complete quiz challenges before unlock access is granted.

Primary value:
- Converts study notes and imported content into quizzes.
- Uses lock gates to enforce focused study before app usage.
- Keeps progress, analytics, and quiz assets local-first for reliability.

## 2) Core User Flows
### 2.1 Setup and protection flow
1. User grants required permissions (Usage Access, Overlay, optional Accessibility reliability mode).
2. User selects apps to protect from the Locked Apps module.
3. User configures lock quiz rules per protected app.
4. User starts monitoring from Home.
5. When a protected app is opened, LockIn presents a quiz challenge.

### 2.2 Study content to quiz flow
1. User starts Create Quiz from Upload.
2. Guided 4-step flow:
   - Step 1: Title
   - Step 2: Difficulty
   - Step 3: Quiz Type
   - Step 4: Extract and Build / Upload and Generate
3. User can review generated structure in Smart Quiz Preview.
4. User finalizes generation and quiz set is available for practice/unlock flows.

### 2.3 Unlock flow
1. Protected app launch triggers quiz gate.
2. User answers required number of correct items.
3. Temporary unlock is granted.
4. Shared progression logic can continue question pools across apps when source scope/quiz set scope matches.

## 3) Main Functional Modules
### 3.1 Home
- Start protection / Protection on state management.
- Monitoring health and diagnostics snapshot integration.
- Quick actions: Upload, Take a Quiz, Support, Trust Center.
- Guided onboarding/state hints.
- Sync status visibility for offline-first queue behavior.

### 3.2 Upload and Quiz Generation
- Supports ad-gated create/generate actions for non-premium users.
- Supports Smart Quiz Preview for candidate inspection/editing before final generation.
- Handles structure review, retry, and fallback-safe messages.
- Persists generated source quiz sets for later use in unlock and practice modes.

### 3.3 Notes
- Create, edit, delete, and list notes.
- Source-type filtering (manual/imported) and pin/filter workflows.
- Batch delete support with confirmation safeguards.

### 3.4 Locked Apps Manager
- Enumerates launchable installed apps.
- Lock toggle per app with native sync of protected package list.
- Filters: All, Locked, Available.
- Per-app lock quiz rule editor:
  - Source file quiz set selection
  - Quiz type/item count allocation
  - Unlock threshold configuration
- Achievements hook when apps are newly locked.

### 3.5 Quiz Unlock Screen
- Strict assigned-quiz lock mode support.
- Shared question pool continuation across relevant apps.
- Progress persistence and per-session score tracking.
- Full completion state handling for configured pools.

### 3.6 Statistics and Achievements
- Difficulty mastery analytics.
- Weak-topic workflows and Review Notes routing.
- Achievements panel and dedicated achievements screen.
- Unread achievements badge lifecycle support.

### 3.7 Trust Center
- Appearance preferences.
- Privacy/legal/support disclosures.
- Permission rationale and one-tap settings redirects.
- Remove Ads purchase and restore controls.
- Accessibility/localization preview tools.

## 4) Offline-First Architecture
Current architecture is local-first by design.

Data flow:
1. UI writes to local storage/database first.
2. Local result is immediate source of truth.
3. Sync queue appends compact change events.
4. Background sync retries when online and endpoint/config is available.
5. Sync failure never rolls back successful local writes.

Key properties:
- Lock/unlock behavior does not require network.
- Note and quiz interactions remain available offline.
- Analytics and progress recording are resilient offline.

## 5) Content Extraction and Quiz Input Support
Text extraction service includes:
- Native extraction when available.
- Local fallback extraction paths.
- Structured file handling for Office Open XML formats.

Supported notable inputs:
- Text-like files: txt, md, csv, json, yaml/yml, xml, html/htm, log, rtf, tsv, ini, cfg.
- Office formats: docx/docm, pptx/pptm.
- Native handling for formats such as pdf/doc/ppt through platform channels when available.

Image extraction support:
- Extracts embedded images from supported structured documents.
- Applies normalization and deduplication guards.
- Caps extraction volume for runtime safety.

## 6) Quiz Generation System
Generation stack includes:
- Smart quiz preview build and sync/async preview modes.
- Candidate generation by selected quiz types and count targets.
- Per-type count constraints and structured candidate overrides.
- Conversion to persisted quiz question models.

Behavioral notes:
- Supports preserving source wording option paths.
- Supports prepared preview reuse and override candidates.
- Provides availability counting by quiz type for UI configuration.

## 7) Monetization and Purchase Model
### 7.1 Ad gate model
- Non-premium users: Create Quiz and Generate Quiz are gated behind completed rewarded ad flow.
- Ads are Android-focused in current implementation.
- If ad cannot load, action is blocked until ad is available or premium entitlement is active.

### 7.2 Remove Ads product
- One-time Google Play purchase model.
- Default product id environment hook: REMOVE_ADS_PRODUCT_ID.
- Purchase and restore flows integrated in Trust Center.

### 7.3 Secure entitlement model
- Uses secure proof/verification paths and encrypted local storage.
- Offline grace behavior exists for recently verified entitlements.
- Includes restore cooldown and verification freshness windows.

## 8) Permissions and Compliance Mapping
### 8.1 Android permissions in use
- SYSTEM_ALERT_WINDOW
- INTERNET
- com.android.vending.BILLING
- PACKAGE_USAGE_STATS
- FOREGROUND_SERVICE
- FOREGROUND_SERVICE_SPECIAL_USE
- POST_NOTIFICATIONS
- Optional Accessibility service binding for reliability behavior

### 8.2 Why they are used
- App lock trigger detection and enforcement (Usage Access/Overlay/Accessibility reliability path).
- User-started background lock monitoring with an ongoing notification and Stop action. Start it again after reboot.
- Billing and rewarded ad functionality.

### 8.3 Package visibility
- Uses launcher intent query for installed launchable app selection behavior.

## 9) Security, Privacy, and Data Handling
High-level policy behavior:
- Study content and generated questions are local in this build.
- No mandatory account signup for core local use.
- Support contact data is transmitted only when user sends support communication.
- Billing events are handled through Google Play and secure entitlement verification flow.

Data retained locally includes:
- Notes
- Extracted text/images
- Generated questions and quiz state
- Locked app rules and unlock windows
- Stats and diagnostics snapshots
- UI onboarding/support state

## 10) Observability and Diagnostics
Operational telemetry includes release-safe events such as:
- lock overlay shown
- unlock succeeded/failed
- emergency unlock succeeded/failed
- quiz generation started/succeeded/failed

Safety controls:
- Sensitive user content is not logged as full raw note text.
- Fields are normalized/truncated.
- Package-level identity can be hashed in telemetry fields.

Monitoring guidance:
- Daily checks in first 14 days post-release.
- Track crash/ANR, generation failure reasons, unlock reliability, and support tickets.

## 11) Platform and Build Configuration
### 11.1 Android
- Namespace/applicationId: com.lockin.study
- Min SDK: 26
- Java/Kotlin target: 17
- Compile target from Flutter toolchain config
- NDK pinned in app module

Release build safeguards include hard checks for:
- Signing configuration present.
- Production AdMob app id configured.
- Production rewarded ad unit configured.
- Production app-open ad unit configured.

### 11.2 iOS
- iOS runner exists with standard Flutter scaffold.
- Display name in plist: Lockin Study Before Scroll.
- Orientation support includes portrait and landscape modes per plist entries.

Note:
- Core lock enforcement and ad/billing gating are Android-centric in current operational behavior.

## 12) Dependency Profile (Key)
Primary dependency groups in current pubspec:
- Flutter SDK + flutter_localizations
- Persistence/connectivity: shared_preferences, connectivity_plus
- Visualization/export/parsing: fl_chart, pdf, archive, xml
- Platform utilities: file_picker, flutter_email_sender, share_plus
- Monetization/security: google_mobile_ads, in_app_purchase, flutter_secure_storage, cryptography

## 13) Local Development and Execution
Because the original Windows path may include non-ASCII characters, use the ASCII-safe wrapper path strategy for consistent Android tooling behavior.

Recommended commands (from repo root):
- scripts/flutter_ascii.cmd devices
- scripts/flutter_ascii.cmd run -d <device_id> --debug --no-resident
- scripts/flutter_ascii.cmd test --no-pub
- scripts/flutter_ascii.cmd analyze

## 14) Environment Variables and Secrets (Release-Critical)
Ad and billing identifiers:
- ADMOB_ANDROID_APP_ID
- ADMOB_ANDROID_BANNER_AD_UNIT_ID
- ADMOB_ANDROID_REWARDED_AD_UNIT_ID
- ADMOB_ANDROID_APP_OPEN_AD_UNIT_ID
- REMOVE_ADS_PRODUCT_ID

Billing backend security config:
- BILLING_BACKEND_BASE_URL
- BILLING_BACKEND_SIGNING_PUBLIC_KEY_B64
- BILLING_BACKEND_TLS_PINS
- PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER
- EXPECTED_RELEASE_SIGNING_CERT_SHA256

Security note:
- Billing verification no longer trusts any static client API key.
- Verification now requires short-lived server-issued verification sessions and Play Integrity attestation bound to server-issued nonce.

Android signing:
- ANDROID_KEYSTORE_PATH
- ANDROID_KEYSTORE_PASSWORD
- ANDROID_KEY_ALIAS
- ANDROID_KEY_PASSWORD

Alternative signing input:
- android/key.properties (release keystore properties)

Alternative local release config input:
- android/release.properties (ad + billing + integrity + release digest values)

## 15) Testing and Quality Strategy
Current test suite includes:
- Service-level tests for lock quiz progression, shared pools, extraction, billing-ad logic, and issue reporting.
- Widget tests for Upload, Notes, Locked Apps, Statistics, Trust Center, and Smart Quiz Preview interactions.
- Regression guards for UI behavior and English-only managed text surfaces.

Recommended CI gates:
- Flutter analyze
- Flutter test
- Android unit/instrumentation checks tied to migration and stability tasks

## 16) Release and Rollout Process
Recommended release path:
1. Internal testing with signed release AAB and production ad IDs.
2. Closed testing across low/mid/recent Android device matrix.
3. 30-minute soak scenarios with background/foreground and repeated lock/quiz flows.
4. Staged rollout progression: 5% -> 20% -> 50% -> 100% with hold and monitoring windows.
5. Pause/rollback if crash-free health or lock/unlock reliability degrades materially.

## 17) Support and Operations
Support channel:
- support@lockinapp.dev

SLA target:
- Within 24 hours on weekdays.

Operational triage should include:
- Device model and Android version
- App version and rough failure window
- Permission state and network status
- Whether local action succeeded but sync failed

## 18) Known Constraints and Honest Messaging
- Lock reliability can vary by OEM battery/background policy behavior.
- Usage Access and Overlay are essential for strongest lock behavior.
- Accessibility mode is a reliability enhancement path for specific devices.
- Android force-stop can interrupt background behavior until app resume.
- Ads/purchases are tied to platform/store availability and secure entitlement state.

## 19) Related Project Documentation
For deeper detail, see docs folder references:
- OFFLINE_ARCHITECTURE.md
- OBSERVABILITY_RUNBOOK.md
- RELEASE_MONITORING.md
- BILLING_ENTITLEMENT_SECURITY_HARDENING.md
- STAGED_ROLLOUT_PLAN.md
- play_store_release_runbook.md
- PLAY_COMPLIANCE_MATRIX.md
- PLAY_STORE_LISTING_GUIDE.md
- PRIVACY_POLICY.md
- SUPPORT_SLA.md
- SUPPORT_TRIAGE_TEMPLATES.md
- SYNC_STRATEGY.md

## 20) Quick Handoff Summary
LockIn is a production-focused Android-first, offline-first study lock app with:
- Local study content and quiz generation
- App protection via quiz unlock gates
- Shared locked-app quiz progression logic
- Rewarded ad gating plus one-time Remove Ads purchase path
- Privacy/compliance documentation and release runbooks
- Broad service and widget regression coverage

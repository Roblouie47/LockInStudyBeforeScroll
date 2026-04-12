# Play Console Permission Declarations

This document provides copy-ready justifications for high-scrutiny Android permissions used by LockIn: Study Before Scroll.

## 1) PACKAGE VISIBILITY (Launcher app queries)
- Capability: Android package visibility via manifest `<queries>` for launcher intents.
- Where used: `android/app/src/main/AndroidManifest.xml` `<queries>` and locked-app selection flow.
- Core feature dependency: Required so users can choose installed launchable apps to lock.
- Why limited visibility is required: LockIn only needs launchable app entries for user-selected lock targets, not unrestricted package visibility.
- User value: Enables the primary product promise: "study before scroll" with app-level lock controls.
- Data handling statement:
  - Installed app package names are used only for local lock configuration and local enforcement logic.
  - App list data is not sold and is not used for advertising.
  - Billing security checks do not perform ad-blocker package scans and do not use package visibility lists.
  - If sync is enabled by user configuration, only lock configuration deltas are sent to the user-configured endpoint.
- If restricted: App-lock setup cannot enumerate lock targets and core lock feature is incomplete.

## 2) PACKAGE_USAGE_STATS
- Permission/AppOp: Usage Access (`android.permission.PACKAGE_USAGE_STATS` via AppOps)
- Where used: `PermissionUtils.hasUsageStatsPermission`, `ForegroundAppMonitorService`
- Core feature dependency: Required to detect foreground app transitions in order to trigger lock overlay when a protected app is opened.
- User value: Real-time lock enforcement with quiz gate before distractor app access.
- Data handling statement:
  - Foreground package checks are processed on-device for lock decisions.
  - No continuous behavioral profiling is exported by default.
- If denied: App cannot detect protected app launches and cannot enforce lock behavior.

## 3) SYSTEM_ALERT_WINDOW
- Permission: `android.permission.SYSTEM_ALERT_WINDOW`
- Where used: Overlay permission checks and lock overlay UX path.
- Core feature dependency: Required for overlay-based lock interruption flow when protected apps are launched.
- User value: Presents immediate unlock challenge without requiring manual app switching.
- Data handling statement:
  - Overlay is used only for lock challenge presentation.
  - No hidden overlays for ads, credential prompts, or unrelated UI.
- If denied: Lock interruption overlay cannot appear reliably.

## 4) BIND_ACCESSIBILITY_SERVICE
- Permission: `android.permission.BIND_ACCESSIBILITY_SERVICE`
- Where used: `LockInAccessibilityService` and service declaration in manifest.
- Core feature dependency: Used to improve lock reliability in OEM/background-restricted scenarios where accessibility event stream improves detection and continuity.
- User value: More reliable lock enforcement on devices with aggressive process management.
- Accessibility safety statement:
  - Service purpose is app-lock enforcement reliability.
  - It is not used for reading typed passwords, capturing personal content, or unrelated automation.
  - Scope is minimized to required events/config for lock functionality.
- If denied: App still works in reduced reliability mode depending on device/OEM behavior.

## 5) FOREGROUND_SERVICE
- Permission: `android.permission.FOREGROUND_SERVICE`
- Where used: `ForegroundAppMonitorService`
- Core feature dependency: Keeps monitoring active while app is backgrounded.
- User value: Continuous protection while using other apps.
- Data handling statement: Foreground service is used for lock monitoring only and shows persistent notification.

## 6) RECEIVE_BOOT_COMPLETED
- Permission: `android.permission.RECEIVE_BOOT_COMPLETED`
- Where used: `BootCompletedReceiver`
- Core feature dependency: Re-establishes monitoring after device reboot when required permissions are already granted.
- User value: Maintains protection continuity without requiring manual restart after reboot.

## 7) POST_NOTIFICATIONS
- Permission: `android.permission.POST_NOTIFICATIONS`
- Where used: `android/app/src/main/AndroidManifest.xml` foreground-monitor notification flow.
- Core feature dependency: Required on Android 13+ to show foreground service notifications while lock monitoring is active.
- User value: Keeps monitoring state visible and transparent while LockIn is enforcing lock rules.
- Data handling statement:
  - Notification permission is used for lock-monitoring status only.
  - It is not used for marketing spam notifications.
- If denied: Foreground monitoring visibility is reduced and Android may restrict monitoring reliability.

## User Disclosure Copy (In-app)
Recommended concise disclosure shown before permission onboarding:

"LockIn needs launcher app visibility (for the app picker), Usage Access, Overlay, and optional Accessibility access to detect when selected distracting apps open and show your unlock quiz. On Android 13+, notification permission keeps lock monitoring visible. LockIn uses this only for lock enforcement and does not sell your app activity data."

## Review Notes for Play Submission
- Provide a short demo video showing:
  1. User selecting apps to lock.
  2. Opening a locked app.
  3. Lock challenge/quiz appearing.
  4. Unlock after successful answers.
- Ensure privacy policy explicitly describes these permissions and data handling.
- Ensure store listing description aligns with lock-enforcement behavior.

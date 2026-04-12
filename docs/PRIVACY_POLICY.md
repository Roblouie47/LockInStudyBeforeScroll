# LockIn Privacy Policy (Plain Language)

Effective date: 2026-03-15

LockIn helps you block distracting apps until you complete short study quizzes.

## 1) What data we collect
- Study notes you type or import
- Extracted text from uploaded files (PDF, DOCX, PPTX, TXT)
- Generated quiz questions and your quiz results
- Locked app selections and temporary unlock timestamps
- Local app diagnostics (for battery/performance visibility in-app)
- Billing status state (trial/active/pending/canceled) used for in-app access messaging

## 2) What stays local on your device
The following is stored locally on your device database and preferences:
- Notes and uploaded study text
- Generated quiz questions
- Study analytics and streak stats
- Locked app list and temporary unlock windows
- Onboarding progress, support UI state, and diagnostics snapshots

## 3) What is transmitted
- We do not transmit your study notes or generated questions to our servers in this build.
- Purchase events and billing transactions are processed by Google Play when billing is used.
- If secure billing verification is used, the app sends purchase verification data and device security posture signals (for example installer trust, signing trust, debuggable state, root/hook/emulator/test-key indicators, and a device-binding hash) to the configured billing verification backend over HTTPS.
- Billing security verification does not scan installed app package names for ad-blocker detection.
- If you email support, the content you send in that email is transmitted to support.

## 4) Permissions and why they are required
- Launcher app visibility (`<queries>` with MAIN/LAUNCHER): list launchable installed apps so you can choose which apps to lock.
- Usage Access: detect foreground app for lock triggers.
- Overlay: show quiz lock screen above distracting apps.
- Accessibility: improve lock reliability on device/OS combinations where usage events can be delayed.
- Foreground service notification: keeps monitoring active and visible.
- Post notifications: required on Android 13+ so lock-monitor foreground notifications can be shown.
- Boot completed: restores lock monitoring after device restart when permissions are already granted.

## 5) Data minimization
- We avoid collecting data that is not required for app lock and quiz functionality.
- No account signup is required for core local functionality.

## 6) Security and retention
- Data is stored on-device.
- You can remove local data by uninstalling the app or clearing app storage.

## 7) Your choices
- You can deny permissions, but lock reliability may be limited.
- You can stop monitoring at any time in Home.
- You can request support and billing help through the in-app Support Center.

## 8) Contact
Support: support@lockinapp.dev
Response target: within 24 hours on weekdays.

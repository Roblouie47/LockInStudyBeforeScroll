# Play Compliance Matrix

This matrix maps each sensitive Android permission or capability to user-facing behavior and Play declaration language.

| Permission / Capability | Why Needed | User-visible Feature | In-app Disclosure Location | Play Console Declaration Text |
|---|---|---|---|---|
| Manifest `<queries>` launcher visibility | Enumerate launchable installed apps so user can pick lock targets | Locked app picker and lock setup | Onboarding app-picker rationale + Locked Apps setup flow | "Used only to let users choose which launchable installed apps to lock for study focus." |
| `PACKAGE_USAGE_STATS` | Detect foreground app changes to trigger lock challenge | Real-time lock interception when protected app opens | Permission onboarding step for Usage Access | "Used to detect when selected apps are opened, so quiz lock can be shown." |
| `SYSTEM_ALERT_WINDOW` | Ensure lock challenge can appear immediately over distractor app path | Lock overlay/challenge presentation reliability | Permission onboarding step for Overlay Access | "Used only to show unlock quiz overlay for protected apps." |
| `BIND_ACCESSIBILITY_SERVICE` (optional reliability mode) | Improves lock continuity on OEM-restricted devices | More reliable lock triggering on some devices | Accessibility explanation card before settings redirect | "Optional reliability enhancement for lock events; not used for unrelated automation." |
| `FOREGROUND_SERVICE` | Keep app-monitor process alive while app is backgrounded | Continuous lock protection | Ongoing notification when monitoring is active | "Used for background lock monitoring only." |
| `POST_NOTIFICATIONS` | Allows foreground-service monitoring notification on Android 13+ | Monitoring status notification while lock protection is active | Permission education in home dashboard + monitoring state UI | "Used to display lock-monitoring notifications only." |
| `RECEIVE_BOOT_COMPLETED` | Resume monitoring after reboot | Protection remains active after restart | Mentioned in trust center and setup guidance | "Used to restore monitoring after device reboot." |

## Behavior parity checks

- [x] No hidden feature uses these permissions outside lock/study scope.
- [x] Billing security posture does not scan installed app package names and does not rely on `<queries>` package lists.
- [x] No ad/credential overlay behavior exists.
- [x] No raw extracted note text is emitted in operational telemetry.
- [x] Privacy policy language matches above matrix.

## Reviewer notes

Use this matrix when filling Play App Content permission forms and when recording store review demo video.

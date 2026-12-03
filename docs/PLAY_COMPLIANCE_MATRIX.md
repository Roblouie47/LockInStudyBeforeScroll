# Play Compliance Matrix

This matrix maps each sensitive Android permission or capability to user-facing behavior and Play declaration language.

| Permission / Capability | Why Needed | User-visible Feature | In-app Disclosure Location | Play Console Declaration Text |
|---|---|---|---|---|
| Manifest `<queries>` launcher visibility | Enumerate launchable installed apps so user can pick lock targets | Locked app picker and lock setup | Onboarding app-picker rationale + Locked Apps setup flow | "Used only to let users choose which launchable installed apps to lock for study focus." |
| `PACKAGE_USAGE_STATS` | Detect foreground app changes to trigger lock challenge | Real-time lock interception when protected app opens | Permission onboarding step for Usage Access | "Used to detect when selected apps are opened, so quiz lock can be shown." |
| `SYSTEM_ALERT_WINDOW` | Ensure lock challenge can appear immediately over distractor app path | Lock overlay/challenge presentation reliability | Permission onboarding step for Overlay Access | "Used only to show unlock quiz overlay for protected apps." |
| `BIND_ACCESSIBILITY_SERVICE` (optional reliability mode) | Improves lock continuity on OEM-restricted devices | More reliable lock triggering on some devices | Accessibility explanation card before settings redirect | "Optional reliability enhancement for lock events; not used for unrelated automation." |
| `FOREGROUND_SERVICE` and `FOREGROUND_SERVICE_SPECIAL_USE` | Detect foreground app changes while user-started protection is running | Continuous quiz gate for selected apps | Start protection control and ongoing notification with a Stop action | "User-started focus protection detects foreground apps to present a local study quiz for selected apps. Protection stops when the user turns it off. Restart it from LockIn after reboot." |
| `POST_NOTIFICATIONS` | Allows foreground-service monitoring notification on Android 13+ | Monitoring status notification while lock protection is active | Permission education in home dashboard + monitoring state UI | "Used to display lock-monitoring notifications only." |

## Behavior parity checks

- [x] No hidden feature uses these permissions outside lock/study scope.
- [x] Billing security posture does not scan installed app package names and does not rely on `<queries>` package lists.
- [x] No ad/credential overlay behavior exists.
- [x] No raw extracted note text is emitted in operational telemetry.
- [x] Privacy policy language matches above matrix.

## Reviewer notes

Use this matrix when filling Play App Content permission forms and when recording store review demo video.

## Play Data safety draft

Review each row against the exact build and production configuration before submitting the Play form. Review collection and sharing separately, including the advertising SDK's disclosures for its configured features.

| Flow | Data sent or stored off-device | Purpose and controls |
|---|---|---|
| Offline study and protection | Study notes, extracts, quizzes, stats, and foreground app checks stay local in the standard offline workflow. | Local quiz generation and user-selected protection. Clear app storage to remove the local copy. |
| Referral sign-in and leaderboard, when enabled | Google ID token for authentication, stored Google subject, account identifiers, display name, invitation activity, and coupon history. Signed-in participants can see leaderboard display names and scores. | Account, referral reward, and leaderboard functionality. In-app deletion and the public request URL remove referral data as described in the policy. |
| AdMob | Advertising or device identifiers, ad interactions, diagnostic information, approximate location derived from IP, and applicable consent signals, depending on SDK configuration. | Advertising, fraud prevention, and measurement. Review the SDK disclosures and configure consent messages and audience rules for the launch markets. |
| Remove Ads | Purchase token, product/package data, Play Integrity proof, device-binding hash, and security posture signals. | Verify purchase, restore, and revocation through Google Play and the configured verification service. |
| Support and optional sync | Submitted support contact and message, any included diagnostics, and supported sync metadata when enabled. | Respond to issues and process configured sync events. Verify the production endpoint, payload fields, and retention before marking the form complete. |

- Set Contains ads, App Access, target audience, and content rating in Play Console. Submit Accessibility and foreground service declarations with a device recording that shows activation, notification, quiz enforcement, and Stop. Play approval for the special-use type is pending.
- Publish the policy URL and, when referral accounts are enabled, the separate public account deletion URL. Verify that the support mailbox receives and processes requests.

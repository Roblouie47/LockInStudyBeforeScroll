# LockIn background protection verification

Candidate base commit is `44df7fd` with working-tree changes, package `com.lockin.study`, and declared version `1.1.8+2026041118`. No signed artifact or connected test phone was available. Record the signed artifact checksum and Play version code when repeating this matrix.

## Device matrix

| Brand | OS family to cover | Physical-device result | Model, Android version and delay |
|---|---|---|---|
| Xiaomi | MIUI and HyperOS | Untested | Pending |
| Redmi | MIUI and HyperOS | Untested | Pending |
| POCO | MIUI and HyperOS | Untested | Pending |
| Samsung | One UI | Untested | Pending |
| OPPO | ColorOS | Untested | Pending |
| Google Pixel | Stock Android, including Android 15 and 16 | Untested | Pending |

No OEM-specific background behavior was observed. On a phone that pauses protection, check Android Settings, Apps, LockIn, then its battery settings. Labels and paths vary by OS and model. In-app help opens the Android battery optimization screen when available and falls back to LockIn's App info. Protection starts on request, stops from Home or its notification, and requires user action after reboot, force-stop, or system termination.

## Run on each phone

Record model, Android version, OEM build, LockIn build, permission state, outcome and recovery. Measure opening the selected app to the quiz becoming visible on a screen recording. Count duplicate screens. Mark each scenario Pass, Fail, Blocked, or Untested.

| Scenario | What to verify | Current device result |
|---|---|---|
| Protection started with Usage Access and Overlay | Trigger a quiz after leaving LockIn. Preserve selected app, question source, answer count and relock interval. Unselected apps stay unobstructed. | Untested |
| Accessibility off and on | Both modes function where supported. With the fallback enabled, simultaneous detection opens a single quiz. | Untested |
| Default battery settings, battery saver, and extended background session | Record foreground-service state, detection result, and quiz delay. Verify the ongoing notification and Stop action. | Untested |
| Screen lock and unlock, repeated switching and removal from Recents | Verify no quiz covers the device keyguard or a different app after a delayed attempt. Verify reopening a selected app can show the quiz. | Untested |
| Offline, temporary unlock and relock | The native lock challenge appears without ads, terms acceptance, or network access. The quiz resumes enforcement after the configured interval. | Untested |
| Permission revocation, Home Stop and notification Stop | Protection reports the correct state and no queued quiz appears after stopping. Settings and emergency functions remain accessible. | Untested |
| Reboot and force-stop | Confirm no automatic reactivation. Open LockIn and explicitly start protection again, then repeat the selected-app test. | Untested |

## Diagnostic checkpoints

1. **Service**. `monitor_running`, `monitor_start_failed`, and `monitor_stopped` distinguish a successful start, rejected start, rule loading failure, lost permissions, and notification Stop.
2. **Detection**. `usage_detection_state` distinguishes a missing or unavailable foreground event, excluded system contexts, no matching rule, active temporary unlock, and a matching rule. It omits package names and event histories.
3. **Dispatch and delivery**. `launch_dispatched` means the Android call returned, while `activity_intent_received` means MainActivity actually received it. `launch_dispatch_failed` uses fixed codes. `activity_not_delivered` means Android never delivered the intent within the allowed attempt window. It does not establish the specific OS or OEM reason.
4. **Flutter**. `flutter_payload_consumed` and `flutter_route_displayed` separate channel delivery from the quiz's first frame. `route_not_displayed` or `navigator_push_failed` identifies a failure after Activity delivery. The launch diagnostic includes monotonic elapsed time from coordinator activation. Use video for end-to-end delay, including foreground-detection latency.

## Validation performed

- Six pure Kotlin JUnit tests passed when run directly with Gradle's Kotlin compiler. They cover overlapping poll windows, ignoring pre-start events, pause, another activity pausing late, distinct events at the same timestamp, and retaining the foreground selection across idle polls.
- The native protection services compiled in isolation against Android API 36 with stub Activity/repository dependencies. This does not exercise the Flutter bridge or Android runtime.
- Dart syntax, manifest XML and diff whitespace checks passed. Full Flutter, Android Gradle tests, signed build and device runs are blocked. The proxy returns HTTP 403 for Flutter SDK storage; the selected machine has no connected physical devices or KVM.
- Android API 36 provides separate PendingIntent creator and sender background-start options. This change sets each at its respective API call. The `specialUse` foreground-service declaration remains subject to Play review. Official web policy pages were unavailable from this cloud network, so no policy approval is asserted.

# Lock Bypass Test Plan

Goal: verify that users cannot bypass lock challenge while app is still locked.

## Preconditions

- At least one app is configured as locked.
- Required correct answers > 0.
- Usage Access and Overlay permissions are granted.

## Test scenarios

### 1) Outside touch dismissal
- Step: Open locked app and tap outside quiz question card/container.
- Expected: No dismissal, no unlock, challenge remains active.
- Status: [PASS] Code-gate verified.
- Evidence: native overlay disables outside close (`setFinishOnTouchOutside(false)`), lock review sheet has `isDismissible: false`.

### 2) Back navigation
- Step: Press Android back button repeatedly on lock challenge.
- Expected: Challenge does not exit until unlock condition is met.
- Status: [PASS] Code-gate verified.
- Evidence: Flutter lock route uses `PopScope(canPop: false)` and native overlay overrides `onBackPressed`.

### 3) Gesture dismissal
- Step: Try swipe/drag dismiss gestures on modals/sheets during lock challenge.
- Expected: No dismiss for lock-gating surfaces.
- Status: [PASS] Code-gate verified.
- Evidence: lock review bottom sheet sets `enableDrag: false` and `isDismissible: false`.

### 4) Scroll outside interaction
- Step: Attempt to scroll around non-question controls while locked.
- Expected: Outside-area interaction is disabled; only answer area is interactive.
- Status: [PASS] Code-gate verified.
- Evidence: challenge list uses `NeverScrollableScrollPhysics`; setup controls wrapped in `IgnorePointer` during strict lock.

### 5) Background/foreground continuity
- Step: During lock challenge, press Home, switch apps, then return.
- Expected: Challenge state is preserved and still requires completion.
- Status: [FAIL] Runtime verification pending.
- Evidence gap: requires real-device lifecycle execution.

### 6) Rotation/config changes (if supported)
- Step: Rotate device or trigger configuration change.
- Expected: No bypass or accidental unlock.
- Status: [FAIL] Runtime verification pending.
- Evidence gap: requires real-device configuration-change execution.

### 7) Emergency unlock limits
- Step: Use emergency unlock, then retry again inside cooldown.
- Expected: First use works, second use blocked with cooldown messaging.
- Status: [PASS] Code-gate verified.
- Evidence: cooldown check (`emergencyUnlockCooldownRemaining`) blocks repeat use; success/fail telemetry events emitted; automated coverage in `test/lock_flow_service_test.dart`.

## Instrumentation notes

Observe these operational events in logs/counters:
- `lock_overlay_shown`
- `unlock_succeeded`
- `unlock_failed`
- `emergency_unlock_succeeded`
- `emergency_unlock_failed`

Any unexpected unlock without `unlock_succeeded` is a blocker.

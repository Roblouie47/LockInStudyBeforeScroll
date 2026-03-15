# Support SLA

## Response Target
- Standard target: within 24 hours on weekdays.

## Offline and Sync Troubleshooting Section
1. Confirm app functionality offline:
   - Save note succeeds immediately.
   - Quiz generation works from local text.
   - Unlock quiz records attempts locally.
2. Confirm sync status in Home:
   - Check pending changes count.
   - Verify online/offline indicator.
   - Use `Retry sync` after restoring connection.
3. If queue remains stuck:
   - Validate sync endpoint configuration.
   - Capture last error message and device network state.
   - Collect OEM battery/background settings status before escalation.

## Escalation Notes
- Include app version, device model, Android version, and approximate time range of failed sync attempts.
- Include whether local user actions succeeded (important for local-first correctness).

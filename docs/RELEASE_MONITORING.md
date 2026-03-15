# Release Monitoring

## Post-Release Daily Checklist
- The workflow `.github/workflows/post-release-daily-monitoring.yml` creates one issue per day for release day 1 to day 14.
- Checklist includes crash/ANR reviews, ratings/complaints, refunds, and support SLA verification.

## Sync Health Checks
- Home dashboard now includes Sync Status (pending count, online/offline, last successful sync, last error).
- During monitoring, verify:
  - Pending queue does not grow indefinitely on healthy networks.
  - Last sync timestamp advances after retry on connected devices.
  - Lock and quiz flows still work while offline.

## CI Gate Additions
- Android release workflow now fails builds if:
  - Android stability tests fail (`LockSafetyTest`, `NlpQuestionGeneratorTest`).
  - Diagnostics contract test fails (`test/monitoring_diagnostics_snapshot_test.dart`).

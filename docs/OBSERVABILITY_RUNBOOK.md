# Observability Runbook

This runbook describes release-safe operational telemetry and how to interpret it.

## Data safety guarantees

- Operational events never include full extracted note/file text.
- Package names are logged as hash values (`package_name_hash`) in event fields.
- Event payload fields are truncated and whitespace-normalized.

## Event stream

Operational events are emitted by `OperationalEventService` and include:
- `lock_overlay_shown`
- `unlock_succeeded`
- `unlock_failed`
- `emergency_unlock_succeeded`
- `emergency_unlock_failed`
- `quiz_generation_started`
- `quiz_generation_succeeded`
- `quiz_generation_failed`
- `sync_endpoint_override_rejected`
- `sync_session_rejected`
- `sync_submit_rejected`
- `sync_transport_pinning_failed`
- `sync_queue_decrypt_failed`
- `sync_queue_encryption_unavailable`

Generation diagnostics fields:
- `rejected_count_off_topic`
- `rejected_count_duplicate_same_type`
- `accepted_count`
- `coverage_score`
- `relevance_score`

## Daily post-release checks (first 14 days)

1. Validate lock reliability:
- Lock events observed when protected apps open.
- `unlock_failed` reasons are expected and bounded.

2. Validate generation quality:
- `quiz_generation_failed` reason spikes are investigated.
- `coverage_score` and `relevance_score` remain stable.

3. Validate emergency unlock abuse signals:
- Monitor ratio of emergency unlock success to lock events.

4. Validate sync trust posture:
- Track spikes in `sync_transport_pinning_failed` and `sync_submit_rejected`.
- Track `sync_queue_decrypt_failed` after upgrades/migrations.

## Triage thresholds

- High: lock challenge shown but frequent unintended unlocks.
- High: sustained `quiz_generation_failed` due `ai_only_validation_failed`.
- Medium: elevated `insufficient_questions_after_filtering` on specific content types.
- Medium: elevated off-topic rejection rates.

## What to do on failure spikes

1. Capture recent event counters and timestamps.
2. Reproduce on device with same settings/difficulty/types.
3. Confirm permission state and source content quality.
4. Roll back staged rollout if thresholds in rollout plan are breached.

## Related docs

- `docs/RELEASE_MONITORING.md`
- `docs/STAGED_ROLLOUT_PLAN.md`
- `docs/SUPPORT_TRIAGE_TEMPLATES.md`

# Sync Strategy

## Principles
- Never block user actions on network.
- Batch and debounce to reduce API calls.
- Use idempotent event payloads with stable event IDs.

## Queue Behavior
- Enqueue mutation events (`upsert`, `delete`, `create`) with timestamps.
- Debounce window: 4 seconds.
- Batch size: 25 events per request.
- Retry: keep failed events in queue and increment retry counters.

## Conflict Handling
- Latest-write-wins for same `entity_type + id` pair.
- `delete` dominates stale `upsert` events for same entity.
- Non-entity events (no `id`) remain in original order.

## Payload Contract (Proposed)
```json
{
  "sent_at": "2026-01-09T12:34:56.000Z",
  "events": [
    {
      "id": "1700000000_1",
      "entity_type": "note",
      "action": "upsert",
      "payload": {"id": 12, "title": "Biology", "updated_at": "..."},
      "created_at": "...",
      "retry_count": 0
    }
  ]
}
```

## Retry and Fallback
- If endpoint unavailable or device offline, sync exits early and keeps queue intact.
- Manual retry is exposed in Home via `Retry sync`.
- Last sync timestamp and last error are stored and shown to users.

## API Call Minimization
- Debounce burst writes.
- Compact queue before sending.
- Skip network when endpoint is not configured.

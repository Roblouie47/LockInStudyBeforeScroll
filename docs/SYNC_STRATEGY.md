# Sync Strategy

## Principles
- Never block user actions on network.
- Keep local state as source of truth.
- Enforce secure transport and one-time server authorization before any sync submit.
- Keep logs metadata-only and never emit raw sensitive payload text.

## Queue Behavior
- Enqueue mutation events (`upsert`, `delete`, `create`) with timestamps.
- Debounce window: 4 seconds.
- Batch size: 25 events per request.
- Retry: failed events stay in queue and increment retry counters.
- Queue compaction: latest-write-wins per `entity_type + id`, with `delete` dominating stale updates.

## Transport and Trust Controls
- Sync endpoint must be HTTPS and host-allowlisted.
- Sync is blocked unless endpoint allowlist is configured.
- localhost, loopback, and private-network style endpoint targets are rejected.
- Default transport uses certificate pinning (`SYNC_TLS_PINS`) via `PinnedHttpClient`.
- Auth-session endpoint must also be HTTPS and must match sync endpoint host.
- If transport trust checks fail, requests are blocked and queue remains local.

## Auth Session Flow
1. Client computes `batch_hash` from outbound events.
2. Client requests a short-lived sync submit session:
- `POST /sync/events/session`
- purpose: `sync_batch_submission`
- includes `request_id`, `client_id`, `batch_hash`, `batch_size`, `event_ids`, posture signals.
3. Server returns:
- `submit_token` (short TTL, one-time)
- `expires_at_utc`
4. Client submits sync batch:
- `POST /sync/events`
- `Authorization: SyncSession <submit_token>`
- includes `request_id`, `client_id`, `batch_nonce`, `batch_hash`, `events`

## Replay and Abuse Controls
Server-side controls must include all of the following:
- One-time consumption of sync session tokens.
- Strict TTL validation for session tokens.
- Binding checks between session token and submit payload:
  - `request_id`
  - `client_id`
  - `batch_hash`
  - batch size / event IDs digest
- Replay protection on `batch_nonce` and request keys.
- Rate limits per IP and per client ID on session + submit routes.
- Strict payload shape/size limits and hash mismatch rejection.

## Payload Contract
### Session request example
```json
{
  "request_id": "sync-...",
  "requested_at_utc": "2026-04-05T10:00:00.000Z",
  "purpose": "sync_batch_submission",
  "client_id": "sync-client-...",
  "platform": "android",
  "flow_version": "1",
  "client_nonce": "sync-auth-...",
  "batch_hash": "<sha256-hex>",
  "batch_size": 2,
  "event_ids": ["1700000000_0", "1700000000_1"]
}
```

### Batch submit example
```json
{
  "request_id": "sync-...",
  "flow_version": "1",
  "client_id": "sync-client-...",
  "sent_at_utc": "2026-04-05T10:00:01.000Z",
  "batch_nonce": "batch-...",
  "batch_hash": "<sha256-hex>",
  "event_count": 2,
  "events": [
    {
      "id": "1700000000_0",
      "entity_type": "note",
      "action": "upsert",
      "payload": {"id": 12, "title": "Biology"},
      "created_at": "2026-04-05T09:59:59.000Z",
      "retry_count": 0
    }
  ]
}
```

## Queue-at-Rest Protection
- Queue payload is encrypted with AES-GCM when secure storage key material is available.
- Encryption key is persisted in platform secure storage.
- If secure storage is unavailable (for example, limited test environments), queue falls back to plaintext and emits `sync_queue_encryption_unavailable` operational event.

## Retry and Fallback
- If endpoint unavailable or device offline, sync exits early and keeps queue intact.
- Manual retry is exposed in Home via `Retry sync`.
- Last sync timestamp and last error are persisted for UI status.

## Configuration Keys
- `SYNC_ENDPOINT`
- `SYNC_AUTH_SESSION_ENDPOINT` (optional explicit override)
- `SYNC_ALLOWED_ENDPOINTS` (additional allowlisted URLs)
- `SYNC_TLS_PINS` (required when sync endpoint is configured)

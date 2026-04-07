# Offline-First Architecture

## Goals
- Preserve lock and unlock behavior with zero network dependency.
- Keep note save, question generation, and progress recording instant and local.
- Make cloud sync optional and non-blocking.

## Local-First Data Flow
1. UI writes immediately to local storage through `LocalFirstRepository`.
2. Local DB write result is returned to UI (source of truth).
3. A compact event is appended to `SyncQueueService` and persisted as an encrypted queue envelope when secure storage is available.
4. Debounced background sync attempts to flush queued events when online and endpoint is configured.
5. Sync failure never rolls back local data.

## Key Components
- `lib/core/repositories/local_first_repository.dart`: write-through local repository abstraction.
- `lib/core/services/sync_queue_service.dart`: queueing, compaction, batching, retry loop.
- `lib/core/models/models.dart`: `SyncQueueItem` and `SyncStatusModel`.
- UI sync visibility: `SyncStatusCard` in Home dashboard.

## Offline Guarantees
- App lock + quiz unlock: native/local only.
- Note CRUD: local DB first.
- Quiz generation: local extraction + local generator fallback.
- Study analytics: local persistence first, sync as fire-and-forget.

## API/Network Constraints
- Sync endpoint is optional and can be disabled for fully local-only operation.
- When enabled, endpoint must pass trusted HTTPS allowlist checks and pinned transport validation.
- Sync submit requires a short-lived server-issued session token before every batch.
- If endpoint missing, app remains fully functional in local-first mode.
- If offline, queued events are retained for later retry.

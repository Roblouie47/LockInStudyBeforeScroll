# Issue Report Mail Service Setup (Hardened)

This app supports two user-visible delivery modes for Contact Support -> Report Issue:

1. Secure backend mode (preferred):
- App requests a short-lived support submission session from backend.
- Backend returns a one-time, short-TTL submit token.
- App submits report using that token over pinned HTTPS.

2. Email fallback mode:
- If secure backend path is unavailable, app opens native email flow.

Important:
- The app no longer uses a long-lived static support bearer token.
- Security is enforced by server-issued short-lived tokens and one-time submit validation.
- The reference backend now includes hardened support, sync, and billing verification endpoints.

## 1) Configure app build-time Dart defines

Set these keys for secure support backend mode:
- `ISSUE_REPORT_ENDPOINT`
- `ISSUE_REPORT_AUTH_SESSION_ENDPOINT` (optional; defaults to `ISSUE_REPORT_ENDPOINT` + `/session`)
- `ISSUE_REPORT_TLS_PINS`

Set these keys for secure sync backend mode:
- `SYNC_ENDPOINT`
- `SYNC_AUTH_SESSION_ENDPOINT` (optional; defaults to derived `SYNC_ENDPOINT` + `/session`)
- `SYNC_ALLOWED_ENDPOINTS` (optional extra allowlisted URLs)
- `SYNC_TLS_PINS`

Example:

```powershell
flutter run \
  --dart-define=ISSUE_REPORT_ENDPOINT=https://your-api.example.com/support/issue-report \
  --dart-define=ISSUE_REPORT_AUTH_SESSION_ENDPOINT=https://your-api.example.com/support/issue-report/session \
  --dart-define=ISSUE_REPORT_TLS_PINS=sha256/BASE64_PIN_VALUE \
  --dart-define=SYNC_ENDPOINT=https://your-api.example.com/sync/events \
  --dart-define=SYNC_AUTH_SESSION_ENDPOINT=https://your-api.example.com/sync/events/session \
  --dart-define=SYNC_ALLOWED_ENDPOINTS=https://your-api.example.com/sync/events \
  --dart-define=SYNC_TLS_PINS=sha256/BASE64_PIN_VALUE
```

## 2) Backend contract

### A) Support auth session

Method: `POST`
Path: `/support/issue-report/session`

Required input highlights:
- `request_id`
- `requested_at_utc`
- `purpose = issue_report_submission`
- `user_id`
- `flow_version`

Success response:
- `submit_token`
- `expires_at_utc`

### B) Support submit

Method: `POST`
Path: `/support/issue-report`
Headers:
- `Authorization: SupportSession <submit_token>`
- `X-LockIn-Flow-Version`
- `X-LockIn-Request-Id`

Server requirements:
- One-time session token consumption.
- Strict TTL and binding checks (`request_id`, `user_id`, flow version).
- Payload length and attachment size validation.
- Rate limiting and metadata-only logs.

### C) Sync auth session

Method: `POST`
Path: `/sync/events/session`

Required input highlights:
- `request_id`
- `requested_at_utc`
- `purpose = sync_batch_submission`
- `client_id`
- `batch_hash`, `batch_size`, `event_ids`

Success response:
- `submit_token`
- `expires_at_utc`

### D) Sync submit

Method: `POST`
Path: `/sync/events`
Headers:
- `Authorization: SyncSession <submit_token>`
- `X-LockIn-Flow-Version`
- `X-LockIn-Request-Id`

Required payload highlights:
- `request_id`, `client_id`
- `sent_at_utc`
- `batch_nonce`
- `batch_hash`
- `event_count`
- `events`

Server requirements:
- One-time session token consumption.
- Strict token-to-payload binding checks.
- Replay resistance (`batch_nonce`, request replay key).
- Hash verification (`batch_hash`).
- Per-IP and per-client rate limits.
- Strict event payload shape and size checks.

### E) Billing verification session

Method: `POST`
Path: `/v1/billing/google-play/verification-session`

Server requirements:
- Per-IP and per-purchase-token server-side rate limiting.
- Short-lived one-time billing verification session token.
- Session flow binding for package, product, purchase-token hash, and integrity nonce.

### F) Billing verification submit

Method: `POST`
Path: `/v1/billing/google-play/verify-remove-ads`
Headers:
- `Authorization: Bearer <session-token>`
- `x-billing-verification-flow-id: <flow-id>`

Server requirements:
- Session token validation and one-time consumption.
- Flow/header/body binding checks.
- Integrity nonce replay protection.
- Per-IP and per-purchase-token rate limiting.
- Signed entitlement proof payload issuance.

## 3) Mandatory abuse controls

Implement all of the following server-side:
- Short-lived one-time tokens for support, sync, and billing submits.
- Token binding validation to request metadata and flow version.
- Replay resistance for submit requests.
- Rate limits by IP and client/user identity.
- Strict request-body validation and size caps.
- Optional Play Integrity verification before token issuance.
- Safe logs only: no full tokens, no screenshot bytes, no raw sensitive content.

## 4) Hardened backend reference

Reference file:
- `scripts/support_issue_report_service_secure.js`

This script includes:
- `/support/issue-report/session`
- `/support/issue-report`
- `/sync/events/session`
- `/sync/events`
- `/v1/billing/google-play/verification-session`
- `/v1/billing/google-play/verify-remove-ads`

Required server secrets:
- `ISSUE_REPORT_HMAC_SECRET`
- `SYNC_HMAC_SECRET` (defaults to issue secret if omitted)
- `BILLING_SESSION_HMAC_SECRET` (defaults to sync secret if omitted)
- `BILLING_PROOF_SIGNING_PRIVATE_KEY_PEM`
- `RESEND_API_KEY`

Optional config:
- `SUPPORT_TARGET_EMAIL`

## 5) Production checklist

- Keep HMAC secrets in a secret manager and rotate periodically.
- Store one-time/replay tracking keys in Redis or database for multi-instance deployments.
- Verify Play Integrity token server-side before issuing submit tokens.
- Add gateway/WAF rate-limit rules in front of API routes.
- Emit metrics for session issuance, submit success/failure, 401/409/429 spikes.
- Keep all user-facing support copy in English.

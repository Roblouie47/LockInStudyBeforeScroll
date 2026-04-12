# Billing Entitlement Security Hardening

## Scope
This document defines the production security contract for Remove Ads purchase verification.

The client no longer uses a static embedded backend API key for billing verification.

Reference backend implementation in this repository:
- `scripts/support_issue_report_service_secure.js`

Billing routes implemented in the reference service:
- `POST /v1/billing/google-play/verification-session`
- `POST /v1/billing/google-play/verify-remove-ads`
- `POST /v1/billing/google-play/rtdn`

Minimum backend environment for the reference service:
- `BILLING_GOOGLE_SERVICE_ACCOUNT_EMAIL`
- `BILLING_GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY_PEM`
- `BILLING_SESSION_HMAC_SECRET`
- `BILLING_PROOF_SIGNING_PRIVATE_KEY_PEM`
- `BILLING_RTDN_AUTH_TOKEN`
- `BILLING_ALLOWED_PACKAGES`
- `BILLING_ALLOWED_PRODUCT_IDS`

## Security Baseline
- Trust source of truth: backend-verified Google Play purchase data.
- Client role: submit purchase token and attestation data, then consume signed entitlement proof.
- Local cache: convenience only; never the root trust authority.

## Required Backend Flow

### 1) Create Verification Session
`POST /v1/billing/google-play/verification-session`

Client request (minimum):
- `platform`
- `packageName`
- `productId`
- `purchaseToken`
- `verificationReason`
- `clientSecurity`
- `requestedAtMs`

Backend must:
- Apply rate limits before expensive operations.
- Validate package/product policy.
- Evaluate abuse signals (IP/device fingerprint/repeated token attempts).
- Create a short-lived one-time verification session (`<= 5 minutes`).
- Create a server nonce bound to the session/flow.
- Persist session state and nonce with strict TTL.

Backend response (minimum):
- `authToken` (short-lived, scoped to billing verify)
- `flowId`
- `integrityMode: "standard"`
- `issuedAtMs`
- `expiresAtMs`
- `requiresIntegrity` (normally true; may be `false` only for backend-confirmed Google Play license-test purchases on trusted Play installs)

### 2) Verify Purchase
`POST /v1/billing/google-play/verify-remove-ads`

Client headers:
- `Authorization: Bearer <authToken>`
- `x-billing-verification-flow-id: <flowId>`

Client body includes:
- purchase payload fields (`purchaseToken`, `orderId`, `productId`, `packageName`)
- `verificationSession` metadata (`flowId`, timestamps)
- Play Integrity Standard token bound to the exact verify payload via `requestHash`

Backend must reject requests when:
- Auth token is missing, expired, invalid, wrong scope, or wrong audience.
- Header flow id does not match token/session flow id.
- Session is expired, reused, or unknown.
- Integrity token validation fails when the session requires integrity.
- Integrity nonce does not match stored nonce when the session requires integrity.
- Nonce/session pair was already consumed (replay) when the session requires integrity.
- Google Play purchase token verification fails.
- Product/package/account binding does not match expected entitlement target.

## Play Integrity Requirements
- Verify Integrity token server-side using Google APIs.
- Enforce `requestHash` equality with the exact billing action payload.
- Enforce strict app and device verdict policy for high-value billing actions.
- Reject weak verdicts in production for entitlement grant paths.
- License-test billing is a separate backend-controlled policy path. It may skip integrity only when Google Play purchase verification identifies a test purchase, while production and normal user purchases must continue to require integrity.

## Replay Protection
- Standard Integrity requests must be bound to the exact verify request via `requestHash`.
- Integrity tokens and billing verify sessions must be single-use.
- Session TTL must remain short and replay attempts must be rejected and logged as abuse events.
- Session tokens must be short-lived and invalid after first successful verify where policy requires.

## Rate Limiting and Abuse Controls
Minimum controls for both endpoints:
- Per-IP rate limit.
- Per-device-id/fingerprint rate limit.
- Per-account and per-purchase-token throttles.
- Burst + sustained limits with temporary backoff.
- Progressive penalties for repeated invalid integrity/nonce/session attempts.

Recommended response behavior:
- Return `429` for throttled attempts.
- Avoid disclosing sensitive internals in error messages.
- Emit security events for SIEM/alerting.

Reference-service implementation details:
- Session endpoint applies per-IP and per-purchase-token throttles before issuing a verify session.
- Verify endpoint applies per-IP and per-purchase-token throttles before verification.
- Session token (`Bearer`) is one-time and flow-bound.
- Integrity nonce replay is rejected server-side.

## Signed Entitlement Proof Requirements
Backend-issued proof should be signed (Ed25519) and include at least:
- `jti` (single-use anti-replay id)
- `iat` (issued-at timestamp)
- `exp` (short expiration timestamp)
- `entitlement.active`
- `entitlement.productId`
- `entitlement.packageName`
- `entitlement.purchaseTokenHash` (sha256)
- `entitlement.accountBindingHash` (stable account binding)
- `entitlement.deviceBindingHash` (stable device binding where policy applies)
- `entitlement.verifiedAtMs`
- `entitlement.expiresAtMs`
- `entitlement.verificationFlowId`

Client-side proof checks are defense-in-depth. Backend verification remains authoritative.

TTL policy guidance:
- Keep proof lifetime short (`<= 6 hours` recommended for mobile cache).
- Reissue proofs through the secure verification session flow.
- Reject proofs missing `jti`, `iat`, `exp`, purchase-token binding, or required account/device bindings.

## Restore Flow Security
- Restore must run through the same verification-session + verify path.
- Never grant entitlement from local booleans alone.
- Never trust restore callback without backend validation.
- Legitimate buyers should restore successfully once server checks pass.

## RTDN Revocation Path
- Configure Google Play RTDN to call `POST /v1/billing/google-play/rtdn`.
- Protect the RTDN endpoint with backend authentication and idempotent message handling.
- On refund, chargeback, cancellation, or other void/revocation signals, update entitlement state immediately on the backend.
- Client refresh must pull backend truth on app launch and app foreground so revoked entitlements do not survive locally.

## Logging and Diagnostics Safety
Do not log raw:
- purchase tokens
- integrity tokens
- session auth tokens
- nonce values
- signed proof payload/signature

Log only safe metadata such as status codes, reason categories, and anonymized counters.

## Current Client Enforcement Notes
The app now:
- Removes static API-key billing header trust.
- Requires short-lived session auth for verify calls.
- Uses Play Integrity Standard requests bound to the verify action with `requestHash`.
- Binds proof validation to verification flow id on fresh verifies.
- Applies local anti-abuse throttling before verification calls.

Backend protections listed above are mandatory for full production hardening.

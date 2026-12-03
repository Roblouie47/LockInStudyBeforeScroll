# Referral + Coupon Service

This service implements referral and coupon APIs for LockIn.

## Business Condition For Referral Completion
A referral is considered completed only when all of the following are true at `/referrals/redeem` time:
1. Invitee is authenticated with a verified Google account identity (`googleSub`) from `/auth/google-play`.
2. Invitee session is first-time eligible (`googleSub` account was just created at backend auth).
3. Referral code format is valid and code belongs to an active inviter.
4. Invitee is not the inviter (no self-referral).
5. Invitee has never redeemed any referral before.

When completion succeeds, reward grants are atomic in one transaction:
- Referrer receives `+2` coupons (`referral_reward_referrer`).
- Invitee receives `+2` coupons (`referral_reward_invitee`).

Install/download alone never grants coupons. Rewarding occurs only on an accepted `/referrals/redeem` completion event.

## Redeem Response Contract
`POST /referrals/redeem` returns:
- `status`: `accepted | rejected | already_redeemed`
- `reason` (when not accepted):
	- `self_referral`
	- `invalid_code`
	- `inviter_not_found`
	- `ineligible_not_new_user`
	- `already_redeemed`
	- `idempotent_replay`
	- `policy_blocked`

Idempotency is enforced by `requestId` with replay persistence (`request_replays`) and transaction boundaries.

## Quiz Creation Coupon Lifecycle
Coupon usage for quiz creation is server-authoritative and correlated by:
- `purpose`: `create_quiz_step1 | generate_quiz_step4`
- `creationSessionId` (UUID v4)

Lifecycle states:
- `consumed -> completed` (terminal)
- `consumed -> refunded` (terminal)

Transitions are atomic and idempotent. Once terminal, additional transitions are rejected deterministically.

### Consume
`POST /coupons/consume`

Request:
```json
{
	"purpose": "create_quiz_step1",
	"creationSessionId": "uuid-v4",
	"requestId": "uuid-v4",
	"metadata": {
		"quizDraftId": "optional"
	}
}
```

### Refund
`POST /coupons/refund`

Request:
```json
{
	"purpose": "create_quiz_step1",
	"creationSessionId": "uuid-v4",
	"requestId": "uuid-v4",
	"reason": "quiz_creation_abandoned"
}
```

Response:
```json
{
	"refunded": true,
	"balance": 0,
	"transactionId": "uuid",
	"status": "refunded"
}
```

Possible `status` values:
- `refunded`
- `already_completed`
- `already_refunded`
- `not_eligible`

### Complete
`POST /coupons/complete`

Request:
```json
{
	"purpose": "create_quiz_step1",
	"creationSessionId": "uuid-v4",
	"requestId": "uuid-v4",
	"reason": "quiz_creation_completed"
}
```

Response:
```json
{
	"completed": true,
	"status": "completed"
}
```

Possible `status` values:
- `completed`
- `already_completed`
- `already_refunded`
- `not_eligible`

## Reinstall Persistence
Wallet balance and referral history are server-authoritative and keyed by `googleSub`.
On login, server emits `coupon_restore_on_login` and returns:
- current wallet balance
- referral redemption status (`hasRedeemed`, `status`)

Reinstall/sign-in with the same `googleSub` restores prior state and does not re-qualify the user as new.

## Observability Events
Structured server logs include:
- `referral_redeem_attempted`
- `referral_redeemed`
- `referral_redeem_rejected`
- `referral_reward_granted_referrer`
- `referral_reward_granted_invitee`
- `coupon_restore_on_login`
- `coupon_refund_requested`
- `coupon_refund_success`
- `coupon_refund_skipped_completed`
- `coupon_refund_failed`

## Environment Variables
- `REFERRAL_SERVICE_PORT` (default: `8787`)
- `REFERRAL_DB_PATH` (default: `backend/referral_coupon_service/data/referral_coupon.sqlite`)
- `GOOGLE_OAUTH_AUDIENCES` (required; comma/space-separated OAuth client IDs)
- `APP_SESSION_JWT_SECRET` (required; >= 32 chars)
- `APP_SESSION_JWT_ISSUER` (default: `lockin-referral`)
- `APP_SESSION_JWT_AUDIENCE` (default: `lockin-app`)
- `APP_SESSION_TTL_SECONDS` (default: `1209600` = 14 days)
- `REFERRAL_DEEP_LINK_HOST` (default: `lockin.app`). Use the same exact hostname in the Android build.
- `REFERRAL_LINK_BASE_URL` (default: `https://<REFERRAL_DEEP_LINK_HOST>/invite`). If supplied, it must match that HTTPS origin and path.
- `PLAY_APP_SIGNING_CERT_SHA256` (colon-delimited SHA-256 fingerprint from Play Console). The service uses this to serve Digital Asset Links on the canonical invite host.

Configure the public invite host to serve `/invite` and `/.well-known/assetlinks.json` over HTTPS. Use the deployed `/account-deletion` URL in the app and Play Console. It provides an email request for users who cannot open the app. Verify that the support inbox processes requests and confirms account ownership before deletion.

Android authenticates with `POST /auth/google-play` and an `idToken` field. The web exchange uses `POST /auth/google` with `id_token` and now resolves to the same account and bearer session. Account deletion uses `DELETE /me` with a bearer session and a verified Google ID token for the same account. Removing the database profile invalidates existing sessions. Other users retain earned wallet credits without the deleted account's identifier in their reward metadata. Configure backups and service log retention to match the published privacy policy.

## Run
```bash
npm run referral-service
```

## Test
```bash
npm run referral-service:test
```

## Migration
The schema migration is in:
- `backend/referral_coupon_service/migrations/001_referral_coupon.sql`

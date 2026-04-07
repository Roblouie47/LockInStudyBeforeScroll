import crypto from 'node:crypto';
import express from 'express';
import { Resend } from 'resend';

const app = express();
app.set('trust proxy', true);
app.use(express.json({ limit: '5mb', strict: true }));

const resend = new Resend(process.env.RESEND_API_KEY);
const ISSUE_REPORT_HMAC_SECRET = process.env.ISSUE_REPORT_HMAC_SECRET || '';
const SYNC_HMAC_SECRET = process.env.SYNC_HMAC_SECRET || ISSUE_REPORT_HMAC_SECRET;
const BILLING_SESSION_HMAC_SECRET =
  process.env.BILLING_SESSION_HMAC_SECRET || SYNC_HMAC_SECRET;
const BILLING_PROOF_SIGNING_PRIVATE_KEY_PEM =
  process.env.BILLING_PROOF_SIGNING_PRIVATE_KEY_PEM || '';
const BILLING_ALLOWED_PACKAGES = (process.env.BILLING_ALLOWED_PACKAGES || 'com.lockin.app')
  .split(/[\s,;]+/)
  .map((value) => value.trim())
  .filter((value) => value.length > 0);
const BILLING_ALLOWED_PRODUCT_IDS = (process.env.BILLING_ALLOWED_PRODUCT_IDS || 'remove_ads_99_php')
  .split(/[\s,;]+/)
  .map((value) => value.trim())
  .filter((value) => value.length > 0);
const SUPPORT_TARGET_EMAIL =
  process.env.SUPPORT_TARGET_EMAIL || 'roblouie670@gmail.com';

if (!ISSUE_REPORT_HMAC_SECRET) {
  throw new Error('ISSUE_REPORT_HMAC_SECRET is required');
}
if (!SYNC_HMAC_SECRET) {
  throw new Error('SYNC_HMAC_SECRET is required');
}
if (!BILLING_SESSION_HMAC_SECRET) {
  throw new Error('BILLING_SESSION_HMAC_SECRET is required');
}
if (!BILLING_PROOF_SIGNING_PRIVATE_KEY_PEM) {
  throw new Error('BILLING_PROOF_SIGNING_PRIVATE_KEY_PEM is required');
}
if (BILLING_ALLOWED_PACKAGES.length === 0) {
  throw new Error('BILLING_ALLOWED_PACKAGES must contain at least one package');
}
if (BILLING_ALLOWED_PRODUCT_IDS.length === 0) {
  throw new Error('BILLING_ALLOWED_PRODUCT_IDS must contain at least one product id');
}

let billingProofPrivateKey;
try {
  billingProofPrivateKey = crypto.createPrivateKey({
    key: BILLING_PROOF_SIGNING_PRIVATE_KEY_PEM,
    format: 'pem',
  });
} catch (error) {
  throw new Error(`BILLING_PROOF_SIGNING_PRIVATE_KEY_PEM is invalid: ${error.message}`);
}

const SUPPORT_FLOW_VERSION = '2';
const SYNC_FLOW_VERSION = '1';
const BILLING_SESSION_SCOPE = 'billing_google_play_verify';

const SUPPORT_SESSION_TTL_MS = 60 * 1000;
const SYNC_SESSION_TTL_MS = 90 * 1000;
const BILLING_SESSION_TTL_MS = 3 * 60 * 1000;
const BILLING_PROOF_TTL_MS = 6 * 60 * 60 * 1000;
const ONE_TIME_GRACE_MS = 30 * 1000;
const MAX_CLOCK_SKEW_MS = 10 * 60 * 1000;

const MAX_TITLE_LENGTH = 120;
const MAX_DESCRIPTION_LENGTH = 4000;
const MAX_SCREENSHOT_BYTES = 2 * 1024 * 1024;

const MAX_SYNC_BATCH_EVENTS = 25;
const MAX_SYNC_EVENT_PAYLOAD_BYTES = 80 * 1024;
const MAX_SYNC_BATCH_PAYLOAD_BYTES = 512 * 1024;
const MAX_SYNC_RETRY_COUNT = 1000;
const SYNC_NONCE_TTL_MS = 60 * 60 * 1000;
const SYNC_REQUEST_TTL_MS = 60 * 60 * 1000;

const MAX_BILLING_PURCHASE_TOKEN_LENGTH = 4096;
const BILLING_FLOW_TTL_MS = 60 * 60 * 1000;
const BILLING_SESSION_MIN_ISSUED_AT_DRIFT_MS = 60 * 1000;
const IDEMPOTENCY_RECORD_TTL_MS = 24 * 60 * 60 * 1000;
const IDEMPOTENCY_IN_FLIGHT_TTL_MS = 2 * 60 * 1000;
const MIN_IDEMPOTENCY_KEY_LENGTH = 16;
const MAX_IDEMPOTENCY_KEY_LENGTH = 200;

const RATE_WINDOW_MS = 15 * 60 * 1000;

const usedSupportSessionIds = new Map();
const usedSupportRequestIds = new Map();
const usedSyncSessionIds = new Map();
const usedSyncClientNonces = new Map();
const usedSyncRequestIds = new Map();
const usedBillingSessionIds = new Map();
const billingVerificationFlows = new Map();
const usedBillingIntegrityNonces = new Map();

const supportSessionRateByIp = new Map();
const supportSessionRateByUser = new Map();
const supportSessionRateByDevice = new Map();
const supportSubmitRateByIp = new Map();
const supportSubmitRateByUser = new Map();
const supportSubmitRateByDevice = new Map();
const syncSessionRateByIp = new Map();
const syncSessionRateByClient = new Map();
const syncSubmitRateByIp = new Map();
const syncSubmitRateByClient = new Map();
const billingSessionRateByIp = new Map();
const billingSessionRateByToken = new Map();
const billingSessionRateByDevice = new Map();
const billingVerifyRateByIp = new Map();
const billingVerifyRateByToken = new Map();
const billingVerifyRateByDevice = new Map();

const supportSubmissionIdempotency = new Map();
const billingSessionIdempotency = new Map();

function nowMs() {
  return Date.now();
}

function pruneRateBucket(bucket, windowMs) {
  const min = nowMs() - windowMs;
  while (bucket.length > 0 && bucket[0] < min) {
    bucket.shift();
  }
}

function pruneRateMap(rateMap, windowMs) {
  for (const [key, bucket] of rateMap.entries()) {
    pruneRateBucket(bucket, windowMs);
    if (bucket.length === 0) {
      rateMap.delete(key);
    }
  }
}

function checkRateLimit(rateMap, key, limit, windowMs) {
  const bucket = rateMap.get(key) || [];
  pruneRateBucket(bucket, windowMs);
  if (bucket.length >= limit) {
    return false;
  }
  bucket.push(nowMs());
  rateMap.set(key, bucket);
  return true;
}

function pruneExpiryMap(map, now) {
  for (const [key, expiryMs] of map.entries()) {
    if (expiryMs < now) {
      map.delete(key);
    }
  }
}

function pruneStructuredExpiryMap(map, now, readExpiryMs) {
  for (const [key, value] of map.entries()) {
    const expiryMs = readExpiryMs(value);
    if (!Number.isFinite(expiryMs) || expiryMs < now) {
      map.delete(key);
    }
  }
}

function pruneIdempotencyMap(map, now) {
  for (const [key, value] of map.entries()) {
    if (!value || typeof value !== 'object') {
      map.delete(key);
      continue;
    }
    const expiresAtMs = parseInteger(value.expiresAtMs);
    if (expiresAtMs == null || expiresAtMs < now) {
      map.delete(key);
    }
  }
}

function base64url(input) {
  return Buffer.from(input).toString('base64url');
}

function safeTimingEqual(left, right) {
  const leftBuffer = Buffer.from(String(left || ''), 'utf8');
  const rightBuffer = Buffer.from(String(right || ''), 'utf8');
  if (leftBuffer.length !== rightBuffer.length) {
    return false;
  }
  return crypto.timingSafeEqual(leftBuffer, rightBuffer);
}

function signToken(payload, secret) {
  const body = base64url(JSON.stringify(payload));
  const signature = crypto
    .createHmac('sha256', secret)
    .update(body)
    .digest('base64url');
  return `${body}.${signature}`;
}

function parseInteger(value) {
  if (typeof value === 'number' && Number.isFinite(value)) {
    return Math.trunc(value);
  }
  if (typeof value === 'string' && value.trim()) {
    const parsed = Number.parseInt(value.trim(), 10);
    if (Number.isFinite(parsed)) {
      return parsed;
    }
  }
  return null;
}

function parseIntegerInRange(value, min, max) {
  const parsed = parseInteger(value);
  if (parsed == null || parsed < min || parsed > max) {
    return null;
  }
  return parsed;
}

function verifyToken(token, secret) {
  const parts = String(token || '').split('.');
  if (parts.length !== 2) {
    return null;
  }

  const [body, signature] = parts;
  const expectedSignature = crypto
    .createHmac('sha256', secret)
    .update(body)
    .digest('base64url');

  if (!safeTimingEqual(signature, expectedSignature)) {
    return null;
  }

  let payload;
  try {
    payload = JSON.parse(Buffer.from(body, 'base64url').toString('utf8'));
  } catch (_) {
    return null;
  }

  if (!payload || typeof payload !== 'object') {
    return null;
  }

  const exp = parseInteger(payload.exp);
  if (exp == null || nowMs() > exp) {
    return null;
  }

  payload.exp = exp;
  return payload;
}

function parseUtcMs(value) {
  const raw = String(value || '').trim();
  if (!raw) {
    return null;
  }
  const parsed = Date.parse(raw);
  if (!Number.isFinite(parsed)) {
    return null;
  }
  return parsed;
}

function withinClockSkew(utcMs, skewMs) {
  return Math.abs(nowMs() - utcMs) <= skewMs;
}

function sanitizeText(value, maxLength) {
  const text = String(value || '')
    .replace(/[\u0000-\u001F\u007F]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  return text.slice(0, maxLength);
}

function markUnique(map, key, expiryMs) {
  const existing = map.get(key);
  if (existing && existing > nowMs()) {
    return false;
  }
  map.set(key, expiryMs);
  return true;
}

function readOpaqueId(value, options = {}) {
  const minLength = options.minLength ?? 8;
  const maxLength = options.maxLength ?? 200;
  const raw = String(value || '').trim();
  if (raw.length < minLength || raw.length > maxLength) {
    return '';
  }
  if (!/^[A-Za-z0-9._:-]+$/.test(raw)) {
    return '';
  }
  return raw;
}

function readHexDigest(value) {
  const raw = String(value || '').trim().toLowerCase();
  if (!/^[0-9a-f]{64}$/.test(raw)) {
    return '';
  }
  return raw;
}

function isPlainObject(value) {
  return (
    value != null &&
    typeof value === 'object' &&
    !Array.isArray(value) &&
    Object.getPrototypeOf(value) === Object.prototype
  );
}

function sha256Hex(raw) {
  return crypto.createHash('sha256').update(raw).digest('hex');
}

function extractAuthToken(authorizationHeader, prefix) {
  const auth = String(authorizationHeader || '');
  if (!auth.startsWith(`${prefix} `)) {
    return '';
  }
  return auth.slice(prefix.length + 1).trim();
}

function readNonEmptyString(value, minLength = 1, maxLength = 512) {
  const raw = String(value || '').trim();
  if (raw.length < minLength || raw.length > maxLength) {
    return '';
  }
  return raw;
}

function readIdempotencyKey(value) {
  const raw = String(value || '').trim();
  if (
    raw.length < MIN_IDEMPOTENCY_KEY_LENGTH ||
    raw.length > MAX_IDEMPOTENCY_KEY_LENGTH
  ) {
    return '';
  }
  if (!/^[A-Za-z0-9._:-]+$/.test(raw)) {
    return '';
  }
  return raw;
}

function readOptionalDeviceAbuseKey(value) {
  const normalized = normalizeHashLike(value);
  return normalized || '';
}

function idempotencyRequestHash(value) {
  return sha256Hex(JSON.stringify(value));
}

function resolveIdempotencyRecord(map, scopeKey, now) {
  const record = map.get(scopeKey);
  if (!record) {
    return null;
  }

  const expiresAtMs = parseInteger(record.expiresAtMs);
  if (expiresAtMs == null || expiresAtMs < now) {
    map.delete(scopeKey);
    return null;
  }

  return record;
}

function beginIdempotentRequest({
  map,
  scopeKey,
  bindingKey,
  payloadHash,
  now,
  replayStatusCode,
  replayBody,
  onReplay,
}) {
  const existing = resolveIdempotencyRecord(map, scopeKey, now);
  if (existing) {
    if (existing.bindingKey !== bindingKey || existing.payloadHash !== payloadHash) {
      return {
        accepted: false,
        response: { status: 409, body: { error: 'idempotency_key_conflict' } },
      };
    }

    if (existing.state === 'in_flight') {
      return {
        accepted: false,
        response: {
          status: 202,
          headers: { 'Retry-After': '2' },
          body: { accepted: true, in_flight: true },
        },
      };
    }

    const persistedStatus = parseInteger(existing.replayStatusCode);
    const replayResponse = {
      status: persistedStatus == null ? replayStatusCode : persistedStatus,
      headers: {
        'Idempotency-Replayed': 'true',
      },
      body:
        existing.replayBody === undefined
          ? replayBody
          : existing.replayBody,
    };
    if (typeof onReplay === 'function') {
      onReplay(existing, replayResponse);
    }
    return { accepted: false, response: replayResponse };
  }

  map.set(scopeKey, {
    state: 'in_flight',
    bindingKey,
    payloadHash,
    expiresAtMs: now + IDEMPOTENCY_IN_FLIGHT_TTL_MS,
  });
  return { accepted: true };
}

function completeIdempotentRequest({
  map,
  scopeKey,
  bindingKey,
  payloadHash,
  replayStatusCode,
  replayBody,
}) {
  map.set(scopeKey, {
    state: 'completed',
    bindingKey,
    payloadHash,
    replayStatusCode,
    replayBody,
    completedAtMs: nowMs(),
    expiresAtMs: nowMs() + IDEMPOTENCY_RECORD_TTL_MS,
  });
}

function resetIdempotentRequest(map, scopeKey) {
  map.delete(scopeKey);
}

function readBillingPurchaseToken(value) {
  const token = readNonEmptyString(value, 8, MAX_BILLING_PURCHASE_TOKEN_LENGTH);
  if (!token) {
    return '';
  }
  if (!/^[A-Za-z0-9._\-:+=/]+$/.test(token)) {
    return '';
  }
  return token;
}

function normalizeHashLike(value) {
  const raw = String(value || '').trim().toLowerCase();
  if (!raw) {
    return '';
  }
  if (/^[0-9a-f]{32,128}$/.test(raw)) {
    return raw;
  }
  return sha256Hex(raw);
}

function billingFlowId(tokenHash) {
  const randomSuffix = crypto.randomBytes(9).toString('base64url');
  return `bill-${tokenHash.slice(0, 12)}-${randomSuffix}`;
}

function billingNonce() {
  return `bill-int-${crypto.randomBytes(18).toString('base64url')}`;
}

function assertAllowedBillingScope(packageName, productId) {
  const packageAllowed = BILLING_ALLOWED_PACKAGES.includes(packageName);
  const productAllowed = BILLING_ALLOWED_PRODUCT_IDS.includes(productId);
  return packageAllowed && productAllowed;
}

function validateBillingSessionRequest(body) {
  if (!isPlainObject(body)) {
    return { error: 'invalid_payload', status: 400 };
  }

  const platform = String(body.platform || '').trim().toLowerCase();
  const packageName = readNonEmptyString(body.packageName, 3, 200);
  const productId = readNonEmptyString(body.productId, 3, 200);
  const purchaseToken = readBillingPurchaseToken(body.purchaseToken);
  const verificationReason = readNonEmptyString(body.verificationReason, 3, 120);
  const requestedAtMs = parseInteger(body.requestedAtMs);

  if (
    platform !== 'android' ||
    !packageName ||
    !productId ||
    !purchaseToken ||
    !verificationReason ||
    requestedAtMs == null
  ) {
    return { error: 'invalid_payload', status: 400 };
  }

  if (!withinClockSkew(requestedAtMs, MAX_CLOCK_SKEW_MS)) {
    return { error: 'invalid_requested_at', status: 400 };
  }

  if (!assertAllowedBillingScope(packageName, productId)) {
    return { error: 'billing_scope_not_allowed', status: 403 };
  }

  const clientSecurity = isPlainObject(body.clientSecurity) ? body.clientSecurity : {};
  const deviceBindingHash = normalizeHashLike(clientSecurity.deviceBindingHash || '');
  const purchaseTokenHash = sha256Hex(purchaseToken);

  const derivedAccountBindingHash = sha256Hex(
    `${packageName}:${productId}:${purchaseTokenHash}`,
  );

  return {
    platform,
    packageName,
    productId,
    purchaseToken,
    purchaseTokenHash,
    verificationReason,
    requestedAtMs,
    accountBindingHash: derivedAccountBindingHash,
    deviceBindingHash,
  };
}

function validateBillingVerifyRequest(body) {
  if (!isPlainObject(body)) {
    return { error: 'invalid_payload', status: 400 };
  }

  const platform = String(body.platform || '').trim().toLowerCase();
  const packageName = readNonEmptyString(body.packageName, 3, 200);
  const productId = readNonEmptyString(body.productId, 3, 200);
  const purchaseToken = readBillingPurchaseToken(body.purchaseToken);
  const purchaseTokenHash = sha256Hex(purchaseToken);

  const verificationSession = isPlainObject(body.verificationSession)
    ? body.verificationSession
    : {};
  const flowId = readOpaqueId(verificationSession.flowId, {
    minLength: 10,
    maxLength: 220,
  });
  const sessionIssuedAtMs = parseInteger(verificationSession.issuedAtMs);
  const sessionExpiresAtMs = parseInteger(verificationSession.expiresAtMs);

  if (
    platform !== 'android' ||
    !packageName ||
    !productId ||
    !purchaseToken ||
    !flowId ||
    sessionIssuedAtMs == null ||
    sessionExpiresAtMs == null
  ) {
    return { error: 'invalid_payload', status: 400 };
  }

  if (!assertAllowedBillingScope(packageName, productId)) {
    return { error: 'billing_scope_not_allowed', status: 403 };
  }

  const proofBinding = isPlainObject(body.proofBinding) ? body.proofBinding : {};
  const boundPurchaseHash = normalizeHashLike(proofBinding.purchaseTokenHash || '');
  const expectedAccountBindingHash = normalizeHashLike(
    proofBinding.expectedAccountBindingHash || '',
  );
  const expectedDeviceBindingHash = normalizeHashLike(
    proofBinding.expectedDeviceBindingHash || '',
  );

  if (!boundPurchaseHash || !safeTimingEqual(boundPurchaseHash, purchaseTokenHash)) {
    return { error: 'purchase_token_hash_mismatch', status: 401 };
  }

  const integrity = isPlainObject(body.integrity) ? body.integrity : {};
  const integrityToken = readNonEmptyString(integrity.token, 20, 20000);
  const integrityNonce = readNonEmptyString(integrity.nonce, 10, 300);

  if (!integrityToken || !integrityNonce) {
    return { error: 'missing_integrity_payload', status: 401 };
  }

  return {
    platform,
    packageName,
    productId,
    purchaseToken,
    purchaseTokenHash,
    flowId,
    sessionIssuedAtMs,
    sessionExpiresAtMs,
    expectedAccountBindingHash,
    expectedDeviceBindingHash,
    integrityNonce,
  };
}

function signBillingProofPayload(claims) {
  const payloadJson = JSON.stringify(claims);
  const payloadBytes = Buffer.from(payloadJson, 'utf8');
  const signatureBytes = crypto.sign(null, payloadBytes, billingProofPrivateKey);

  return {
    payload: payloadBytes.toString('base64url'),
    signature: signatureBytes.toString('base64url'),
  };
}

function validateSyncSessionRequest(body) {
  if (!isPlainObject(body)) {
    return { error: 'invalid_auth_session_payload', status: 400 };
  }

  const requestId = readOpaqueId(body.request_id, { minLength: 8, maxLength: 220 });
  const clientId = readOpaqueId(body.client_id, { minLength: 8, maxLength: 220 });
  const purpose = String(body.purpose || '').trim();
  const flowVersion = String(body.flow_version || '').trim();
  const requestedAtMs = parseUtcMs(body.requested_at_utc);
  const batchHash = readHexDigest(body.batch_hash);
  const batchSize = parseIntegerInRange(body.batch_size, 1, MAX_SYNC_BATCH_EVENTS);
  const eventIdsRaw = Array.isArray(body.event_ids) ? body.event_ids : null;

  if (!requestId || !clientId || !batchHash || batchSize == null || !eventIdsRaw) {
    return { error: 'invalid_auth_session_payload', status: 400 };
  }
  if (purpose !== 'sync_batch_submission' || flowVersion !== SYNC_FLOW_VERSION) {
    return { error: 'invalid_auth_session_purpose', status: 400 };
  }
  if (requestedAtMs == null || !withinClockSkew(requestedAtMs, MAX_CLOCK_SKEW_MS)) {
    return { error: 'invalid_auth_session_timestamp', status: 400 };
  }
  if (eventIdsRaw.length !== batchSize) {
    return { error: 'invalid_auth_session_event_count', status: 400 };
  }

  const eventIds = [];
  for (const eventIdValue of eventIdsRaw) {
    const eventId = readOpaqueId(eventIdValue, { minLength: 1, maxLength: 200 });
    if (!eventId) {
      return { error: 'invalid_auth_session_event_id', status: 400 };
    }
    eventIds.push(eventId);
  }

  if (new Set(eventIds).size !== eventIds.length) {
    return { error: 'duplicate_auth_session_event_id', status: 400 };
  }

  const eventIdsDigest = sha256Hex(JSON.stringify(eventIds));

  return {
    requestId,
    clientId,
    purpose,
    flowVersion,
    requestedAtMs,
    batchHash,
    batchSize,
    eventIdsDigest,
  };
}

function validateSyncSubmitRequest(body) {
  if (!isPlainObject(body)) {
    return { error: 'invalid_payload', status: 400 };
  }

  const requestId = readOpaqueId(body.request_id, { minLength: 8, maxLength: 220 });
  const clientId = readOpaqueId(body.client_id, { minLength: 8, maxLength: 220 });
  const flowVersion = String(body.flow_version || '').trim();
  const sentAtMs = parseUtcMs(body.sent_at_utc);
  const batchNonce = readOpaqueId(body.batch_nonce, { minLength: 8, maxLength: 220 });
  const batchHash = readHexDigest(body.batch_hash);
  const events = Array.isArray(body.events) ? body.events : null;

  if (!requestId || !clientId || !batchNonce || !batchHash || !events) {
    return { error: 'invalid_payload', status: 400 };
  }
  if (flowVersion !== SYNC_FLOW_VERSION) {
    return { error: 'invalid_flow_version', status: 400 };
  }
  if (sentAtMs == null || !withinClockSkew(sentAtMs, MAX_CLOCK_SKEW_MS)) {
    return { error: 'invalid_sent_timestamp', status: 400 };
  }
  if (events.length <= 0 || events.length > MAX_SYNC_BATCH_EVENTS) {
    return { error: 'invalid_event_count', status: 400 };
  }

  const eventCount = parseIntegerInRange(body.event_count, 1, MAX_SYNC_BATCH_EVENTS);
  if (eventCount == null || eventCount !== events.length) {
    return { error: 'invalid_event_count', status: 400 };
  }

  const eventIds = [];
  for (const event of events) {
    if (!isPlainObject(event)) {
      return { error: 'invalid_event_object', status: 400 };
    }

    const id = readOpaqueId(event.id, { minLength: 1, maxLength: 200 });
    const entityType = readOpaqueId(event.entity_type, { minLength: 1, maxLength: 120 });
    const action = String(event.action || '').trim();
    const createdAtMs = parseUtcMs(event.created_at);
    const retryCount = parseIntegerInRange(event.retry_count, 0, MAX_SYNC_RETRY_COUNT);

    if (!id || !entityType || !action || createdAtMs == null || retryCount == null) {
      return { error: 'invalid_event_fields', status: 400 };
    }
    if (!['create', 'upsert', 'delete'].includes(action)) {
      return { error: 'invalid_event_action', status: 400 };
    }

    const payload = event.payload;
    if (!isPlainObject(payload)) {
      return { error: 'invalid_event_payload', status: 400 };
    }

    let payloadJson;
    try {
      payloadJson = JSON.stringify(payload);
    } catch (_) {
      return { error: 'invalid_event_payload', status: 400 };
    }

    if (Buffer.byteLength(payloadJson, 'utf8') > MAX_SYNC_EVENT_PAYLOAD_BYTES) {
      return { error: 'event_payload_too_large', status: 400 };
    }

    eventIds.push(id);
  }

  const eventsJson = JSON.stringify(events);
  if (Buffer.byteLength(eventsJson, 'utf8') > MAX_SYNC_BATCH_PAYLOAD_BYTES) {
    return { error: 'batch_payload_too_large', status: 400 };
  }

  const computedBatchHash = sha256Hex(eventsJson);
  if (!safeTimingEqual(batchHash, computedBatchHash)) {
    return { error: 'batch_hash_mismatch', status: 401 };
  }

  const eventIdsDigest = sha256Hex(JSON.stringify(eventIds));

  return {
    requestId,
    clientId,
    flowVersion,
    sentAtMs,
    batchNonce,
    batchHash,
    batchSize: events.length,
    eventIdsDigest,
  };
}

setInterval(() => {
  const now = nowMs();
  pruneExpiryMap(usedSupportSessionIds, now);
  pruneExpiryMap(usedSupportRequestIds, now);
  pruneExpiryMap(usedSyncSessionIds, now);
  pruneExpiryMap(usedSyncClientNonces, now);
  pruneExpiryMap(usedSyncRequestIds, now);
  pruneExpiryMap(usedBillingSessionIds, now);
  pruneExpiryMap(usedBillingIntegrityNonces, now);
  pruneStructuredExpiryMap(
    billingVerificationFlows,
    now,
    (value) => value?.expiresAtMs ?? 0,
  );
  pruneIdempotencyMap(supportSubmissionIdempotency, now);
  pruneIdempotencyMap(billingSessionIdempotency, now);

  pruneRateMap(supportSessionRateByIp, RATE_WINDOW_MS);
  pruneRateMap(supportSessionRateByUser, RATE_WINDOW_MS);
  pruneRateMap(supportSessionRateByDevice, RATE_WINDOW_MS);
  pruneRateMap(supportSubmitRateByIp, RATE_WINDOW_MS);
  pruneRateMap(supportSubmitRateByUser, RATE_WINDOW_MS);
  pruneRateMap(supportSubmitRateByDevice, RATE_WINDOW_MS);
  pruneRateMap(syncSessionRateByIp, RATE_WINDOW_MS);
  pruneRateMap(syncSessionRateByClient, RATE_WINDOW_MS);
  pruneRateMap(syncSubmitRateByIp, RATE_WINDOW_MS);
  pruneRateMap(syncSubmitRateByClient, RATE_WINDOW_MS);
  pruneRateMap(billingSessionRateByIp, RATE_WINDOW_MS);
  pruneRateMap(billingSessionRateByToken, RATE_WINDOW_MS);
  pruneRateMap(billingSessionRateByDevice, RATE_WINDOW_MS);
  pruneRateMap(billingVerifyRateByIp, RATE_WINDOW_MS);
  pruneRateMap(billingVerifyRateByToken, RATE_WINDOW_MS);
  pruneRateMap(billingVerifyRateByDevice, RATE_WINDOW_MS);
}, 30 * 1000).unref();

app.post('/support/issue-report/session', async (req, res) => {
  const ip = req.ip || 'unknown';
  const requestId = readOpaqueId(req.body?.request_id, { minLength: 8, maxLength: 220 });
  const userId = readOpaqueId(req.body?.user_id, { minLength: 8, maxLength: 220 });
  const purpose = String(req.body?.purpose || '').trim();
  const flowVersion = String(req.body?.flow_version || '').trim();
  const requestedAtMs = parseUtcMs(req.body?.requested_at_utc);
  const securityPosture = isPlainObject(req.body?.security_posture)
    ? req.body.security_posture
    : {};
  const deviceAbuseKey = readOptionalDeviceAbuseKey(
    securityPosture.device_binding_hash || securityPosture.deviceBindingHash,
  );

  if (!requestId || !userId || purpose !== 'issue_report_submission') {
    return res.status(400).json({ error: 'invalid_auth_session_payload' });
  }
  if (flowVersion !== SUPPORT_FLOW_VERSION) {
    return res.status(400).json({ error: 'invalid_flow_version' });
  }
  if (requestedAtMs == null || !withinClockSkew(requestedAtMs, MAX_CLOCK_SKEW_MS)) {
    return res.status(400).json({ error: 'invalid_auth_session_timestamp' });
  }

  if (!checkRateLimit(supportSessionRateByIp, ip, 20, RATE_WINDOW_MS)) {
    res.set('Retry-After', '300');
    return res.status(429).json({ error: 'rate_limited' });
  }

  if (!checkRateLimit(supportSessionRateByUser, userId, 20, RATE_WINDOW_MS)) {
    res.set('Retry-After', '300');
    return res.status(429).json({ error: 'rate_limited' });
  }
  if (
    deviceAbuseKey &&
    !checkRateLimit(supportSessionRateByDevice, deviceAbuseKey, 24, RATE_WINDOW_MS)
  ) {
    res.set('Retry-After', '300');
    return res.status(429).json({ error: 'rate_limited' });
  }

  // Optional: verify Play Integrity token from req.body.play_integrity.token.

  const sessionId = crypto.randomUUID();
  const exp = nowMs() + SUPPORT_SESSION_TTL_MS;
  const submitToken = signToken(
    {
      sid: sessionId,
      uid: userId,
      rid: requestId,
      purpose,
      fv: flowVersion,
      dh: deviceAbuseKey,
      exp,
    },
    ISSUE_REPORT_HMAC_SECRET,
  );

  return res.status(200).json({
    submit_token: submitToken,
    expires_at_utc: new Date(exp).toISOString(),
  });
});

app.post('/support/issue-report', async (req, res) => {
  const ip = req.ip || 'unknown';
  const token = extractAuthToken(req.headers.authorization, 'SupportSession');
  if (!token) {
    return res.status(401).json({ error: 'missing_support_session' });
  }

  const session = verifyToken(token, ISSUE_REPORT_HMAC_SECRET);
  if (!session || session.purpose !== 'issue_report_submission') {
    return res.status(401).json({ error: 'invalid_support_session' });
  }

  if (!markUnique(usedSupportSessionIds, session.sid, session.exp + ONE_TIME_GRACE_MS)) {
    return res.status(409).json({ error: 'session_reused' });
  }

  const requestId = readOpaqueId(req.body?.request_id, { minLength: 8, maxLength: 220 });
  const flowVersion = String(req.body?.flow_version || '').trim();
  const userId = readOpaqueId(req.body?.user_id, { minLength: 8, maxLength: 220 });
  const title = sanitizeText(req.body?.title, MAX_TITLE_LENGTH);
  const description = sanitizeText(req.body?.description, MAX_DESCRIPTION_LENGTH);
  const targetEmail = String(req.body?.target_email || SUPPORT_TARGET_EMAIL).trim();
  const idempotencyKey = readIdempotencyKey(
    req.headers['idempotency-key'] || req.body?.idempotency_key,
  );

  if (!requestId || !userId || !title || !description || !targetEmail || !idempotencyKey) {
    return res.status(400).json({ error: 'invalid_payload' });
  }
  if (flowVersion !== SUPPORT_FLOW_VERSION) {
    return res.status(400).json({ error: 'invalid_flow_version' });
  }

  if (session.uid !== userId || session.rid !== requestId || session.fv !== flowVersion) {
    return res.status(401).json({ error: 'session_binding_mismatch' });
  }

  const deviceAbuseKey =
    readOptionalDeviceAbuseKey(session.dh) ||
    readOptionalDeviceAbuseKey(req.body?.device_binding_hash);

  const screenshotPayload = isPlainObject(req.body?.screenshot) ? req.body.screenshot : {};
  const screenshotFingerprint =
    readOptionalDeviceAbuseKey(
      screenshotPayload.bytes_sha256_hex || screenshotPayload.bytesSha256Hex,
    ) ||
    sha256Hex(
      `${screenshotPayload.file_name || ''}:${screenshotPayload.mime_type || ''}`,
    );
  const idempotencyPayloadHash = idempotencyRequestHash({
    userId,
    flowVersion,
    title,
    description,
    targetEmail,
    screenshotFingerprint,
  });
  const idempotencyScopeKey = `support-submit:${idempotencyKey}`;
  const idempotencyState = beginIdempotentRequest({
    map: supportSubmissionIdempotency,
    scopeKey: idempotencyScopeKey,
    bindingKey: `${userId}:${targetEmail}`,
    payloadHash: idempotencyPayloadHash,
    now: nowMs(),
    replayStatusCode: 204,
    replayBody: null,
  });
  if (!idempotencyState.accepted) {
    const replay = idempotencyState.response;
    if (!replay) {
      return res.status(409).json({ error: 'idempotency_rejected' });
    }
    if (replay.headers) {
      for (const [headerName, headerValue] of Object.entries(replay.headers)) {
        res.set(headerName, headerValue);
      }
    }
    res.set('Idempotency-Key', idempotencyKey);
    if (replay.status === 204) {
      return res.status(204).send();
    }
    return res.status(replay.status).json(replay.body || { accepted: true });
  }

  if (!checkRateLimit(supportSubmitRateByIp, ip, 12, RATE_WINDOW_MS)) {
    resetIdempotentRequest(supportSubmissionIdempotency, idempotencyScopeKey);
    res.set('Retry-After', '300');
    return res.status(429).json({ error: 'rate_limited' });
  }
  if (!checkRateLimit(supportSubmitRateByUser, userId, 12, RATE_WINDOW_MS)) {
    resetIdempotentRequest(supportSubmissionIdempotency, idempotencyScopeKey);
    res.set('Retry-After', '300');
    return res.status(429).json({ error: 'rate_limited' });
  }
  if (
    deviceAbuseKey &&
    !checkRateLimit(supportSubmitRateByDevice, deviceAbuseKey, 16, RATE_WINDOW_MS)
  ) {
    resetIdempotentRequest(supportSubmissionIdempotency, idempotencyScopeKey);
    res.set('Retry-After', '300');
    return res.status(429).json({ error: 'rate_limited' });
  }

  const supportReplayKey = `${userId}:${requestId}`;
  if (!markUnique(usedSupportRequestIds, supportReplayKey, nowMs() + RATE_WINDOW_MS)) {
    completeIdempotentRequest({
      map: supportSubmissionIdempotency,
      scopeKey: idempotencyScopeKey,
      bindingKey: `${userId}:${targetEmail}`,
      payloadHash: idempotencyPayloadHash,
      replayStatusCode: 204,
      replayBody: null,
    });
    res.set('Idempotency-Key', idempotencyKey);
    res.set('Idempotency-Replayed', 'true');
    return res.status(204).send();
  }

  const screenshot = req.body?.screenshot;
  const attachments = [];
  if (screenshot && screenshot.bytes_base64 && screenshot.file_name) {
    const buffer = Buffer.from(String(screenshot.bytes_base64), 'base64');
    if (buffer.length <= 0 || buffer.length > MAX_SCREENSHOT_BYTES) {
      resetIdempotentRequest(supportSubmissionIdempotency, idempotencyScopeKey);
      return res.status(400).json({ error: 'invalid_screenshot_size' });
    }
    attachments.push({
      filename: String(screenshot.file_name).slice(0, 120),
      content: buffer.toString('base64'),
    });
  }

  const lines = [
    'Issue report (LockIn support flow)',
    '',
    `Request ID: ${requestId}`,
    `User ID: ${userId}`,
    `Platform: ${String(req.body?.platform || 'unknown')}`,
    `Timestamp (UTC): ${String(req.body?.timestamp_utc || 'unknown')}`,
    '',
    'Title:',
    title,
    '',
    'Description:',
    description,
  ];

  try {
    await resend.emails.send({
      from: 'Issue Bot <issues@yourdomain.com>',
      to: [targetEmail],
      subject: `[LockIn Issue Report] ${title}`,
      text: lines.join('\n'),
      attachments,
    });
  } catch (error) {
    resetIdempotentRequest(supportSubmissionIdempotency, idempotencyScopeKey);
    return res.status(502).json({ error: 'email_delivery_failed' });
  }

  completeIdempotentRequest({
    map: supportSubmissionIdempotency,
    scopeKey: idempotencyScopeKey,
    bindingKey: `${userId}:${targetEmail}`,
    payloadHash: idempotencyPayloadHash,
    replayStatusCode: 204,
    replayBody: null,
  });
  res.set('Idempotency-Key', idempotencyKey);
  return res.status(204).send();
});

app.post('/sync/events/session', async (req, res) => {
  const ip = req.ip || 'unknown';
  const parsed = validateSyncSessionRequest(req.body);
  if (parsed.error) {
    return res.status(parsed.status).json({ error: parsed.error });
  }

  if (!checkRateLimit(syncSessionRateByIp, ip, 60, RATE_WINDOW_MS)) {
    res.set('Retry-After', '120');
    return res.status(429).json({ error: 'rate_limited' });
  }
  if (!checkRateLimit(syncSessionRateByClient, parsed.clientId, 120, RATE_WINDOW_MS)) {
    res.set('Retry-After', '120');
    return res.status(429).json({ error: 'rate_limited' });
  }

  // Optional: verify Play Integrity token from req.body.play_integrity.token.

  const sessionId = crypto.randomUUID();
  const exp = nowMs() + SYNC_SESSION_TTL_MS;
  const submitToken = signToken(
    {
      sid: sessionId,
      purpose: parsed.purpose,
      rid: parsed.requestId,
      cid: parsed.clientId,
      bh: parsed.batchHash,
      eh: parsed.eventIdsDigest,
      bs: parsed.batchSize,
      fv: parsed.flowVersion,
      exp,
    },
    SYNC_HMAC_SECRET,
  );

  return res.status(200).json({
    submit_token: submitToken,
    expires_at_utc: new Date(exp).toISOString(),
  });
});

app.post('/sync/events', async (req, res) => {
  const ip = req.ip || 'unknown';

  const token = extractAuthToken(req.headers.authorization, 'SyncSession');
  if (!token) {
    return res.status(401).json({ error: 'missing_sync_session' });
  }

  const session = verifyToken(token, SYNC_HMAC_SECRET);
  if (!session || session.purpose !== 'sync_batch_submission') {
    return res.status(401).json({ error: 'invalid_sync_session' });
  }

  if (!markUnique(usedSyncSessionIds, session.sid, session.exp + ONE_TIME_GRACE_MS)) {
    return res.status(409).json({ error: 'sync_session_reused' });
  }

  const parsed = validateSyncSubmitRequest(req.body);
  if (parsed.error) {
    return res.status(parsed.status).json({ error: parsed.error });
  }

  if (!checkRateLimit(syncSubmitRateByIp, ip, 120, RATE_WINDOW_MS)) {
    res.set('Retry-After', '120');
    return res.status(429).json({ error: 'rate_limited' });
  }
  if (!checkRateLimit(syncSubmitRateByClient, parsed.clientId, 240, RATE_WINDOW_MS)) {
    res.set('Retry-After', '120');
    return res.status(429).json({ error: 'rate_limited' });
  }

  if (
    session.rid !== parsed.requestId ||
    session.cid !== parsed.clientId ||
    session.bh !== parsed.batchHash ||
    session.bs !== parsed.batchSize ||
    session.eh !== parsed.eventIdsDigest ||
    session.fv !== parsed.flowVersion
  ) {
    return res.status(401).json({ error: 'sync_session_binding_mismatch' });
  }

  const requestReplayKey = `${parsed.clientId}:${parsed.requestId}`;
  if (!markUnique(usedSyncRequestIds, requestReplayKey, nowMs() + SYNC_REQUEST_TTL_MS)) {
    return res.status(409).json({ error: 'sync_request_replayed' });
  }

  const nonceReplayKey = `${parsed.clientId}:${parsed.batchNonce}`;
  if (!markUnique(usedSyncClientNonces, nonceReplayKey, nowMs() + SYNC_NONCE_TTL_MS)) {
    return res.status(409).json({ error: 'sync_batch_nonce_reused' });
  }

  // TODO: Persist events idempotently and enqueue downstream processing.
  return res.status(204).send();
});

app.post('/v1/billing/google-play/verification-session', async (req, res) => {
  const ip = req.ip || 'unknown';
  const parsed = validateBillingSessionRequest(req.body);
  const idempotencyKey = readIdempotencyKey(
    req.headers['idempotency-key'] || req.body?.idempotency_key || req.body?.idempotencyKey,
  );
  if (parsed.error) {
    return res.status(parsed.status).json({ error: parsed.error });
  }
  if (!idempotencyKey) {
    return res.status(400).json({ error: 'missing_idempotency_key' });
  }

  const idempotencyPayloadHash = idempotencyRequestHash({
    platform: parsed.platform,
    packageName: parsed.packageName,
    productId: parsed.productId,
    purchaseTokenHash: parsed.purchaseTokenHash,
    verificationReason: parsed.verificationReason,
    requestedAtMs: parsed.requestedAtMs,
    accountBindingHash: parsed.accountBindingHash,
    deviceBindingHash: parsed.deviceBindingHash,
  });
  const idempotencyScopeKey = `billing-session:${idempotencyKey}`;
  const idempotencyState = beginIdempotentRequest({
    map: billingSessionIdempotency,
    scopeKey: idempotencyScopeKey,
    bindingKey: `${parsed.purchaseTokenHash}:${parsed.packageName}:${parsed.productId}`,
    payloadHash: idempotencyPayloadHash,
    now: nowMs(),
    replayStatusCode: 200,
    replayBody: null,
  });
  if (!idempotencyState.accepted) {
    const replay = idempotencyState.response;
    if (!replay) {
      return res.status(409).json({ error: 'idempotency_rejected' });
    }
    if (replay.headers) {
      for (const [headerName, headerValue] of Object.entries(replay.headers)) {
        res.set(headerName, headerValue);
      }
    }
    res.set('Idempotency-Key', idempotencyKey);
    return res.status(replay.status).json(replay.body || {});
  }

  if (!checkRateLimit(billingSessionRateByIp, ip, 50, RATE_WINDOW_MS)) {
    resetIdempotentRequest(billingSessionIdempotency, idempotencyScopeKey);
    res.set('Retry-After', '120');
    return res.status(429).json({ error: 'rate_limited' });
  }
  if (!checkRateLimit(billingSessionRateByToken, parsed.purchaseTokenHash, 30, RATE_WINDOW_MS)) {
    resetIdempotentRequest(billingSessionIdempotency, idempotencyScopeKey);
    res.set('Retry-After', '120');
    return res.status(429).json({ error: 'rate_limited' });
  }
  if (
    parsed.deviceBindingHash &&
    !checkRateLimit(billingSessionRateByDevice, parsed.deviceBindingHash, 40, RATE_WINDOW_MS)
  ) {
    resetIdempotentRequest(billingSessionIdempotency, idempotencyScopeKey);
    res.set('Retry-After', '120');
    return res.status(429).json({ error: 'rate_limited' });
  }

  const issuedAtMs = nowMs();
  const expiresAtMs = issuedAtMs + BILLING_SESSION_TTL_MS;
  const flowId = billingFlowId(parsed.purchaseTokenHash);
  const integrityNonce = billingNonce();
  const sessionId = crypto.randomUUID();

  const accountBindingHash = parsed.accountBindingHash;
  const deviceBindingHash =
    parsed.deviceBindingHash ||
    sha256Hex(`${ip}:${parsed.packageName}:${parsed.productId}:${parsed.purchaseTokenHash}`);

  const sessionToken = signToken(
    {
      sid: sessionId,
      scope: BILLING_SESSION_SCOPE,
      flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      packageName: parsed.packageName,
      productId: parsed.productId,
      integrityNonce,
      exp: expiresAtMs,
    },
    BILLING_SESSION_HMAC_SECRET,
  );

  billingVerificationFlows.set(flowId, {
    expiresAtMs: expiresAtMs + ONE_TIME_GRACE_MS,
    consumed: false,
    purchaseTokenHash: parsed.purchaseTokenHash,
    packageName: parsed.packageName,
    productId: parsed.productId,
    integrityNonce,
    accountBindingHash,
    deviceBindingHash,
    issuedAtMs,
  });

  const responsePayload = {
    session: {
      authToken: sessionToken,
      flowId,
      integrityNonce,
      issuedAtMs,
      expiresAtMs,
      requiresIntegrity: true,
      accountBindingHash,
      deviceBindingHash,
      minProofIssuedAtMs: issuedAtMs - BILLING_SESSION_MIN_ISSUED_AT_DRIFT_MS,
    },
  };

  completeIdempotentRequest({
    map: billingSessionIdempotency,
    scopeKey: idempotencyScopeKey,
    bindingKey: `${parsed.purchaseTokenHash}:${parsed.packageName}:${parsed.productId}`,
    payloadHash: idempotencyPayloadHash,
    replayStatusCode: 200,
    replayBody: responsePayload,
  });

  res.set('Idempotency-Key', idempotencyKey);
  return res.status(200).json(responsePayload);
});

app.post('/v1/billing/google-play/verify-remove-ads', async (req, res) => {
  const ip = req.ip || 'unknown';

  const token = extractAuthToken(req.headers.authorization, 'Bearer');
  if (!token) {
    return res.status(401).json({ error: 'missing_billing_session' });
  }

  const session = verifyToken(token, BILLING_SESSION_HMAC_SECRET);
  if (!session || session.scope !== BILLING_SESSION_SCOPE) {
    return res.status(401).json({ error: 'invalid_billing_session' });
  }

  if (!markUnique(usedBillingSessionIds, session.sid, session.exp + ONE_TIME_GRACE_MS)) {
    return res.status(409).json({ error: 'billing_session_reused' });
  }

  const parsed = validateBillingVerifyRequest(req.body);
  if (parsed.error) {
    return res.status(parsed.status).json({ error: parsed.error });
  }

  if (!checkRateLimit(billingVerifyRateByIp, ip, 80, RATE_WINDOW_MS)) {
    res.set('Retry-After', '120');
    return res.status(429).json({ error: 'rate_limited' });
  }
  if (!checkRateLimit(billingVerifyRateByToken, parsed.purchaseTokenHash, 60, RATE_WINDOW_MS)) {
    res.set('Retry-After', '120');
    return res.status(429).json({ error: 'rate_limited' });
  }

  const flowHeader = readOpaqueId(req.headers['x-billing-verification-flow-id'], {
    minLength: 10,
    maxLength: 220,
  });
  if (!flowHeader) {
    return res.status(401).json({ error: 'missing_billing_flow_header' });
  }

  if (flowHeader !== parsed.flowId || flowHeader !== session.flowId) {
    return res.status(401).json({ error: 'billing_flow_mismatch' });
  }

  if (
    !safeTimingEqual(session.purchaseTokenHash || '', parsed.purchaseTokenHash) ||
    session.packageName !== parsed.packageName ||
    session.productId !== parsed.productId
  ) {
    return res.status(401).json({ error: 'billing_session_binding_mismatch' });
  }

  const flowState = billingVerificationFlows.get(parsed.flowId);
  if (!flowState || flowState.expiresAtMs < nowMs()) {
    return res.status(401).json({ error: 'billing_flow_expired' });
  }

  if (
    flowState.deviceBindingHash &&
    !checkRateLimit(billingVerifyRateByDevice, flowState.deviceBindingHash, 90, RATE_WINDOW_MS)
  ) {
    res.set('Retry-After', '120');
    return res.status(429).json({ error: 'rate_limited' });
  }

  if (flowState.consumed) {
    return res.status(409).json({ error: 'billing_flow_replayed' });
  }

  if (
    !safeTimingEqual(flowState.purchaseTokenHash, parsed.purchaseTokenHash) ||
    flowState.packageName !== parsed.packageName ||
    flowState.productId !== parsed.productId
  ) {
    return res.status(401).json({ error: 'billing_flow_binding_mismatch' });
  }

  if (!safeTimingEqual(flowState.integrityNonce, parsed.integrityNonce)) {
    return res.status(401).json({ error: 'integrity_nonce_mismatch' });
  }

  if (
    parsed.expectedAccountBindingHash &&
    !safeTimingEqual(parsed.expectedAccountBindingHash, flowState.accountBindingHash)
  ) {
    return res.status(401).json({ error: 'account_binding_mismatch' });
  }

  if (
    parsed.expectedDeviceBindingHash &&
    !safeTimingEqual(parsed.expectedDeviceBindingHash, flowState.deviceBindingHash)
  ) {
    return res.status(401).json({ error: 'device_binding_mismatch' });
  }

  const nonceReplayKey = `${parsed.flowId}:${parsed.integrityNonce}`;
  if (!markUnique(usedBillingIntegrityNonces, nonceReplayKey, nowMs() + BILLING_FLOW_TTL_MS)) {
    return res.status(409).json({ error: 'integrity_nonce_reused' });
  }

  flowState.consumed = true;
  billingVerificationFlows.set(parsed.flowId, flowState);

  // TODO: Verify parsed.purchaseToken with Google Play Developer API.
  // TODO: Verify Play Integrity token with Google APIs and enforce verdict policy.

  const verifiedAtMs = nowMs();
  const issuedAtMs = Math.max(flowState.issuedAtMs, verifiedAtMs - 1000);
  const expiresAtMs = verifiedAtMs + BILLING_PROOF_TTL_MS;
  const proofJti = `proof-${crypto.randomUUID()}`;

  const proofClaims = {
    jti: proofJti,
    iat: issuedAtMs,
    exp: expiresAtMs,
    revoked: false,
    entitlement: {
      jti: proofJti,
      active: true,
      productId: parsed.productId,
      packageName: parsed.packageName,
      purchaseTokenHash: parsed.purchaseTokenHash,
      accountBindingHash: flowState.accountBindingHash,
      deviceBindingHash: flowState.deviceBindingHash,
      verificationFlowId: parsed.flowId,
      issuedAtMs,
      expiresAtMs,
      verifiedAtMs,
      revoked: false,
    },
  };

  const signedProof = signBillingProofPayload(proofClaims);

  return res.status(200).json({
    verified: true,
    entitlement: {
      active: true,
      productId: parsed.productId,
      packageName: parsed.packageName,
      verifiedAtMs,
      expiresAtMs,
      revoked: false,
    },
    proof: {
      payload: signedProof.payload,
      signature: signedProof.signature,
    },
    revocation: {
      revoked: false,
    },
  });
});

const port = Number.parseInt(process.env.PORT || '3000', 10);
app.listen(port, () => {
  console.log(`Secure support+sync+billing service running on :${port}`);
});

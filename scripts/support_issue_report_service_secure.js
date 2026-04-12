import crypto from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';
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
const BILLING_GOOGLE_SERVICE_ACCOUNT_EMAIL =
  String(process.env.BILLING_GOOGLE_SERVICE_ACCOUNT_EMAIL || '').trim();
const BILLING_GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY_PEM = String(
  process.env.BILLING_GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY_PEM ||
    process.env.BILLING_GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY ||
    '',
)
  .replace(/\\n/g, '\n')
  .trim();
const BILLING_GOOGLE_OAUTH_TOKEN_URI = String(
  process.env.BILLING_GOOGLE_OAUTH_TOKEN_URI || 'https://oauth2.googleapis.com/token',
).trim();
const BILLING_ANDROID_PUBLISHER_API_BASE = String(
  process.env.BILLING_ANDROID_PUBLISHER_API_BASE ||
    'https://androidpublisher.googleapis.com/androidpublisher/v3',
).trim();
const BILLING_PLAY_INTEGRITY_API_BASE = String(
  process.env.BILLING_PLAY_INTEGRITY_API_BASE || 'https://playintegrity.googleapis.com/v1',
).trim();
const BILLING_RTDN_AUTH_TOKEN = String(process.env.BILLING_RTDN_AUTH_TOKEN || '').trim();
const BILLING_STATE_DIR = path.resolve(
  process.env.BILLING_STATE_DIR || path.join(process.cwd(), '.billing_state'),
);
const BILLING_STATE_FILE = path.resolve(
  process.env.BILLING_STATE_FILE || path.join(BILLING_STATE_DIR, 'billing_state.json'),
);
const BILLING_AUDIT_LOG_FILE = path.resolve(
  process.env.BILLING_AUDIT_LOG_FILE || path.join(BILLING_STATE_DIR, 'billing_audit.jsonl'),
);
const BILLING_ALLOWED_PACKAGES = (process.env.BILLING_ALLOWED_PACKAGES || 'com.lockin.study')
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
if (!BILLING_GOOGLE_SERVICE_ACCOUNT_EMAIL) {
  throw new Error('BILLING_GOOGLE_SERVICE_ACCOUNT_EMAIL is required');
}
if (!BILLING_GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY_PEM) {
  throw new Error('BILLING_GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY_PEM is required');
}
if (BILLING_ALLOWED_PACKAGES.length === 0) {
  throw new Error('BILLING_ALLOWED_PACKAGES must contain at least one package');
}
if (BILLING_ALLOWED_PRODUCT_IDS.length === 0) {
  throw new Error('BILLING_ALLOWED_PRODUCT_IDS must contain at least one product id');
}

let billingProofPrivateKey;
let billingGoogleServiceAccountPrivateKey;
try {
  billingProofPrivateKey = crypto.createPrivateKey({
    key: BILLING_PROOF_SIGNING_PRIVATE_KEY_PEM,
    format: 'pem',
  });
} catch (error) {
  throw new Error(`BILLING_PROOF_SIGNING_PRIVATE_KEY_PEM is invalid: ${error.message}`);
}
try {
  billingGoogleServiceAccountPrivateKey = crypto.createPrivateKey({
    key: BILLING_GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY_PEM,
    format: 'pem',
  });
} catch (error) {
  throw new Error(
    `BILLING_GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY_PEM is invalid: ${error.message}`,
  );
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
const BILLING_INTEGRITY_MAX_AGE_MS = 2 * 60 * 1000;
const BILLING_OAUTH_TOKEN_SKEW_MS = 60 * 1000;
const BILLING_AUDIT_RETENTION_MS = 90 * 24 * 60 * 60 * 1000;
const BILLING_RTDN_MESSAGE_RETENTION_MS = 30 * 24 * 60 * 60 * 1000;
const BILLING_ENTITLEMENT_STATUS_ACTIVE = 'active';
const BILLING_ENTITLEMENT_STATUS_PENDING = 'pending';
const BILLING_ENTITLEMENT_STATUS_CANCELED = 'canceled';
const BILLING_ENTITLEMENT_STATUS_REVOKED = 'revoked';
const BILLING_GOOGLE_SCOPE_ANDROID_PUBLISHER =
  'https://www.googleapis.com/auth/androidpublisher';
const BILLING_GOOGLE_SCOPE_PLAY_INTEGRITY =
  'https://www.googleapis.com/auth/playintegrity';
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
const usedBillingIntegrityTokenHashes = new Map();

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

let billingState = null;
let billingStateLoadPromise = null;
let billingStateMutationQueue = Promise.resolve();
let billingAuditQueue = Promise.resolve();
let googleAccessTokenCache = null;

function nowMs() {
  return Date.now();
}

function defaultBillingState() {
  return {
    schemaVersion: 1,
    entitlementsByPurchaseTokenHash: {},
    orderIdToPurchaseTokenHash: {},
    processedRtdnMessages: {},
  };
}

function ensureStringArray(value) {
  if (!Array.isArray(value)) {
    return [];
  }
  return value
    .map((entry) => String(entry || '').trim())
    .filter((entry) => entry.length > 0);
}

function trimUniqueStrings(values, limit = 64) {
  return [...new Set(ensureStringArray(values))].slice(0, limit);
}

function normalizeEntitlementRecord(value) {
  if (!isPlainObject(value)) {
    return null;
  }
  const purchaseTokenHash = readHexDigest(value.purchaseTokenHash);
  const packageName = readNonEmptyString(value.packageName, 3, 200);
  const productId = readNonEmptyString(value.productId, 3, 200);
  const status = readNonEmptyString(value.status, 3, 40);
  if (!purchaseTokenHash || !packageName || !productId || !status) {
    return null;
  }

  return {
    purchaseTokenHash,
    packageName,
    productId,
    status,
    orderId: readNonEmptyString(value.orderId, 1, 300) || '',
    purchaseTimeMillis: parseInteger(value.purchaseTimeMillis),
    firstVerifiedAtMs: parseInteger(value.firstVerifiedAtMs),
    lastVerifiedAtMs: parseInteger(value.lastVerifiedAtMs),
    grantedAtMs: parseInteger(value.grantedAtMs),
    updatedAtMs: parseInteger(value.updatedAtMs),
    revokedAtMs: parseInteger(value.revokedAtMs),
    revokedReason: readNonEmptyString(value.revokedReason, 1, 200) || '',
    verificationReason: readNonEmptyString(value.verificationReason, 1, 120) || '',
    purchaseState: parseInteger(value.purchaseState),
    consumptionState: parseInteger(value.consumptionState),
    acknowledgementState: parseInteger(value.acknowledgementState),
    refundableQuantity: parseInteger(value.refundableQuantity),
    accountBindingHash: normalizeHashLike(value.accountBindingHash || ''),
    deviceBindingHash: normalizeHashLike(value.deviceBindingHash || ''),
    seenAccountBindingHashes: trimUniqueStrings(value.seenAccountBindingHashes, 128),
    seenDeviceBindingHashes: trimUniqueStrings(value.seenDeviceBindingHashes, 128),
    lastIntegritySummary: isPlainObject(value.lastIntegritySummary)
      ? value.lastIntegritySummary
      : null,
    googleObfuscatedExternalAccountId:
      readNonEmptyString(value.googleObfuscatedExternalAccountId, 1, 512) || '',
    googleObfuscatedExternalProfileId:
      readNonEmptyString(value.googleObfuscatedExternalProfileId, 1, 512) || '',
    googlePurchaseType: parseInteger(value.googlePurchaseType),
    regionCode: readNonEmptyString(value.regionCode, 1, 16) || '',
    latestSource: readNonEmptyString(value.latestSource, 1, 64) || '',
  };
}

function normalizeBillingState(raw) {
  const normalized = defaultBillingState();
  if (!isPlainObject(raw)) {
    return normalized;
  }

  const entitlementsRaw = isPlainObject(raw.entitlementsByPurchaseTokenHash)
    ? raw.entitlementsByPurchaseTokenHash
    : {};
  for (const [tokenHash, record] of Object.entries(entitlementsRaw)) {
    const normalizedRecord = normalizeEntitlementRecord(record);
    if (!normalizedRecord || normalizedRecord.purchaseTokenHash !== readHexDigest(tokenHash)) {
      continue;
    }
    normalized.entitlementsByPurchaseTokenHash[tokenHash] = normalizedRecord;
  }

  const orderIndexRaw = isPlainObject(raw.orderIdToPurchaseTokenHash)
    ? raw.orderIdToPurchaseTokenHash
    : {};
  for (const [orderId, tokenHash] of Object.entries(orderIndexRaw)) {
    const normalizedOrderId = readNonEmptyString(orderId, 1, 300);
    const normalizedTokenHash = readHexDigest(tokenHash);
    if (!normalizedOrderId || !normalizedTokenHash) {
      continue;
    }
    normalized.orderIdToPurchaseTokenHash[normalizedOrderId] = normalizedTokenHash;
  }

  const now = nowMs();
  const processedRaw = isPlainObject(raw.processedRtdnMessages) ? raw.processedRtdnMessages : {};
  for (const [messageId, expiresAtMsRaw] of Object.entries(processedRaw)) {
    const normalizedMessageId = readOpaqueId(messageId, {
      minLength: 4,
      maxLength: 300,
    });
    const expiresAtMs = parseInteger(expiresAtMsRaw);
    if (!normalizedMessageId || expiresAtMs == null || expiresAtMs <= now) {
      continue;
    }
    normalized.processedRtdnMessages[normalizedMessageId] = expiresAtMs;
  }

  return normalized;
}

async function ensureBillingStateDir() {
  await fs.mkdir(BILLING_STATE_DIR, { recursive: true });
}

async function ensureBillingStateLoaded() {
  if (billingState) {
    return billingState;
  }
  if (billingStateLoadPromise) {
    return billingStateLoadPromise;
  }

  billingStateLoadPromise = (async () => {
    try {
      const raw = await fs.readFile(BILLING_STATE_FILE, 'utf8');
      billingState = normalizeBillingState(JSON.parse(raw));
    } catch (error) {
      if (error && error.code !== 'ENOENT') {
        throw error;
      }
      billingState = defaultBillingState();
      await ensureBillingStateDir();
      await persistBillingStateLocked();
    }
    return billingState;
  })();

  try {
    return await billingStateLoadPromise;
  } finally {
    billingStateLoadPromise = null;
  }
}

async function persistBillingStateLocked() {
  await ensureBillingStateDir();
  const stateToPersist = normalizeBillingState(billingState);
  const tempFile = `${BILLING_STATE_FILE}.${process.pid}.${Date.now()}.tmp`;
  await fs.writeFile(tempFile, JSON.stringify(stateToPersist, null, 2));
  await fs.rename(tempFile, BILLING_STATE_FILE);
  billingState = stateToPersist;
}

async function mutateBillingState(mutator) {
  const task = billingStateMutationQueue.then(async () => {
    const state = await ensureBillingStateLoaded();
    const result = await mutator(state);
    await persistBillingStateLocked();
    return result;
  });
  billingStateMutationQueue = task.catch(() => {});
  return task;
}

async function readBillingState(selector) {
  const task = billingStateMutationQueue.then(async () => selector(await ensureBillingStateLoaded()));
  billingStateMutationQueue = task.catch(() => {});
  return task;
}

async function appendBillingAuditEvent(type, fields = {}) {
  const task = billingAuditQueue.then(async () => {
    await ensureBillingStateDir();
    const entry = {
      ts: new Date().toISOString(),
      type,
      ...fields,
    };
    await fs.appendFile(BILLING_AUDIT_LOG_FILE, `${JSON.stringify(entry)}\n`);
  });
  billingAuditQueue = task.catch(() => {});
  return task;
}

function hashOrderIdForAudit(orderId) {
  const normalized = readNonEmptyString(orderId, 1, 300);
  if (!normalized) {
    return '';
  }
  return sha256Hex(normalized);
}

function trimStringSet(values, value, limit = 128) {
  const next = new Set(trimUniqueStrings(values, limit));
  const normalizedValue = normalizeHashLike(value || '');
  if (normalizedValue) {
    next.add(normalizedValue);
  }
  return [...next].slice(0, limit);
}

function buildBillingRequestHash({
  packageName,
  productId,
  purchaseTokenHash,
  orderId,
  purchaseTimeMs,
  verificationReason,
  flowId,
  sessionIssuedAtMs,
  sessionExpiresAtMs,
  expectedAccountBindingHash,
  expectedDeviceBindingHash,
  minProofIssuedAtMs,
}) {
  return sha256Hex(
    JSON.stringify({
      version: 1,
      action: 'google_play_remove_ads_verify',
      packageName,
      productId,
      purchaseTokenHash,
      orderId: readNonEmptyString(orderId, 1, 300) || '',
      purchaseTimeMs: readNonEmptyString(purchaseTimeMs, 1, 64) || '',
      verificationReason,
      flowId,
      sessionIssuedAtMs,
      sessionExpiresAtMs,
      expectedAccountBindingHash: normalizeHashLike(expectedAccountBindingHash || ''),
      expectedDeviceBindingHash: normalizeHashLike(expectedDeviceBindingHash || ''),
      minProofIssuedAtMs: parseInteger(minProofIssuedAtMs),
    }),
  );
}

function buildPlayPurchaseAccountBindingHash(purchaseTokenHash, googlePurchase) {
  const accountSource =
    readNonEmptyString(googlePurchase?.obfuscatedExternalAccountId, 1, 512) ||
    readNonEmptyString(googlePurchase?.obfuscatedExternalProfileId, 1, 512) ||
    readNonEmptyString(googlePurchase?.orderId, 1, 300) ||
    purchaseTokenHash;
  return normalizeHashLike(`play-account:${accountSource}`);
}

function createGoogleServiceAccountAssertion() {
  const nowSeconds = Math.floor(nowMs() / 1000);
  const issuedAtSeconds = nowSeconds - 5;
  const expiresAtSeconds = issuedAtSeconds + 3600;
  const header = base64url(
    JSON.stringify({
      alg: 'RS256',
      typ: 'JWT',
    }),
  );
  const claims = base64url(
    JSON.stringify({
      iss: BILLING_GOOGLE_SERVICE_ACCOUNT_EMAIL,
      scope: [
        BILLING_GOOGLE_SCOPE_ANDROID_PUBLISHER,
        BILLING_GOOGLE_SCOPE_PLAY_INTEGRITY,
      ].join(' '),
      aud: BILLING_GOOGLE_OAUTH_TOKEN_URI,
      iat: issuedAtSeconds,
      exp: expiresAtSeconds,
    }),
  );
  const signingInput = `${header}.${claims}`;
  const signature = crypto.sign(
    'RSA-SHA256',
    Buffer.from(signingInput, 'utf8'),
    billingGoogleServiceAccountPrivateKey,
  );
  return `${signingInput}.${signature.toString('base64url')}`;
}

async function getGoogleServiceAccessToken() {
  const now = nowMs();
  if (
    googleAccessTokenCache &&
    typeof googleAccessTokenCache.token === 'string' &&
    googleAccessTokenCache.token &&
    Number.isFinite(googleAccessTokenCache.expiresAtMs) &&
    googleAccessTokenCache.expiresAtMs - BILLING_OAUTH_TOKEN_SKEW_MS > now
  ) {
    return googleAccessTokenCache.token;
  }

  const assertion = createGoogleServiceAccountAssertion();
  const response = await fetch(BILLING_GOOGLE_OAUTH_TOKEN_URI, {
    method: 'POST',
    headers: {
      'content-type': 'application/x-www-form-urlencoded',
      accept: 'application/json',
    },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion,
    }),
  });

  let payload = {};
  try {
    payload = await response.json();
  } catch (_) {
    payload = {};
  }

  if (!response.ok) {
    const message = readNonEmptyString(payload?.error_description, 1, 500) ||
      readNonEmptyString(payload?.error, 1, 200) ||
      `oauth_${response.status}`;
    throw new Error(`google_oauth_failed:${message}`);
  }

  const accessToken = readNonEmptyString(payload.access_token, 10, 4096);
  const expiresIn = parseInteger(payload.expires_in) || 3600;
  if (!accessToken) {
    throw new Error('google_oauth_missing_access_token');
  }

  googleAccessTokenCache = {
    token: accessToken,
    expiresAtMs: now + expiresIn * 1000,
  };
  return accessToken;
}

async function googleApiJsonRequest(url, options = {}) {
  const accessToken = await getGoogleServiceAccessToken();
  const response = await fetch(url, {
    ...options,
    headers: {
      accept: 'application/json',
      authorization: `Bearer ${accessToken}`,
      ...(options.headers || {}),
    },
  });

  let payload = null;
  try {
    payload = await response.json();
  } catch (_) {
    payload = null;
  }

  return { response, payload };
}

async function fetchGooglePlayProductPurchase({
  packageName,
  productId,
  purchaseToken,
}) {
  const endpoint =
    `${BILLING_ANDROID_PUBLISHER_API_BASE}/applications/` +
    `${encodeURIComponent(packageName)}/purchases/products/` +
    `${encodeURIComponent(productId)}/tokens/${encodeURIComponent(purchaseToken)}`;
  const { response, payload } = await googleApiJsonRequest(endpoint, {
    method: 'GET',
  });

  if (response.status === 404) {
    return { found: false, payload: null };
  }
  if (!response.ok) {
    const errorMessage =
      readNonEmptyString(payload?.error?.message, 1, 500) ||
      readNonEmptyString(payload?.error_description, 1, 500) ||
      `androidpublisher_${response.status}`;
    throw new Error(`google_play_lookup_failed:${errorMessage}`);
  }

  return {
    found: true,
    payload: isPlainObject(payload) ? payload : {},
  };
}

async function decodePlayIntegrityVerdict({ packageName, integrityToken }) {
  const endpoint = `${BILLING_PLAY_INTEGRITY_API_BASE}/${encodeURIComponent(packageName)}:decodeIntegrityToken`;
  const { response, payload } = await googleApiJsonRequest(endpoint, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
    },
    body: JSON.stringify({ integrityToken }),
  });

  if (!response.ok) {
    const errorMessage =
      readNonEmptyString(payload?.error?.message, 1, 500) ||
      readNonEmptyString(payload?.error_description, 1, 500) ||
      `playintegrity_${response.status}`;
    throw new Error(`play_integrity_decode_failed:${errorMessage}`);
  }

  return isPlainObject(payload) ? payload : {};
}

function extractAppsDetected(environmentDetails) {
  const appAccessRiskVerdict = isPlainObject(environmentDetails?.appAccessRiskVerdict)
    ? environmentDetails.appAccessRiskVerdict
    : {};
  return ensureStringArray(appAccessRiskVerdict.appsDetected);
}

function evaluatePlayIntegrityVerdict({
  decodedPayload,
  expectedPackageName,
  expectedRequestHash,
}) {
  const payload = isPlainObject(decodedPayload?.tokenPayloadExternal)
    ? decodedPayload.tokenPayloadExternal
    : decodedPayload;
  const requestDetails = isPlainObject(payload?.requestDetails) ? payload.requestDetails : {};
  const appIntegrity = isPlainObject(payload?.appIntegrity) ? payload.appIntegrity : {};
  const deviceIntegrity = isPlainObject(payload?.deviceIntegrity) ? payload.deviceIntegrity : {};
  const accountDetails = isPlainObject(payload?.accountDetails) ? payload.accountDetails : {};
  const environmentDetails = isPlainObject(payload?.environmentDetails)
    ? payload.environmentDetails
    : {};

  const requestPackageName = readNonEmptyString(
    requestDetails.requestPackageName,
    3,
    200,
  );
  const requestHash = readNonEmptyString(requestDetails.requestHash, 10, 512);
  const timestampMillis = parseInteger(requestDetails.timestampMillis);
  const appRecognitionVerdict = readNonEmptyString(
    appIntegrity.appRecognitionVerdict,
    3,
    80,
  );
  const deviceRecognitionVerdict = trimUniqueStrings(
    deviceIntegrity.deviceRecognitionVerdict,
    16,
  );
  const appLicensingVerdict = readNonEmptyString(
    accountDetails.appLicensingVerdict,
    3,
    80,
  );
  const playProtectVerdict = readNonEmptyString(
    environmentDetails.playProtectVerdict,
    3,
    80,
  );
  const appsDetected = extractAppsDetected(environmentDetails);
  const recentDeviceActivityLevel = readNonEmptyString(
    deviceIntegrity?.recentDeviceActivity?.deviceActivityLevel,
    3,
    80,
  );

  const errors = [];
  const warnings = [];

  if (requestPackageName !== expectedPackageName) {
    errors.push('request_package_mismatch');
  }
  if (requestHash !== expectedRequestHash) {
    errors.push('request_hash_mismatch');
  }
  if (
    timestampMillis == null ||
    Math.abs(nowMs() - timestampMillis) > BILLING_INTEGRITY_MAX_AGE_MS
  ) {
    errors.push('integrity_token_stale');
  }
  if (appRecognitionVerdict !== 'PLAY_RECOGNIZED') {
    errors.push('app_not_play_recognized');
  }
  if (
    !deviceRecognitionVerdict.includes('MEETS_DEVICE_INTEGRITY') &&
    !deviceRecognitionVerdict.includes('MEETS_STRONG_INTEGRITY')
  ) {
    errors.push('device_integrity_missing');
  }
  if (appLicensingVerdict !== 'LICENSED') {
    errors.push('app_unlicensed');
  }
  if (['POSSIBLE_RISK', 'MEDIUM_RISK', 'HIGH_RISK'].includes(playProtectVerdict)) {
    errors.push('play_protect_risk');
  }
  if (
    appsDetected.some((value) =>
      value.includes('UNKNOWN_CAPTURING') ||
      value.includes('UNKNOWN_CONTROLLING') ||
      value.includes('UNKNOWN_OVERLAYS') ||
      value.includes('KNOWN_CONTROLLING'),
    )
  ) {
    errors.push('app_access_risk_detected');
  }
  if (recentDeviceActivityLevel === 'LEVEL_4') {
    warnings.push('recent_device_activity_level_4');
  } else if (recentDeviceActivityLevel === 'LEVEL_3') {
    warnings.push('recent_device_activity_level_3');
  }

  return {
    allowed: errors.length === 0,
    errors,
    warnings,
    summary: {
      requestPackageName,
      requestHash,
      timestampMillis,
      appRecognitionVerdict,
      deviceRecognitionVerdict,
      appLicensingVerdict,
      playProtectVerdict,
      appsDetected,
      recentDeviceActivityLevel,
    },
  };
}

function buildBillingRevocationPayload(record, reason) {
  return {
    revoked: true,
    reason: readNonEmptyString(reason, 1, 200) || record?.revokedReason || 'revoked',
    purchaseTokenHash: record?.purchaseTokenHash || '',
    accountBindingHash: record?.accountBindingHash || '',
    deviceBindingHash: record?.deviceBindingHash || '',
    accountBindingHashes: trimUniqueStrings(record?.seenAccountBindingHashes, 128),
    deviceBindingHashes: trimUniqueStrings(record?.seenDeviceBindingHashes, 128),
  };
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

function validateBillingVerifyRequest(body, { requiresIntegrity = true } = {}) {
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

  if (
    sessionIssuedAtMs <= 0 ||
    sessionExpiresAtMs <= 0 ||
    sessionExpiresAtMs < sessionIssuedAtMs ||
    sessionExpiresAtMs - sessionIssuedAtMs > BILLING_SESSION_TTL_MS + MAX_CLOCK_SKEW_MS
  ) {
    return { error: 'invalid_billing_session_timestamps', status: 401 };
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
  const integrityMode = readNonEmptyString(integrity.mode, 3, 40).toLowerCase() || 'standard';
  const integrityToken = readNonEmptyString(integrity.token, 20, 20000);
  const integrityNonce = readNonEmptyString(integrity.nonce, 10, 300);

  if (requiresIntegrity && !integrityToken) {
    return { error: 'missing_integrity_payload', status: 401 };
  }
  if (requiresIntegrity && integrityMode === 'classic' && !integrityNonce) {
    return { error: 'missing_integrity_nonce', status: 401 };
  }
  if (!['standard', 'classic'].includes(integrityMode)) {
    return { error: 'invalid_integrity_mode', status: 401 };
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
    integrityMode,
    integrityToken,
    integrityNonce,
    minProofIssuedAtMs: parseInteger(proofBinding.minIssuedAtMs),
    purchaseTimeMs: readNonEmptyString(body.purchaseTimeMs, 1, 64) || '',
    verificationReason:
      readNonEmptyString(body.verificationReason, 3, 120) || 'verify',
    orderId: readNonEmptyString(body.orderId, 1, 300) || '',
  };
}

function buildEntitlementResponse(record) {
  if (!record) {
    return {
      active: false,
      productId: '',
      packageName: '',
      verifiedAtMs: null,
      revoked: false,
    };
  }

  return {
    active: record.status === BILLING_ENTITLEMENT_STATUS_ACTIVE,
    productId: record.productId,
    packageName: record.packageName,
    verifiedAtMs: record.lastVerifiedAtMs || null,
    grantedAtMs: record.grantedAtMs || null,
    revoked: record.status === BILLING_ENTITLEMENT_STATUS_REVOKED,
    status: record.status,
    orderId: record.orderId || '',
  };
}

async function upsertActiveEntitlementRecord({
  purchaseTokenHash,
  packageName,
  productId,
  orderId,
  purchaseTimeMillis,
  verificationReason,
  googlePurchase,
  integritySummary,
  deviceBindingHash,
}) {
  return mutateBillingState((state) => {
    const now = nowMs();
    const existing = state.entitlementsByPurchaseTokenHash[purchaseTokenHash] || null;
    const accountBindingHash = buildPlayPurchaseAccountBindingHash(
      purchaseTokenHash,
      googlePurchase,
    );
    const normalizedDeviceBindingHash = normalizeHashLike(deviceBindingHash || '');

    const next = {
      purchaseTokenHash,
      packageName,
      productId,
      status: BILLING_ENTITLEMENT_STATUS_ACTIVE,
      orderId: readNonEmptyString(orderId, 1, 300) || '',
      purchaseTimeMillis: parseInteger(purchaseTimeMillis),
      firstVerifiedAtMs: existing?.firstVerifiedAtMs || now,
      lastVerifiedAtMs: now,
      grantedAtMs: existing?.grantedAtMs || now,
      updatedAtMs: now,
      revokedAtMs: null,
      revokedReason: '',
      verificationReason: verificationReason,
      purchaseState: parseInteger(googlePurchase?.purchaseState),
      consumptionState: parseInteger(googlePurchase?.consumptionState),
      acknowledgementState: parseInteger(googlePurchase?.acknowledgementState),
      refundableQuantity: parseInteger(googlePurchase?.refundableQuantity),
      accountBindingHash,
      deviceBindingHash: normalizedDeviceBindingHash,
      seenAccountBindingHashes: trimStringSet(
        existing?.seenAccountBindingHashes,
        accountBindingHash,
      ),
      seenDeviceBindingHashes: trimStringSet(
        existing?.seenDeviceBindingHashes,
        normalizedDeviceBindingHash,
      ),
      lastIntegritySummary: integritySummary || null,
      googleObfuscatedExternalAccountId:
        readNonEmptyString(googlePurchase?.obfuscatedExternalAccountId, 1, 512) || '',
      googleObfuscatedExternalProfileId:
        readNonEmptyString(googlePurchase?.obfuscatedExternalProfileId, 1, 512) || '',
      googlePurchaseType: parseInteger(googlePurchase?.purchaseType),
      regionCode: readNonEmptyString(googlePurchase?.regionCode, 1, 16) || '',
      latestSource: 'google_play_verify',
    };

    state.entitlementsByPurchaseTokenHash[purchaseTokenHash] = next;
    if (next.orderId) {
      state.orderIdToPurchaseTokenHash[next.orderId] = purchaseTokenHash;
    }
    return next;
  });
}

async function updateEntitlementStatus({
  purchaseTokenHash,
  packageName,
  productId,
  nextStatus,
  reason,
  orderId,
}) {
  return mutateBillingState((state) => {
    const now = nowMs();
    const existing = state.entitlementsByPurchaseTokenHash[purchaseTokenHash] || {
      purchaseTokenHash,
      packageName,
      productId,
      firstVerifiedAtMs: null,
      grantedAtMs: null,
      seenAccountBindingHashes: [],
      seenDeviceBindingHashes: [],
    };

    const updated = {
      ...existing,
      purchaseTokenHash,
      packageName,
      productId,
      status: nextStatus,
      orderId: readNonEmptyString(orderId, 1, 300) || existing.orderId || '',
      updatedAtMs: now,
      lastVerifiedAtMs: existing.lastVerifiedAtMs || null,
      revokedAtMs:
        nextStatus === BILLING_ENTITLEMENT_STATUS_REVOKED ? now : existing.revokedAtMs || null,
      revokedReason:
        nextStatus === BILLING_ENTITLEMENT_STATUS_REVOKED
          ? readNonEmptyString(reason, 1, 200) || 'revoked'
          : existing.revokedReason || '',
      verificationReason: readNonEmptyString(reason, 1, 120) || existing.verificationReason || '',
      latestSource: 'google_play_verify',
    };

    state.entitlementsByPurchaseTokenHash[purchaseTokenHash] = updated;
    if (updated.orderId) {
      state.orderIdToPurchaseTokenHash[updated.orderId] = purchaseTokenHash;
    }
    return updated;
  });
}

function buildInactiveVerificationResponse({
  record,
  packageName,
  productId,
  reason,
}) {
  return {
    verified: false,
    revoked: record?.status === BILLING_ENTITLEMENT_STATUS_REVOKED,
    entitlement: {
      ...buildEntitlementResponse(record),
      active: false,
      productId,
      packageName,
    },
    revocation:
      record?.status === BILLING_ENTITLEMENT_STATUS_REVOKED
        ? buildBillingRevocationPayload(record, reason)
        : {
            revoked: false,
            reason: readNonEmptyString(reason, 1, 200) || 'inactive',
          },
  };
}

function parseBillingRtdnEnvelope(body) {
  if (!isPlainObject(body)) {
    return { error: 'invalid_payload', status: 400 };
  }
  const message = isPlainObject(body.message) ? body.message : {};
  const messageId = readOpaqueId(message.messageId || message.message_id, {
    minLength: 4,
    maxLength: 300,
  });
  const dataB64 = readNonEmptyString(message.data, 8, 10000);
  if (!messageId || !dataB64) {
    return { error: 'invalid_pubsub_message', status: 400 };
  }

  let decoded;
  try {
    decoded = JSON.parse(Buffer.from(dataB64, 'base64').toString('utf8'));
  } catch (_) {
    return { error: 'invalid_pubsub_data', status: 400 };
  }

  if (!isPlainObject(decoded)) {
    return { error: 'invalid_pubsub_data', status: 400 };
  }

  const packageName = readNonEmptyString(decoded.packageName, 3, 200);
  if (!packageName || !BILLING_ALLOWED_PACKAGES.includes(packageName)) {
    return { error: 'billing_scope_not_allowed', status: 403 };
  }

  return {
    messageId,
    packageName,
    notification: decoded,
  };
}

async function hasProcessedBillingRtdnMessage(messageId) {
  return readBillingState((state) => {
    const expiresAtMs = parseInteger(state.processedRtdnMessages[messageId]);
    return expiresAtMs != null && expiresAtMs > nowMs();
  });
}

async function markBillingRtdnMessageProcessed(messageId) {
  return mutateBillingState((state) => {
    state.processedRtdnMessages[messageId] = nowMs() + BILLING_RTDN_MESSAGE_RETENTION_MS;
    return true;
  });
}

async function handleBillingRtdnNotification({ packageName, notification }) {
  const oneTimeNotification = isPlainObject(notification.oneTimeProductNotification)
    ? notification.oneTimeProductNotification
    : null;
  if (oneTimeNotification) {
    const notificationType = parseInteger(oneTimeNotification.notificationType);
    const purchaseToken = readBillingPurchaseToken(oneTimeNotification.purchaseToken);
    const productId = readNonEmptyString(oneTimeNotification.sku, 3, 200);
    if (!purchaseToken || !productId || !assertAllowedBillingScope(packageName, productId)) {
      return { action: 'ignored', reason: 'invalid_one_time_notification' };
    }

    const purchaseTokenHash = sha256Hex(purchaseToken);
    if (notificationType === 1) {
      const lookup = await fetchGooglePlayProductPurchase({
        packageName,
        productId,
        purchaseToken,
      });
      if (!lookup.found) {
        const revoked = await updateEntitlementStatus({
          purchaseTokenHash,
          packageName,
          productId,
          nextStatus: BILLING_ENTITLEMENT_STATUS_REVOKED,
          reason: 'rtdn_purchase_not_found',
          orderId: '',
        });
        return { action: 'revoked', reason: revoked.revokedReason, record: revoked };
      }

      const purchaseState = parseInteger(lookup.payload.purchaseState);
      const consumptionState = parseInteger(lookup.payload.consumptionState);
      if (purchaseState === 0 && consumptionState !== 1) {
        const active = await upsertActiveEntitlementRecord({
          purchaseTokenHash,
          packageName,
          productId,
          orderId: lookup.payload.orderId,
          purchaseTimeMillis: lookup.payload.purchaseTimeMillis,
          verificationReason: 'rtdn_one_time_product_purchased',
          googlePurchase: lookup.payload,
          integritySummary: null,
          deviceBindingHash: '',
        });
        return { action: 'granted', reason: 'rtdn_one_time_product_purchased', record: active };
      }

      const nextStatus =
        purchaseState === 2
          ? BILLING_ENTITLEMENT_STATUS_PENDING
          : BILLING_ENTITLEMENT_STATUS_REVOKED;
      const inactive = await updateEntitlementStatus({
        purchaseTokenHash,
        packageName,
        productId,
        nextStatus,
        reason:
          purchaseState === 2
            ? 'rtdn_one_time_product_pending'
            : 'rtdn_one_time_product_invalid',
        orderId: lookup.payload.orderId,
      });
      return { action: nextStatus, reason: inactive.revokedReason || inactive.verificationReason, record: inactive };
    }

    if (notificationType === 2) {
      const canceled = await updateEntitlementStatus({
        purchaseTokenHash,
        packageName,
        productId,
        nextStatus: BILLING_ENTITLEMENT_STATUS_CANCELED,
        reason: 'rtdn_one_time_product_canceled',
        orderId: '',
      });
      return { action: 'canceled', reason: 'rtdn_one_time_product_canceled', record: canceled };
    }

    return { action: 'ignored', reason: 'unsupported_one_time_notification' };
  }

  const voidedNotification = isPlainObject(notification.voidedPurchaseNotification)
    ? notification.voidedPurchaseNotification
    : null;
  if (voidedNotification) {
    const productType = parseInteger(voidedNotification.productType);
    const purchaseToken = readBillingPurchaseToken(voidedNotification.purchaseToken);
    const orderId = readNonEmptyString(voidedNotification.orderId, 1, 300) || '';
    if (!purchaseToken || productType !== 2) {
      return { action: 'ignored', reason: 'unsupported_voided_notification' };
    }

    const revoked = await updateEntitlementStatus({
      purchaseTokenHash: sha256Hex(purchaseToken),
      packageName,
      productId:
        readNonEmptyString(notification?.oneTimeProductNotification?.sku, 3, 200) ||
        readNonEmptyString(voidedNotification.sku, 3, 200) ||
        BILLING_ALLOWED_PRODUCT_IDS[0],
      nextStatus: BILLING_ENTITLEMENT_STATUS_REVOKED,
      reason: `rtdn_voided_purchase_refund_type_${parseInteger(voidedNotification.refundType) || 0}`,
      orderId,
    });
    return { action: 'revoked', reason: revoked.revokedReason, record: revoked };
  }

  return { action: 'ignored', reason: 'unsupported_notification' };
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
  pruneExpiryMap(usedBillingIntegrityTokenHashes, now);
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
  const sessionId = crypto.randomUUID();
  const integrityMode = 'standard';
  let googlePurchase = null;
  let googlePurchaseLookupError = '';
  try {
    const googleLookup = await fetchGooglePlayProductPurchase({
      packageName: parsed.packageName,
      productId: parsed.productId,
      purchaseToken: parsed.purchaseToken,
    });
    googlePurchase = googleLookup.found ? googleLookup.payload : null;
  } catch (error) {
    googlePurchaseLookupError = String(error.message || error);
  }
  const existingEntitlement = await readBillingState(
    (state) => state.entitlementsByPurchaseTokenHash[parsed.purchaseTokenHash] || null,
  );
  const googlePurchaseType = parseInteger(
    googlePurchase?.purchaseType ?? existingEntitlement?.googlePurchaseType,
  );
  const requiresIntegrity = googlePurchaseType === 0 ? false : true;
  const verificationPolicy = requiresIntegrity ? 'full' : 'license_test';

  const accountBindingHash =
    existingEntitlement?.accountBindingHash || parsed.accountBindingHash;
  const deviceBindingHash =
    parsed.deviceBindingHash ||
    existingEntitlement?.deviceBindingHash ||
    sha256Hex(`${ip}:${parsed.packageName}:${parsed.productId}:${parsed.purchaseTokenHash}`);

  const sessionToken = signToken(
    {
      sid: sessionId,
      scope: BILLING_SESSION_SCOPE,
      flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      packageName: parsed.packageName,
      productId: parsed.productId,
      integrityMode,
      requiresIntegrity,
      verificationPolicy,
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
    integrityMode,
    requiresIntegrity,
    verificationPolicy,
    accountBindingHash,
    deviceBindingHash,
    issuedAtMs,
  });

  const responsePayload = {
    session: {
      authToken: sessionToken,
      flowId,
      issuedAtMs,
      expiresAtMs,
      requiresIntegrity,
      integrityOptional: !requiresIntegrity,
      billingTestMode: !requiresIntegrity,
      verificationPolicy,
      integrityMode,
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

  await appendBillingAuditEvent('billing_verification_session_issued', {
    ip,
    packageName: parsed.packageName,
    productId: parsed.productId,
    purchaseTokenHash: parsed.purchaseTokenHash,
    accountBindingHash,
    deviceBindingHash,
    flowId,
    integrityMode,
    requiresIntegrity,
    verificationPolicy,
    googlePurchaseType,
    googlePurchaseLookupError,
    verificationReason: parsed.verificationReason,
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
    await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
      ip,
      reason: 'billing_session_reused',
      flowId: session.flowId || '',
      purchaseTokenHash: session.purchaseTokenHash || '',
    });
    return res.status(409).json({ error: 'billing_session_reused' });
  }

  const parsed = validateBillingVerifyRequest(req.body, {
    requiresIntegrity: false,
  });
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
    await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
      ip,
      reason: 'missing_billing_flow_header',
      purchaseTokenHash: parsed.purchaseTokenHash,
    });
    return res.status(401).json({ error: 'missing_billing_flow_header' });
  }

  if (flowHeader !== parsed.flowId || flowHeader !== session.flowId) {
    await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
      ip,
      reason: 'billing_flow_mismatch',
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
    });
    return res.status(401).json({ error: 'billing_flow_mismatch' });
  }

  if (
    !safeTimingEqual(session.purchaseTokenHash || '', parsed.purchaseTokenHash) ||
    session.packageName !== parsed.packageName ||
    session.productId !== parsed.productId
  ) {
    await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
      ip,
      reason: 'billing_session_binding_mismatch',
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
    });
    return res.status(401).json({ error: 'billing_session_binding_mismatch' });
  }

  const flowState = billingVerificationFlows.get(parsed.flowId);
  if (!flowState || flowState.expiresAtMs < nowMs()) {
    await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
      ip,
      reason: 'billing_flow_expired',
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
    });
    return res.status(401).json({ error: 'billing_flow_expired' });
  }

  const requiresIntegrity = flowState.requiresIntegrity !== false;

  if (
    flowState.deviceBindingHash &&
    !checkRateLimit(billingVerifyRateByDevice, flowState.deviceBindingHash, 90, RATE_WINDOW_MS)
  ) {
    res.set('Retry-After', '120');
    return res.status(429).json({ error: 'rate_limited' });
  }

  if (flowState.consumed) {
    await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
      ip,
      reason: 'billing_flow_replayed',
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
    });
    return res.status(409).json({ error: 'billing_flow_replayed' });
  }

  if (
    !safeTimingEqual(flowState.purchaseTokenHash, parsed.purchaseTokenHash) ||
    flowState.packageName !== parsed.packageName ||
    flowState.productId !== parsed.productId
  ) {
    await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
      ip,
      reason: 'billing_flow_binding_mismatch',
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
    });
    return res.status(401).json({ error: 'billing_flow_binding_mismatch' });
  }

  if (requiresIntegrity && !parsed.integrityToken) {
    return res.status(401).json({ error: 'missing_integrity_payload' });
  }

  if (requiresIntegrity && parsed.integrityMode === 'classic' && !parsed.integrityNonce) {
    return res.status(401).json({ error: 'missing_integrity_nonce' });
  }

  if (requiresIntegrity && (flowState.integrityMode || 'standard') !== parsed.integrityMode) {
    await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
      ip,
      reason: 'integrity_mode_mismatch',
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      integrityMode: parsed.integrityMode,
    });
    return res.status(401).json({ error: 'integrity_mode_mismatch' });
  }

  if (
    parsed.expectedAccountBindingHash &&
    !safeTimingEqual(parsed.expectedAccountBindingHash, flowState.accountBindingHash)
  ) {
    await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
      ip,
      reason: 'account_binding_mismatch',
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      accountBindingHash: parsed.expectedAccountBindingHash,
    });
    return res.status(401).json({ error: 'account_binding_mismatch' });
  }

  if (
    parsed.expectedDeviceBindingHash &&
    !safeTimingEqual(parsed.expectedDeviceBindingHash, flowState.deviceBindingHash)
  ) {
    await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
      ip,
      reason: 'device_binding_mismatch',
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      deviceBindingHash: parsed.expectedDeviceBindingHash,
    });
    return res.status(401).json({ error: 'device_binding_mismatch' });
  }

  if (requiresIntegrity && parsed.integrityMode === 'classic') {
    const nonceReplayKey = `${parsed.flowId}:${parsed.integrityNonce}`;
    if (!markUnique(usedBillingIntegrityNonces, nonceReplayKey, nowMs() + BILLING_FLOW_TTL_MS)) {
      await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
        ip,
        reason: 'integrity_nonce_reused',
        flowId: parsed.flowId,
        purchaseTokenHash: parsed.purchaseTokenHash,
      });
      return res.status(409).json({ error: 'integrity_nonce_reused' });
    }
  }

  if (requiresIntegrity) {
    const integrityTokenHash = sha256Hex(parsed.integrityToken);
    const integrityReplayKey = `${parsed.flowId}:${integrityTokenHash}`;
    if (!markUnique(usedBillingIntegrityTokenHashes, integrityReplayKey, nowMs() + BILLING_FLOW_TTL_MS)) {
      await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
        ip,
        reason: 'integrity_token_reused',
        flowId: parsed.flowId,
        purchaseTokenHash: parsed.purchaseTokenHash,
      });
      return res.status(409).json({ error: 'integrity_token_reused' });
    }
  }

  flowState.consumed = true;
  billingVerificationFlows.set(parsed.flowId, flowState);

  await appendBillingAuditEvent('billing_purchase_token_submitted', {
    ip,
    flowId: parsed.flowId,
    purchaseTokenHash: parsed.purchaseTokenHash,
    orderIdHash: hashOrderIdForAudit(parsed.orderId),
    verificationReason: parsed.verificationReason,
    source:
      parsed.verificationReason.includes('restore') ? 'restore' : 'purchase_or_refresh',
  });

  const expectedRequestHash = buildBillingRequestHash({
    packageName: parsed.packageName,
    productId: parsed.productId,
    purchaseTokenHash: parsed.purchaseTokenHash,
    orderId: parsed.orderId,
    purchaseTimeMs: parsed.purchaseTimeMs,
    verificationReason: parsed.verificationReason,
    flowId: parsed.flowId,
    sessionIssuedAtMs: parsed.sessionIssuedAtMs,
    sessionExpiresAtMs: parsed.sessionExpiresAtMs,
    expectedAccountBindingHash: parsed.expectedAccountBindingHash,
    expectedDeviceBindingHash: parsed.expectedDeviceBindingHash,
    minProofIssuedAtMs: parsed.minProofIssuedAtMs ?? flowState.issuedAtMs,
  });

  let integrityEvaluation = {
    allowed: true,
    errors: [],
    warnings: [],
    summary: null,
  };
  if (requiresIntegrity) {
    let decodedIntegrityPayload;
    try {
      decodedIntegrityPayload = await decodePlayIntegrityVerdict({
        packageName: parsed.packageName,
        integrityToken: parsed.integrityToken,
      });
    } catch (error) {
      await appendBillingAuditEvent('billing_integrity_verdict', {
        ip,
        flowId: parsed.flowId,
        purchaseTokenHash: parsed.purchaseTokenHash,
        allowed: false,
        reasonCodes: ['integrity_decode_failed'],
        error: String(error.message || error),
      });
      return res.status(502).json({ error: 'integrity_decode_failed' });
    }

    integrityEvaluation = evaluatePlayIntegrityVerdict({
      decodedPayload: decodedIntegrityPayload,
      expectedPackageName: parsed.packageName,
      expectedRequestHash,
    });

    await appendBillingAuditEvent('billing_integrity_verdict', {
      ip,
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      allowed: integrityEvaluation.allowed,
      reasonCodes: integrityEvaluation.allowed
        ? integrityEvaluation.warnings
        : integrityEvaluation.errors,
      summary: integrityEvaluation.summary,
    });

    if (!integrityEvaluation.allowed) {
      return res.status(200).json({
        verified: false,
        message: 'Play Integrity verdict was rejected for this billing action.',
        entitlement: {
          active: false,
          productId: parsed.productId,
          packageName: parsed.packageName,
          revoked: false,
        },
        integrity: {
          rejected: true,
          reasonCodes: integrityEvaluation.errors,
        },
        revocation: {
          revoked: false,
        },
      });
    }
  } else {
    await appendBillingAuditEvent('billing_integrity_verdict', {
      ip,
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      allowed: true,
      reasonCodes: ['integrity_not_required_for_license_test'],
      summary: { verificationPolicy: flowState.verificationPolicy || 'license_test' },
    });
  }

  let googlePurchase = null;
  try {
    const googleLookup = await fetchGooglePlayProductPurchase({
      packageName: parsed.packageName,
      productId: parsed.productId,
      purchaseToken: parsed.purchaseToken,
    });
    googlePurchase = googleLookup.found ? googleLookup.payload : null;
  } catch (error) {
    await appendBillingAuditEvent('billing_verification_result', {
      ip,
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      verified: false,
      status: 'verification_unavailable',
      error: String(error.message || error),
    });
    return res.status(502).json({ error: 'google_play_verification_unavailable' });
  }

  if (!googlePurchase) {
    const revokedRecord = await updateEntitlementStatus({
      purchaseTokenHash: parsed.purchaseTokenHash,
      packageName: parsed.packageName,
      productId: parsed.productId,
      nextStatus: BILLING_ENTITLEMENT_STATUS_REVOKED,
      reason: 'google_play_purchase_not_found',
      orderId: parsed.orderId,
    });
    await appendBillingAuditEvent('billing_verification_result', {
      ip,
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      verified: false,
      status: 'not_found',
    });
    return res.status(200).json({
      ...buildInactiveVerificationResponse({
        record: revokedRecord,
        packageName: parsed.packageName,
        productId: parsed.productId,
        reason: 'google_play_purchase_not_found',
      }),
      message: 'Google Play could not find this purchase token.',
    });
  }

  const googleOrderId = readNonEmptyString(googlePurchase.orderId, 1, 300) || '';
  const existingEntitlement = await readBillingState(
    (state) => state.entitlementsByPurchaseTokenHash[parsed.purchaseTokenHash] || null,
  );
  const indexedTokenHash = googleOrderId
    ? await readBillingState((state) => state.orderIdToPurchaseTokenHash[googleOrderId] || '')
    : '';

  if (indexedTokenHash && indexedTokenHash !== parsed.purchaseTokenHash) {
    await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
      ip,
      reason: 'order_id_reused_with_different_token',
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      orderIdHash: hashOrderIdForAudit(googleOrderId),
    });
    return res.status(409).json({ error: 'order_id_reused_with_different_token' });
  }

  if (
    existingEntitlement?.orderId &&
    googleOrderId &&
    existingEntitlement.orderId !== googleOrderId
  ) {
    await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
      ip,
      reason: 'stored_order_id_mismatch',
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      orderIdHash: hashOrderIdForAudit(googleOrderId),
    });
    return res.status(409).json({ error: 'stored_order_id_mismatch' });
  }

  const purchaseState = parseInteger(googlePurchase.purchaseState);
  const consumptionState = parseInteger(googlePurchase.consumptionState);
  const acknowledgementState = parseInteger(googlePurchase.acknowledgementState);
  const resolvedPackageName =
    readNonEmptyString(googlePurchase.packageName, 3, 200) || parsed.packageName;
  const resolvedProductId =
    readNonEmptyString(googlePurchase.productId, 3, 200) || parsed.productId;

  if (resolvedPackageName !== parsed.packageName || resolvedProductId !== parsed.productId) {
    const revokedRecord = await updateEntitlementStatus({
      purchaseTokenHash: parsed.purchaseTokenHash,
      packageName: parsed.packageName,
      productId: parsed.productId,
      nextStatus: BILLING_ENTITLEMENT_STATUS_REVOKED,
      reason: 'google_play_purchase_scope_mismatch',
      orderId: googleOrderId || parsed.orderId,
    });
    await appendBillingAuditEvent('billing_verification_result', {
      ip,
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      verified: false,
      status: 'scope_mismatch',
    });
    return res.status(200).json({
      ...buildInactiveVerificationResponse({
        record: revokedRecord,
        packageName: parsed.packageName,
        productId: parsed.productId,
        reason: 'google_play_purchase_scope_mismatch',
      }),
      message: 'Google Play reported a mismatched package or product for this token.',
    });
  }

  if (consumptionState === 1) {
    const revokedRecord = await updateEntitlementStatus({
      purchaseTokenHash: parsed.purchaseTokenHash,
      packageName: parsed.packageName,
      productId: parsed.productId,
      nextStatus: BILLING_ENTITLEMENT_STATUS_REVOKED,
      reason: 'google_play_purchase_consumed',
      orderId: googleOrderId || parsed.orderId,
    });
    await appendBillingAuditEvent('billing_verification_result', {
      ip,
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      verified: false,
      status: 'consumed',
      acknowledgementState,
    });
    return res.status(200).json({
      ...buildInactiveVerificationResponse({
        record: revokedRecord,
        packageName: parsed.packageName,
        productId: parsed.productId,
        reason: 'google_play_purchase_consumed',
      }),
      message: 'Google Play reported that this purchase token has already been consumed.',
    });
  }

  if (purchaseState === 2) {
    const pendingRecord = await updateEntitlementStatus({
      purchaseTokenHash: parsed.purchaseTokenHash,
      packageName: parsed.packageName,
      productId: parsed.productId,
      nextStatus: BILLING_ENTITLEMENT_STATUS_PENDING,
      reason: 'google_play_purchase_pending',
      orderId: googleOrderId || parsed.orderId,
    });
    await appendBillingAuditEvent('billing_verification_result', {
      ip,
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      verified: false,
      status: 'pending',
      acknowledgementState,
    });
    return res.status(200).json({
      ...buildInactiveVerificationResponse({
        record: pendingRecord,
        packageName: parsed.packageName,
        productId: parsed.productId,
        reason: 'google_play_purchase_pending',
      }),
      message: 'Google Play still reports this purchase as pending.',
    });
  }

  if (purchaseState === 1) {
    const canceledRecord = await updateEntitlementStatus({
      purchaseTokenHash: parsed.purchaseTokenHash,
      packageName: parsed.packageName,
      productId: parsed.productId,
      nextStatus: BILLING_ENTITLEMENT_STATUS_CANCELED,
      reason: 'google_play_purchase_canceled',
      orderId: googleOrderId || parsed.orderId,
    });
    await appendBillingAuditEvent('billing_verification_result', {
      ip,
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      verified: false,
      status: 'canceled',
      acknowledgementState,
    });
    return res.status(200).json({
      ...buildInactiveVerificationResponse({
        record: canceledRecord,
        packageName: parsed.packageName,
        productId: parsed.productId,
        reason: 'google_play_purchase_canceled',
      }),
      message: 'Google Play reported that this purchase was canceled.',
    });
  }

  if (purchaseState !== 0) {
    const revokedRecord = await updateEntitlementStatus({
      purchaseTokenHash: parsed.purchaseTokenHash,
      packageName: parsed.packageName,
      productId: parsed.productId,
      nextStatus: BILLING_ENTITLEMENT_STATUS_REVOKED,
      reason: 'google_play_purchase_state_invalid',
      orderId: googleOrderId || parsed.orderId,
    });
    await appendBillingAuditEvent('billing_verification_result', {
      ip,
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
      verified: false,
      status: 'invalid_purchase_state',
      purchaseState,
    });
    return res.status(200).json({
      ...buildInactiveVerificationResponse({
        record: revokedRecord,
        packageName: parsed.packageName,
        productId: parsed.productId,
        reason: 'google_play_purchase_state_invalid',
      }),
      message: 'Google Play returned an unsupported purchase state for this token.',
    });
  }

  if (
    existingEntitlement?.googleObfuscatedExternalAccountId &&
    googlePurchase.obfuscatedExternalAccountId &&
    existingEntitlement.googleObfuscatedExternalAccountId !==
      googlePurchase.obfuscatedExternalAccountId
  ) {
    await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
      ip,
      reason: 'google_account_binding_mismatch',
      flowId: parsed.flowId,
      purchaseTokenHash: parsed.purchaseTokenHash,
    });
    return res.status(409).json({ error: 'google_account_binding_mismatch' });
  }

  const verifiedRecord = await upsertActiveEntitlementRecord({
    purchaseTokenHash: parsed.purchaseTokenHash,
    packageName: parsed.packageName,
    productId: parsed.productId,
    orderId: googleOrderId || parsed.orderId,
    purchaseTimeMillis: googlePurchase.purchaseTimeMillis || parsed.purchaseTimeMs,
    verificationReason: parsed.verificationReason,
    googlePurchase,
    integritySummary: integrityEvaluation.summary,
    deviceBindingHash: flowState.deviceBindingHash,
  });

  const verifiedAtMs = verifiedRecord.lastVerifiedAtMs || nowMs();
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
      accountBindingHash: verifiedRecord.accountBindingHash,
      deviceBindingHash: verifiedRecord.deviceBindingHash,
      verificationFlowId: parsed.flowId,
      issuedAtMs,
      expiresAtMs,
      verifiedAtMs,
      revoked: false,
    },
  };

  const signedProof = signBillingProofPayload(proofClaims);

  await appendBillingAuditEvent('billing_verification_result', {
    ip,
    flowId: parsed.flowId,
    purchaseTokenHash: parsed.purchaseTokenHash,
    verified: true,
    status: 'active',
    orderIdHash: hashOrderIdForAudit(verifiedRecord.orderId),
    acknowledgementState,
    consumptionState,
    purchaseState,
  });
  await appendBillingAuditEvent('billing_entitlement_granted', {
    ip,
    flowId: parsed.flowId,
    purchaseTokenHash: parsed.purchaseTokenHash,
    orderIdHash: hashOrderIdForAudit(verifiedRecord.orderId),
    accountBindingHash: verifiedRecord.accountBindingHash,
    deviceBindingHash: verifiedRecord.deviceBindingHash,
  });

  return res.status(200).json({
    verified: true,
    message: 'Remove Ads entitlement verified successfully.',
    entitlement: {
      active: true,
      productId: parsed.productId,
      packageName: parsed.packageName,
      verifiedAtMs,
      expiresAtMs,
      revoked: false,
      status: BILLING_ENTITLEMENT_STATUS_ACTIVE,
      orderId: verifiedRecord.orderId,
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

app.post('/v1/billing/google-play/rtdn', async (req, res) => {
  if (!BILLING_RTDN_AUTH_TOKEN) {
    return res.status(503).json({ error: 'billing_rtdn_not_configured' });
  }

  const authToken = extractAuthToken(req.headers.authorization, 'Bearer');
  if (!authToken || !safeTimingEqual(authToken, BILLING_RTDN_AUTH_TOKEN)) {
    await appendBillingAuditEvent('billing_duplicate_replay_attempt', {
      reason: 'billing_rtdn_auth_failed',
      ip: req.ip || 'unknown',
    });
    return res.status(401).json({ error: 'billing_rtdn_auth_failed' });
  }

  const parsed = parseBillingRtdnEnvelope(req.body);
  if (parsed.error) {
    return res.status(parsed.status).json({ error: parsed.error });
  }

  if (await hasProcessedBillingRtdnMessage(parsed.messageId)) {
    return res.status(204).send();
  }

  let outcome;
  try {
    outcome = await handleBillingRtdnNotification({
      packageName: parsed.packageName,
      notification: parsed.notification,
    });
  } catch (error) {
    await appendBillingAuditEvent('billing_rtdn_processed', {
      messageId: parsed.messageId,
      packageName: parsed.packageName,
      action: 'failed',
      error: String(error.message || error),
    });
    return res.status(502).json({ error: 'billing_rtdn_processing_failed' });
  }

  await markBillingRtdnMessageProcessed(parsed.messageId);
  await appendBillingAuditEvent('billing_rtdn_processed', {
    messageId: parsed.messageId,
    packageName: parsed.packageName,
    action: outcome.action,
    reason: outcome.reason,
    purchaseTokenHash: outcome.record?.purchaseTokenHash || '',
    orderIdHash: hashOrderIdForAudit(outcome.record?.orderId),
  });

  if (outcome.action === 'revoked') {
    await appendBillingAuditEvent('billing_entitlement_revoked', {
      messageId: parsed.messageId,
      packageName: parsed.packageName,
      purchaseTokenHash: outcome.record?.purchaseTokenHash || '',
      reason: outcome.reason,
      orderIdHash: hashOrderIdForAudit(outcome.record?.orderId),
    });
  }

  return res.status(204).send();
});

const port = Number.parseInt(process.env.PORT || '3000', 10);
app.listen(port, () => {
  console.log(`Secure support+sync+billing service running on :${port}`);
});

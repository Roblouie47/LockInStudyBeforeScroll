// src/server.js
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import 'dotenv/config';

import { createReferralCouponApp } from './app.js';
import { createReferralCouponStore } from './db.js';
import { GooglePlayTokenVerifier } from './token_verifier.js';

/* Helpers */
function readInt(value, fallback) {
  const parsed = Number.parseInt(String(value || ''), 10);
  return Number.isFinite(parsed) ? parsed : fallback;
}
function readNonEmpty(value, fallback = '') {
  const normalized = String(value || '').trim();
  return normalized || fallback;
}
function readList(value) {
  return String(value || '')
    .split(/[\s,;]+/)
    .map((entry) => entry.trim())
    .filter(Boolean);
}

/* Paths and config */
const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const rootDir = path.resolve(__dirname, '..');

const port = readInt(process.env.REFERRAL_SERVICE_PORT, 8787);
const dbPath = readNonEmpty(
  process.env.REFERRAL_DB_PATH,
  path.resolve(rootDir, 'data', 'referral_coupon.sqlite'),
);
const migrationFilePath = path.resolve(rootDir, 'migrations', '001_referral_coupon.sql');

const sessionSecret = readNonEmpty(process.env.APP_SESSION_JWT_SECRET);
const sessionIssuer = readNonEmpty(process.env.APP_SESSION_JWT_ISSUER, 'lockin-referral');
const sessionAudience = readNonEmpty(process.env.APP_SESSION_JWT_AUDIENCE, 'lockin-app');
const sessionTtlSeconds = readInt(process.env.APP_SESSION_TTL_SECONDS, 60 * 60 * 24 * 14);
const referralHost = readNonEmpty(process.env.REFERRAL_DEEP_LINK_HOST, 'lockin.app').toLowerCase();
const referralLinkBase = readNonEmpty(
  process.env.REFERRAL_LINK_BASE_URL,
  `https://${referralHost}/invite`,
);
const referralUri = new URL(referralLinkBase);
if (referralUri.origin !== `https://${referralHost}` ||
    referralUri.pathname !== '/invite' || referralUri.search || referralUri.hash ||
    referralUri.username || referralUri.password) {
  throw new Error('Referral link base must match https://<REFERRAL_DEEP_LINK_HOST>/invite.');
}
const signingFingerprint = readNonEmpty(process.env.PLAY_APP_SIGNING_CERT_SHA256);
if (signingFingerprint && !/^(?:[a-f\d]{2}:){31}[a-f\d]{2}$/i.test(signingFingerprint)) {
  throw new Error('PLAY_APP_SIGNING_CERT_SHA256 must be a colon-delimited SHA-256 fingerprint.');
}
const googleAudiences = readList(process.env.GOOGLE_OAUTH_AUDIENCES);

/* Fail fast */
if (!sessionSecret || sessionSecret.length < 32) {
  console.error('FATAL: APP_SESSION_JWT_SECRET is required and must be at least 32 characters.');
  process.exit(1);
}
if (googleAudiences.length === 0) {
  console.error('FATAL: GOOGLE_OAUTH_AUDIENCES is required (comma/space-separated client IDs).');
  process.exit(1);
}

/* Create store and token verifier */
const store = createReferralCouponStore({
  dbPath,
  migrationFilePath,
});

const tokenVerifier = new GooglePlayTokenVerifier({
  audiences: googleAudiences,
});

/* Create or obtain Express app from factory */
const app = createReferralCouponApp({
  store,
  tokenVerifier,
  sessionSecret,
  sessionIssuer,
  sessionAudience,
  sessionTtlSeconds,
  referralLinkBase,
  signingFingerprint: signingFingerprint.toUpperCase(),
});

/* Start server */
const server = app.listen(port, () => {
  console.log(`Referral coupon service listening on port ${server.address().port}`);
});

/* Graceful shutdown */
function shutdown() {
  server.close(() => {
    try {
      store.close();
    } finally {
      process.exit(0);
    }
  });
}
process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);

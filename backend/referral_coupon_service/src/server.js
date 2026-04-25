// src/server.js
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import 'dotenv/config';

import express from 'express';
import jwt from 'jsonwebtoken';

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
const referralLinkBase = readNonEmpty(
  process.env.REFERRAL_LINK_BASE_URL,
  'https://lockinstudy.me/invite',
);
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
});

/* Validate app and ensure JSON parsing */
if (!app || typeof app.use !== 'function') {
  console.error('FATAL: createReferralCouponApp did not return an Express app.');
  process.exit(1);
}
app.use(express.json());

/* /auth/google route (registered after app exists) */
app.post('/auth/google', async (req, res) => {
  console.log('DEBUG /auth/google body:', req.body);
  try {
    const idToken = String(req.body?.id_token || '').trim();
    if (!idToken) return res.status(400).json({ error: 'missing_id_token' });
    // Verify id_token using tokenVerifier. Adjust method name if your verifier differs.
     let payload;
    try {
      // Use the actual method name your verifier implements
      if (typeof tokenVerifier.verifyIdToken === 'function') {
        payload = await tokenVerifier.verifyIdToken(idToken);
      } else if (typeof tokenVerifier.verify === 'function') {
        payload = await tokenVerifier.verify(idToken);
      } else {
        throw new Error('tokenVerifier has no verifyIdToken/verify method');
      }
    } catch (verifyErr) {
      console.error('Google id_token verification failed:', verifyErr);
      return res.status(401).json({ error: 'invalid_token', message: 'Token verification failed.' });
    }

    const userId = String(payload?.googleSub || payload?.sub || payload?.email || '').trim();
    if (!userId) {
      console.error('Token payload missing sub/email:', payload);
      return res.status(400).json({ error: 'invalid_token_payload' });
    }

    // Create session JWT
    const sessionToken = jwt.sign(
      { sub: userId, iss: sessionIssuer, aud: sessionAudience },
      sessionSecret,
      { expiresIn: sessionTtlSeconds }
    );

    // Set cookie for browser flows (so browser will send it on subsequent requests)
    // IMPORTANT: domain must match your site; secure:true requires HTTPS
    res.cookie('session', sessionToken, {
      httpOnly: true,
      secure: true,
      sameSite: 'Lax',
      domain: 'lockinstudy.me',
      maxAge: sessionTtlSeconds * 1000,
    });

    const redirectUrl = `${referralLinkBase}#`;

    // If client expects JSON (native app or fetch), return JSON with redirect
    const acceptsJson = String(req.headers.accept || '').includes('application/json');
    const isXhr = req.headers['x-requested-with'] === 'XMLHttpRequest';
    if (acceptsJson || isXhr) {
      return res.json({ session_token: sessionToken, redirect: redirectUrl });
    }

    // Otherwise, redirect the browser (302) to the invite fragment
    return res.redirect(302, redirectUrl);
  } catch (err) {
    console.error('Session sign or auth error:', err);
    return res.status(500).json({ error: 'internal_error', message: 'Session creation failed.' });
  }
});

/* Start server */
const server = app.listen(port, () => {
  console.log(`Referral coupon service listening on port ${port} (db: ${dbPath})`);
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

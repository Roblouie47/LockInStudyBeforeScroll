import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { createReferralCouponApp } from './app.js';
import { createReferralCouponStore } from './db.js';
import { GooglePlayTokenVerifier } from './token_verifier.js';
import jwt from 'jsonwebtoken';


function readInt(value, fallback) {
  const parsed = Number.parseInt(String(value || ''), 10);
  return Number.isFinite(parsed) ? parsed : fallback;
}

app.post('/auth/google', async (req, res) => {
  const idToken = req.body?.id_token;
  if (!idToken) return res.status(400).json({ error: 'missing_id_token' });

   const userId = 'user-id-from-db';

  try {
    const secret = process.env.APP_SESSION_JWT_SECRET;
    const sessionToken = jwt.sign({ sub: userId }, secret, { expiresIn: '7d' });

    return res.json({ session_token: sessionToken });

  } catch (err) {
    console.error('Session sign error:', err);
    return res.status(500).json({ error: 'internal_error', message: 'Session creation failed.' });
  }
});

if (!process.env.APP_SESSION_JWT_SECRET || String(process.env.APP_SESSION_JWT_SECRET).trim().length < 32) {
  console.error('FATAL: APP_SESSION_JWT_SECRET is not set or is too short (min 32 chars).');
  process.exit(1);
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

if (!sessionSecret || sessionSecret.length < 32) {
  throw new Error('APP_SESSION_JWT_SECRET is required and must be at least 32 characters.');
}
if (googleAudiences.length === 0) {
  throw new Error(
    'GOOGLE_OAUTH_AUDIENCES is required (comma/space-separated Google OAuth client IDs).',
  );
}

const store = createReferralCouponStore({
  dbPath,
  migrationFilePath,
});

const tokenVerifier = new GooglePlayTokenVerifier({
  audiences: googleAudiences,
});

const app = createReferralCouponApp({
  store,
  tokenVerifier,
  sessionSecret,
  sessionIssuer,
  sessionAudience,
  sessionTtlSeconds,
  referralLinkBase,
});

app.post('/auth/google', async (req, res) => {
  try {
    console.log('DEBUG /auth/google body:', req.body);
    const idToken = req.body?.id_token;
    if (!idToken) return res.status(400).json({ error: 'missing_id_token' });

    // TODO: verify idToken with your tokenVerifier (example)
    // const payload = await tokenVerifier.verify(idToken);
    // const userId = await findOrCreateUser(payload);

    // temporary placeholder until you wire DB lookup:
    const userId = 'user-id-from-db';

    const sessionToken = jwt.sign(
      { sub: userId, iss: sessionIssuer, aud: sessionAudience },
      sessionSecret,
      { expiresIn: sessionTtlSeconds }
    );

    return res.json({ session_token: sessionToken });
  } catch (err) {
    console.error('Session sign or auth error:', err);
    return res.status(500).json({ error: 'internal_error', message: 'Session creation failed.' });
  }
});

const server = app.listen(port, () => {
  console.log(
    `Referral coupon service listening on port ${port} (db: ${dbPath})`,
  );
});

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


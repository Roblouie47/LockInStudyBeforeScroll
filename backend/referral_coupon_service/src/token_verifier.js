import { OAuth2Client } from 'google-auth-library';

// Load audiences from environment variable
const audiences = (process.env.GOOGLE_OAUTH_AUDIENCES || '')
  .split(/[ ,]+/)
  .map((s) => s.trim())
  .filter(Boolean);

if (audiences.length === 0) {
  throw new Error(
    'GOOGLE_OAUTH_AUDIENCES is required (comma/space-separated Google OAuth client IDs).'
  );
}

// Use the first audience as the CLIENT_ID for OAuth2Client
const client = new OAuth2Client(audiences[0]);

// Valid issuers from Google
const GOOGLE_ISSUERS = new Set([
  'accounts.google.com',
  'https://accounts.google.com',
]);

export class GooglePlayTokenVerifier {
  constructor({ audiences: customAudiences, verifier, clock = () => Date.now() } = {}) {
    this._audiences = customAudiences?.length ? customAudiences : audiences;
    this._verifier = verifier ?? client;
    this._clock = clock;
  }

  async verifyIdToken(idToken) {
    const normalizedToken = String(idToken || '').trim();
    if (!normalizedToken) {
      throw new Error('Missing idToken.');
    }

    const ticket = await this._verifier.verifyIdToken({
      idToken: normalizedToken,
      audience: this._audiences,
    });

    const payload =
      typeof ticket?.getPayload === 'function'
        ? ticket.getPayload()
        : ticket?.payload ?? null;

    if (!payload || typeof payload !== 'object') {
      throw new Error('Google token payload is missing.');
    }

    const issuer = String(payload.iss || '').trim();
    if (!GOOGLE_ISSUERS.has(issuer)) {
      throw new Error('Google token issuer is invalid.');
    }

    const subject = String(payload.sub || '').trim();
    if (!subject) {
      throw new Error('Google token subject is missing.');
    }

    const expSeconds = Number(payload.exp);
    if (!Number.isFinite(expSeconds)) {
      throw new Error('Google token expiration is invalid.');
    }

    const nowMs = this._clock();
    if (expSeconds * 1000 <= nowMs) {
      throw new Error('Google token has expired.');
    }

    const audience = payload.aud;
    const audienceMatches = Array.isArray(audience)
      ? audience.some((entry) =>
          this._audiences.includes(String(entry || '').trim())
        )
      : this._audiences.includes(String(audience || '').trim());

    if (!audienceMatches) {
      throw new Error('Google token audience is invalid.');
    }

    return {
      googleSub: subject,
      issuer,
      audience,
    };
  }
}

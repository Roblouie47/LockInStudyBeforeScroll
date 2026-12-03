import crypto from 'node:crypto';

import express from 'express';
import jwt from 'jsonwebtoken';

import { ReplayPayloadMismatchError } from './db.js';

const UUID_V4_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const DISPLAY_NAME_PATTERN = /^[A-Za-z0-9 .,'!?()\-_:;@#&]+$/;
const COUPON_PURPOSES = new Set([
  'create_quiz_step1',
  'generate_quiz_step4',
]);
const LEADERBOARD_PERIODS = new Set(['weekly', 'all_time']);
const MAX_LEADERBOARD_LIMIT = 50;

function nowIso(clock) {
  return clock().toISOString();
}

function isUuidV4(value) {
  return UUID_V4_PATTERN.test(String(value || '').trim());
}

function jsonError(res, status, code, message) {
  return res.status(status).json({
    error: code,
    message,
  });
}

function readBearerToken(headerValue) {
  const normalized = String(headerValue || '').trim();
  if (!normalized.toLowerCase().startsWith('bearer ')) {
    return null;
  }
  const token = normalized.slice(7).trim();
  return token || null;
}

function toSafeReferralCode(value) {
  return String(value || '').trim().toUpperCase();
}

function toSafeQuizDraftId(value) {
  if (value == null) {
    return null;
  }
  const normalized = String(value).trim();
  if (!normalized) {
    return null;
  }
  return normalized.length <= 128 ? normalized : normalized.slice(0, 128);
}

function parseGoogleIdToken(body) {
  if (!body || typeof body !== 'object') {
    return null;
  }
  const idToken = String(body.idToken || '').trim();
  if (!idToken || idToken.length > 10000) {
    return null;
  }
  return idToken;
}

function parseRedeemRequest(body) {
  if (!body || typeof body !== 'object') {
    return null;
  }

  const referralCode = toSafeReferralCode(body.referralCode);
  const requestId = String(body.requestId || '').trim();
  if (!isUuidV4(requestId)) {
    return null;
  }

  return {
    referralCode,
    requestId,
  };
}

function readCorrelationId(req, fallbackRequestId = null) {
  const headerValue = String(req.get('x-request-id') || '').trim();
  if (headerValue && headerValue.length <= 128) {
    return headerValue;
  }
  const fallback = String(fallbackRequestId || '').trim();
  if (fallback) {
    return fallback;
  }
  return crypto.randomUUID();
}

function parseConsumeRequest(body) {
  if (!body || typeof body !== 'object') {
    return null;
  }

  const purpose = String(body.purpose || '').trim();
  const creationSessionId = String(body.creationSessionId || '').trim();
  const requestId = String(body.requestId || '').trim();
  const metadata = body.metadata && typeof body.metadata === 'object'
    ? body.metadata
    : {};

  if (
    !COUPON_PURPOSES.has(purpose) ||
    !isUuidV4(requestId) ||
    !isUuidV4(creationSessionId)
  ) {
    return null;
  }

  return {
    purpose,
    creationSessionId,
    requestId,
    metadata: {
      quizDraftId: toSafeQuizDraftId(metadata.quizDraftId),
    },
  };
}

function parseRefundRequest(body) {
  if (!body || typeof body !== 'object') {
    return null;
  }

  const purpose = String(body.purpose || '').trim();
  const creationSessionId = String(body.creationSessionId || '').trim();
  const requestId = String(body.requestId || '').trim();
  const reason = String(body.reason || '').trim();

  if (
    !COUPON_PURPOSES.has(purpose) ||
    !isUuidV4(creationSessionId) ||
    !isUuidV4(requestId) ||
    reason !== 'quiz_creation_abandoned'
  ) {
    return null;
  }

  return {
    purpose,
    creationSessionId,
    requestId,
    reason,
  };
}

function parseCompleteRequest(body) {
  if (!body || typeof body !== 'object') {
    return null;
  }

  const purpose = String(body.purpose || '').trim();
  const creationSessionId = String(body.creationSessionId || '').trim();
  const requestId = String(body.requestId || '').trim();
  const reason = String(body.reason || '').trim();

  if (
    !COUPON_PURPOSES.has(purpose) ||
    !isUuidV4(creationSessionId) ||
    !isUuidV4(requestId)
  ) {
    return null;
  }

  return {
    purpose,
    creationSessionId,
    requestId,
    reason: reason || 'quiz_creation_completed',
  };
}

function normalizeDisplayName(value) {
  return String(value || '').trim();
}

function parseDisplayNameRequest(body) {
  if (!body || typeof body !== 'object') {
    return null;
  }

  const displayName = normalizeDisplayName(body.displayName);
  if (
    displayName.length < 3 ||
    displayName.length > 24 ||
    !DISPLAY_NAME_PATTERN.test(displayName)
  ) {
    return null;
  }

  return {
    displayName,
  };
}

function parseLeaderboardQuery(query) {
  const periodRaw = String(query?.period || 'weekly').trim().toLowerCase();
  const period = LEADERBOARD_PERIODS.has(periodRaw) ? periodRaw : null;
  if (!period) {
    return null;
  }

  const limitRaw = String(query?.limit || '').trim();
  if (!limitRaw) {
    return { period, limit: MAX_LEADERBOARD_LIMIT };
  }

  const parsedLimit = Number.parseInt(limitRaw, 10);
  if (!Number.isFinite(parsedLimit) || parsedLimit < 1 || parsedLimit > MAX_LEADERBOARD_LIMIT) {
    return null;
  }

  return {
    period,
    limit: parsedLimit,
  };
}

export function createReferralCouponApp({
  store,
  tokenVerifier,
  sessionSecret,
  sessionIssuer,
  sessionAudience,
  sessionTtlSeconds,
  referralLinkBase,
  signingFingerprint = '',
  clock = () => new Date(),
  logger = console,
}) {
  if (!store) {
    throw new Error('A store instance is required.');
  }
  if (!tokenVerifier || typeof tokenVerifier.verifyIdToken !== 'function') {
    throw new Error('A token verifier with verifyIdToken is required.');
  }
  if (!sessionSecret || String(sessionSecret).trim().length < 32) {
    throw new Error('A strong APP_SESSION_JWT_SECRET is required (>= 32 chars).');
  }

  const app = express();
  app.set('trust proxy', true);
  app.use(express.json({ limit: '128kb', strict: true }));

  app.get('/healthz', (_req, res) => {
    res.json({ ok: true, at: nowIso(clock) });
  });

  app.get('/account-deletion', (_req, res) => {
    res.type('html').send(`<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Delete your LockIn account</title>
<h1>Delete your LockIn referral account</h1>
<p>In LockIn, open the Trust Center, sign in, and choose Delete referral account.</p>
<p>If you cannot access the app, <a href="mailto:support@lockinapp.dev?subject=LockIn%20account%20deletion">email LockIn support to request deletion</a>
from the Google address you used to sign in. We may verify ownership before processing your request. Never send passwords or tokens.</p>
<p>Deletion removes your profile, referral records, and coupon wallet and invalidates your referral sessions.
Other users keep coupons they already earned. Local notes and quizzes stay on your device and Google Play purchases are handled separately.</p></html>`);
  });

  app.get(['/invite', '/invite/:code'], (_req, res) => {
    res.type('html').send(`<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>LockIn study invite</title>
<h1>You've been invited to LockIn</h1>
<p><a href="https://play.google.com/store/apps/details?id=com.lockin.study">Get LockIn on Google Play</a>.</p>
<p>After installing LockIn, open your original invite link again to accept it in the app.</p></html>`);
  });

  app.get('/.well-known/assetlinks.json', (_req, res) => {
    if (!signingFingerprint) return res.sendStatus(404);
    return res.json([{
      relation: ['delegate_permission/common.handle_all_urls'],
      target: {
        namespace: 'android_app',
        package_name: 'com.lockin.study',
        sha256_cert_fingerprints: [signingFingerprint],
      },
    }]);
  });

  app.post(['/auth/google-play', '/auth/google'], async (req, res) => {
    const browserLogin = req.path === '/auth/google';
    const idToken = parseGoogleIdToken(browserLogin
      ? { idToken: req.body?.id_token }
      : req.body);
    if (!idToken) {
      return jsonError(res, 400, 'invalid_request', 'A valid idToken is required.');
    }

    try {
      const verified = await tokenVerifier.verifyIdToken(idToken);
      const upserted = store.upsertUserByGoogleSub(verified.googleSub);
      const user = upserted.user;
      const correlationId = readCorrelationId(req);
      const referralNewUserEligible = Boolean(upserted.wasCreated);
      const sessionToken = jwt.sign(
        {
          sub: user.id,
          googleSub: user.googleSub,
          referralNewUserEligible,
        },
        sessionSecret,
        {
          algorithm: 'HS256',
          issuer: sessionIssuer,
          audience: sessionAudience,
          expiresIn: sessionTtlSeconds,
          jwtid: crypto.randomUUID(),
        },
      );

      const restoredBalance = store.getCouponBalance(user.id);
      const redemptionStatus = store.getReferralRedemptionStatus(user.id);

      logger.info?.('coupon_restore_on_login', {
        correlationId,
        userId: user.id,
        wasCreated: Boolean(upserted.wasCreated),
        restoredBalance,
        hasRedeemedReferral: redemptionStatus.hasRedeemedReferral,
        redemptionStatus: redemptionStatus.status,
        timestamp: nowIso(clock),
      });

      res.set('Cache-Control', 'no-store');
      if (browserLogin) {
        res.cookie('session', sessionToken, {
          httpOnly: true,
          secure: true,
          sameSite: 'lax',
          maxAge: sessionTtlSeconds * 1000,
        });
        if ((req.get('accept') || '').includes('application/json') || req.xhr) {
          return res.json({ session_token: sessionToken, redirect: referralLinkBase });
        }
        return res.redirect(303, referralLinkBase);
      }

      return res.status(200).json({
        sessionToken,
        user: {
          id: user.id,
          googleSub: user.googleSub,
          displayName: user.displayName ?? null,
          referralCode: user.referralCode,
        },
        wallet: {
          balance: restoredBalance,
        },
        referralRedemptionStatus: {
          hasRedeemed: redemptionStatus.hasRedeemedReferral,
          status: redemptionStatus.status,
        },
      });
    } catch {
      logger.warn?.('auth_google_play_failed', { reason: 'verification_failed' });
      return jsonError(res, 401, 'invalid_google_token', 'Google account verification failed.');
    }
  });

  app.use((req, res, next) => {
    const token = readBearerToken(req.get('authorization'));
    if (!token) {
      return jsonError(res, 401, 'missing_auth', 'Authorization bearer token is required.');
    }

    try {
      const payload = jwt.verify(token, sessionSecret, {
        algorithms: ['HS256'],
        issuer: sessionIssuer,
        audience: sessionAudience,
      });

      const userId = String(payload?.sub || '').trim();
      if (!userId) {
        return jsonError(res, 401, 'invalid_session', 'Session token is invalid.');
      }

      const user = store.getUserById(userId);
      if (!user) {
        return jsonError(res, 401, 'session_user_not_found', 'Session user no longer exists.');
      }

      req.auth = {
        user,
        referralNewUserEligible: payload?.referralNewUserEligible === true,
      };
      return next();
    } catch (_error) {
      return jsonError(res, 401, 'invalid_session', 'Session token is invalid or expired.');
    }
  });

  app.get('/me', (req, res) => {
    const profile = store.getUserProfile(req.auth.user.id);
    if (!profile) {
      return jsonError(res, 404, 'user_not_found', 'User not found.');
    }
    return res.status(200).json(profile);
  });

  app.delete('/me', async (req, res, next) => {
    const idToken = parseGoogleIdToken(req.body);
    if (!idToken) {
      return jsonError(res, 400, 'invalid_request', 'Confirm your Google account before deleting it.');
    }
    let verified;
    try {
      verified = await tokenVerifier.verifyIdToken(idToken);
    } catch {
      return jsonError(res, 401, 'invalid_google_token', 'Google account verification failed.');
    }
    if (verified.googleSub !== req.auth.user.googleSub) {
      return jsonError(res, 403, 'account_mismatch', 'Use the Google account you signed in with.');
    }
    try {
      store.deleteUser(req.auth.user.id);
      res.clearCookie('session', { httpOnly: true, secure: true, sameSite: 'lax' });
      return res.status(204).end();
    } catch (error) {
      return next(error);
    }
  });

  app.post('/me/display-name', (req, res) => {
    const parsed = parseDisplayNameRequest(req.body);
    if (!parsed) {
      return jsonError(
        res,
        400,
        'invalid_display_name',
        'Display name must be 3-24 chars and use English letters, numbers, spaces, or basic punctuation.',
      );
    }

    const updated = store.setDisplayName({
      userId: req.auth.user.id,
      displayName: parsed.displayName,
    });

    if (!updated) {
      return jsonError(res, 404, 'user_not_found', 'User not found.');
    }

    const savedDisplayName = String(updated.displayName || '').trim();
    const result = savedDisplayName === parsed.displayName
      ? 'saved'
      : 'already_set';

    logger.info?.('display_name_set', {
      userId: req.auth.user.id,
      displayName: savedDisplayName || parsed.displayName,
      result,
      timestamp: nowIso(clock),
    });

    return res.status(200).json({
      ok: true,
      displayName: savedDisplayName || parsed.displayName,
    });
  });

  app.get('/leaderboard/referrals', (req, res) => {
    const parsed = parseLeaderboardQuery(req.query);
    if (!parsed) {
      return jsonError(
        res,
        400,
        'invalid_request',
        'period must be weekly|all_time and limit must be between 1 and 50.',
      );
    }

    const leaderboard = store.getReferralLeaderboard({
      userId: req.auth.user.id,
      period: parsed.period,
      limit: parsed.limit,
    });

    return res.status(200).json(leaderboard);
  });

  app.get('/referrals/me', (req, res) => {
    const profile = store.getReferralProfile(req.auth.user.id, referralLinkBase);
    if (!profile) {
      return jsonError(res, 404, 'user_not_found', 'User not found.');
    }

    return res.status(200).json(profile);
  });

  app.post('/referrals/redeem', (req, res) => {
    const parsed = parseRedeemRequest(req.body);
    if (!parsed) {
      return jsonError(
        res,
        400,
        'invalid_request',
        'referralCode and requestId (UUID v4) are required.',
      );
    }

    const correlationId = readCorrelationId(req, parsed.requestId);

    logger.info?.('referral_redeem_attempted', {
      correlationId,
      requestId: parsed.requestId,
      inviteeUserId: req.auth.user.id,
      referralCode: parsed.referralCode,
      inviteeNewUserEligible: req.auth.referralNewUserEligible === true,
      timestamp: nowIso(clock),
    });

    try {
      const result = store.redeemReferralWithEligibility({
        userId: req.auth.user.id,
        referralCode: parsed.referralCode,
        requestId: parsed.requestId,
        inviteeNewUserEligible: req.auth.referralNewUserEligible === true,
      });

      if (result.status === 'accepted') {
        logger.info?.('referral_redeemed', {
          correlationId,
          requestId: parsed.requestId,
          referralId: result.referralId,
          inviterUserId: result.inviterUserId,
          inviteeUserId: result.inviteeUserId,
          status: result.status,
          timestamp: nowIso(clock),
        });
        logger.info?.('referral_reward_granted_referrer', {
          correlationId,
          requestId: parsed.requestId,
          referralId: result.referralId,
          inviterUserId: result.inviterUserId,
          inviteeUserId: result.inviteeUserId,
          grantedCoupons: result.grantedCouponAmount,
          timestamp: nowIso(clock),
        });
        logger.info?.('referral_reward_granted_invitee', {
          correlationId,
          requestId: parsed.requestId,
          referralId: result.referralId,
          inviterUserId: result.inviterUserId,
          inviteeUserId: result.inviteeUserId,
          grantedCoupons: result.grantedCouponAmount,
          timestamp: nowIso(clock),
        });
      } else {
        logger.info?.('referral_redeem_rejected', {
          correlationId,
          requestId: parsed.requestId,
          inviteeUserId: req.auth.user.id,
          referralCode: parsed.referralCode,
          status: result.status,
          reason: result.reason,
          timestamp: nowIso(clock),
        });
      }

      return res.status(200).json({
        status: result.status,
        reason: result.reason,
      });
    } catch (error) {
      if (error instanceof ReplayPayloadMismatchError) {
        logger.info?.('referral_redeem_rejected', {
          correlationId,
          requestId: parsed.requestId,
          inviteeUserId: req.auth.user.id,
          referralCode: parsed.referralCode,
          status: 'rejected',
          reason: 'idempotent_replay',
          timestamp: nowIso(clock),
        });
        return res.status(200).json({
          status: 'rejected',
          reason: 'idempotent_replay',
        });
      }
      return jsonError(res, 500, 'internal_error', 'Unable to redeem referral right now.');
    }
  });

  app.get('/coupons/balance', (req, res) => {
    const balance = store.getCouponBalance(req.auth.user.id);
    return res.status(200).json({ balance });
  });

  app.post('/coupons/consume', (req, res) => {
    const parsed = parseConsumeRequest(req.body);
    if (!parsed) {
      return jsonError(
        res,
        400,
        'invalid_request',
        'purpose, creationSessionId, and requestId (UUID v4) are required.',
      );
    }

    try {
      const result = store.consumeCoupon({
        userId: req.auth.user.id,
        purpose: parsed.purpose,
        creationSessionId: parsed.creationSessionId,
        requestId: parsed.requestId,
        metadata: parsed.metadata,
      });

      if (result.consumed === true) {
        logger.info?.(
          parsed.purpose === 'create_quiz_step1'
            ? 'coupon_applied_create_quiz_step1'
            : 'coupon_applied_generate_quiz_step4',
          {
            userId: req.auth.user.id,
            result: 'consumed',
            timestamp: nowIso(clock),
          },
        );
      }

      return res.status(200).json({
        consumed: result.consumed,
        remainingBalance: result.remainingBalance,
        transactionId: result.transactionId,
        status: result.status,
      });
    } catch (error) {
      if (error instanceof ReplayPayloadMismatchError) {
        return jsonError(
          res,
          409,
          'idempotency_conflict',
          'requestId was already used for a different payload.',
        );
      }
      return jsonError(res, 500, 'internal_error', 'Unable to consume coupon right now.');
    }
  });

  app.post('/coupons/refund', (req, res) => {
    const parsed = parseRefundRequest(req.body);
    if (!parsed) {
      return jsonError(
        res,
        400,
        'invalid_request',
        'purpose, creationSessionId, requestId (UUID v4), and reason=quiz_creation_abandoned are required.',
      );
    }

    logger.info?.('coupon_refund_requested', {
      userId: req.auth.user.id,
      creationSessionId: parsed.creationSessionId,
      requestId: parsed.requestId,
      reason: parsed.reason,
      timestamp: nowIso(clock),
    });

    try {
      const result = store.refundCreationCoupon({
        userId: req.auth.user.id,
        purpose: parsed.purpose,
        creationSessionId: parsed.creationSessionId,
        requestId: parsed.requestId,
        reason: parsed.reason,
      });

      if (result.status === 'refunded') {
        logger.info?.('coupon_refund_success', {
          userId: req.auth.user.id,
          creationSessionId: parsed.creationSessionId,
          requestId: parsed.requestId,
          reason: parsed.reason,
          transactionId: result.transactionId,
          balance: result.balance,
          timestamp: nowIso(clock),
        });
      } else if (result.status === 'already_completed') {
        logger.info?.('coupon_refund_skipped_completed', {
          userId: req.auth.user.id,
          creationSessionId: parsed.creationSessionId,
          requestId: parsed.requestId,
          reason: parsed.reason,
          timestamp: nowIso(clock),
        });
      } else {
        logger.info?.('coupon_refund_failed', {
          userId: req.auth.user.id,
          creationSessionId: parsed.creationSessionId,
          requestId: parsed.requestId,
          reason: parsed.reason,
          status: result.status,
          timestamp: nowIso(clock),
        });
      }

      return res.status(200).json({
        refunded: result.refunded,
        balance: result.balance,
        transactionId: result.transactionId,
        status: result.status,
      });
    } catch (error) {
      logger.info?.('coupon_refund_failed', {
        userId: req.auth.user.id,
        creationSessionId: parsed.creationSessionId,
        requestId: parsed.requestId,
        reason: parsed.reason,
        status: 'internal_error',
        timestamp: nowIso(clock),
      });
      if (error instanceof ReplayPayloadMismatchError) {
        return jsonError(
          res,
          409,
          'idempotency_conflict',
          'requestId was already used for a different payload.',
        );
      }
      return jsonError(res, 500, 'internal_error', 'Unable to refund coupon right now.');
    }
  });

  app.post('/coupons/complete', (req, res) => {
    const parsed = parseCompleteRequest(req.body);
    if (!parsed) {
      return jsonError(
        res,
        400,
        'invalid_request',
        'purpose, creationSessionId, and requestId (UUID v4) are required.',
      );
    }

    try {
      const result = store.completeCreationCoupon({
        userId: req.auth.user.id,
        purpose: parsed.purpose,
        creationSessionId: parsed.creationSessionId,
        requestId: parsed.requestId,
        reason: parsed.reason,
      });

      return res.status(200).json({
        completed: result.completed,
        status: result.status,
      });
    } catch (error) {
      if (error instanceof ReplayPayloadMismatchError) {
        return jsonError(
          res,
          409,
          'idempotency_conflict',
          'requestId was already used for a different payload.',
        );
      }
      return jsonError(res, 500, 'internal_error', 'Unable to complete coupon session right now.');
    }
  });

  app.get('/coupons/transactions', (req, res) => {
    const items = store.getCouponTransactions(req.auth.user.id).map((entry) => ({
      id: entry.id,
      type: entry.type,
      amount: entry.amount,
      purpose: entry.purpose,
      createdAt: entry.createdAt,
    }));

    return res.status(200).json({ items });
  });

  app.use((error, _req, res, _next) => {
    logger.error?.('unhandled_referral_service_error', {
      message: String(error?.message || 'unknown_error'),
    });
    return jsonError(res, 500, 'internal_error', 'Unexpected server error.');
  });

  return app;
}

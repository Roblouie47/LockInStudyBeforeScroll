import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { spawn } from 'node:child_process';
import { once } from 'node:events';

import request from 'supertest';

import { createReferralCouponApp } from '../src/app.js';
import { createReferralCouponStore } from '../src/db.js';

function createMockTokenVerifier() {
  const tokenToSub = new Map();
  return {
    set(token, googleSub) {
      tokenToSub.set(token, googleSub);
    },
    async verifyIdToken(idToken) {
      const googleSub = tokenToSub.get(String(idToken || '').trim());
      if (!googleSub) {
        throw new Error('invalid_token');
      }
      return { googleSub };
    },
  };
}

function createCapturingLogger() {
  const entries = [];
  return {
    entries,
    info(event, fields = {}) {
      entries.push({ level: 'info', event, fields });
    },
    warn(event, fields = {}) {
      entries.push({ level: 'warn', event, fields });
    },
    error(event, fields = {}) {
      entries.push({ level: 'error', event, fields });
    },
  };
}

async function setupHarness() {
  const tempDir = await fs.mkdtemp(path.join(os.tmpdir(), 'lockin-referral-test-'));
  const dbPath = path.join(tempDir, 'referral.sqlite');
  const migrationFilePath = path.resolve(
    process.cwd(),
    'backend',
    'referral_coupon_service',
    'migrations',
    '001_referral_coupon.sql',
  );

  const store = createReferralCouponStore({
    dbPath,
    migrationFilePath,
  });
  const tokenVerifier = createMockTokenVerifier();
  const logger = createCapturingLogger();

  const app = createReferralCouponApp({
    store,
    tokenVerifier,
    sessionSecret: 'x'.repeat(64),
    sessionIssuer: 'lockin-tests',
    sessionAudience: 'lockin-test-client',
    sessionTtlSeconds: 3600,
    referralLinkBase: 'https://lockin.app/invite',
    logger,
  });

  async function authWithToken(token, googleSub, requestId = crypto.randomUUID()) {
    tokenVerifier.set(token, googleSub);
    const response = await request(app)
      .post('/auth/google-play')
      .set('x-request-id', requestId)
      .send({ idToken: token })
      .expect(200);
    return response.body;
  }

  async function close() {
    store.close();
    await fs.rm(tempDir, { recursive: true, force: true });
  }

  return {
    app,
    authWithToken,
    loggerEntries: logger.entries,
    close,
  };
}

function authHeader(sessionToken) {
  return { Authorization: `Bearer ${sessionToken}` };
}

async function redeem({ app, sessionToken, referralCode, requestId, correlationId }) {
  return request(app)
    .post('/referrals/redeem')
    .set(authHeader(sessionToken))
    .set('x-request-id', correlationId ?? requestId)
    .send({ referralCode, requestId })
    .expect(200);
}

async function consume({
  app,
  sessionToken,
  purpose,
  requestId,
  creationSessionId = requestId,
}) {
  return request(app)
    .post('/coupons/consume')
    .set(authHeader(sessionToken))
    .send({ purpose, creationSessionId, requestId })
    .expect(200);
}

async function refund({
  app,
  sessionToken,
  purpose,
  requestId,
  creationSessionId,
  reason = 'quiz_creation_abandoned',
}) {
  return request(app)
    .post('/coupons/refund')
    .set(authHeader(sessionToken))
    .send({ purpose, creationSessionId, requestId, reason })
    .expect(200);
}

async function completeCreationSession({
  app,
  sessionToken,
  purpose,
  requestId,
  creationSessionId,
  reason = 'quiz_creation_completed',
}) {
  return request(app)
    .post('/coupons/complete')
    .set(authHeader(sessionToken))
    .send({ purpose, creationSessionId, requestId, reason })
    .expect(200);
}

async function getBalance(app, sessionToken) {
  const response = await request(app)
    .get('/coupons/balance')
    .set(authHeader(sessionToken))
    .expect(200);
  return response.body.balance;
}

async function getTransactions(app, sessionToken) {
  const response = await request(app)
    .get('/coupons/transactions')
    .set(authHeader(sessionToken))
    .expect(200);
  return response.body.items;
}

async function getMe(app, sessionToken) {
  const response = await request(app)
    .get('/me')
    .set(authHeader(sessionToken))
    .expect(200);
  return response.body;
}

async function setDisplayName(app, sessionToken, displayName, expectedStatus = 200) {
  return request(app)
    .post('/me/display-name')
    .set(authHeader(sessionToken))
    .send({ displayName })
    .expect(expectedStatus);
}

async function getReferralLeaderboard({ app, sessionToken, period = 'weekly', limit = 50 }) {
  const response = await request(app)
    .get('/leaderboard/referrals')
    .set(authHeader(sessionToken))
    .query({ period, limit })
    .expect(200);
  return response.body;
}

function countPurpose(items, purpose) {
  return items.filter((entry) => entry.purpose === purpose).length;
}

function eventsByName(entries, eventName) {
  return entries.filter((entry) => entry.event === eventName);
}

test('token verification adapter logic supports valid and invalid tokens', async () => {
  const harness = await setupHarness();
  try {
    const ok = await harness.authWithToken('token-valid-user-a', 'google-sub-a');
    assert.ok(ok.sessionToken);
    assert.equal(ok.user.googleSub, 'google-sub-a');
    assert.match(ok.user.referralCode, /^[A-Z0-9]{8}$/);

    await request(harness.app)
      .post('/auth/google-play')
      .send({ idToken: 'unknown-token' })
      .expect(401);
  } finally {
    await harness.close();
  }
});

test('profile exposes nullable display name and allows one-time setup with validation', async () => {
  const harness = await setupHarness();
  try {
    const user = await harness.authWithToken('token-profile-a', 'google-sub-profile-a');

    const before = await getMe(harness.app, user.sessionToken);
    assert.equal(before.googleSub, 'google-sub-profile-a');
    assert.equal(before.displayName, null);
    assert.match(before.referralCode, /^[A-Z0-9]{8}$/);
    assert.equal(before.couponBalance, 0);

    await setDisplayName(harness.app, user.sessionToken, '  ', 400);
    await setDisplayName(harness.app, user.sessionToken, 'ab', 400);
    await setDisplayName(harness.app, user.sessionToken, 'Name<>', 400);

    const saved = await setDisplayName(
      harness.app,
      user.sessionToken,
      '  Alex-01!  ',
      200,
    );
    assert.equal(saved.body.ok, true);
    assert.equal(saved.body.displayName, 'Alex-01!');

    const unchanged = await setDisplayName(
      harness.app,
      user.sessionToken,
      'Renamed Later',
      200,
    );
    assert.equal(unchanged.body.displayName, 'Alex-01!');

    const after = await getMe(harness.app, user.sessionToken);
    assert.equal(after.displayName, 'Alex-01!');
  } finally {
    await harness.close();
  }
});

test('leaderboard ranks by score then earlier score reach time then deterministic fallback', async () => {
  const harness = await setupHarness();
  try {
    const inviterA = await harness.authWithToken('token-lb-a', 'google-sub-lb-a');
    const inviterB = await harness.authWithToken('token-lb-b', 'google-sub-lb-b');
    const inviterC = await harness.authWithToken('token-lb-c', 'google-sub-lb-c');

    await setDisplayName(harness.app, inviterA.sessionToken, 'Alpha');
    await setDisplayName(harness.app, inviterB.sessionToken, 'Bravo');
    await setDisplayName(harness.app, inviterC.sessionToken, 'Charlie');

    const inviteeA1 = await harness.authWithToken('token-lb-a1', 'google-sub-lb-a1');
    const inviteeA2 = await harness.authWithToken('token-lb-a2', 'google-sub-lb-a2');
    const inviteeB1 = await harness.authWithToken('token-lb-b1', 'google-sub-lb-b1');
    const inviteeB2 = await harness.authWithToken('token-lb-b2', 'google-sub-lb-b2');
    const inviteeC1 = await harness.authWithToken('token-lb-c1', 'google-sub-lb-c1');

    await redeem({
      app: harness.app,
      sessionToken: inviteeA1.sessionToken,
      referralCode: inviterA.user.referralCode,
      requestId: 'c3dd9f6a-a9ec-4e1d-9da2-30e2a8468abf',
    });
    await redeem({
      app: harness.app,
      sessionToken: inviteeA2.sessionToken,
      referralCode: inviterA.user.referralCode,
      requestId: 'f30666b4-7d30-4d0f-a993-917fc37bb671',
    });

    await new Promise((resolve) => setTimeout(resolve, 5));

    await redeem({
      app: harness.app,
      sessionToken: inviteeB1.sessionToken,
      referralCode: inviterB.user.referralCode,
      requestId: 'cb8e3daa-8855-4838-a8d2-f0f615a4bc0d',
    });
    await redeem({
      app: harness.app,
      sessionToken: inviteeB2.sessionToken,
      referralCode: inviterB.user.referralCode,
      requestId: '6f724c8e-f8c0-4095-ab4e-8ebfc4f9f6d8',
    });

    await redeem({
      app: harness.app,
      sessionToken: inviteeC1.sessionToken,
      referralCode: inviterC.user.referralCode,
      requestId: '677f66fd-8448-4028-bf74-9453bf35f47d',
    });

    const leaderboard = await getReferralLeaderboard({
      app: harness.app,
      sessionToken: inviterC.sessionToken,
      period: 'all_time',
      limit: 10,
    });

    assert.equal(leaderboard.period, 'all_time');
    assert.equal(leaderboard.top[0].displayName, 'Alpha');
    assert.equal(leaderboard.top[0].score, 2);
    assert.equal(leaderboard.top[1].displayName, 'Bravo');
    assert.equal(leaderboard.top[1].score, 2);
    assert.equal(leaderboard.top[2].displayName, 'Charlie');
    assert.equal(leaderboard.top[2].score, 1);

    assert.equal(leaderboard.me.displayName, 'Charlie');
    assert.equal(leaderboard.me.score, 1);
    assert.equal(leaderboard.me.rank, 3);
    assert.ok(Number.isInteger(leaderboard.me.percentile));
  } finally {
    await harness.close();
  }
});

test('leaderboard score is exactly-once even with replayed and duplicate redemption attempts', async () => {
  const harness = await setupHarness();
  try {
    const inviter = await harness.authWithToken('token-lb-idem-inviter', 'google-sub-lb-idem-inviter');
    const invitee = await harness.authWithToken('token-lb-idem-invitee', 'google-sub-lb-idem-invitee');

    await setDisplayName(harness.app, inviter.sessionToken, 'IdemTester');

    const requestId = 'f0fa4e8d-7d1d-4bd8-9a57-0dbf8386cd11';
    const first = await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId,
    });
    assert.equal(first.body.status, 'accepted');

    const replay = await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId,
    });
    assert.equal(replay.body.status, 'accepted');

    const duplicate = await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: '8b3cf982-7bd8-4278-bd67-f22b4e2fa8dd',
    });
    assert.equal(duplicate.body.status, 'already_redeemed');

    const leaderboard = await getReferralLeaderboard({
      app: harness.app,
      sessionToken: inviter.sessionToken,
      period: 'all_time',
      limit: 10,
    });
    assert.equal(leaderboard.me.displayName, 'IdemTester');
    assert.equal(leaderboard.me.score, 1);
  } finally {
    await harness.close();
  }
});

test('invitee gets +2 only on first successful eligible redemption', async () => {
  const harness = await setupHarness();
  try {
    const inviter = await harness.authWithToken('token-inviter-a', 'google-sub-inviter-a');
    const invitee = await harness.authWithToken('token-invitee-a', 'google-sub-invitee-a');

    const first = await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: '7f5d0353-67f5-4f8a-932a-ed56e00e9afd',
    });
    assert.equal(first.body.status, 'accepted');
    assert.equal(first.body.reason, null);

    const second = await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: '0ddce329-5220-4e81-aa6d-f6f31aa1f55c',
    });
    assert.equal(second.body.status, 'already_redeemed');
    assert.equal(second.body.reason, 'already_redeemed');

    assert.equal(await getBalance(harness.app, invitee.sessionToken), 2);
  } finally {
    await harness.close();
  }
});

test('referrer gets +2 only once per eligible invitee', async () => {
  const harness = await setupHarness();
  try {
    const inviter = await harness.authWithToken('token-inviter-b', 'google-sub-inviter-b');
    const invitee = await harness.authWithToken('token-invitee-b', 'google-sub-invitee-b');

    await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: '298d9b5c-ce89-4c7a-a88e-ba65eb965f6d',
    });

    await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: '18ce95c5-a8eb-4f94-9d4a-a1f6f827b6e4',
    });

    const inviterTx = await getTransactions(harness.app, inviter.sessionToken);
    assert.equal(countPurpose(inviterTx, 'referral_reward_referrer'), 1);
    assert.equal(await getBalance(harness.app, inviter.sessionToken), 2);
  } finally {
    await harness.close();
  }
});

test('existing googleSub cannot be referred as new', async () => {
  const harness = await setupHarness();
  try {
    await harness.authWithToken('token-existing-user-first', 'google-sub-existing-user');
    const existingUserReauth = await harness.authWithToken(
      'token-existing-user-second',
      'google-sub-existing-user',
    );
    const inviter = await harness.authWithToken('token-inviter-c', 'google-sub-inviter-c');

    const result = await redeem({
      app: harness.app,
      sessionToken: existingUserReauth.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: '7ec77ec2-ee34-42fe-b4ae-360d0a8c7e6e',
    });

    assert.equal(result.body.status, 'rejected');
    assert.equal(result.body.reason, 'ineligible_not_new_user');
    assert.equal(await getBalance(harness.app, existingUserReauth.sessionToken), 0);
  } finally {
    await harness.close();
  }
});

test('reinstall with same googleSub restores balance and history', async () => {
  const harness = await setupHarness();
  try {
    const inviter = await harness.authWithToken('token-inviter-d', 'google-sub-inviter-d');
    const invitee = await harness.authWithToken('token-invitee-d', 'google-sub-invitee-d');

    await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: 'f6e27516-1af6-4f2f-966d-95e846fbd22a',
    });

    const reinstalledSession = await harness.authWithToken(
      'token-invitee-d-reinstall',
      'google-sub-invitee-d',
    );

    assert.equal(reinstalledSession.wallet.balance, 2);
    assert.equal(reinstalledSession.referralRedemptionStatus.hasRedeemed, true);
    assert.equal(reinstalledSession.referralRedemptionStatus.status, 'completed');

    const inviterNew = await harness.authWithToken('token-inviter-d-new', 'google-sub-inviter-d-new');
    const blocked = await redeem({
      app: harness.app,
      sessionToken: reinstalledSession.sessionToken,
      referralCode: inviterNew.user.referralCode,
      requestId: '81a3b1ad-c0aa-4ec3-aa76-b24907066cfc',
    });
    assert.equal(blocked.body.status, 'already_redeemed');
    assert.equal(blocked.body.reason, 'already_redeemed');
  } finally {
    await harness.close();
  }
});

test('new referrer cannot gain reward from previously referred invitee', async () => {
  const harness = await setupHarness();
  try {
    const inviterA = await harness.authWithToken('token-inviter-ea', 'google-sub-inviter-ea');
    const invitee = await harness.authWithToken('token-invitee-e', 'google-sub-invitee-e');

    await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviterA.user.referralCode,
      requestId: 'd0f7a237-39e6-4ce4-9e17-ea1c9c0264d2',
    });

    const inviterB = await harness.authWithToken('token-inviter-eb', 'google-sub-inviter-eb');
    const inviteeReauth = await harness.authWithToken('token-invitee-e-again', 'google-sub-invitee-e');

    const blocked = await redeem({
      app: harness.app,
      sessionToken: inviteeReauth.sessionToken,
      referralCode: inviterB.user.referralCode,
      requestId: '762cb651-31a3-4e11-a620-f860c261ef03',
    });

    assert.equal(blocked.body.status, 'already_redeemed');
    assert.equal(blocked.body.reason, 'already_redeemed');
    assert.equal(await getBalance(harness.app, inviterB.sessionToken), 0);
  } finally {
    await harness.close();
  }
});

test('install without redeem gives no coupons', async () => {
  const harness = await setupHarness();
  try {
    const user = await harness.authWithToken('token-install-only-user', 'google-sub-install-only-user');
    assert.equal(user.wallet.balance, 0);

    const tx = await getTransactions(harness.app, user.sessionToken);
    assert.equal(tx.length, 0);
  } finally {
    await harness.close();
  }
});

test('idempotency key replay returns same result without side effects', async () => {
  const harness = await setupHarness();
  try {
    const inviter = await harness.authWithToken('token-inviter-f', 'google-sub-inviter-f');
    const invitee = await harness.authWithToken('token-invitee-f', 'google-sub-invitee-f');

    const requestId = '6dceb4f3-c6f8-45b8-b5ca-b6fc7e86299c';

    const first = await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId,
    });

    const replay = await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId,
    });

    assert.deepEqual(replay.body, first.body);
    assert.equal(await getBalance(harness.app, inviter.sessionToken), 2);
    assert.equal(await getBalance(harness.app, invitee.sessionToken), 2);

    const inviterTx = await getTransactions(harness.app, inviter.sessionToken);
    const inviteeTx = await getTransactions(harness.app, invitee.sessionToken);
    assert.equal(countPurpose(inviterTx, 'referral_reward_referrer'), 1);
    assert.equal(countPurpose(inviteeTx, 'referral_reward_invitee'), 1);
  } finally {
    await harness.close();
  }
});

test('requestId replay with different payload returns deterministic idempotent_replay reason', async () => {
  const harness = await setupHarness();
  try {
    const inviterA = await harness.authWithToken('token-inviter-ga', 'google-sub-inviter-ga');
    const inviterB = await harness.authWithToken('token-inviter-gb', 'google-sub-inviter-gb');
    const invitee = await harness.authWithToken('token-invitee-g', 'google-sub-invitee-g');

    const requestId = '7954ab2b-fbea-45e0-9884-bb5bc53f38f6';
    const first = await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviterA.user.referralCode,
      requestId,
    });
    assert.equal(first.body.status, 'accepted');

    const mismatchedReplay = await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviterB.user.referralCode,
      requestId,
    });
    assert.equal(mismatchedReplay.body.status, 'rejected');
    assert.equal(mismatchedReplay.body.reason, 'idempotent_replay');
  } finally {
    await harness.close();
  }
});

test('concurrency: two redeem attempts at the same time only reward once', async () => {
  const harness = await setupHarness();
  try {
    const inviter = await harness.authWithToken('token-inviter-h', 'google-sub-inviter-h');
    const invitee = await harness.authWithToken('token-invitee-h', 'google-sub-invitee-h');

    const [a, b] = await Promise.all([
      redeem({
        app: harness.app,
        sessionToken: invitee.sessionToken,
        referralCode: inviter.user.referralCode,
        requestId: '188dd9df-13de-4884-9cb6-b98f867ddd05',
      }),
      redeem({
        app: harness.app,
        sessionToken: invitee.sessionToken,
        referralCode: inviter.user.referralCode,
        requestId: '0cb6ef8e-38a9-40f2-b706-c43e1262398a',
      }),
    ]);

    const statuses = [a.body.status, b.body.status].sort();
    assert.deepEqual(statuses, ['accepted', 'already_redeemed']);

    assert.equal(await getBalance(harness.app, inviter.sessionToken), 2);
    assert.equal(await getBalance(harness.app, invitee.sessionToken), 2);

    const inviterTx = await getTransactions(harness.app, inviter.sessionToken);
    const inviteeTx = await getTransactions(harness.app, invitee.sessionToken);
    assert.equal(countPurpose(inviterTx, 'referral_reward_referrer'), 1);
    assert.equal(countPurpose(inviteeTx, 'referral_reward_invitee'), 1);
  } finally {
    await harness.close();
  }
});

test('coupon consume is idempotent per requestId and supports step1 + step4 purposes', async () => {
  const harness = await setupHarness();
  try {
    const inviter = await harness.authWithToken('token-inviter-consume-a', 'google-sub-inviter-consume-a');
    const invitee = await harness.authWithToken('token-invitee-consume-a', 'google-sub-invitee-consume-a');

    await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: 'f47d29af-4f40-4eb3-b3d6-6d35c6f71e7d',
    });

    const step1RequestId = '89b5a6bb-8d36-48d9-b419-b9a662ac47dd';
    const step1 = await consume({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      purpose: 'create_quiz_step1',
      requestId: step1RequestId,
    });
    assert.equal(step1.body.consumed, true);
    assert.equal(step1.body.remainingBalance, 1);

    const step1Replay = await consume({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      purpose: 'create_quiz_step1',
      requestId: step1RequestId,
    });
    assert.deepEqual(step1Replay.body, step1.body);

    const step4 = await consume({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      purpose: 'generate_quiz_step4',
      requestId: 'b93be8e8-620c-4f28-aea2-bf845e49d048',
    });
    assert.equal(step4.body.consumed, true);
    assert.equal(step4.body.remainingBalance, 0);

    const noBalance = await consume({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      purpose: 'create_quiz_step1',
      requestId: 'ae60b968-2876-4477-b20f-88662542944d',
    });
    assert.equal(noBalance.body.consumed, false);
    assert.equal(noBalance.body.remainingBalance, 0);

    const tx = await getTransactions(harness.app, invitee.sessionToken);
    assert.equal(countPurpose(tx, 'create_quiz_step1'), 1);
    assert.equal(countPurpose(tx, 'generate_quiz_step4'), 1);
    assert.equal(await getBalance(harness.app, invitee.sessionToken), 0);
  } finally {
    await harness.close();
  }
});

test('concurrency: parallel consume attempts cannot drive balance below zero', async () => {
  const harness = await setupHarness();
  try {
    const inviter = await harness.authWithToken('token-inviter-consume-b', 'google-sub-inviter-consume-b');
    const invitee = await harness.authWithToken('token-invitee-consume-b', 'google-sub-invitee-consume-b');

    await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: '7f3b50ab-5a17-436f-80b0-9fc00d20e753',
    });

    const preConsume = await consume({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      purpose: 'create_quiz_step1',
      requestId: '70f51663-b0aa-4fc6-b74c-429e24ce7f01',
    });
    assert.equal(preConsume.body.consumed, true);
    assert.equal(preConsume.body.remainingBalance, 1);

    const [a, b] = await Promise.all([
      consume({
        app: harness.app,
        sessionToken: invitee.sessionToken,
        purpose: 'generate_quiz_step4',
        requestId: 'a791f95f-dcc9-42bd-8ea0-e8017b2f4998',
      }),
      consume({
        app: harness.app,
        sessionToken: invitee.sessionToken,
        purpose: 'create_quiz_step1',
        requestId: '9683f9f0-f0a6-4502-8635-f8c71f7e7c53',
      }),
    ]);

    const outcomes = [a.body.consumed, b.body.consumed].sort();
    assert.deepEqual(outcomes, [false, true]);
    assert.equal(await getBalance(harness.app, invitee.sessionToken), 0);

    const tx = await getTransactions(harness.app, invitee.sessionToken);
    const consumeRows = tx.filter((entry) => entry.type === 'consume');
    assert.equal(consumeRows.length, 2);
    assert.ok(tx.reduce((acc, row) => acc + row.amount, 0) >= 0);
  } finally {
    await harness.close();
  }
});

test('refund eligibility: consumed creation session refunds once and restores balance', async () => {
  const harness = await setupHarness();
  try {
    const inviter = await harness.authWithToken('token-inviter-refund-a', 'google-sub-inviter-refund-a');
    const invitee = await harness.authWithToken('token-invitee-refund-a', 'google-sub-invitee-refund-a');

    await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: '4f07f444-b988-4f54-b750-d703f7c3000b',
    });

    const creationSessionId = 'ec647465-0f5b-4581-8318-3f4fcf91303a';
    const consumeResult = await consume({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      purpose: 'create_quiz_step1',
      creationSessionId,
      requestId: '6d53b798-f70f-4ef5-916e-6dc9f4a05f61',
    });
    assert.equal(consumeResult.body.consumed, true);
    assert.equal(consumeResult.body.remainingBalance, 1);

    const refunded = await refund({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      purpose: 'create_quiz_step1',
      creationSessionId,
      requestId: 'ec2cecb3-b5f6-4f65-b74e-7ea4af2654f8',
    });
    assert.equal(refunded.body.refunded, true);
    assert.equal(refunded.body.status, 'refunded');
    assert.equal(refunded.body.balance, 2);

    const replay = await refund({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      purpose: 'create_quiz_step1',
      creationSessionId,
      requestId: 'bb7fe65b-0e6b-4498-9af4-601f2f1ad99d',
    });
    assert.equal(replay.body.refunded, false);
    assert.equal(replay.body.status, 'already_refunded');
    assert.equal(replay.body.balance, 2);

    const tx = await getTransactions(harness.app, invitee.sessionToken);
    assert.equal(
      tx.filter((entry) => entry.purpose === 'create_quiz_step1' && entry.type === 'consume').length,
      1,
    );
    assert.equal(
      tx.filter((entry) => entry.purpose === 'create_quiz_step1' && entry.type === 'refund').length,
      1,
    );
  } finally {
    await harness.close();
  }
});

test('terminal transitions: completed creation session cannot be refunded', async () => {
  const harness = await setupHarness();
  try {
    const inviter = await harness.authWithToken('token-inviter-refund-b', 'google-sub-inviter-refund-b');
    const invitee = await harness.authWithToken('token-invitee-refund-b', 'google-sub-invitee-refund-b');

    await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: '6d8332dd-d7d0-4623-a2b9-8e8f32ae0d09',
    });

    const creationSessionId = '84709feb-c7f4-4a6a-8a54-9120f7f8ea6f';
    await consume({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      purpose: 'generate_quiz_step4',
      creationSessionId,
      requestId: '6a4ed465-f9ef-43f9-a565-42fccee1bf45',
    });

    const completed = await completeCreationSession({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      purpose: 'generate_quiz_step4',
      creationSessionId,
      requestId: 'f8de67ec-5c8e-4bcf-a74d-6f8ac0db90b8',
    });
    assert.equal(completed.body.completed, true);
    assert.equal(completed.body.status, 'completed');

    const refundAfterComplete = await refund({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      purpose: 'generate_quiz_step4',
      creationSessionId,
      requestId: 'ffd4115a-d478-4ab0-acf2-98f3159eeb3b',
    });
    assert.equal(refundAfterComplete.body.refunded, false);
    assert.equal(refundAfterComplete.body.status, 'already_completed');
    assert.equal(refundAfterComplete.body.balance, 1);
    assert.equal(await getBalance(harness.app, invitee.sessionToken), 1);
  } finally {
    await harness.close();
  }
});

test('exact-once refund: duplicate concurrent refund attempts issue one refund', async () => {
  const harness = await setupHarness();
  try {
    const inviter = await harness.authWithToken('token-inviter-refund-c', 'google-sub-inviter-refund-c');
    const invitee = await harness.authWithToken('token-invitee-refund-c', 'google-sub-invitee-refund-c');

    await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: 'b26ca8ee-c3ae-4f27-bf80-dd1906fcdc8b',
    });

    const creationSessionId = '546f5b7a-3d79-40fc-aa13-4cce8f5a7098';
    await consume({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      purpose: 'create_quiz_step1',
      creationSessionId,
      requestId: '92b8f1ce-9f4f-4ca2-a837-534212ea6f54',
    });

    const [a, b] = await Promise.all([
      refund({
        app: harness.app,
        sessionToken: invitee.sessionToken,
        purpose: 'create_quiz_step1',
        creationSessionId,
        requestId: 'f5f71b7b-2fea-4abf-b1f8-2cb28f8876ed',
      }),
      refund({
        app: harness.app,
        sessionToken: invitee.sessionToken,
        purpose: 'create_quiz_step1',
        creationSessionId,
        requestId: '095ab67f-689f-4276-a4c5-9c2b1797a535',
      }),
    ]);

    const statuses = [a.body.status, b.body.status].sort();
    assert.deepEqual(statuses, ['already_refunded', 'refunded']);
    assert.equal(await getBalance(harness.app, invitee.sessionToken), 2);

    const tx = await getTransactions(harness.app, invitee.sessionToken);
    assert.equal(
      tx.filter((entry) => entry.purpose === 'create_quiz_step1' && entry.type === 'refund').length,
      1,
    );
  } finally {
    await harness.close();
  }
});

test('refund returns not_eligible when no matching consumed creation session exists', async () => {
  const harness = await setupHarness();
  try {
    const user = await harness.authWithToken('token-refund-not-eligible', 'google-sub-refund-not-eligible');

    const result = await refund({
      app: harness.app,
      sessionToken: user.sessionToken,
      purpose: 'create_quiz_step1',
      creationSessionId: '7fb2f4ce-7197-43ab-b6d6-38f99dca6c0a',
      requestId: 'ef244cb4-32b5-49a3-8f56-7a1d7f62e0ce',
    });

    assert.equal(result.body.refunded, false);
    assert.equal(result.body.status, 'not_eligible');
    assert.equal(result.body.balance, 0);
  } finally {
    await harness.close();
  }
});

test('reason code mapping covers self_referral invalid_code inviter_not_found and already_redeemed', async () => {
  const harness = await setupHarness();
  try {
    const inviter = await harness.authWithToken('token-inviter-i', 'google-sub-inviter-i');

    const selfResult = await redeem({
      app: harness.app,
      sessionToken: inviter.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: '2ed89636-2e43-4d59-894f-14129fc15c3a',
    });
    assert.equal(selfResult.body.status, 'rejected');
    assert.equal(selfResult.body.reason, 'self_referral');

    const invitee = await harness.authWithToken('token-invitee-i', 'google-sub-invitee-i');

    const invalidCode = await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: '***',
      requestId: '48e0cf4a-cb6a-42ca-9987-95f7895df1de',
    });
    assert.equal(invalidCode.body.status, 'rejected');
    assert.equal(invalidCode.body.reason, 'invalid_code');

    const missingInviter = await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: 'AAAAAA00',
      requestId: '7c0f1d51-eaa5-4071-a62d-bfda64611c13',
    });
    assert.equal(missingInviter.body.status, 'rejected');
    assert.equal(missingInviter.body.reason, 'inviter_not_found');

    const firstRedeem = await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: '2daf14ad-8693-484a-8f73-b1a3f66f70a0',
    });
    assert.equal(firstRedeem.body.status, 'accepted');

    const alreadyRedeemed = await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: 'fbe0e470-39ca-4a0f-b99d-a6f1d4a9295d',
    });
    assert.equal(alreadyRedeemed.body.status, 'already_redeemed');
    assert.equal(alreadyRedeemed.body.reason, 'already_redeemed');
  } finally {
    await harness.close();
  }
});

test('observability emits required structured events with requestId correlation', async () => {
  const harness = await setupHarness();
  try {
    const authCorrelationId = 'auth-correlation-001';
    const inviter = await harness.authWithToken(
      'token-inviter-j',
      'google-sub-inviter-j',
      authCorrelationId,
    );
    const invitee = await harness.authWithToken('token-invitee-j', 'google-sub-invitee-j');

    const redeemRequestId = 'a6a8eec6-c714-4f65-a6d1-4ad9f0d79495';
    await redeem({
      app: harness.app,
      sessionToken: invitee.sessionToken,
      referralCode: inviter.user.referralCode,
      requestId: redeemRequestId,
      correlationId: redeemRequestId,
    });

    const restoreEvents = eventsByName(harness.loggerEntries, 'coupon_restore_on_login');
    assert.ok(restoreEvents.length >= 2);
    assert.ok(
      restoreEvents.some((entry) =>
        entry.fields &&
        typeof entry.fields.correlationId === 'string' &&
        Object.prototype.hasOwnProperty.call(entry.fields, 'restoredBalance') &&
        Object.prototype.hasOwnProperty.call(entry.fields, 'hasRedeemedReferral')),
    );

    const attemptedEvents = eventsByName(harness.loggerEntries, 'referral_redeem_attempted');
    assert.equal(attemptedEvents.length, 1);
    assert.equal(attemptedEvents[0].fields.requestId, redeemRequestId);
    assert.equal(attemptedEvents[0].fields.correlationId, redeemRequestId);

    const grantedReferrer = eventsByName(
      harness.loggerEntries,
      'referral_reward_granted_referrer',
    );
    const grantedInvitee = eventsByName(
      harness.loggerEntries,
      'referral_reward_granted_invitee',
    );
    assert.equal(grantedReferrer.length, 1);
    assert.equal(grantedInvitee.length, 1);
    assert.equal(grantedReferrer[0].fields.requestId, redeemRequestId);
    assert.equal(grantedInvitee[0].fields.requestId, redeemRequestId);

    const redeemedEvents = eventsByName(harness.loggerEntries, 'referral_redeemed');
    assert.equal(redeemedEvents.length, 1);
    assert.equal(redeemedEvents[0].fields.requestId, redeemRequestId);
    assert.equal(redeemedEvents[0].fields.correlationId, redeemRequestId);
    assert.equal(redeemedEvents[0].fields.status, 'accepted');

    const rejectedEvents = eventsByName(harness.loggerEntries, 'referral_redeem_rejected');
    assert.equal(rejectedEvents.length, 0);
  } finally {
    await harness.close();
  }
});

test('browser sign-in uses the same referral account and session as Android', async (t) => {
  const harness = await setupHarness();
  t.after(harness.close);
  const idToken = 'local-browser-fixture';
  const android = await harness.authWithToken(idToken, 'shared-google-sub');
  const browser = await request(harness.app)
    .post('/auth/google')
    .set('accept', 'application/json')
    .send({ id_token: idToken })
    .expect(200);
  assert.match(browser.headers['set-cookie'][0], /HttpOnly; Secure; SameSite=Lax/);
  const profile = await request(harness.app)
    .get('/me')
    .set(authHeader(browser.body.session_token))
    .expect(200);
  assert.equal(profile.body.id, android.user.id);
  assert.equal(JSON.stringify(harness.loggerEntries).includes(idToken), false);
});

test('account deletion requires the same identity and invalidates its sessions', async (t) => {
  const harness = await setupHarness();
  t.after(harness.close);
  const inviter = await harness.authWithToken('inviter-token', 'deleted-user');
  const invitee = await harness.authWithToken('invitee-token', 'surviving-user');
  await redeem({
    app: harness.app,
    sessionToken: invitee.sessionToken,
    referralCode: inviter.user.referralCode,
    requestId: crypto.randomUUID(),
  });

  await request(harness.app).delete('/me').send({ idToken: 'inviter-token' }).expect(401);
  await request(harness.app)
    .delete('/me')
    .set(authHeader(inviter.sessionToken))
    .send({ idToken: 'invitee-token' })
    .expect(403);
  await request(harness.app)
    .delete('/me')
    .set(authHeader(inviter.sessionToken))
    .send({ idToken: 'inviter-token' })
    .expect(204);
  await request(harness.app).get('/me').set(authHeader(inviter.sessionToken)).expect(401);

  const survivingWallet = await request(harness.app)
    .get('/coupons/balance')
    .set(authHeader(invitee.sessionToken))
    .expect(200);
  assert.equal(survivingWallet.body.balance, 2);

  const otherInviter = await harness.authWithToken('other-inviter-token', 'other-inviter');
  const duplicate = await redeem({
    app: harness.app,
    sessionToken: invitee.sessionToken,
    referralCode: otherInviter.user.referralCode,
    requestId: crypto.randomUUID(),
  });
  assert.equal(duplicate.body.reason, 'already_redeemed');
});

test('running server exposes public auth validation and deletion instructions', {
  timeout: 10_000,
}, async (t) => {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'lockin-entrypoint-'));
  const fingerprint = Array(32).fill('AB').join(':');
  const server = spawn(process.execPath, [new URL('../src/server.js', import.meta.url).pathname], {
    env: {
      ...process.env,
      APP_SESSION_JWT_SECRET: crypto.randomBytes(32).toString('hex'),
      GOOGLE_OAUTH_AUDIENCES: 'local-test-client',
      REFERRAL_DB_PATH: path.join(directory, 'test.sqlite'),
      REFERRAL_SERVICE_PORT: '0',
      REFERRAL_DEEP_LINK_HOST: 'lockin.app',
      REFERRAL_LINK_BASE_URL: 'https://lockin.app/invite',
      PLAY_APP_SIGNING_CERT_SHA256: fingerprint,
    },
    stdio: ['ignore', 'pipe', 'ignore'],
  });
  const stopped = once(server, 'exit');
  t.after(async () => {
    server.kill();
    await stopped;
    await fs.rm(directory, { recursive: true, force: true });
  });

  let output = '';
  const port = await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.once('exit', (code) => reject(new Error(`Referral server exited with ${code}`)));
    server.stdout.on('data', (chunk) => {
      output += chunk;
      const match = output.match(/listening on port (\d+)/);
      if (match) resolve(Number(match[1]));
    });
  });
  const live = request(`http://127.0.0.1:${port}`);
  await live.get('/healthz').expect(200);
  await live.post('/auth/google').send({}).expect(400);
  await live.post('/auth/google-play').send({}).expect(400);
  await live.get('/account-deletion').expect(200).expect(/Delete your LockIn referral account/);
  await live.get('/invite/TESTCODE').expect(200).expect(/Get LockIn on Google Play/);
  const assetLinks = await live.get('/.well-known/assetlinks.json').expect(200);
  assert.deepEqual(assetLinks.body[0].target.sha256_cert_fingerprints, [fingerprint]);
});

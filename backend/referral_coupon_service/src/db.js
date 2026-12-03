import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

import Database from 'better-sqlite3';

const REFERRAL_CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const REFERRAL_CODE_LENGTH = 8;
const REDEEM_CODE_PATTERN = /^[A-Z0-9]{6,24}$/;

function nowIso(clock) {
  return clock().toISOString();
}

function stableStringify(value) {
  if (value == null || typeof value !== 'object') {
    return JSON.stringify(value);
  }

  if (Array.isArray(value)) {
    return `[${value.map((entry) => stableStringify(entry)).join(',')}]`;
  }

  const keys = Object.keys(value).sort();
  return `{${keys
    .map((key) => `${JSON.stringify(key)}:${stableStringify(value[key])}`)
    .join(',')}}`;
}

function sha256Hex(value) {
  return crypto.createHash('sha256').update(value).digest('hex');
}

function isUniqueConstraintError(error) {
  return Boolean(
    error &&
      typeof error === 'object' &&
      typeof error.code === 'string' &&
      error.code.startsWith('SQLITE_CONSTRAINT'),
  );
}

function isActiveUser(row) {
  return Number(row?.active) === 1;
}

function normalizeDisplayName(value) {
  const normalized = String(value || '').trim();
  return normalized || null;
}

function fallbackLeaderboardDisplayName(displayName, userId) {
  const normalized = normalizeDisplayName(displayName);
  if (normalized) {
    return normalized;
  }
  const compactUserId = String(userId || '')
    .replace(/[^a-z0-9]/gi, '')
    .slice(0, 6)
    .toUpperCase();
  return compactUserId ? `Learner ${compactUserId}` : 'Learner';
}

function ensureColumn(db, tableName, columnName, definitionSql) {
  const existingColumns = db
    .prepare(`PRAGMA table_info(${tableName})`)
    .all()
    .map((row) => String(row.name || '').toLowerCase());

  if (existingColumns.includes(columnName.toLowerCase())) {
    return;
  }

  db.exec(`ALTER TABLE ${tableName} ADD COLUMN ${columnName} ${definitionSql}`);
}

function startOfUtcWeekIso(value) {
  const utc = new Date(
    Date.UTC(
      value.getUTCFullYear(),
      value.getUTCMonth(),
      value.getUTCDate(),
      0,
      0,
      0,
      0,
    ),
  );
  const daysFromMonday = (utc.getUTCDay() + 6) % 7;
  utc.setUTCDate(utc.getUTCDate() - daysFromMonday);
  return utc.toISOString();
}

function resolveLeaderboardPeriod(value, clock) {
  const normalized = String(value || '').trim().toLowerCase();
  if (normalized === 'all_time') {
    return {
      period: 'all_time',
      periodStart: null,
    };
  }

  return {
    period: 'weekly',
    periodStart: startOfUtcWeekIso(clock()),
  };
}

function computePercentile(rank, totalUsers) {
  const safeRank = Number(rank);
  const safeTotal = Number(totalUsers);
  if (!Number.isFinite(safeRank) || !Number.isFinite(safeTotal) || safeTotal <= 0) {
    return 0;
  }
  if (safeTotal === 1) {
    return 100;
  }
  const raw = 100 - Math.round(((safeRank - 1) / (safeTotal - 1)) * 100);
  return Math.max(0, Math.min(100, raw));
}

function buildReferralCode() {
  const random = crypto.randomBytes(REFERRAL_CODE_LENGTH);
  let code = '';
  for (let i = 0; i < REFERRAL_CODE_LENGTH; i += 1) {
    code += REFERRAL_CODE_ALPHABET[random[i] % REFERRAL_CODE_ALPHABET.length];
  }
  return code;
}

function appendReferralCodeToLink(baseLink, referralCode) {
  const safeCode = encodeURIComponent(referralCode);
  if (!baseLink.includes('?')) {
    return `${baseLink}?ref=${safeCode}`;
  }
  if (baseLink.endsWith('?') || baseLink.endsWith('&')) {
    return `${baseLink}ref=${safeCode}`;
  }
  return `${baseLink}&ref=${safeCode}`;
}

export class ReplayPayloadMismatchError extends Error {
  constructor(message = 'Request ID was reused with different payload.') {
    super(message);
    this.name = 'ReplayPayloadMismatchError';
  }
}

export function createReferralCouponStore({
  dbPath,
  migrationFilePath,
  clock = () => new Date(),
}) {
  const resolvedDbPath = path.resolve(dbPath);
  const resolvedMigrationPath = path.resolve(migrationFilePath);
  fs.mkdirSync(path.dirname(resolvedDbPath), { recursive: true });

  const db = new Database(resolvedDbPath);
  db.pragma('journal_mode = WAL');
  db.pragma('foreign_keys = ON');
  db.pragma('secure_delete = ON');
  db.exec(fs.readFileSync(resolvedMigrationPath, 'utf8'));
  ensureColumn(db, 'users', 'display_name', 'TEXT');

  const leaderboardCteSql = `
    WITH scores AS (
      SELECT
        u.id AS user_id,
        u.display_name AS display_name,
        COUNT(r.id) AS score,
        MAX(r.completed_at) AS reached_score_at
      FROM users u
      LEFT JOIN referrals r
        ON r.inviter_user_id = u.id
       AND r.status = 'completed'
       AND (? IS NULL OR r.completed_at >= ?)
      WHERE u.active = 1
      GROUP BY u.id
    ),
    ranked AS (
      SELECT
        user_id,
        display_name,
        score,
        reached_score_at,
        ROW_NUMBER() OVER (
          ORDER BY
            score DESC,
            CASE WHEN reached_score_at IS NULL THEN 1 ELSE 0 END ASC,
            reached_score_at ASC,
            user_id ASC
        ) AS rank,
        COUNT(*) OVER () AS total_users
      FROM scores
    )
  `;

  const stmt = {
    userByGoogleSub: db.prepare(
          `SELECT id,
            google_sub AS googleSub,
            display_name AS displayName,
            referral_code AS referralCode,
            active
       FROM users
       WHERE google_sub = ?`,
    ),
    userById: db.prepare(
          `SELECT id,
            google_sub AS googleSub,
            display_name AS displayName,
            referral_code AS referralCode,
            active
       FROM users
       WHERE id = ?`,
    ),
    deleteUser: db.prepare('DELETE FROM users WHERE id = ?'),
    deleteLinkedReplays: db.prepare(
      'DELETE FROM request_replays WHERE instr(response_json, ?) > 0',
    ),
    anonymizeCounterpartyReward: db.prepare(
      `UPDATE coupon_transactions
       SET metadata_json = json_remove(metadata_json, '$.inviteeUserId', '$.inviterUserId')
       WHERE purpose IN ('referral_reward_invitee', 'referral_reward_referrer')
         AND json_valid(metadata_json)
         AND (json_extract(metadata_json, '$.inviteeUserId') = ?
           OR json_extract(metadata_json, '$.inviterUserId') = ?)`,
    ),
    hasInviteeReward: db.prepare(
      `SELECT 1 FROM coupon_transactions
       WHERE user_id = ? AND purpose = 'referral_reward_invitee' LIMIT 1`,
    ),
    userByReferralCode: db.prepare(
          `SELECT id,
            google_sub AS googleSub,
            display_name AS displayName,
            referral_code AS referralCode,
            active
       FROM users
       WHERE referral_code = ?`,
    ),
    insertUser: db.prepare(
      `INSERT INTO users (
          id,
          google_sub,
          display_name,
          referral_code,
          active,
          created_at,
          updated_at
        ) VALUES (?, ?, NULL, ?, 1, ?, ?)`,
    ),
    updateUserDisplayName: db.prepare(
      `UPDATE users
       SET display_name = ?,
           updated_at = ?
       WHERE id = ?`,
    ),
    ensureWallet: db.prepare(
      `INSERT INTO coupon_wallets (user_id, balance, updated_at)
       VALUES (?, 0, ?)
       ON CONFLICT(user_id) DO NOTHING`,
    ),
    getWalletBalance: db.prepare(
      `SELECT balance
       FROM coupon_wallets
       WHERE user_id = ?`,
    ),
    updateWalletIncrement: db.prepare(
      `UPDATE coupon_wallets
       SET balance = balance + ?, updated_at = ?
       WHERE user_id = ?`,
    ),
    updateWalletConsumeOne: db.prepare(
      `UPDATE coupon_wallets
       SET balance = balance - 1, updated_at = ?
       WHERE user_id = ?
         AND balance > 0`,
    ),
    referralStats: db.prepare(
      `SELECT
          COUNT(*) AS invites,
          SUM(CASE WHEN status = 'completed' THEN 1 ELSE 0 END) AS successfulReferrals
       FROM referrals
       WHERE inviter_user_id = ?`,
    ),
    referralByInvitee: db.prepare(
      `SELECT id, inviter_user_id AS inviterUserId, invitee_user_id AS inviteeUserId, status, code
       FROM referrals
       WHERE invitee_user_id = ?`,
    ),
    insertReferral: db.prepare(
      `INSERT INTO referrals (
          id,
          inviter_user_id,
          invitee_user_id,
          code,
          status,
          reason,
          created_at,
          completed_at,
          reward_granted_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    ),
    markReferralRewardGranted: db.prepare(
      `UPDATE referrals
       SET reward_granted_at = ?
       WHERE id = ?`,
    ),
    insertCouponTransaction: db.prepare(
      `INSERT INTO coupon_transactions (
          id,
          user_id,
          type,
          amount,
          purpose,
          idempotency_key,
          referral_id,
          metadata_json,
          created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    ),
    couponTransactionsByUser: db.prepare(
      `SELECT
          id,
          type,
          amount,
          purpose,
          created_at AS createdAt
       FROM coupon_transactions
       WHERE user_id = ?
       ORDER BY created_at DESC
       LIMIT ?`,
    ),
    creationSessionByKey: db.prepare(
      `SELECT
          creation_session_id AS creationSessionId,
          user_id AS userId,
          purpose,
          consume_txn_id AS consumeTxnId,
          status,
          completed_at AS completedAt,
          refunded_at AS refundedAt
       FROM coupon_creation_sessions
       WHERE creation_session_id = ?
         AND user_id = ?
         AND purpose = ?`,
    ),
    insertCreationSession: db.prepare(
      `INSERT INTO coupon_creation_sessions (
          creation_session_id,
          user_id,
          purpose,
          consume_txn_id,
          status,
          completed_at,
          refunded_at,
          created_at,
          updated_at
        ) VALUES (?, ?, ?, ?, 'consumed', NULL, NULL, ?, ?)`,
    ),
    markCreationSessionCompleted: db.prepare(
      `UPDATE coupon_creation_sessions
       SET status = 'completed',
           completed_at = ?,
           updated_at = ?
       WHERE creation_session_id = ?
         AND user_id = ?
         AND purpose = ?
         AND status = 'consumed'`,
    ),
    markCreationSessionRefunded: db.prepare(
      `UPDATE coupon_creation_sessions
       SET status = 'refunded',
           refunded_at = ?,
           updated_at = ?
       WHERE creation_session_id = ?
         AND user_id = ?
         AND purpose = ?
         AND status = 'consumed'`,
    ),
    replayByKey: db.prepare(
      `SELECT request_hash AS requestHash, response_json AS responseJson
       FROM request_replays
       WHERE user_id = ?
         AND endpoint = ?
         AND request_id = ?`,
    ),
    insertReplay: db.prepare(
      `INSERT INTO request_replays (
          user_id,
          endpoint,
          request_id,
          request_hash,
          response_json,
          created_at,
          updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?)`,
    ),
    updateReplay: db.prepare(
      `UPDATE request_replays
       SET response_json = ?, request_hash = ?, updated_at = ?
       WHERE user_id = ?
         AND endpoint = ?
         AND request_id = ?`,
    ),
    leaderboardTopRows: db.prepare(
      `${leaderboardCteSql}
       SELECT
         user_id AS userId,
         display_name AS displayName,
         score,
         rank,
         total_users AS totalUsers
       FROM ranked
       ORDER BY rank ASC
       LIMIT ?`,
    ),
    leaderboardMeRow: db.prepare(
      `${leaderboardCteSql}
       SELECT
         user_id AS userId,
         display_name AS displayName,
         score,
         rank,
         total_users AS totalUsers
       FROM ranked
       WHERE user_id = ?
       LIMIT 1`,
    ),
  };

  function ensureWallet(userId) {
    stmt.ensureWallet.run(userId, nowIso(clock));
  }

  function getBalance(userId) {
    ensureWallet(userId);
    const row = stmt.getWalletBalance.get(userId);
    return Number.isFinite(row?.balance) ? row.balance : 0;
  }

  const upsertUserByGoogleSubTx = db.transaction((googleSub) => {
    const existing = stmt.userByGoogleSub.get(googleSub);
    if (existing) {
      ensureWallet(existing.id);
      return {
        user: existing,
        wasCreated: false,
      };
    }

    const timestamp = nowIso(clock);
    for (let attempt = 0; attempt < 32; attempt += 1) {
      const id = crypto.randomUUID();
      const referralCode = buildReferralCode();
      try {
        stmt.insertUser.run(id, googleSub, referralCode, timestamp, timestamp);
        ensureWallet(id);
        return {
          user: {
            id,
            googleSub,
            displayName: null,
            referralCode,
            active: 1,
          },
          wasCreated: true,
        };
      } catch (error) {
        if (!isUniqueConstraintError(error)) {
          throw error;
        }
      }
    }

    throw new Error('Failed to allocate a unique referral code.');
  });

  const deleteUserTx = db.transaction((userId) => {
    stmt.deleteLinkedReplays.run(userId);
    stmt.anonymizeCounterpartyReward.run(userId, userId);
    stmt.deleteUser.run(userId);
  });

  const runIdempotentTx = db.transaction(
    ({ userId, endpoint, requestId, requestPayload, operation }) => {
      const payloadHash = sha256Hex(stableStringify(requestPayload));
      const replayRow = stmt.replayByKey.get(userId, endpoint, requestId);
      if (replayRow) {
        if (replayRow.requestHash !== payloadHash) {
          throw new ReplayPayloadMismatchError();
        }
        return JSON.parse(replayRow.responseJson);
      }

      const response = operation();
      const responseJson = JSON.stringify(response);
      const now = nowIso(clock);
      stmt.insertReplay.run(
        userId,
        endpoint,
        requestId,
        payloadHash,
        responseJson,
        now,
        now,
      );
      return response;
    },
  );

  const redeemReferralTx = db.transaction(({
    userId,
    referralCode,
    requestId,
    inviteeNewUserEligible,
  }) =>
    runIdempotentTx({
      userId,
      endpoint: 'referrals/redeem',
      requestId,
      requestPayload: {
        referralCode,
        inviteeNewUserEligible: Boolean(inviteeNewUserEligible),
      },
      operation: () => {
        const invitee = stmt.userById.get(userId);
        if (!invitee || !isActiveUser(invitee)) {
          return {
            status: 'rejected',
            reason: 'policy_blocked',
          };
        }

        if (!REDEEM_CODE_PATTERN.test(referralCode)) {
          return {
            status: 'rejected',
            reason: 'invalid_code',
          };
        }

        const inviter = stmt.userByReferralCode.get(referralCode);
        if (!inviter) {
          return {
            status: 'rejected',
            reason: 'inviter_not_found',
          };
        }

        if (!isActiveUser(inviter)) {
          return {
            status: 'rejected',
            reason: 'policy_blocked',
          };
        }

        if (inviter.id === invitee.id) {
          return {
            status: 'rejected',
            reason: 'self_referral',
          };
        }

        const existing = stmt.referralByInvitee.get(invitee.id);
        if (existing || stmt.hasInviteeReward.get(invitee.id)) {
          return {
            status: 'already_redeemed',
            reason: 'already_redeemed',
          };
        }

        if (!inviteeNewUserEligible) {
          return {
            status: 'rejected',
            reason: 'ineligible_not_new_user',
          };
        }

        const now = nowIso(clock);
        const referralId = crypto.randomUUID();
        try {
          stmt.insertReferral.run(
            referralId,
            inviter.id,
            invitee.id,
            referralCode,
            'completed',
            null,
            now,
            now,
            null,
          );
        } catch (error) {
          if (!isUniqueConstraintError(error)) {
            throw error;
          }
          return {
            status: 'already_redeemed',
            reason: 'already_redeemed',
          };
        }

        ensureWallet(inviter.id);
        ensureWallet(invitee.id);

        const rewardEntries = [
          {
            userId: inviter.id,
            purpose: 'referral_reward_referrer',
            metadata: {
              role: 'referrer',
              inviteeUserId: invitee.id,
            },
          },
          {
            userId: invitee.id,
            purpose: 'referral_reward_invitee',
            metadata: {
              role: 'invitee',
              inviterUserId: inviter.id,
            },
          },
        ];

        for (const rewardEntry of rewardEntries) {
          const rewardTransactionId = crypto.randomUUID();
          const rewardIdempotencyKey = `referral_reward:${referralId}:${rewardEntry.userId}:${rewardEntry.purpose}`;
          stmt.insertCouponTransaction.run(
            rewardTransactionId,
            rewardEntry.userId,
            'grant',
            2,
            rewardEntry.purpose,
            rewardIdempotencyKey,
            referralId,
            JSON.stringify(rewardEntry.metadata),
            now,
          );
          stmt.updateWalletIncrement.run(2, now, rewardEntry.userId);
        }

        stmt.markReferralRewardGranted.run(now, referralId);

        return {
          status: 'accepted',
          reason: null,
          referralId,
          inviterUserId: inviter.id,
          inviteeUserId: invitee.id,
          grantedCouponAmount: 2,
        };
      },
    }),
  );

  const consumeCouponTx = db.transaction(
    ({ userId, purpose, requestId, creationSessionId, metadata }) =>
      runIdempotentTx({
        userId,
        endpoint: 'coupons/consume',
        requestId,
        requestPayload: {
          purpose,
          creationSessionId,
          metadata,
        },
        operation: () => {
          const existingSession = stmt.creationSessionByKey.get(
            creationSessionId,
            userId,
            purpose,
          );
          if (existingSession) {
            const alreadyRefunded = existingSession.status === 'refunded';
            return {
              consumed: !alreadyRefunded,
              remainingBalance: getBalance(userId),
              transactionId: alreadyRefunded ? null : existingSession.consumeTxnId,
              status: alreadyRefunded
                ? 'already_refunded'
                : existingSession.status === 'completed'
                ? 'already_completed'
                : 'already_consumed',
            };
          }

          ensureWallet(userId);
          const now = nowIso(clock);
          const consumeResult = stmt.updateWalletConsumeOne.run(now, userId);
          if (consumeResult.changes === 0) {
            return {
              consumed: false,
              remainingBalance: getBalance(userId),
              transactionId: null,
              status: 'insufficient_balance',
            };
          }

          const transactionId = crypto.randomUUID();
          const idempotencyKey = `coupon_consume:${userId}:${requestId}`;
          stmt.insertCouponTransaction.run(
            transactionId,
            userId,
            'consume',
            -1,
            purpose,
            idempotencyKey,
            null,
            JSON.stringify({
              ...(metadata ?? {}),
              creationSessionId,
            }),
            now,
          );

          stmt.insertCreationSession.run(
            creationSessionId,
            userId,
            purpose,
            transactionId,
            now,
            now,
          );

          return {
            consumed: true,
            remainingBalance: getBalance(userId),
            transactionId,
            status: 'consumed',
          };
        },
      }),
  );

  const refundCreationCouponTx = db.transaction(
    ({ userId, purpose, creationSessionId, requestId, reason }) =>
      runIdempotentTx({
        userId,
        endpoint: 'coupons/refund',
        requestId,
        requestPayload: {
          purpose,
          creationSessionId,
          reason,
        },
        operation: () => {
          const existingSession = stmt.creationSessionByKey.get(
            creationSessionId,
            userId,
            purpose,
          );

          if (!existingSession) {
            return {
              refunded: false,
              status: 'not_eligible',
              balance: getBalance(userId),
              transactionId: null,
            };
          }

          if (existingSession.status === 'completed') {
            return {
              refunded: false,
              status: 'already_completed',
              balance: getBalance(userId),
              transactionId: null,
            };
          }

          if (existingSession.status === 'refunded') {
            return {
              refunded: false,
              status: 'already_refunded',
              balance: getBalance(userId),
              transactionId: null,
            };
          }

          ensureWallet(userId);
          const now = nowIso(clock);
          const transactionId = crypto.randomUUID();
          const idempotencyKey = `coupon_refund:${userId}:${requestId}`;
          stmt.insertCouponTransaction.run(
            transactionId,
            userId,
            'refund',
            1,
            purpose,
            idempotencyKey,
            null,
            JSON.stringify({
              reason,
              creationSessionId,
              consumeTxnId: existingSession.consumeTxnId,
            }),
            now,
          );
          stmt.updateWalletIncrement.run(1, now, userId);

          const sessionUpdate = stmt.markCreationSessionRefunded.run(
            now,
            now,
            creationSessionId,
            userId,
            purpose,
          );

          if (sessionUpdate.changes === 0) {
            const refreshedSession = stmt.creationSessionByKey.get(
              creationSessionId,
              userId,
              purpose,
            );
            if (refreshedSession?.status === 'completed') {
              return {
                refunded: false,
                status: 'already_completed',
                balance: getBalance(userId),
                transactionId: null,
              };
            }
            if (refreshedSession?.status === 'refunded') {
              return {
                refunded: false,
                status: 'already_refunded',
                balance: getBalance(userId),
                transactionId: null,
              };
            }
          }

          return {
            refunded: true,
            status: 'refunded',
            balance: getBalance(userId),
            transactionId,
          };
        },
      }),
  );

  const completeCreationCouponTx = db.transaction(
    ({ userId, purpose, creationSessionId, requestId, reason }) =>
      runIdempotentTx({
        userId,
        endpoint: 'coupons/complete',
        requestId,
        requestPayload: {
          purpose,
          creationSessionId,
          reason,
        },
        operation: () => {
          const existingSession = stmt.creationSessionByKey.get(
            creationSessionId,
            userId,
            purpose,
          );

          if (!existingSession) {
            return {
              completed: false,
              status: 'not_eligible',
            };
          }

          if (existingSession.status === 'completed') {
            return {
              completed: false,
              status: 'already_completed',
            };
          }

          if (existingSession.status === 'refunded') {
            return {
              completed: false,
              status: 'already_refunded',
            };
          }

          const now = nowIso(clock);
          const updateResult = stmt.markCreationSessionCompleted.run(
            now,
            now,
            creationSessionId,
            userId,
            purpose,
          );

          if (updateResult.changes === 0) {
            const refreshedSession = stmt.creationSessionByKey.get(
              creationSessionId,
              userId,
              purpose,
            );
            if (refreshedSession?.status === 'completed') {
              return {
                completed: false,
                status: 'already_completed',
              };
            }
            if (refreshedSession?.status === 'refunded') {
              return {
                completed: false,
                status: 'already_refunded',
              };
            }
            return {
              completed: false,
              status: 'not_eligible',
            };
          }

          return {
            completed: true,
            status: 'completed',
          };
        },
      }),
  );

  const setDisplayNameTx = db.transaction(({ userId, displayName }) => {
    const existing = stmt.userById.get(userId);
    if (!existing || !isActiveUser(existing)) {
      return null;
    }
    if (normalizeDisplayName(existing.displayName)) {
      return existing;
    }
    const now = nowIso(clock);
    stmt.updateUserDisplayName.run(displayName, now, userId);
    return stmt.userById.get(userId) ?? null;
  });

  return {
    close() {
      db.close();
    },

    upsertUserByGoogleSub(googleSub) {
      return upsertUserByGoogleSubTx(googleSub);
    },

    getUserById(userId) {
      return stmt.userById.get(userId) ?? null;
    },

    getUserProfile(userId) {
      const user = stmt.userById.get(userId);
      if (!user || !isActiveUser(user)) {
        return null;
      }
      return {
        id: user.id,
        googleSub: user.googleSub,
        displayName: normalizeDisplayName(user.displayName),
        referralCode: user.referralCode,
        couponBalance: getBalance(user.id),
      };
    },

    setDisplayName({ userId, displayName }) {
      const normalized = normalizeDisplayName(displayName);
      if (!normalized) {
        return null;
      }
      return setDisplayNameTx({ userId, displayName: normalized });
    },

    deleteUser(userId) {
      deleteUserTx(userId);
    },

    getReferralRedemptionStatus(userId) {
      const existing = stmt.referralByInvitee.get(userId);
      if (!existing) {
        const hasRedeemedReferral = Boolean(stmt.hasInviteeReward.get(userId));
        return {
          hasRedeemedReferral,
          status: hasRedeemedReferral ? 'completed' : null,
          referralId: null,
        };
      }
      return {
        hasRedeemedReferral: true,
        status: existing.status,
        referralId: existing.id,
      };
    },

    getReferralProfile(userId, referralLinkBase) {
      const user = stmt.userById.get(userId);
      if (!user) {
        return null;
      }
      const stats = stmt.referralStats.get(userId) ?? {
        invites: 0,
        successfulReferrals: 0,
      };
      return {
        referralCode: user.referralCode,
        referralLink: appendReferralCodeToLink(
          referralLinkBase,
          user.referralCode,
        ),
        stats: {
          invites: Number.isFinite(stats.invites) ? stats.invites : 0,
          successfulReferrals: Number.isFinite(stats.successfulReferrals)
            ? stats.successfulReferrals
            : 0,
        },
      };
    },

    redeemReferral({ userId, referralCode, requestId }) {
      return redeemReferralTx({
        userId,
        referralCode,
        requestId,
        inviteeNewUserEligible: false,
      });
    },

    redeemReferralWithEligibility({
      userId,
      referralCode,
      requestId,
      inviteeNewUserEligible,
    }) {
      return redeemReferralTx({
        userId,
        referralCode,
        requestId,
        inviteeNewUserEligible,
      });
    },

    getCouponBalance(userId) {
      return getBalance(userId);
    },

    consumeCoupon({ userId, purpose, requestId, creationSessionId, metadata }) {
      return consumeCouponTx({
        userId,
        purpose,
        requestId,
        creationSessionId,
        metadata,
      });
    },

    refundCreationCoupon({
      userId,
      purpose,
      creationSessionId,
      requestId,
      reason,
    }) {
      return refundCreationCouponTx({
        userId,
        purpose,
        creationSessionId,
        requestId,
        reason,
      });
    },

    completeCreationCoupon({
      userId,
      purpose,
      creationSessionId,
      requestId,
      reason,
    }) {
      return completeCreationCouponTx({
        userId,
        purpose,
        creationSessionId,
        requestId,
        reason,
      });
    },

    getCouponTransactions(userId, limit = 100) {
      const safeLimit = Math.min(Math.max(limit, 1), 500);
      return stmt.couponTransactionsByUser.all(userId, safeLimit);
    },

    getReferralLeaderboard({ userId, period = 'weekly', limit = 50 }) {
      const safeLimit = Math.min(Math.max(Number(limit) || 50, 1), 50);
      const resolvedPeriod = resolveLeaderboardPeriod(period, clock);
      const topRows = stmt.leaderboardTopRows.all(
        resolvedPeriod.periodStart,
        resolvedPeriod.periodStart,
        safeLimit,
      );
      const meRow = stmt.leaderboardMeRow.get(
        resolvedPeriod.periodStart,
        resolvedPeriod.periodStart,
        userId,
      );

      const top = topRows.map((row) => ({
        rank: Number(row.rank) || 0,
        userId: row.userId,
        displayName: fallbackLeaderboardDisplayName(row.displayName, row.userId),
        avatarUrl: null,
        score: Number(row.score) || 0,
        isCurrentUser: row.userId === userId,
      }));

      const me = meRow
        ? {
            rank: Number(meRow.rank) || 1,
            userId: meRow.userId,
            displayName: fallbackLeaderboardDisplayName(meRow.displayName, meRow.userId),
            avatarUrl: null,
            score: Number(meRow.score) || 0,
            percentile: computePercentile(meRow.rank, meRow.totalUsers),
          }
        : {
            rank: 1,
            userId,
            displayName: 'You',
            avatarUrl: null,
            score: 0,
            percentile: 100,
          };

      return {
        period: resolvedPeriod.period,
        updatedAt: nowIso(clock),
        top,
        me,
      };
    },
  };
}

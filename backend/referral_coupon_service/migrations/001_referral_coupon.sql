PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  google_sub TEXT NOT NULL UNIQUE,
  display_name TEXT,
  referral_code TEXT NOT NULL UNIQUE,
  active INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_users_display_name
  ON users(display_name);

CREATE TABLE IF NOT EXISTS referrals (
  id TEXT PRIMARY KEY,
  inviter_user_id TEXT NOT NULL,
  invitee_user_id TEXT NOT NULL UNIQUE,
  code TEXT NOT NULL,
  status TEXT NOT NULL,
  reason TEXT,
  created_at TEXT NOT NULL,
  completed_at TEXT,
  reward_granted_at TEXT,
  FOREIGN KEY (inviter_user_id) REFERENCES users(id) ON DELETE CASCADE,
  FOREIGN KEY (invitee_user_id) REFERENCES users(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_referrals_inviter_user_id
  ON referrals(inviter_user_id);

CREATE INDEX IF NOT EXISTS idx_referrals_code
  ON referrals(code);

CREATE INDEX IF NOT EXISTS idx_referrals_leaderboard
  ON referrals(status, completed_at, inviter_user_id);

CREATE TABLE IF NOT EXISTS coupon_wallets (
  user_id TEXT PRIMARY KEY,
  balance INTEGER NOT NULL DEFAULT 0,
  updated_at TEXT NOT NULL,
  FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
  CHECK (balance >= 0)
);

CREATE TABLE IF NOT EXISTS coupon_transactions (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  type TEXT NOT NULL,
  amount INTEGER NOT NULL,
  purpose TEXT NOT NULL,
  idempotency_key TEXT NOT NULL UNIQUE,
  referral_id TEXT,
  metadata_json TEXT,
  created_at TEXT NOT NULL,
  FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
  FOREIGN KEY (referral_id) REFERENCES referrals(id) ON DELETE SET NULL
);

CREATE INDEX IF NOT EXISTS idx_coupon_transactions_user_created
  ON coupon_transactions(user_id, created_at DESC);

CREATE UNIQUE INDEX IF NOT EXISTS ux_coupon_transactions_referral_reward_once
  ON coupon_transactions(referral_id, user_id, purpose, type);

CREATE TABLE IF NOT EXISTS coupon_creation_sessions (
  creation_session_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  purpose TEXT NOT NULL,
  consume_txn_id TEXT NOT NULL UNIQUE,
  status TEXT NOT NULL,
  completed_at TEXT,
  refunded_at TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  PRIMARY KEY (creation_session_id, user_id, purpose),
  FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
  FOREIGN KEY (consume_txn_id) REFERENCES coupon_transactions(id) ON DELETE CASCADE,
  CHECK (status IN ('consumed', 'completed', 'refunded'))
);

CREATE INDEX IF NOT EXISTS idx_coupon_creation_sessions_user_status
  ON coupon_creation_sessions(user_id, status);

CREATE TABLE IF NOT EXISTS request_replays (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id TEXT NOT NULL,
  endpoint TEXT NOT NULL,
  request_id TEXT NOT NULL,
  request_hash TEXT NOT NULL,
  response_json TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE(user_id, endpoint, request_id),
  FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_request_replays_user_endpoint
  ON request_replays(user_id, endpoint);

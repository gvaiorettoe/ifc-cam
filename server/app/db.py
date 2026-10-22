"""IFC Cam 服务端存储层：SQLite（stdlib sqlite3），schema 随 openapi.yaml 契约。

表：
- accounts：账号（email/apple_sub 唯一索引互绑查重；plan/plan_expires_at 权益落账；
  deletion_scheduled_at 注销宽限终点）
- email_codes：邮箱验证码（10 分钟有效）
- refresh_tokens：刷新令牌（仅存 sha256；轮换即吊销旧令牌）
- devices：设备来源登记（deviceOrigin + lastSeenAt）
- objects：同步对象（account_id+uuid 主键；data 为字节；deleted=1 为墓碑；
  roll_meta 存卷快照 JSON 文本）
- redemption_codes：兑换码（active/redeemed/revoked）

线程纪律：单连接 check_same_thread=False + 写锁（本地单机的合理上限）。
"""
from __future__ import annotations

import sqlite3
import threading
import time
import uuid as uuidlib

SCHEMA = """
CREATE TABLE IF NOT EXISTS accounts (
    id TEXT PRIMARY KEY,
    email TEXT UNIQUE,
    apple_sub TEXT UNIQUE,
    plan TEXT NOT NULL DEFAULT 'free',
    plan_expires_at TEXT,
    deletion_scheduled_at TEXT,
    created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS email_codes (
    email TEXT PRIMARY KEY,
    code TEXT NOT NULL,
    expires_at REAL NOT NULL,
    last_sent_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS refresh_tokens (
    token_hash TEXT PRIMARY KEY,
    account_id TEXT NOT NULL,
    expires_at REAL NOT NULL,
    revoked INTEGER NOT NULL DEFAULT 0,
    created_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS devices (
    account_id TEXT NOT NULL,
    device_origin TEXT NOT NULL,
    last_seen_at TEXT NOT NULL,
    PRIMARY KEY (account_id, device_origin)
);
CREATE TABLE IF NOT EXISTS objects (
    account_id TEXT NOT NULL,
    uuid TEXT NOT NULL,
    kind TEXT NOT NULL,
    version INTEGER NOT NULL,
    device_origin TEXT NOT NULL,
    deleted INTEGER NOT NULL DEFAULT 0,
    byte_size INTEGER NOT NULL,
    content_hash TEXT NOT NULL,
    data BLOB NOT NULL,
    updated_at REAL NOT NULL,
    PRIMARY KEY (account_id, uuid)
);
CREATE TABLE IF NOT EXISTS redemption_codes (
    code TEXT PRIMARY KEY,
    plan TEXT NOT NULL,
    duration_days INTEGER NOT NULL,
    status TEXT NOT NULL DEFAULT 'active',
    created_at TEXT NOT NULL,
    redeemed_by TEXT
);
"""


class Store:
    def __init__(self, path: str = ":memory:") -> None:
        self._conn = sqlite3.connect(path, check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        self._lock = threading.Lock()
        with self._lock:
            self._conn.executescript(SCHEMA)

    def close(self) -> None:
        with self._lock:
            self._conn.close()

    # 事务便捷：所有多写路径走锁
    def execute(self, sql: str, params: tuple = ()) -> sqlite3.Cursor:
        with self._lock:
            cur = self._conn.execute(sql, params)
            self._conn.commit()
            return cur

    def query_one(self, sql: str, params: tuple = ()) -> sqlite3.Row | None:
        with self._lock:
            return self._conn.execute(sql, params).fetchone()

    def query_all(self, sql: str, params: tuple = ()) -> list[sqlite3.Row]:
        with self._lock:
            return self._conn.execute(sql, params).fetchall()

    # ---- 账号 ----

    def create_account(self, created_at: str, email: str | None = None,
                       apple_sub: str | None = None) -> sqlite3.Row:
        account_id = uuidlib.uuid4().hex
        self.execute(
            "INSERT INTO accounts (id, email, apple_sub, created_at) VALUES (?, ?, ?, ?)",
            (account_id, email, apple_sub, created_at),
        )
        return self.account_by_id(account_id)  # type: ignore[return-value]

    def account_by_id(self, account_id: str) -> sqlite3.Row | None:
        return self.query_one("SELECT * FROM accounts WHERE id = ?", (account_id,))

    def account_by_email(self, email: str) -> sqlite3.Row | None:
        return self.query_one("SELECT * FROM accounts WHERE email = ?", (email,))

    def account_by_apple_sub(self, apple_sub: str) -> sqlite3.Row | None:
        return self.query_one("SELECT * FROM accounts WHERE apple_sub = ?", (apple_sub,))

    def set_plan(self, account_id: str, plan: str, expires_at: str | None) -> None:
        self.execute("UPDATE accounts SET plan = ?, plan_expires_at = ? WHERE id = ?",
                     (plan, expires_at, account_id))

    def set_deletion(self, account_id: str, when: str | None) -> None:
        self.execute("UPDATE accounts SET deletion_scheduled_at = ? WHERE id = ?",
                     (when, account_id))

    def bind_email(self, account_id: str, email: str) -> None:
        self.execute("UPDATE accounts SET email = ? WHERE id = ?", (email, account_id))

    def bind_apple(self, account_id: str, apple_sub: str) -> None:
        self.execute("UPDATE accounts SET apple_sub = ? WHERE id = ?", (apple_sub, account_id))

    # ---- 邮箱验证码 ----

    def save_email_code(self, email: str, code: str, expires_at: float, last_sent_at: float) -> None:
        self.execute(
            "INSERT INTO email_codes (email, code, expires_at, last_sent_at) VALUES (?, ?, ?, ?) "
            "ON CONFLICT(email) DO UPDATE SET code=excluded.code, expires_at=excluded.expires_at, "
            "last_sent_at=excluded.last_sent_at",
            (email, code, expires_at, last_sent_at),
        )

    def email_code(self, email: str) -> sqlite3.Row | None:
        return self.query_one("SELECT * FROM email_codes WHERE email = ?", (email,))

    def delete_email_code(self, email: str) -> None:
        self.execute("DELETE FROM email_codes WHERE email = ?", (email,))

    # ---- 刷新令牌 ----

    def save_refresh(self, token_hash: str, account_id: str, expires_at: float) -> None:
        self.execute(
            "INSERT INTO refresh_tokens (token_hash, account_id, expires_at, created_at) "
            "VALUES (?, ?, ?, ?)",
            (token_hash, account_id, expires_at, time.time()),
        )

    def refresh_row(self, token_hash: str) -> sqlite3.Row | None:
        return self.query_one("SELECT * FROM refresh_tokens WHERE token_hash = ?", (token_hash,))

    def revoke_refresh(self, token_hash: str) -> None:
        self.execute("UPDATE refresh_tokens SET revoked = 1 WHERE token_hash = ?", (token_hash,))

    # ---- 设备 ----

    def touch_device(self, account_id: str, device_origin: str, seen_at: str) -> None:
        self.execute(
            "INSERT INTO devices (account_id, device_origin, last_seen_at) VALUES (?, ?, ?) "
            "ON CONFLICT(account_id, device_origin) DO UPDATE SET last_seen_at = excluded.last_seen_at",
            (account_id, device_origin, seen_at),
        )

    def devices(self, account_id: str) -> list[sqlite3.Row]:
        return self.query_all(
            "SELECT * FROM devices WHERE account_id = ? ORDER BY device_origin", (account_id,))

    # ---- 同步对象 ----

    def get_object(self, account_id: str, uuid: str) -> sqlite3.Row | None:
        return self.query_one(
            "SELECT * FROM objects WHERE account_id = ? AND uuid = ?", (account_id, uuid))

    def put_object(self, account_id: str, uuid: str, kind: str, version: int, device_origin: str,
                   deleted: bool, byte_size: int, content_hash: str, data: bytes) -> None:
        self.execute(
            "INSERT INTO objects (account_id, uuid, kind, version, device_origin, deleted, "
            "byte_size, content_hash, data, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?) "
            "ON CONFLICT(account_id, uuid) DO UPDATE SET kind=excluded.kind, "
            "version=excluded.version, device_origin=excluded.device_origin, "
            "deleted=excluded.deleted, byte_size=excluded.byte_size, "
            "content_hash=excluded.content_hash, data=excluded.data, updated_at=excluded.updated_at",
            (account_id, uuid, kind, version, device_origin, 1 if deleted else 0,
             byte_size, content_hash, data, time.time()),
        )

    def manifest(self, account_id: str, since: int | None) -> list[sqlite3.Row]:
        if since is None:
            return self.query_all(
                "SELECT * FROM objects WHERE account_id = ? ORDER BY uuid", (account_id,))
        return self.query_all(
            "SELECT * FROM objects WHERE account_id = ? AND version > ? ORDER BY uuid",
            (account_id, since))

    def alive_hashes(self, account_id: str) -> set[str]:
        rows = self.query_all(
            "SELECT DISTINCT content_hash FROM objects WHERE account_id = ? AND deleted = 0",
            (account_id,))
        return {row["content_hash"] for row in rows}

    def used_bytes(self, account_id: str) -> int:
        """按内容哈希去重计占用（与客户端 QuotaLedger 逐句对应）。"""
        rows = self.query_all(
            "SELECT content_hash, byte_size FROM objects WHERE account_id = ? AND deleted = 0",
            (account_id,))
        seen: set[str] = set()
        total = 0
        for row in rows:
            if row["content_hash"] not in seen:
                seen.add(row["content_hash"])
                total += row["byte_size"]
        return total

    # ---- 兑换码 ----

    def insert_code(self, code: str, plan: str, duration_days: int, created_at: str) -> None:
        self.execute(
            "INSERT INTO redemption_codes (code, plan, duration_days, created_at) VALUES (?, ?, ?, ?)",
            (code, plan, duration_days, created_at),
        )

    def code_row(self, code: str) -> sqlite3.Row | None:
        return self.query_one("SELECT * FROM redemption_codes WHERE code = ?", (code,))

    def set_code_status(self, code: str, status: str, redeemed_by: str | None = None) -> None:
        self.execute("UPDATE redemption_codes SET status = ?, redeemed_by = ? WHERE code = ?",
                     (status, redeemed_by, code))

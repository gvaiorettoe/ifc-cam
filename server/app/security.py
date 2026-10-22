"""IFC Cam 服务端安全层：HS256 JWT（stdlib 实现，无外部依赖）、刷新令牌、兑换码生成。

JWT 格式完全遵循 RFC 7519（header.payload.signature，HS256）——本地实现自签名自校验；
生产部署如需 RS256/Apple JWKS 验证，替换本模块即可，契约不变。
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import secrets
import time

# 兑换码字母表：Crockford-ish base32，去掉 0/O/1/I/L/U 防误读（与客户端 RedemptionCodeFormat 逐字一致）
CODE_ALPHABET = "23456789ABCDEFGHJKMNPQRSTVWXYZ"

ACCESS_TTL_SECONDS = 15 * 60          # 15 分钟（契约描述）
REFRESH_TTL_SECONDS = 30 * 24 * 3600  # 30 天，轮换制


def jwt_secret() -> bytes:
    return os.environ.get("IFC_JWT_SECRET", "ifc-dev-secret").encode("utf-8")


def _b64url_encode(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def _b64url_decode(text: str) -> bytes:
    padding = "=" * (-len(text) % 4)
    return base64.urlsafe_b64decode(text + padding)


def issue_access_token(account_id: str, now: float | None = None) -> tuple[str, int]:
    """签发 access JWT，返回 (token, expiresIn 秒)。"""
    now = now or time.time()
    header = {"alg": "HS256", "typ": "JWT"}
    payload = {
        "sub": account_id,
        "iat": int(now),
        "exp": int(now) + ACCESS_TTL_SECONDS,
        "typ": "access",
    }
    signing_input = (
        _b64url_encode(json.dumps(header, separators=(",", ":")).encode())
        + "."
        + _b64url_encode(json.dumps(payload, separators=(",", ":")).encode())
    )
    signature = hmac.new(jwt_secret(), signing_input.encode("ascii"), hashlib.sha256).digest()
    return signing_input + "." + _b64url_encode(signature), ACCESS_TTL_SECONDS


def verify_access_token(token: str, now: float | None = None) -> str | None:
    """校验 access JWT，返回 account_id；无效/过期返回 None。"""
    now = now or time.time()
    parts = token.split(".")
    if len(parts) != 3:
        return None
    signing_input = parts[0] + "." + parts[1]
    expected = hmac.new(jwt_secret(), signing_input.encode("ascii"), hashlib.sha256).digest()
    try:
        signature = _b64url_decode(parts[2])
        payload = json.loads(_b64url_decode(parts[1]))
    except Exception:
        return None
    if not hmac.compare_digest(expected, signature):
        return None
    if payload.get("typ") != "access" or not payload.get("sub"):
        return None
    if float(payload.get("exp", 0)) < now:
        return None
    return payload["sub"]


def issue_refresh_token() -> tuple[str, str, float]:
    """签发刷新令牌：返回 (明文给客户端, sha256 存库, 过期时间戳)。轮换制——旧令牌用后即焚。"""
    raw = secrets.token_hex(32)
    digest = hashlib.sha256(raw.encode("ascii")).hexdigest()
    return raw, digest, time.time() + REFRESH_TTL_SECONDS


def refresh_digest(raw: str) -> str:
    return hashlib.sha256(raw.encode("ascii")).hexdigest()


def make_email_code() -> str:
    """6 位数字验证码。"""
    return f"{secrets.randbelow(1_000_000):06d}"


def make_redemption_code() -> str:
    """IFC-XXXX-XXXX-XXXX（客户端正则可过的字母表）。"""
    groups = ["".join(secrets.choice(CODE_ALPHABET) for _ in range(4)) for _ in range(3)]
    return "IFC-" + "-".join(groups)

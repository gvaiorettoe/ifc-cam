"""IFC Cam 服务端契约测试：逐端点验证 server/openapi.yaml 的行为约定。

跑法（仓库根目录）：
    .venv/bin/python -m pytest server/tests/ -q

覆盖：认证（邮箱/Apple stub/refresh 轮换/logout/互绑 409）、同步（上传幂等、
LWW 冲突、墓碑规则、下载 404/410、manifest 增量）、配额（去重与 413）、
套餐与 IAP stub、兑换码（生成/兑换/重复/撤销/admin 鉴权）、注销宽限与撤销。
"""
from __future__ import annotations

import hashlib
import json
import time

import pytest
from fastapi.testclient import TestClient

from app.db import Store
from app.main import create_app

ADMIN = {"X-IFC-Admin-Token": "dev-admin-token"}
APPLE_STUB = "apple-stub-token"
IAP_STUB = "iap-stub-jws"


@pytest.fixture()
def env():
    store = Store(":memory:")
    client = TestClient(create_app(store=store))
    yield client, store
    store.close()


def auth(token: str) -> dict:
    return {"Authorization": f"Bearer {token}"}


def signup(client, email: str = "user@example.com") -> dict:
    """邮箱验证码全流程，返回 TokenPair JSON。"""
    r = client.post("/auth/email/code", json={"email": email})
    assert r.status_code == 200, r.text
    code = r.json()["devCode"]
    assert code and len(code) == 6 and code.isdigit()
    r = client.post("/auth/email/verify", json={"email": email, "code": code})
    assert r.status_code == 200, r.text
    return r.json()


def apple_login(client) -> dict:
    r = client.post("/auth/apple", json={"identityToken": APPLE_STUB})
    assert r.status_code == 200, r.text
    return r.json()


def upload(client, token, uuid, *, kind="photo", version=1, origin="dev-a",
           payload=b"\x00\x01", content_hash=None):
    h = content_hash or hashlib.sha256(payload).hexdigest()
    meta = {"uuid": uuid, "kind": kind, "version": version, "deviceOrigin": origin,
            "byteSize": len(payload), "contentHash": h}
    return client.post("/sync/objects", headers=auth(token),
                       data={"meta": json.dumps(meta)},
                       files={"bytes": ("blob", payload, "application/octet-stream")})


# ================================================================ 认证

class TestAuth:
    def test_email_flow_and_account_reuse(self, env):
        client, _ = env
        pair = signup(client)
        assert pair["accessToken"] and pair["refreshToken"]
        assert pair["expiresIn"] > 0
        assert pair["account"]["email"] == "user@example.com"
        assert pair["account"]["bindings"] == ["email"]
        assert pair["account"]["plan"] == "free"
        assert pair["account"]["deletionScheduledAt"] is None
        again = signup(client)  # 同邮箱再登录 → 同一账号
        assert again["account"]["id"] == pair["account"]["id"]

    def test_verify_wrong_code_401(self, env):
        client, _ = env
        client.post("/auth/email/code", json={"email": "a@b.c"})
        r = client.post("/auth/email/verify", json={"email": "a@b.c", "code": "000000"})
        assert r.status_code == 401
        assert r.json()["error"]["code"] == "invalid_code"

    def test_verify_expired_code_401(self, env):
        client, store = env
        store.save_email_code("old@b.c", "123456", time.time() - 1, time.time() - 700)
        r = client.post("/auth/email/verify", json={"email": "old@b.c", "code": "123456"})
        assert r.status_code == 401

    def test_resend_cooldown_429(self, env):
        client, _ = env
        assert client.post("/auth/email/code", json={"email": "a@b.c"}).status_code == 200
        r = client.post("/auth/email/code", json={"email": "a@b.c"})
        assert r.status_code == 429
        assert r.json()["error"]["code"] == "rate_limited"

    def test_apple_stub_ok_and_bad_token_401(self, env):
        client, _ = env
        pair = apple_login(client)
        assert pair["account"]["appleSubject"] == "stub-apple-subject"
        assert pair["account"]["bindings"] == ["apple"]
        r = client.post("/auth/apple", json={"identityToken": "forged"})
        assert r.status_code == 401

    def test_refresh_rotation_kills_old_token(self, env):
        client, _ = env
        pair = signup(client)
        r = client.post("/auth/refresh", json={"refreshToken": pair["refreshToken"]})
        assert r.status_code == 200
        rotated = r.json()
        assert rotated["refreshToken"] != pair["refreshToken"]
        # 旧 refresh 立即作废；新 refresh 可用
        assert client.post("/auth/refresh",
                           json={"refreshToken": pair["refreshToken"]}).status_code == 401
        assert client.post("/auth/refresh",
                           json={"refreshToken": rotated["refreshToken"]}).status_code == 200

    def test_logout_revokes_refresh(self, env):
        client, _ = env
        pair = signup(client)
        r = client.post("/auth/logout", json={"refreshToken": pair["refreshToken"]})
        assert r.status_code == 200 and r.json()["ok"] is True
        assert client.post("/auth/refresh",
                           json={"refreshToken": pair["refreshToken"]}).status_code == 401

    def test_bind_email_onto_apple_account(self, env):
        client, _ = env
        pair = apple_login(client)
        r = client.post("/auth/email/code", json={"email": "bind@b.c"})
        code = r.json()["devCode"]
        r = client.post("/auth/bind/email", headers=auth(pair["accessToken"]),
                        json={"email": "bind@b.c", "code": code})
        assert r.status_code == 200
        assert sorted(r.json()["bindings"]) == ["apple", "email"]
        assert r.json()["email"] == "bind@b.c"

    def test_bind_conflict_409(self, env):
        client, _ = env
        apple_pair = apple_login(client)                      # 账号 A：Apple
        email_pair = signup(client, "other@b.c")              # 账号 B：邮箱
        # B 绑 Apple stub（已属 A）→ 409
        r = client.post("/auth/bind/apple", headers=auth(email_pair["accessToken"]),
                        json={"identityToken": APPLE_STUB})
        assert r.status_code == 409
        # B 绑 A 的邮箱（先发码）→ 409
        # 给 Apple 账号绑邮箱，制造邮箱互绑冲突素材
        r = client.post("/auth/email/code", json={"email": "a-mail@b.c"})
        code_a = r.json()["devCode"]
        assert client.post("/auth/bind/email", headers=auth(apple_pair["accessToken"]),
                           json={"email": "a-mail@b.c", "code": code_a}).status_code == 200
        r = client.post("/auth/email/code", json={"email": "a-mail@b.c"})
        code_b = r.json()["devCode"]
        r = client.post("/auth/bind/email", headers=auth(email_pair["accessToken"]),
                        json={"email": "a-mail@b.c", "code": code_b})
        assert r.status_code == 409

    def test_protected_endpoints_require_bearer(self, env):
        client, _ = env
        for method, path in (("GET", "/account"), ("GET", "/sync/manifest"),
                             ("GET", "/quota")):
            assert client.request(method, path).status_code == 401, path
        assert client.post("/sync/delete", json={"uuid": "x", "version": 1}).status_code == 401
        assert client.post("/redeem", json={"code": "IFC-AAAA-AAAA-AAAA"}).status_code == 401
        assert client.post("/iap/verify", json={"signedTransaction": IAP_STUB}).status_code == 401


# ================================================================ 同步

class TestSync:
    def test_upload_download_roundtrip(self, env):
        client, _ = env
        token = signup(client)["accessToken"]
        payload = json.dumps({"frames": [1, 2, 3]}).encode()
        r = upload(client, token, "roll-1", kind="roll", version=1, payload=payload)
        assert r.status_code == 200 and r.json() == {"uuid": "roll-1", "version": 1,
                                                     "accepted": True}
        r = client.get("/sync/objects/roll-1", headers=auth(token))
        assert r.status_code == 200
        assert r.content == payload
        assert r.headers["content-type"].startswith("application/json")
        meta = json.loads(r.headers["X-IFC-Meta"])
        assert meta["uuid"] == "roll-1" and meta["kind"] == "roll" and meta["deleted"] is False

    def test_manifest_and_since_incremental(self, env):
        client, _ = env
        token = signup(client)["accessToken"]
        upload(client, token, "u1", version=1)
        upload(client, token, "u2", version=5, origin="dev-b")
        r = client.get("/sync/manifest", headers=auth(token))
        assert r.status_code == 200
        body = r.json()
        assert {o["uuid"] for o in body["objects"]} == {"u1", "u2"}
        assert body["serverTime"].endswith("Z")
        r = client.get("/sync/manifest?since=1", headers=auth(token))
        assert [o["uuid"] for o in r.json()["objects"]] == ["u2"]
        r = client.get("/sync/manifest?since=5", headers=auth(token))
        assert r.json()["objects"] == []

    def test_idempotent_same_uuid_version_hash(self, env):
        client, _ = env
        token = signup(client)["accessToken"]
        payload = b"first-arrival-wins"
        assert upload(client, token, "n1", version=1, payload=payload).json()["accepted"]
        # 同 (uuid, version) 同内容：幂等接受
        assert upload(client, token, "n1", version=1, payload=payload).json()["accepted"]
        # 同 (uuid, version) 不同内容同源：拒绝，内容仍是首个到达
        r = upload(client, token, "n1", version=1, payload=b"usurper")
        assert r.json()["accepted"] is False
        assert client.get("/sync/objects/n1", headers=auth(token)).content == payload

    def test_conflict_lww_version_and_origin(self, env):
        client, _ = env
        token = signup(client)["accessToken"]
        upload(client, token, "c1", version=1, origin="dev-b", payload=b"v1")
        # 同版本、来源字典序更小 → 拒绝
        assert upload(client, token, "c1", version=1, origin="dev-a",
                      payload=b"low-prio").json()["accepted"] is False
        # 同版本、同源、不同内容 → 拒绝
        assert upload(client, token, "c1", version=1, origin="dev-b",
                      payload=b"same-origin-diff").json()["accepted"] is False
        # 同版本、来源字典序更大 → 胜（字典序决胜）
        assert upload(client, token, "c1", version=1, origin="dev-c",
                      payload=b"v1c").json()["accepted"]
        assert client.get("/sync/objects/c1", headers=auth(token)).content == b"v1c"
        # 更高版本压过一切（即便来源字典序更小）
        assert upload(client, token, "c1", version=2, origin="dev-a",
                      payload=b"v2").json()["accepted"]
        assert client.get("/sync/objects/c1", headers=auth(token)).content == b"v2"
        # 低版本一律拒绝
        assert upload(client, token, "c1", version=1, origin="dev-z",
                      payload=b"old").json()["accepted"] is False

    def test_tombstone_beats_same_version_update(self, env):
        client, _ = env
        token = signup(client)["accessToken"]
        upload(client, token, "t1", version=1, payload=b"alive")
        r = client.post("/sync/delete", headers=auth(token),
                        json={"uuid": "t1", "version": 1})
        assert r.status_code == 200 and r.json() == {"uuid": "t1", "version": 2,
                                                     "deleted": True}
        # 同版本 update 败给墓碑
        assert upload(client, token, "t1", version=2, origin="dev-z",
                      payload=b"revive").json()["accepted"] is False
        assert client.get("/sync/objects/t1", headers=auth(token)).status_code == 410
        manifest = client.get("/sync/manifest", headers=auth(token)).json()["objects"]
        assert manifest[0]["deleted"] is True and manifest[0]["version"] == 2
        # 比墓碑更高的版本可以复活
        assert upload(client, token, "t1", version=3, payload=b"back").json()["accepted"]
        assert client.get("/sync/objects/t1", headers=auth(token)).content == b"back"

    def test_delete_loses_to_higher_existing_version(self, env):
        client, _ = env
        token = signup(client)["accessToken"]
        upload(client, token, "w1", version=5, payload=b"newer")
        r = client.post("/sync/delete", headers=auth(token),
                        json={"uuid": "w1", "version": 1})  # 基于 v1 的删除 → 墓碑 v2 < v5
        assert r.json() == {"uuid": "w1", "version": 5, "deleted": False}
        assert client.get("/sync/objects/w1", headers=auth(token)).status_code == 200

    def test_download_missing_404_deleted_410(self, env):
        client, _ = env
        token = signup(client)["accessToken"]
        assert client.get("/sync/objects/ghost", headers=auth(token)).status_code == 404
        upload(client, token, "d1", version=1)
        client.post("/sync/delete", headers=auth(token), json={"uuid": "d1", "version": 1})
        r = client.get("/sync/objects/d1", headers=auth(token))
        assert r.status_code == 410

    def test_delete_missing_404(self, env):
        client, _ = env
        token = signup(client)["accessToken"]
        assert client.post("/sync/delete", headers=auth(token),
                           json={"uuid": "ghost", "version": 1}).status_code == 404

    def test_size_mismatch_400(self, env):
        client, _ = env
        token = signup(client)["accessToken"]
        payload = b"abc"
        meta = {"uuid": "m1", "kind": "photo", "version": 1, "deviceOrigin": "dev-a",
                "byteSize": 999, "contentHash": hashlib.sha256(payload).hexdigest()}
        r = client.post("/sync/objects", headers=auth(token),
                        data={"meta": json.dumps(meta)},
                        files={"bytes": ("blob", payload, "application/octet-stream")})
        assert r.status_code == 400


# ================================================================ 配额 / 套餐 / IAP

class TestQuotaAndBilling:
    def test_quota_dedup_by_content_hash(self, env):
        client, _ = env
        token = signup(client)["accessToken"]
        payload = b"01234567"
        upload(client, token, "q1", version=1, payload=payload)
        upload(client, token, "q2", version=1, payload=payload)  # 同内容 → 只计一次
        r = client.get("/quota", headers=auth(token))
        assert r.status_code == 200
        assert r.json()["usedBytes"] == len(payload)
        assert r.json()["plan"] == "free"

    def test_quota_413_when_over_cap(self, env, monkeypatch):
        import app.main as main_module
        monkeypatch.setattr(main_module, "PLANS", [
            {"id": "free", "capBytes": 10, "losslessOriginals": False,
             "priceCNYMonthly": 0.0, "productID": None},
        ])
        client, _ = env
        token = signup(client)["accessToken"]
        assert upload(client, token, "small", version=1, payload=b"12345").json()["accepted"]
        r = upload(client, token, "big", version=1, payload=b"x" * 11)
        assert r.status_code == 413
        assert r.json()["error"]["code"] == "quota_exceeded"

    def test_plans_public(self, env):
        client, _ = env
        r = client.get("/plans")  # 公开端点：无 Bearer
        assert r.status_code == 200
        plans = {p["id"]: p for p in r.json()["plans"]}
        assert set(plans) == {"free", "standard", "pro"}
        assert plans["standard"]["priceCNYMonthly"] == 6.0
        assert plans["standard"]["productID"] == "top.ifccam.app.plan.standard.monthly"
        assert plans["pro"]["losslessOriginals"] is True

    def test_iap_stub_upgrades_plan(self, env):
        client, _ = env
        token = signup(client)["accessToken"]
        r = client.post("/iap/verify", headers=auth(token),
                        json={"signedTransaction": IAP_STUB + "-standard"})
        assert r.status_code == 200
        ent = r.json()
        assert ent["plan"] == "standard" and ent["source"] == "iap" and ent["validUntil"]
        assert client.get("/account", headers=auth(token)).json()["plan"] == "standard"
        assert client.get("/quota", headers=auth(token)).json()["capBytes"] == 20 * 1024**3

    def test_iap_stub_pro_suffix(self, env):
        client, _ = env
        token = signup(client)["accessToken"]
        r = client.post("/iap/verify", headers=auth(token),
                        json={"signedTransaction": IAP_STUB + "-pro"})
        assert r.json()["plan"] == "pro"

    def test_iap_bad_jws_400(self, env):
        client, _ = env
        token = signup(client)["accessToken"]
        r = client.post("/iap/verify", headers=auth(token),
                        json={"signedTransaction": "garbage"})
        assert r.status_code == 400


# ================================================================ 兑换码（E4）

class TestRedemption:
    def test_admin_generate_redeem_flow(self, env):
        client, _ = env
        r = client.post("/admin/codes", headers=ADMIN,
                        json={"count": 2, "plan": "standard", "durationDays": 30})
        assert r.status_code == 200
        codes = r.json()["codes"]
        assert len(codes) == 2 and all(c.startswith("IFC-") for c in codes)
        token = signup(client)["accessToken"]
        account_id = client.get("/account", headers=auth(token)).json()["id"]
        r = client.post("/redeem", headers=auth(token), json={"code": codes[0]})
        assert r.status_code == 200
        assert r.json()["plan"] == "standard" and r.json()["source"] == "redeem"
        assert client.get("/account", headers=auth(token)).json()["plan"] == "standard"
        # 管理端查验：redeemedBy 回填
        r = client.get(f"/admin/codes/{codes[0]}", headers=ADMIN)
        assert r.json()["status"] == "redeemed" and r.json()["redeemedBy"] == account_id

    def test_redeem_twice_409_and_unknown_404(self, env):
        client, _ = env
        code = client.post("/admin/codes", headers=ADMIN,
                           json={"count": 1, "plan": "pro", "durationDays": 7}
                           ).json()["codes"][0]
        token = signup(client)["accessToken"]
        assert client.post("/redeem", headers=auth(token), json={"code": code}).status_code == 200
        assert client.post("/redeem", headers=auth(token), json={"code": code}).status_code == 409
        assert client.post("/redeem", headers=auth(token),
                           json={"code": "IFC-AAAA-AAAA-AAAA"}).status_code == 404

    def test_revoke_blocks_redemption(self, env):
        client, _ = env
        code = client.post("/admin/codes", headers=ADMIN,
                           json={"count": 1, "plan": "standard", "durationDays": 30}
                           ).json()["codes"][0]
        r = client.post(f"/admin/codes/{code}/revoke", headers=ADMIN)
        assert r.status_code == 200 and r.json()["status"] == "revoked"
        token = signup(client)["accessToken"]
        assert client.post("/redeem", headers=auth(token), json={"code": code}).status_code == 409

    def test_admin_requires_token(self, env):
        client, _ = env
        assert client.post("/admin/codes",
                           json={"count": 1, "plan": "standard", "durationDays": 1}
                           ).status_code == 401
        assert client.get("/admin/codes/IFC-AAAA-AAAA-AAAA").status_code == 401
        assert client.post("/admin/codes/IFC-AAAA-AAAA-AAAA/revoke").status_code == 401


# ================================================================ 账号注销

class TestDeletion:
    def test_schedule_then_cancel(self, env):
        client, _ = env
        token = signup(client)["accessToken"]
        r = client.post("/account/delete", headers=auth(token))
        assert r.status_code == 200
        assert r.json()["deletionScheduledAt"] is not None
        r = client.request("DELETE", "/account/delete", headers=auth(token))
        assert r.status_code == 200
        assert r.json()["deletionScheduledAt"] is None

    def test_cancel_after_grace_409(self, env):
        client, store = env
        token = signup(client)["accessToken"]
        account_id = client.get("/account", headers=auth(token)).json()["id"]
        store.set_deletion(account_id, "2000-01-01T00:00:00Z")  # 直接改成已过宽限
        r = client.request("DELETE", "/account/delete", headers=auth(token))
        assert r.status_code == 409
        assert r.json()["error"]["code"] == "deletion_expired"

"""IFC Cam 服务端（计划 E）：FastAPI 本地可运行实现，逐端点对齐 server/openapi.yaml。

运行：
    IFC_DEV_MODE=1 uvicorn app.main:app --port 8000   # 在 server/ 目录下

契约要点（唯一真源 openapi.yaml，本文件仅为实现）：
- 除标注「公开」的端点外一律 Bearer access JWT（HS256，stdlib 实现见 security.py）。
- 冲突：last-writer-wins by (version, deviceOrigin 字典序决胜)；同版本墓碑恒胜 update。
- 幂等：同 (uuid, version) 且同内容哈希重复上传 → 200 accepted=true，内容以首个到达为准。
- 配额：存活对象按 contentHash 去重计 usedBytes，超额 413（算法同客户端 QuotaLedger）。
- 注销宽限 7 天：POST /account/delete 排期，DELETE /account/delete 期内撤销。
"""
from __future__ import annotations

import json
import os
import time
from datetime import datetime, timedelta, timezone

from fastapi import Depends, FastAPI, File, Form, Header, Query, Request, UploadFile
from fastapi.responses import JSONResponse, Response
from pydantic import BaseModel

from . import security
from .db import Store

# ---------------------------------------------------------------- 配置

DEV_MODE = os.environ.get("IFC_DEV_MODE", "") == "1"
ADMIN_TOKEN = os.environ.get("IFC_ADMIN_TOKEN", "dev-admin-token")
APPLE_STUB_TOKEN = os.environ.get("IFC_APPLE_STUB_TOKEN", "apple-stub-token")
IAP_STUB_JWS = os.environ.get("IFC_IAP_STUB_JWS", "iap-stub-jws")
# free 档配额为占位口径（契约未约定，上架前由产品定夺）；标准档 20 GiB（¥6/月，README）
FREE_CAP_BYTES = int(os.environ.get("IFC_FREE_CAP_BYTES", str(200 * 1024 * 1024)))
STANDARD_CAP_BYTES = 20 * 1024 * 1024 * 1024

PLANS = [
    {"id": "free", "capBytes": FREE_CAP_BYTES, "losslessOriginals": False,
     "priceCNYMonthly": 0.0, "productID": None},
    {"id": "standard", "capBytes": STANDARD_CAP_BYTES, "losslessOriginals": False,
     "priceCNYMonthly": 6.0, "productID": "top.ifccam.app.plan.standard.monthly"},
    # Pro 定价待定（契约字段必填，0.0 = 未定价占位）；无损原底权益经 losslessOriginals 表达
    {"id": "pro", "capBytes": STANDARD_CAP_BYTES, "losslessOriginals": True,
     "priceCNYMonthly": 0.0, "productID": "top.ifccam.app.plan.pro.monthly"},
]

EMAIL_CODE_TTL = 600        # 10 分钟
EMAIL_RESEND_COOLDOWN = 60  # 重发冷却（秒），触发 429
DELETION_GRACE_DAYS = 7
KINDS = {"roll", "photo", "rendered"}


def iso_now() -> str:
    """RFC 3339 UTC 秒级（客户端 Foundation .iso8601 不支持小数秒）。"""
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def iso_after(days: int) -> str:
    return (datetime.now(timezone.utc).replace(microsecond=0)
            + timedelta(days=days)).isoformat().replace("+00:00", "Z")


def error(status: int, code: str, message: str) -> JSONResponse:
    return JSONResponse(status_code=status, content={"error": {"code": code, "message": message}})


# ---------------------------------------------------------------- 请求体

class EmailCodeBody(BaseModel):
    email: str


class EmailVerifyBody(BaseModel):
    email: str
    code: str


class AppleBody(BaseModel):
    identityToken: str
    fullName: str | None = None


class RefreshBody(BaseModel):
    refreshToken: str


class BindEmailBody(BaseModel):
    email: str
    code: str


class BindAppleBody(BaseModel):
    identityToken: str


class DeleteBody(BaseModel):
    uuid: str
    version: int


class IAPBody(BaseModel):
    signedTransaction: str


class RedeemBody(BaseModel):
    code: str


class AdminCodesBody(BaseModel):
    count: int
    plan: str
    durationDays: int


# ---------------------------------------------------------------- 应用装配

def create_app(store: Store | None = None) -> FastAPI:
    app = FastAPI(title="IFC Cam Cloud API", version="0.1.0")
    db = store or Store(os.environ.get("IFC_DB_PATH", "ifc-server.sqlite"))

    # ---- 鉴权 ----

    def current_account(request: Request):
        auth = request.headers.get("Authorization", "")
        if not auth.startswith("Bearer "):
            return None
        account_id = security.verify_access_token(auth.removeprefix("Bearer ").strip())
        if not account_id:
            return None
        return db.account_by_id(account_id)

    def require_account(request: Request):
        account = current_account(request)
        if account is None:
            return None
        return account

    def admin_authorized(x_ifc_admin_token: str | None = Header(default=None)) -> bool:
        return x_ifc_admin_token == ADMIN_TOKEN

    # ---- 档案序列化（字段名/可空性与契约逐字一致） ----

    def profile(account) -> dict:
        bindings = []
        if account["email"]:
            bindings.append("email")
        if account["apple_sub"]:
            bindings.append("apple")
        devices = [{"deviceOrigin": row["device_origin"], "lastSeenAt": row["last_seen_at"]}
                   for row in db.devices(account["id"])]
        return {
            "id": account["id"],
            "email": account["email"],
            "appleSubject": account["apple_sub"],
            "plan": account["plan"],
            "planExpiresAt": account["plan_expires_at"],
            "bindings": bindings,
            "devices": devices,
            "deletionScheduledAt": account["deletion_scheduled_at"],
        }

    def token_pair(account) -> dict:
        access, expires_in = security.issue_access_token(account["id"])
        refresh_raw, refresh_hash, refresh_exp = security.issue_refresh_token()
        db.save_refresh(refresh_hash, account["id"], refresh_exp)
        return {"accessToken": access, "refreshToken": refresh_raw,
                "expiresIn": expires_in, "account": profile(account)}

    def object_meta(row) -> dict:
        return {"uuid": row["uuid"], "kind": row["kind"], "version": row["version"],
                "deviceOrigin": row["device_origin"], "deleted": bool(row["deleted"]),
                "byteSize": row["byte_size"], "contentHash": row["content_hash"]}

    def grant_entitlement(account_id: str, plan: str, valid_until: str,
                          source: str, original_tx: str | None = None) -> dict:
        db.set_plan(account_id, plan, valid_until)
        return {"plan": plan, "source": source, "validUntil": valid_until,
                "originalTransactionId": original_tx}

    # ================================================================ 认证

    @app.post("/auth/email/code")
    def send_email_code(body: EmailCodeBody):
        now = time.time()
        existing = db.email_code(body.email)
        if existing and now - float(existing["last_sent_at"]) < EMAIL_RESEND_COOLDOWN:
            return error(429, "rate_limited", "发送过于频繁，请稍后再试")
        code = security.make_email_code()
        db.save_email_code(body.email, code, now + EMAIL_CODE_TTL, now)
        # 生产路径应接邮件服务；本地实现打印到日志，开发模式随响应下发
        print(f"[ifc-server] email code for {body.email}: {code}")
        return {"sent": True, "devCode": code if DEV_MODE else None}

    # 真机验收辅助（仅 DEV_MODE）：设备侧 UITest 无法读取服务端日志，
    # 经此端点回读已下发验证码完成邮箱登录全流程。生产构建不含此行为（DEV_MODE 恒假）。
    if DEV_MODE:
        @app.get("/dev/email-code")
        def dev_email_code(email: str):
            row = db.email_code(email)
            if row is None:
                return error(404, "not_found", "no code for email")
            return {"code": row["code"]}

    @app.post("/auth/email/verify")
    def verify_email(body: EmailVerifyBody):
        row = db.email_code(body.email)
        if row is None or row["code"] != body.code or float(row["expires_at"]) < time.time():
            return error(401, "invalid_code", "验证码错误或已过期")
        db.delete_email_code(body.email)
        account = db.account_by_email(body.email) or db.create_account(iso_now(), email=body.email)
        return token_pair(account)

    @app.post("/auth/apple")
    def sign_in_apple(body: AppleBody):
        # 生产：按 Apple JWKS 验证 identityToken 签名与 audience/issuer（部署任务）。
        # 本地开发：接受可配置 stub token。
        if not DEV_MODE or body.identityToken != APPLE_STUB_TOKEN:
            return error(401, "invalid_identity_token", "Apple 凭证校验失败")
        subject = "stub-apple-subject"
        account = (db.account_by_apple_sub(subject)
                   or db.create_account(iso_now(), apple_sub=subject))
        return token_pair(account)

    @app.post("/auth/refresh")
    def refresh(body: RefreshBody):
        row = db.refresh_row(security.refresh_digest(body.refreshToken))
        if row is None or row["revoked"] or float(row["expires_at"]) < time.time():
            return error(401, "invalid_refresh_token", "刷新令牌无效或已过期")
        db.revoke_refresh(row["token_hash"])  # 轮换：旧 refresh 立即作废
        account = db.account_by_id(row["account_id"])
        if account is None:
            return error(401, "invalid_refresh_token", "账号不存在")
        return token_pair(account)

    @app.post("/auth/logout")
    def logout(body: RefreshBody):
        row = db.refresh_row(security.refresh_digest(body.refreshToken))
        if row:
            db.revoke_refresh(row["token_hash"])
        return {"ok": True}

    @app.post("/auth/bind/email")
    def bind_email(body: BindEmailBody, request: Request):
        account = require_account(request)
        if account is None:
            return error(401, "unauthorized", "未认证")
        row = db.email_code(body.email)
        if row is None or row["code"] != body.code or float(row["expires_at"]) < time.time():
            return error(401, "invalid_code", "验证码错误或已过期")
        db.delete_email_code(body.email)
        other = db.account_by_email(body.email)
        if other is not None and other["id"] != account["id"]:
            return error(409, "binding_conflict", "该邮箱已绑定其他账号")
        db.bind_email(account["id"], body.email)
        return profile(db.account_by_id(account["id"]))

    @app.post("/auth/bind/apple")
    def bind_apple(body: BindAppleBody, request: Request):
        account = require_account(request)
        if account is None:
            return error(401, "unauthorized", "未认证")
        if not DEV_MODE or body.identityToken != APPLE_STUB_TOKEN:
            return error(401, "invalid_identity_token", "Apple 凭证校验失败")
        subject = "stub-apple-subject"
        other = db.account_by_apple_sub(subject)
        if other is not None and other["id"] != account["id"]:
            return error(409, "binding_conflict", "该 Apple 凭证已绑定其他账号")
        db.bind_apple(account["id"], subject)
        return profile(db.account_by_id(account["id"]))

    # ================================================================ 同步（手动单选）

    @app.get("/sync/manifest")
    def sync_manifest(request: Request, since: int | None = Query(default=None)):
        account = require_account(request)
        if account is None:
            return error(401, "unauthorized", "未认证")
        rows = db.manifest(account["id"], since)
        return {"objects": [object_meta(row) for row in rows], "serverTime": iso_now()}

    @app.post("/sync/objects")
    async def upload_object(request: Request,
                            meta: str = Form(...), bytes: UploadFile = File(...)):
        account = require_account(request)
        if account is None:
            return error(401, "unauthorized", "未认证")
        try:
            meta_obj = json.loads(meta)
            uuid = str(meta_obj["uuid"])
            kind = str(meta_obj["kind"])
            version = int(meta_obj["version"])
            device_origin = str(meta_obj["deviceOrigin"])
            byte_size = int(meta_obj["byteSize"])
            content_hash = str(meta_obj["contentHash"])
        except (KeyError, TypeError, ValueError):
            return error(400, "bad_meta", "meta 部件字段缺失或非法")
        if kind not in KINDS or version < 1:
            return error(400, "bad_meta", "kind 或 version 非法")
        payload = await bytes.read()
        if len(payload) != byte_size:
            return error(400, "size_mismatch", "byteSize 与实际字节数不符")

        existing = db.get_object(account["id"], uuid)
        # 幂等：同 (uuid, version) 且同内容 → 内容以首个到达为准
        if (existing and int(existing["version"]) == version
                and existing["content_hash"] == content_hash and not existing["deleted"]):
            return {"uuid": uuid, "version": int(existing["version"]), "accepted": True}
        # 冲突裁决：LWW by (version, deviceOrigin 字典序)；同版本墓碑恒胜
        accepted = True
        if existing:
            if version < int(existing["version"]):
                accepted = False
            elif version == int(existing["version"]):
                if existing["deleted"]:
                    accepted = False  # 墓碑恒胜同版本 update
                elif device_origin <= existing["device_origin"]:
                    accepted = False  # 字典序大者胜；同源同版本不同内容拒绝
        if accepted:
            # 配额：内容哈希已存活 → 增量 0（与客户端 QuotaLedger.uploadDelta 一致）
            delta = 0 if content_hash in db.alive_hashes(account["id"]) else byte_size
            cap = next((p["capBytes"] for p in PLANS if p["id"] == account["plan"]), FREE_CAP_BYTES)
            if db.used_bytes(account["id"]) + delta > cap:
                return error(413, "quota_exceeded", "超出账号配额")
            db.put_object(account["id"], uuid, kind, version, device_origin,
                          False, byte_size, content_hash, payload)
            db.touch_device(account["id"], device_origin, iso_now())
        return {"uuid": uuid, "version": version, "accepted": accepted}

    @app.get("/sync/objects/{uuid}")
    def download_object(uuid: str, request: Request):
        account = require_account(request)
        if account is None:
            return error(401, "unauthorized", "未认证")
        row = db.get_object(account["id"], uuid)
        if row is None:
            return error(404, "not_found", "对象不存在")
        if row["deleted"]:
            return error(410, "deleted", "对象已删除")
        media_type = "application/json" if row["kind"] == "roll" else "application/octet-stream"
        return Response(content=bytes(row["data"]), media_type=media_type,
                        headers={"X-IFC-Meta": json.dumps(object_meta(row))})

    @app.post("/sync/delete")
    def delete_object(body: DeleteBody, request: Request):
        account = require_account(request)
        if account is None:
            return error(401, "unauthorized", "未认证")
        row = db.get_object(account["id"], body.uuid)
        if row is None:
            return error(404, "not_found", "对象不存在")
        tombstone_version = body.version + 1  # 契约：墓碑版本 = 基于版本 +1
        if int(row["version"]) > tombstone_version:
            # LWW：已有更高版本 update 存活，删除不生效
            return {"uuid": body.uuid, "version": int(row["version"]), "deleted": False}
        db.put_object(account["id"], body.uuid, row["kind"], tombstone_version,
                      row["device_origin"], True, row["byte_size"], row["content_hash"], b"")
        return {"uuid": body.uuid, "version": tombstone_version, "deleted": True}

    # ================================================================ 配额 / 套餐 / IAP

    @app.get("/quota")
    def quota(request: Request):
        account = require_account(request)
        if account is None:
            return error(401, "unauthorized", "未认证")
        cap = next((p["capBytes"] for p in PLANS if p["id"] == account["plan"]), FREE_CAP_BYTES)
        return {"plan": account["plan"], "usedBytes": db.used_bytes(account["id"]),
                "capBytes": cap}

    @app.get("/plans")
    def plans():
        return {"plans": PLANS}

    @app.post("/iap/verify")
    def iap_verify(body: IAPBody, request: Request):
        account = require_account(request)
        if account is None:
            return error(401, "unauthorized", "未认证")
        # 生产：按 Apple 根证书链验证 JWS 并解析 transaction（部署任务）。本地开发：stub。
        if not DEV_MODE or not body.signedTransaction.startswith(IAP_STUB_JWS):
            return error(400, "invalid_transaction", "签名交易校验失败")
        plan = "pro" if body.signedTransaction.endswith("-pro") else "standard"
        return grant_entitlement(account["id"], plan, iso_after(30),
                                 source="iap", original_tx="stub-tx-1")

    # ================================================================ 兑换码（E4）

    @app.post("/redeem")
    def redeem(body: RedeemBody, request: Request):
        account = require_account(request)
        if account is None:
            return error(401, "unauthorized", "未认证")
        code = body.code.strip().upper()
        row = db.code_row(code)
        if row is None:
            return error(404, "unknown_code", "兑换码不存在")
        if row["status"] != "active":
            return error(409, "code_unavailable", "兑换码已使用或已撤销")
        db.set_code_status(code, "redeemed", redeemed_by=account["id"])
        return grant_entitlement(account["id"], row["plan"],
                                 iso_after(int(row["duration_days"])), source="redeem")

    @app.post("/admin/codes")
    def admin_make_codes(body: AdminCodesBody, authorized: bool = Depends(admin_authorized)):
        if not authorized:
            return error(401, "unauthorized", "管理端令牌无效")
        if body.plan not in {"standard", "pro"} or not (1 <= body.count <= 1000) \
                or body.durationDays < 1:
            return error(400, "bad_request", "参数非法")
        codes = []
        for _ in range(body.count):
            code = security.make_redemption_code()
            while db.code_row(code) is not None:  # 撞码重摇
                code = security.make_redemption_code()
            db.insert_code(code, body.plan, body.durationDays, iso_now())
            codes.append(code)
        return {"codes": codes}

    @app.get("/admin/codes/{code}")
    def admin_inspect_code(code: str, authorized: bool = Depends(admin_authorized)):
        if not authorized:
            return error(401, "unauthorized", "管理端令牌无效")
        row = db.code_row(code.strip().upper())
        if row is None:
            return error(404, "unknown_code", "兑换码不存在")
        return {"code": row["code"], "plan": row["plan"], "durationDays": row["duration_days"],
                "status": row["status"], "createdAt": row["created_at"],
                "redeemedBy": row["redeemed_by"]}

    @app.post("/admin/codes/{code}/revoke")
    def admin_revoke_code(code: str, authorized: bool = Depends(admin_authorized)):
        if not authorized:
            return error(401, "unauthorized", "管理端令牌无效")
        row = db.code_row(code.strip().upper())
        if row is None:
            return error(404, "unknown_code", "兑换码不存在")
        # 已兑换的码撤销不影响既得权益（仅挡未兑换使用）
        if row["status"] == "active":
            db.set_code_status(row["code"], "revoked")
            row = db.code_row(row["code"])
        return {"code": row["code"], "plan": row["plan"], "durationDays": row["duration_days"],
                "status": row["status"], "createdAt": row["created_at"],
                "redeemedBy": row["redeemed_by"]}

    # ================================================================ 账号

    @app.get("/account")
    def get_account(request: Request):
        account = require_account(request)
        if account is None:
            return error(401, "unauthorized", "未认证")
        return profile(account)

    @app.post("/account/delete")
    def schedule_deletion(request: Request):
        account = require_account(request)
        if account is None:
            return error(401, "unauthorized", "未认证")
        db.set_deletion(account["id"], iso_after(DELETION_GRACE_DAYS))
        return profile(db.account_by_id(account["id"]))

    @app.delete("/account/delete")
    def cancel_deletion(request: Request):
        account = require_account(request)
        if account is None:
            return error(401, "unauthorized", "未认证")
        scheduled = account["deletion_scheduled_at"]
        if scheduled:
            # 宽限终点之后：账号视为已删除，撤销无效
            deadline = datetime.fromisoformat(scheduled.replace("Z", "+00:00"))
            if datetime.now(timezone.utc) > deadline:
                return error(409, "deletion_expired", "已过宽限期，账号已删除")
        db.set_deletion(account["id"], None)
        return profile(db.account_by_id(account["id"]))

    return app


app = create_app()

# IFC Cam 服务端（计划 E）

本目录是账号与云同步服务端的契约与实现位置。`openapi.yaml` 是唯一真源：
路径、方法、请求/响应 schema、错误码、鉴权头都以它为准；服务端实现逐字对齐。

## 现状（2026-10-22，待办清单 E3 口径）

- 客户端代码先行完成（`ios program/IFC Cam/IFC Cam/Sync/`），接口全部就绪。
- 服务端实现已落地：`app/main.py`（FastAPI，逐端点对齐 `openapi.yaml`）、
  `app/security.py`（stdlib HS256 JWT / refresh 轮换 / 验证码 / 兑换码）、
  `app/db.py`（SQLite 存储层）。本地可跑，契约测试 31 项全绿。
- **部署与真实联调后置**：生产 Apple JWKS 验证、StoreKit JWS 证书链验证、
  邮件发送通道均为 stub/打印，部署任务再替换（契约不变）。

## 本地运行

```bash
pip install -r requirements.txt   # 或使用仓库 .venv（已含全部依赖）
IFC_DEV_MODE=1 uvicorn app.main:app --port 8000   # 在 server/ 目录下
```

契约测试（TestClient 全覆盖，仓库根目录执行）：

```bash
.venv/bin/python -m pytest server/tests/ -q
```

环境变量：

| 变量 | 用途 |
| --- | --- |
| `IFC_DEV_MODE` | `1` = 开发模式：邮箱验证码在响应里带 `devCode`；Apple/JWS 接受可配置 stub |
| `IFC_ADMIN_TOKEN` | 管理端兑换码端点的静态令牌（`X-IFC-Admin-Token`） |
| `IFC_JWT_SECRET` | JWT 签名密钥 |
| `IFC_APPLE_STUB_TOKEN` | 开发模式下视为合法的 Apple identityToken 值 |
| `IFC_IAP_STUB_JWS` | 开发模式下视为合法的 StoreKit signedTransaction 值 |
| `IFC_DB_PATH` | SQLite 文件路径（默认 `ifc-server.sqlite`；`:memory:` 不落盘） |
| `IFC_FREE_CAP_BYTES` | free 档配额（默认 200MB 占位口径，上架前由产品定夺） |

## 设计注记（契约之外的语义）

- **游客模式**纯客户端：无账号、不触网；账号是自愿增强（Apple / 邮箱可互绑）。
- **同步手动单选**：客户端挑选卷/照片后才上传；无自动后台同步。
- **对象模型**：`roll`（卷快照 JSON：卷字段 + 帧清单 + 引用照片 uuid）、
  `photo`（原图字节）、`rendered`（成片字节）。字节对象带 `contentHash`（sha256）。
- **冲突**：last-writer-wins by (version, deviceOrigin 字典序决胜)；
  同版本 tombstone 恒胜 update；tombstone 版本更高时胜过一切低版本 update。
- **配额**：账号内未删除对象按 `contentHash` 去重计 `usedBytes`；
  上传已存在内容增量 0；删除只在引用归零时回收（按差额记账）。
  客户端 `Sync/QuotaLedger.swift` 镜像同一算法并有单测。
- **套餐**：`free`（游客/默认）/ `standard`（¥6/月，20GB）/ `pro`（无损原底权益）。
  IAP 产品 id：`top.ifccam.app.plan.standard.monthly`、`top.ifccam.app.plan.pro.monthly`。
- **兑换码**（E4）：格式 `IFC-XXXX-XXXX-XXXX`，字母表为 Crockford-ish base32
  （去掉 `0/O/1/I/L` 防误读）；生成/查验/撤销走管理端静态令牌。
- **注销宽限**：`POST /account/delete` 排期，`deletionScheduledAt` = 宽限终点（7 天）；
  期内 `DELETE /account/delete` 撤销；逾期后账号与数据清除。
- **手机号验证码**不实现（未来候选）；**iCloud 同步**不实现（后补）。

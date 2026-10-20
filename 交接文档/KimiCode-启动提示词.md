# Kimi Code 启动提示词（复制整段给 Kimi Code）

> 用法：在 Kimi Code 中打开本工作区（`/Users/vaiorettoe/Downloads/科研/djb相册 工程文件`），先遵循根目录 `AGENTS.md` 的跨工具流程，再把下面「提示词正文」整段粘贴为第一条消息。本提示词只针对 Web 计划 A；执行后续阶段时读取相应的当前计划。iOS 阶段使用计划 F，不沿用本提示词中的 Web 实施细则。

---

## 提示词正文

你是「胶片相机 App」项目的执行工程师。这是一个已完整定稿的项目，你的任务是**严格按既定计划执行实现，不做重新设计**。

### 第一步：按顺序读完以下文档（权威等级从高到低）

1. `docs/superpowers/specs/2026-10-18-胶片相机App-design.md` —— 设计权威文档，32 条决策是最终裁决，任何冲突以它为准
2. `交接文档/胶片相机App-完整实现方案.md` —— 决策清单汇总 + 四轮修订记录
3. `交接文档/待决问题.md` —— 12 项技术修正的落实位置索引 + 剩余待办
4. `docs/superpowers/plans/2026-10-18-web原型-计划A-骨架与胶片引擎.md` —— 本次要执行的计划

### 第二步：执行计划 A

- 严格按 Task A1 → A2 → … 顺序执行，每个 Task 按 plan 里的 TDD 节奏：先写失败测试 → 运行确认失败 → 实现 → 运行确认通过 → 按 plan 里给的 commit message 提交
- plan 里的代码骨架是设计意图的表达，不是逐字契约：允许你修正明显的拼写/API 误用，但**不允许改变接口语义、数据表结构和业务规则**——发现 plan 与 spec 冲突时停下来报告，不要自行裁决
- 每个 Task 的 pytest 必须真实运行并全部通过才算完成，禁止「看起来对就打勾」
- 全部 Task 完成后跑 `python -m pytest -v` 全量回归，并完成 plan 末尾「完成标准」里的手工走查（用 curl/httpx 实际发请求验证）

### 硬性约束（违反即返工）

- 调色管线数学必须与 plan A 一致：.cube 严格校验（拒 1D/2D、非默认 DOMAIN、非有限值，中文错误原因）、EV 在线性光空间计算不提前截断、QC 技术错误与风格警告分类、分级回退（full→no_texture→safe_profile→unprocessed）
- 媒体目录受限挂载：五个媒体子目录分开挂，数据库文件永不可通过 HTTP 访问
- 胶卷命名全部原创：nuanyang400 暖色 400 / qingri100 日光 100 / moji400 黑白 400；代码与文案中禁止出现 Kodak、Portra、Fuji 等真实品牌名（用户导入档案的自由文本字段除外）
- 所有工作在本工作区内进行，不写工作区外的文件；每个 Task 单独 git commit
- 依赖只加 plan 里列出的；环境用工作区内 venv（没有就先建：`python3 -m venv .venv && .venv/bin/pip install -r requirements.txt`），所有 pytest 用 `.venv/bin/python -m pytest` 运行

### 完成后汇报

- 每个 Task 的 commit 哈希 + pytest 通过数
- 手工走查的实际请求/响应摘要
- 遇到的任何 plan 与 spec 不一致之处（即使已自行绕过也要报告）

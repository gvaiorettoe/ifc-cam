# 胶片相机 App · 完整实现方案（交接与外部审阅版）

> **文档用途**：项目交接与外部审阅（Kimi Code 执行开发 / GPT 等外部模型审阅）。本文档自包含项目全部决策、架构、数据模型、API 目录与实施路线；逐任务的完整代码级实施计划在 `docs/superpowers/plans/` 五份计划文件中（A–E，共约 23 万字符，含全部可执行代码与测试）。
>
> **版本**：v1.0 · 2026-10-18 · 状态：待外部审阅
> **阅读顺序建议**：§1 决策表（权威清单）→ §3 架构 → §5 数据模型 → §6 API → §8 实施路线

---

## 0. 一句话定义

文艺小清新风格的胶片相机 + 相册 App：两大拍摄模式（普通模式所见即所得 / 胶片模式完整模拟真实胶片流程），配完整相册体系（时间流、旅拍、地图、胶卷册），先 Web 原型验证算法与交互，后转 iOS 原生素材上架 App Store。

---

## 1. 已确认关键决策清单（权威，26 条）

| # | 决策点 | 结论 |
|---|---|---|
| 1 | 平台路线 | 先做 Web 原型验证，后转 iOS 原生（Swift/SwiftUI）上架 App Store |
| 2 | 实况照片 | 静态帧 + 前后 3 秒短视频都调色；Web 用「照片 + 3 秒循环视频」近似，iOS 换真 Live Photo |
| 3 | 胶片模式曝光 | 点按对焦联动测光的自动曝光 + EV ±3 手动补偿滑杆；ISO 按胶卷锁死 |
| 4 | 导入真实胶卷 | 整卷导入（≤36 张、可排序、导入即封卷）；导入件不调色，只做齿孔+序号包装 |
| 5 | 数据存储 | **分级存储 waterfall**：本地必存 → iCloud 同步（可选，空间不足降级提示）→ 自建云付费存储；用户可调优先顺序 |
| 6 | 旅拍 | 手动创建为主 + 智能检测建议（连续异地拍摄时建议建旅行） |
| 7 | 胶卷清单 | 彩色 10 款 + 黑白 2 款，两模式共用同一套调色库；支持用户导入 .cube 自定义胶卷 |
| 8 | 普通模式存储 | 非破坏性：存原图 + 滤镜参数，事后可换滤镜/去滤镜；胶片模式成片封卷定影不可改 |
| 9 | 主题 | 奶油胶片（浅）/ 暗房（深）/ 跟随系统（默认）；用户可自定义强调色 |
| 10 | 半格排版 | 照片文字默认各占一半；**照片永远保持原始比例完整显示**，文字区弹性伸缩 |
| 11 | 卷内浏览 | 横向拉卷：画格同高、宽度随照片比例，齿孔在上下两边，序号固定不可乱序 |
| 12 | 屏幕方向 | 拍摄页横屏底栏转侧边；选卷页锁竖屏；其余自适应（§7.1） |
| 13 | 过片扳手 | 胶片模式每拍一张必须拨扳手过片才能拍下一张（§7.2） |
| 14 | 冲扫 | 不做人为延时，封卷后立即后台处理，显示真实进度 |
| 15 | 灵动岛 | 冲扫进度 Live Activity + 余量常显 + 未过片提醒 + 录音联动（iOS 阶段） |
| 16 | 震动 | 快门/棘轮/拒绝/成功全套 Haptics |
| 17 | 侧边拍摄键 | iPhone 16+ Camera Control：轻按对焦、重按拍照、滑动切焦段 |
| 18 | 焦段 | 13/24/35/50/70/85/105/200 全模式；按机型能力动态隐藏画质不可接受的焦段 |
| 19 | 胶片模式功能清单 | 闪光灯（开/关/自动）、EV±3、半格三选一、计数、ISO 标、冲洗、过片扳手；无实况、无滤镜预览 |
| 20 | 质检回退 | 调色质检失败 → 只套 LUT 输出（跳过颗粒/光晕层），用户无感 |
| 21 | 照片存储与导出 | App 内必存；「同时写入系统相册」为用户可选开关；任意照片/整卷可事后导出（PhotoKit） |
| 22 | 地图实现 | iOS 原生 MapKit（免费无 key）；Web 原型用 Leaflet+OSM 仅验证交互 |
| 23 | 账号体系 | 自建账号：Sign in with Apple（审核强制）+ 手机号验证码 + 邮箱，三选一可互绑；游客模式完整可用本地功能 |
| 24 | 删除语义 | 删除确认附勾选「同时删除系统相册中的照片」（默认不勾，按 localIdentifier 定位） |
| 25 | 本地图片导入模式 | 复制模式（默认）/ 引用模式（参考 filmer） |
| 26 | 多语言 | 跟随系统（默认）+ 手动；首期：简中/繁中/英/日/韩 |

---

## 2. 产品功能

### 2.1 普通模式
顶栏（闪光灯、实况、半格开关，预留扩展位）→ 取景器 → 底栏三段（相册缩略图 / 快门 / 胶片模拟入口）。12 款胶卷 + 自定义 LUT 所见即所得（Web 原型：滤镜选择器内后端实时渲染预览图）；实况照片快门前后 3 秒；半格开启时拍完进入「随拍随记」——横拍上图下文、竖拍左图右文，照片比例不可破坏，支持语音转文字 / 键盘 / emoji；不开半格拍完直接入相册（非破坏性存储）。

### 2.2 胶片模式
完整模拟真实胶片流程：**选卷**（胶卷罐横滑 + 特性卡 + 装入相机，锁竖屏）→ **拍摄**（原色取景不加滤镜、EV±3、闪光灯三态、计数 12/36 或半格 12A/12B、ISO 标）→ **过片扳手**（每拍一张必须拖拽扳手约 120°，棘轮声+震动，未过片快门拒绝）→ **半格三选一**（整格 / 双影 / 随手记：A 格拍后弹浮层，写了=一照片一文字走整格，跳过=锁定双影且 B 格永远不能补字——铁律由后端强制）→ **冲洗封卷**（确认弹窗「已拍 X/36，封卷不可继续不可修改」，拍满自动弹；后台真实处理不人为延时，进度可查；拍后不预览，冲扫后才见真容）→ **后台质检**（失败回退只套 LUT，不打扰用户）。

### 2.3 胶卷清单（两模式共用调色库）
彩色 10：Portra 400 / Portra 160 / Gold 200 / Ektar 100 / Fujicolor C100 / Fuji Pro 400H / CineStill 800T / Ultramax 400 / Velvia 100 / Ektachrome E100；黑白 2：Tri-X 400 / Ilford HP5 Plus。自定义：导入 .cube →「直接使用」（原样套 LUT，可叠加颗粒/光晕）或「适配优化」（分析响应 + 保护曲线防死黑死白）。

### 2.4 相册
时间流（按天分组 + 地点小标）/ 旅拍（手动创建 + 智能建议 + 事后补录移出）/ 地图足迹（钉点，可按旅行过滤）/ 胶卷册两级页：**胶卷架**（全 App 唯一现代拟物场景——立体胶卷盒站木层板、最新冲扫卷拉出片头、毛玻璃 chrome）→ 卷内横向拉卷（画格同高宽度随比例、序号 1·2·3 固定、随手记帧图文并排）。导入真实胶卷：档案字段三组（卷信息/拍摄/冲洗，全可空）+ ≤36 张可排序选片。胶片模式原始底片存普通相册，调色成片只在胶卷册按卷查看。

---

## 3. 架构

```
浏览器前端（原生 ES Modules，零构建工具链）
  取景 getUserMedia · 全部界面 · hash 路由 · 调色永远不在前端
────────── REST API（JSON + multipart 文件）──────────
FastAPI 后端（纯 Python 单体）
  ├ film-engine 胶片模拟引擎（纯函数管线）
  │   曝光映射(EV) → 色彩科学(LUT+曲线) → 质感(颗粒/光晕) → 质检(回退只套LUT)
  ├ rolls 过片状态机（纯逻辑，不碰 IO，可穷举单测）
  ├ auth 账号（验证码登录 / Apple 验签 / JWT）
  ├ cloud 存储分级与同步（BlobStore 抽象：本地磁盘 ↔ OSS/COS/S3）
  └ store 数据层：SQLite（元数据）+ 文件系统（原图/成片/视频/缩略图）
```

**核心设计原则**：引擎纯函数可单测；胶卷参数纯数据（每卷一个 YAML + .cube，加新胶卷不改代码）；前端零业务逻辑（计数/封卷/半格铁律全在后端）；调色只在后端/原生层发生；随机性（颗粒）可种子复现。

**iOS 移植策略**：胶卷调色参数（LUT/曲线/颗粒配方）为纯数据直接迁移；.cube 由 Core Image 的 CIColorCube 原生支持（移植零损耗）；Python 引擎作为算法参考实现用 Swift/Metal 重写。

---

## 4. 胶片模拟引擎（四层管线，每层纯函数）

| 层 | 职责 | 关键参数（YAML 纯数据） |
|---|---|---|
| 1 曝光映射 | EV 补偿（+1 EV = 亮度 ×2）+ 分段线性响应曲线 | ev_bias, curve |
| 2 色彩科学 | 3D LUT（.cube 标准格式，三线性插值） | lut_file |
| 3 质感叠加 | 程序颗粒（低分辨率噪声上采样成结块，阴影处更重，种子可复现）+ halation 红光晕（CineStill 800T 默认开） | grain_strength/size, halation_* |
| 4 质检 | 亮度漂移/死白死黑占比检查；失败 → 重跑 1+2 层输出（跳过质感层），记日志不抛错 | — |

图像内部表示：`numpy.float32`，`(H, W, 3)`，值域 `[0,1]`，RGB。实况视频逐帧走同一管线（异步任务 + 进度）。

---

## 5. 数据模型（SQLite，关键表）

- **photos**：id / file_path / rendered_path / created_at / lat / lng / location_name / orientation / mode（normal / film_raw / imported）/ film_id / live_video_path / note / trip_id / user_id
- **rolls**：id / name / kind（shooting / imported）/ film_id / capacity=36 / shot_count / status（shooting / developing / developed）/ 过片状态列（current_seq, current_slot, pending_advance, half_enabled）/ 导入档案九字段（film_stock, film_info, format, camera, shoot_started_at, dev_process, dev_machine, dev_lab + developed_at）/ user_id
- **frames**：id / roll_id / seq（1..36 永不重排）/ photo_id / half_type（full / twin / note / pending）/ half_slot（A/B）/ note / ev（每张独立曝光补偿，冲洗时使用）
- **trips** / **users**（apple_sub/phone/email 三唯一、plan、quota_bytes、used_bytes、status 含 7 天注销宽限）/ **verification_codes** / **refresh_tokens** / **cloud_meta**（同步元数据，user+kind+local_id 主键）

**三条铁律**：① 原图永不改（删除是唯一例外，且为用户显式意图）；② 胶片成片封卷后文件级只读；③ 缩略图/调色缓存可随时从原图重建。文件布局：`data/{originals, rendered, live, rolls, thumbs, luts, films, cloud}`。

---

## 6. API 目录（FastAPI，共 30+ 端点）

| 域 | 端点 | 说明 |
|---|---|---|
| 拍摄 | `POST /api/photos` | 普通模式拍照：存原图→调色→质检→入库；支持 live 视频、film_id 表单字段 |
| | `GET /api/films` · `POST /api/films/custom` | 胶卷列表（自带/我的分组）· .cube 上传（direct/optimized） |
| | `POST /api/preview` | 滤镜选择器预览：调色返回 PNG，不落盘 |
| 胶卷 | `POST/GET /api/rolls` · `GET /api/rolls/{id}` | 开卷（锁 ISO）/ 列表（胶卷架）/ 详情（带帧） |
| | `POST /api/rolls/{id}/shoot` | 胶片模式拍照：只存原图不调色；409 未过片/拍满/封卷 |
| | `POST /api/rolls/{id}/advance` | 过片：返回行程 full/half、新计数、roll_full |
| | `PATCH /api/frames/{id}/note` | 随手记：铁律——只有 pending 的 A 格能写 |
| | `POST /api/rolls/{id}/develop` · `GET /api/tasks/{id}` | 冲洗封卷（幂等，逐张带 EV 调色）· 真实进度 |
| | `POST /api/rolls/import` | 整卷导入：档案九字段 + ≤36 张 + order 排序，不调色即封卷 |
| 相册 | `GET /api/photos?group_by=day` · `GET /api/photos/geo` · `GET /api/photos/{id}` | 时间流 / 足迹点 / 详情 |
| | `POST /api/photos/{id}/film` · `PATCH /api/photos/{id}/note` · `DELETE /api/photos/{id}` | 非破坏性重调（仅 normal 模式）/ 文字 / 删除（文件+行） |
| | `POST/GET /api/trips` · `POST /api/trips/{id}/assign` · `GET /api/trips/suggest` | 旅拍 CRUD / 归入移出 / 智能建议 |
| 账号 | `POST /api/auth/code` · `POST /api/auth/login` · `POST /api/auth/apple` | 验证码（限频 1/分、10/日、一次性）/ 登录 / Apple JWKS 验签 |
| | `POST /api/auth/refresh` · `GET /api/auth/me` · `POST /api/auth/claim` | 刷新 / 当前用户 / 认领游客数据 |
| | `POST /api/auth/close` · `POST /api/auth/reopen` | 注销（7 天宽限）/ 撤销 |
| 云 | `POST /api/cloud/upload` · `GET /api/cloud/file` · `GET /api/cloud/usage` | 上传（超配额 402、路径穿越防护、用户隔离 404） |
| | `POST /api/sync/push` · `GET /api/sync/pull` | 同步（本期 last-write-wins，iOS 阶段细化冲突策略） |
| | `POST /api/billing/verify` · `GET /api/billing/plans` | IAP 收据校验（dev 桩 + 生产 App Store Server API）/ 套餐 |

错误约定：业务规则冲突 409；参数错误 400；未登录 401；配额/收据 402；不存在或越权 404；限频 429。

---

## 7. 交互细则（摘要）

- **§7.1 方向策略**：拍摄页横屏底栏转右侧（仿 iPhone）；随拍随记/拉卷/相册/地图/导入横屏自适应；选卷锁竖屏；全部避开 safe-area（灵动岛/刘海）
- **§7.2 过片时序**：快门→黑屏 0.2s+快门声→不预览→快门锁死扳手呼吸发光→拖拽 120°（棘轮声+每齿震动）→弹回+齿孔走格动画→计数+1→解锁；未过片按快门=轻晃+双短震。行程：随手记=整格；双影 A→B、B→下一张 A 各半格
- **§7.3 半格铁律（后端强制）**：只有底片第一格能写文字；第一格跳过 → 第二格永远纯照片
- **§7.4 Haptics**：快门=干脆中等；扳手=每齿轻震+到位重震+弹回收尾；未上弦=双短震；封卷/冲扫完成=成功震动
- **§7.5 iOS 联动**：MapKit（地图）/ PhotoKit（Live Photo、写系统相册、PHPicker 导入选片）/ AVFoundation+Core Image（CIColorCube 吃 .cube、GPU 实时）/ Speech（随手记语音）/ Share Sheet / App Intents+Siri / WidgetKit 小组件（余量）/ BackgroundTasks+本地通知 / 灵动岛 Live Activity / Camera Control（iPhone 16+）
- **§7.6 账号与云**：登录三选一可互绑、游客完整可用；存储 waterfall 本地→iCloud→自建云；删除勾选同步删系统相册；导入复制/引用双模式。合规：ICP 备案、短信资质、个保法告知、注销通道

---

## 8. 实施路线（五份代码级计划，按序执行）

| 计划 | 文件 | 内容 | 状态 |
|---|---|---|---|
| A | `docs/superpowers/plans/2026-10-18-web原型-计划A-骨架与胶片引擎.md` | 项目骨架、胶片引擎四层管线、数据层五表、拍照调色 API（9 个 Task，TDD） | 待执行 |
| B | `…计划B-胶卷业务.md` | 过片状态机纯逻辑、开卷/拍摄/过片/随手记 API、冲洗后台任务、整卷导入、自定义 LUT（7 个 Task） | 待执行 |
| C | `…计划C-前端界面.md` | 相册/旅拍/预览/重调 API + 全部前端界面（10 个 Task：骨架/普通模式/随拍随记/选卷/胶片模式/胶卷架/拉卷/相册/导入/走查） | 待执行 |
| D | `…计划D-打磨与收尾.md` | 设置页、主题（跟随系统+自定义强调色）、五语言 i18n、横屏适配、动效音效、删除照片、缩略图性能（6 个 Task） | 待执行 |
| E | `…计划E-账号与云同步.md` | 验证码登录 + Apple 验签 + JWT、存储分级与同步 API、IAP 订阅配额、注销合规（5 个 Task） | 待执行 |

每份计划：自包含、TDD（先写失败测试再实现）、每 Task 独立提交、头部有交接说明要求先读设计文档。执行工具：Kimi Code（superpowers:subagent-driven-development 或 executing-plans）。

**阶段路线**：A→B→C→D = Web 原型完整可演示 → E 账号云端 → iOS 原生重写（SwiftUI，接同一套 API，调色参数纯数据迁移）→ App Store（合规清单先行：ICP 备案/短信资质/隐私政策）。

---

## 9. 风险与待办

| 项 | 说明 |
|---|---|
| ⚠ 胶卷罐视觉重绘 | 概念图写实度仍不满意，实现阶段用矢量插画/AI 贴图重绘（保留配色气质，不复制商标） |
| LUT 制作 | 12 款胶卷首批 LUT 需真实胶片扫描样片做色彩匹配——算法阶段最大工作量 |
| Web 摄像头限制 | 无 RAW/真实况/真闪光；取景画质低于真机——仅验证逻辑与算法 |
| 同步冲突 | 计划 E 为 last-write-wins 简化版，iOS 多设备阶段需细化（帧序号铁律天然规避大部分冲突） |
| 合规成本 | 国内上架需 ICP 备案、短信主体资质、个保法合规、苹果开发者年费 |
| 版权 | 胶卷罐/界面不复制真实商标图形，仅保留配色气质 |

---

## 10. 给外部审阅者（GPT 等）的审阅建议

1. **架构合理性**：纯函数引擎 + 状态机抽离 + 前端零业务逻辑的分层是否有盲点？
2. **数据模型**：frames/photos 分离、half_slot 槽位模型能否覆盖全部半格场景？同步元数据 cloud_meta 设计是否足够演进？
3. **安全**：验证码限频、JWT、越权 404、blob 路径穿越防护是否有遗漏？Apple 验签流程是否正确？
4. **胶片模拟保真度**：四层管线（EV→LUT→颗粒/光晕→质检）相对真实胶片扫描流程缺什么？
5. **iOS 移植**：.cube→CIColorCube、状态机→Swift、同步→CloudKit+自建云的迁移路径是否有坑？

---

*附：设计权威文档 `docs/superpowers/specs/2026-10-18-胶片相机App-design.md`（决策表原始出处）；视觉参考 `docs/superpowers/specs/胶卷架-参考UI.png`、`参考素材/`（概念图与 filmer 参考截图）。*

---

## 修订记录

### 2026-10-18 · GPT 评审一轮修订

依据 `交接文档/胶片相机App可行性与交互评审.md`，用户已裁定 6 项并回写设计文档：

- **决策 #1（12A）**：路线改为 Web 交互样机 → iOS 技术小样提前 → iOS 完整版；计划 A–E 待重排
- **决策 #3（4A）**：胶卷 ISO 仅作风格/颗粒参数，相机始终自动曝光 + EV±3，不锁真实 ISO
- **决策 #5（7 修订）**：本地必存 + 用户手动单选同步服务（iCloud 或自建云），不做自动瀑布切换；自建云为主要付费点
- **决策 #7 + #28（10A）**：首版 3 款精调胶卷（样片盲测后发布），完整 12 款作为订阅解锁内容陆续开放
- **决策 #23（9B）**：首版做全三种登录（Apple / 手机号 / 邮箱）+ 游客模式
- **决策 #27（11A）**：胶卷名称与包装全部原创化，不使用真实品牌
- 已落实的事实修正：大陆佣金 25%/12%、实况总时长约 3 秒、灵动岛时限、权限按场景申请、App 备案

**剩余 5 项待决问题与 12 项技术修正清单见 `交接文档/待决问题.md`**，用户说「处理剩余问题」时继续；计划 A–E 重排在待决问题裁定后一次性进行。

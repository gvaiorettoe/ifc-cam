# 进入 iOS 开发前置验收记录

> 建档：2026-10-19；最近复核：2026-10-21（新增原生模拟器回归与真机安装记录，见文末）。执行依据：`docs/superpowers/plans/2026-10-19-iOS开发前置工作-计划G.md`。本文件记录已执行的验证与剩余关口；未标记通过的任务仍待验收。
>
> **2026-10-20 全量复核（Kimi Code）**：按计划 G 逐项复跑——pytest 142/142、`node --test tests/js/*.test.mjs` 16/16、`e2e_walkthrough.py` 43/43；四组浏览器 QA 在 8766 隔离库重建种子数据后复跑全过（shelf-states 5/5、zoom-freeadvance 6/6、c1-c3-fixes 4/4、i18n-matrix 110 态 0 问题 0 运行时错误）；G4 基准包复跑 41/41 文件逐字节一致（含 manifest，numpy 2.5.4 / pillow 13.0.0 / Python 3.14.6）；`gen_locale_mapping.mjs` 重生成与已提交版本零差异（263 键）。新发现并修复一处 G3 缺陷（G3-2）；G4 文档补强三处（G4-1/2/3）；设计文档 §2 与已实施胶卷架方案的口径差异记入 G2-1 待用户决定。真机浏览器（内置 Chromium，iPhone 14 Pro 393×852 视口）抽查首页/胶卷架/图库/设置页渲染正常，截图在 `交接文档/2026-10-20-G5浏览器复核/`。

## 运行基线

| 项目 | 实际值 / 证据 |
| --- | --- |
| Git 提交与未提交变更 | 最新：`ef6a7cd`（G1 修复）→ `7661dad`（并行会话界面工作）→ `313c934`（交接证据）→ `0e3f379/4f0355b/13f1ebd`（C1–C3）→ `ac05a94`（W3 证据）→ `82a1f7f`（G2/G3 矩阵）→ `1e3503f`（G4 复跑）→ `d0f367e`（G5 续冲）→ `5fb25c4`（FMT 格式适配）；用户参考照片（`参考素材/*.HEIC`）与 `data/` 不入库 |
| Web 启动命令和环境 | Python 3.14.6，`.venv/bin/python -m uvicorn app.main:app`；用 `APP_DATA_DIR=/private/tmp/djb-ui-u1-u6` 隔离测试数据 |
| 测试命令与结果 | `APP_DATA_DIR=/private/tmp/djb-g5-pytest .venv/bin/python -m pytest -q`：142 通过、1 条依赖弃用警告（2026-10-20 Kimi Code 复跑）；`node --test tests/js/*.test.mjs`：16 通过；`.venv/bin/python scripts/e2e_walkthrough.py`：43 通过、0 失败（本机端口需允许绑定）；QA 浏览器脚本（8766 隔离库）：`20261020-zoom-freeadvance.cjs` 6/6、`20261020-c1-c3-fixes.cjs` 4/4、`20261020-shelf-states.cjs` 5/5、`20261020-i18n-matrix.cjs` 110 态 0 问题（同日二次复跑结果相同，种子命令清单存于复跑记录） |
| 浏览器、视口、操作系统 | Codex 内置浏览器，macOS；U 阶段测试 320/375/390/430/488px，五语言图库分类（空状态），明暗主题尚未齐全 |
| 验收负责人和日期 | Codex 2026-10-19 建档；Kimi Code 2026-10-20 补齐 G1–G5 证据 |

## 任务账本

状态只用“待执行 / 进行中 / 通过 / 未通过 / 阻断”。“通过”须附可重跑命令、测试输出或截图/录屏路径。

| 任务 | 当前状态 | 已有内容（待复验） | 验收证据 | 未通过项 / 下一步 |
| --- | --- | --- | --- | --- |
| G0 基线 | 通过 | 设计文档、待办清单、Web 代码 | 版本、环境、隔离数据与测试命令见上；旧 E2E 断言按当前 Web 本地删除语义修正后 43/43 | 工作树有既存未提交修改，接手时须保留 |
| W2 变焦 | 通过（Web 范围） | `app/static/js/camera-zoom.js`、`app/static/js/camera-frame.js`、`tests/js/camera-zoom.test.mjs`、`camera-frame.test.mjs` | JS 变焦/裁切 8/8；QA 脚本实测：普通 4x 与胶片 2x 成片=预览同一中心裁切，0.5x 全幅不虚构；吸附锚点读数显示标称焦段（100mm 不再显示 96mm） | 双指捏合的真实触控手感与真机镜头切换归计划 F |
| W3 胶卷架功能 | 通过（Web 范围） | `app/static/js/pages/shelf.js` | 三标签/置灰进度/完成翻篇/导入卷/超长卷名溢出检查：`scripts/qa-ui/20261020-shelf-states.cjs` 5/5，证据 `交接文档/2026-10-20-G1胶卷架状态验收/`；此前已有 320px 七卷两页、搜索与列表实测 | 跨页拖动排序的触屏手感归计划 F |
| W4 拉卷 | 通过（Web 范围） | `app/static/js/pages/strip.js` 的缩略导航、跳编号和单张放大 | E2E 三帧序号/URL/文字 43/43；真浏览器已验证点照片进入全屏、关闭及跳到第 1 格；G3 版式矩阵覆盖拉卷页五语言×两主题；拍摄中卷潜影边界由 W10 验收测试覆盖 | 缩略带拖动的触控手感归计划 F |
| W8 体验卷与轻量过片 | 通过（Web 范围） | 12 格虚拟卷、默认关闭的免过片设置 | `tests/api/test_free_advance.py` 含 24 拍双影逐拍断言；QA 脚本实测：免过片下 A/B 位置与计数逐拍同步、拍满自动弹冲洗确认、满卷再拍 409 被拒（`免过片-拍满24张-390.png`） | 点按/拖动扳手并存的移动端手感归计划 F |
| W10-lite 主路径边界 | 通过（Web 范围） | 状态机与 API | Python 全量 142/142，E2E 43/43；QA 脚本实测：未过片退出再进入计数/扳手/快门锁定准确恢复且拒绝拍摄不丢张；默认模式 12 格拍满过片后自动弹冲洗确认、取消不越界（`默认模式-拍满12格-390.png`） | 36A/36B 页面路径录屏可与真机走查合并到计划 F |
| U1–U6 界面精修 | 通过（Web 范围） | 限定改动已实施；U3 键盘选片和 U1 窄屏线稿在 2026-10-20 补齐 | `交接文档/UI交互审查与待批准清单.md`；五语言×双主题截图 20 张；320/375/390/430px 布局矩阵 80/80；有照片的长按/拖选/键盘选择；U4 浏览器录屏；JS 16/16 | 真机拇指、双指和相机硬件表现归计划 F；设置页候选 C1 已按用户规则实施（0e3f379） |
| G2 胶卷盒视觉 | 通过（Web 范围） | 原创 DOM/CSS 纸标罐、接罐片头、层板接触阴影；用户已在 A/B 同视口明暗对照后选择 A | `交接文档/胶卷盒视觉方案.md`、改前截图及 A/B 明暗图；`交接文档/2026-10-20-G3五语言版式/` 胶卷架五语言×两主题含导入/自定义罐与长卷名省略；`2026-10-20-G1胶卷架状态验收/` 有置灰进度与分页 | 用户最终视觉确认后可关单；实体罐 3D 渲染素材是已知搁置项 |
| G3 五语言 | 通过（Web 范围） | 263 键五语言一致（`node scripts/gen_locale_mapping.mjs` 可重生成，2026-10-20 重跑零漂移）；前端位置、日期、数字与英文单复数随所选语言生成 | `交接文档/多语言键与文案映射.md` 263/263；`2026-10-20-G3五语言版式/` 110 态（11 页×5 语言×2 主题）自动溢出扫描 0 问题、0 运行时错误；硬编码扫描发现 `<title>`/`<html lang>` 两处未本地化并已修（G3-2，浏览器实测切语言/刷新/回切）；后端中文错误直透为样机既定口径 | 放大字号（Dynamic Type）与真机字体回退归 iOS 阶段；后端错误文案当前仅简中（Web 样机既定口径） |
| G4 Web→iOS 基准 | 通过 | 10 张原创合成输入、每款 10 张输出，SHA-256 清单、可重跑脚本、状态映射、计划 F 管线次序修正 | 2026-10-20 两次复跑均为 10 输入 + 30 输出 + manifest 共 41 文件 SHA-256 逐字节一致（profile sha 变化仅为展示名决策）；`交接文档/iOS基准/manifest.json`、`scripts/build_ios_reference.py`、`交接文档/iOS前置交接清单.md`（已补容差定义与恒等 LUT 占位说明） | F2 真实场景/肤色样片授权与跨平台颗粒容差仍待定（待用户） |
| G5 集成回归 | 通过（Web 范围） | API/JS/E2E 无失败；接口失联与重试恢复、冲扫中断重启续冲、资源加载失败占位均有证据 | pytest 142/142；JS 16/16；E2E 43/43；QA 脚本三组全过；`test_develop_resumes_after_restart_with_partial_progress`；`G5-缩略图加载失败占位-390.png`；静态资源全站 556KB | 真机性能与后台行为不外推 |
| G6 交接关口 | 待用户确认 | 交接清单、计划 F、验收记录、格式矩阵、基准包均已更新并可重跑 | 本记录；`交接文档/iOS前置交接清单.md`；`交接文档/格式支持矩阵.md` | 证据已齐（Web 范围）；是否进入计划 F 由用户最终决定 |

## 问题与决策记录

| 编号 | 问题或变更 | 重现步骤 / 依据 | 决定与处理阶段 | 状态 |
| --- | --- | --- | --- | --- |
| G0-1 | 旧 E2E 断言要求删除弹窗包含“同时删除系统相册”，当前 `album.js` 删除确认只删 Web 数据；系统相册由 iOS 阶段处理 | 初次 E2E 42/43；修改断言后 43/43 | `scripts/e2e_walkthrough.py` 检查 Web 删除语义；原生双结果保留在计划 F/完整版 | 已处理 |
| G5-1 | 首次全量 E2E 在受限环境无法绑定本地 8123 端口 | 首次 25 秒未就绪；允许本机端口后同脚本 43/43 | 不属于产品代码缺陷 | 已处理 |
| G5-2 | 预览服务在开发会话结束后停止，首页“胶卷模式”先请求 `/api/rolls`，失败时没有页面反馈 | 2026-10-20 用户报告；本机 8765 无监听，API 无法连接 | 已恢复本地服务；首页请求失败进入选卷错误页，选卷页可重试；`scripts/run_preview.sh` 与 `AGENTS.md` 记录启动方法 | 已处理；真机/其他工具启动前仍需确认服务 |
| G1-1 | 变焦只放大预览，保存照片仍是未变焦画面 | 2026-10-20 G1 复核发现；成片 drawImage 未裁切 | 新增 `camera-frame.js` 中心裁切（`cameraCrop`/`drawCameraFrame`），普通/胶片两页及实况录像同一裁切；QA 脚本以 drawImage 源矩形为证 | 已处理 |
| G1-2 | 免过片模式下过片响应缺 `current_seq`/`current_slot`，半格位置与满卷提示不同步 | 免过片连拍计数不回退、拍满不弹冲洗确认；过片后计数停在上次位置 | shoot/advance 响应统一带下一机位字段与 `roll_full`；前端逐拍刷新计数、扳手与快门锁定；`test_free_advance.py` 24 拍断言 + QA 实测 | 已处理 |
| G1-3 | E2E 字典对齐检查把 en.js 单引号值里的 `Flash:` 误识别为 key | `e2e_walkthrough.py` 报「五语言字典 key 完全对齐」失败，实际五语言 263 key 对齐 | `extract_keys` 增加单引号字符串抹除；脚本修复，非产品缺陷 | 已处理 |
| G1-4 | 变焦读数在锚点显示等效换算值（4x 显示 96mm）与胶囊标称 100mm 不一致 | 点击长焦胶囊后读数与胶囊文案不符 | 吸附锚点时读数显示该档标称焦段（13/24/48/100/200），锚点间仍按 24mm 等效换算；JS 测试覆盖 | 已处理 |
| G1-5 | 整卷导入中途遇到无法解码的文件会留下半成品胶卷；EXIF 旋转照片入库后躺倒；无法解码时 500 无提示 | FMT2 审计发现 | 导入先逐枚预校验、失败整体拒绝并兜底回滚；五处解码点统一 EXIF 转正 + 中文 400；`test_import_rollback_leaves_no_partial_roll` 等覆盖 | 已处理（5fb25c4） |
| G1-FMT1 / G1-FMT2 | LUT 与照片格式支持矩阵 | 计划 G 2026-10-20 补充 | `.cube` 变体兼容 + `.3dl` 入库（统一转 .cube）；照片 JPEG/PNG/TIFF/WebP/AVIF 通过、HEIC/RAW 明确 400；矩阵与 Web/iOS 分列见 `交接文档/格式支持矩阵.md` | 已处理（5fb25c4）；.spi3d/Hald CLUT 扩展待用户决定 |
| G3-2 | `<title>胶片相机</title>` 与 `<html lang="zh-CN">` 硬编码，切语言不跟随 | 2026-10-20 复核硬编码扫描发现；五语言下标题恒为中文 | `applyLanguage()` 增加 `document.title = t("appName")` 与 `documentElement.lang = localeTag()`；`main.js route()` 每次路由同步；设置页补 `applyLanguage`。真浏览器实测：切 English 标题变 Film Camera、刷新保留、切回简中即时恢复；JS 16/16、i18n-matrix 110 态复跑 0 运行时错误 | 已处理 |
| G4-1 | 基准包 manifest 与交接清单缺数值像素容差定义 | 2026-10-20 G4 复核 | 交接清单补容差条款（引用计划 F：iOS vs Web mean \|Δ\| ≤ 2/255、分通道均值差 < 0.5/255；预览 vs 成片 ≤ 1/255） | 已处理 |
| G4-2 | 三款首发 `.cube` 均为恒等占位 LUT（`make_identity_luts.py`，四份文件哈希相同），色彩差异全在 YAML 曲线/颗粒/光晕 | 2026-10-20 复核 SHA-256 时发现 | 交接清单与计划 F 已注明：F2 对齐覆盖 LUT 采样路径但色彩变换浅，真实 LUT 入库后须重跑基准并更新 manifest | 已记录；真实 LUT 制作属上架前阶段 |
| G4-3 | 计划 F 过时条目：FilmProto 路径未含 `ios program/`、「bundle id 自定」、F2 对照数据写「计划 A pytest 导出」 | 2026-10-20 对照 AGENTS.md 与设计文档复核 | 计划 F 已修正：工程建入 `ios program/FilmProto/`（不建内嵌 git）、Bundle ID `top.ifccam.app` 体系（小样追加段名）、F2 对照改用 `交接文档/iOS基准/` | 已处理 |
| G2-1 | 设计文档 §2 写「抛弃纯 CSS 手绘罐、改用预渲染 3D/插画 WebP 素材」，而用户已选定的方案 A 实为 DOM/CSS 纸标罐（`can-design.css`）；`app/static/assets/cans/` 旧 WebP 仅留作设计参考，`scripts/cans-render/` 为 three.js 渲染脚手架 | 2026-10-20 复核发现文档口径落后于用户决定 | 用户 2026-10-20 最终确认就用 DOM/CSS 方案 A；设计文档 §2 与 §7 已回写（DOM/CSS 纸标罐 + 格子柜形态 + 包装方针修订），预渲染 3D 素材路线作废 | 已处理 |

## 阶段结论

**当前：Web 范围证据已齐备，关口待用户最终确认。** G1 主路径（W2/W3/W4/W8/W10-lite）通过，G2 方案 A 视觉证据齐全，G3 五语言 110 态版式 0 问题，G4 基准包复跑逐字节一致，G5 无阻断缺陷（pytest 142/JS 16/E2E 43 + 四组浏览器 QA）。2026-10-20 全量复跑复核结论与上述一致，新增修复 G3-2（页面标题/`lang` 随语言切换）。所有结论均为 Web 样机范围，不外推 iOS 真机。剩余待用户决定：F2 真实场景/肤色样片授权、跨平台颗粒容差口径、.spi3d/Hald CLUT 是否扩展、是否进入计划 F。（G2-1 已于 2026-10-20 由用户确认 DOM/CSS 方案 A 并回写设计文档。）

> **2026-10-21 用户裁决（Kimi Code 会话）**：① 跨平台颗粒容差——随机生成即可、不追求 Web/iOS 跨平台逐像素一致，强度从简（「有一点就可以，不要太多太明显」，已回写设计文档 §4 质感叠加）；② `.spi3d`/Hald CLUT——批准扩展到主流兼容格式（已回写 `交接文档/格式支持矩阵.md`，转待实施）；③ 是否进入计划 F——已被事实超越（F1/F2 完成并 `git mv` 并入 IFC Cam 主工程）；④ 同日另批准决策 #6 旅行智能检测建议实施（已回写设计文档决策表，原待专项取消）。**仍待用户**：F2 真实场景/肤色样片授权；G2 胶卷架视觉最终确认（2026-10-21 已出示对照图，用户当日给出八条精修指示并明确 Web 端不再回改；iOS 端已按指示完成一轮精修，证据与待验证项见 `交接文档/2026-10-21-G2格子柜iOS验收/`，待用户过目动画手感后拍板）。

## 2026-10-21 原生模拟器回归与真机安装（Kimi Code）

**范围说明：** 本节为原生（iOS）范围证据，与上文 Web 范围结论分开记录；模拟器不覆盖相机硬件行为（真实曝光、Live Photo、后台冲扫时机），真机走查仍属后续任务。

**代码状态：** HEAD `d9325c1`（feat(ios): 同步首页线稿与参考布局）+ 工作区未提交改动（`CameraController.swift`、`HomeView.swift`、`MainPathUITests.swift`、`HomeViewEntryTests.swift` 等，为当日首页/拍摄线稿同步工作成果；测试对象即该工作区状态）。

**真机构建与安装：**

| 项目 | 实际值 |
| --- | --- |
| 构建 | `xcodebuild -scheme "IFC Cam" -configuration Debug -destination "generic/platform=iOS" build`：**BUILD SUCCEEDED** |
| 设备 | vaiorettoe的iPhone（iPhone 17 Pro，iOS 27.0.1，UDID 00008150-00016C5836E8C01C，已配对、开发者模式已启用） |
| 安装 | `xcrun devicectl device install app`：`top.ifccam.app` 0.1.0(1) 安装成功；`device process launch` 启动成功 |
| 签名 | 自动签名，Team `CZ8G4QYK99`，Apple Development |
| 备注 | 首次安装因设备锁屏隧道不可用失败（CoreDevice 4016），用户解锁亮屏后重试成功 |

**模拟器回归：**

| 项目 | 实际值 |
| --- | --- |
| 环境 | IFC G2 iPhone 17 模拟器（iOS 27.0，UDID 59DECD4A-35FE-42FD-A5C8-53C607D39547）；Xcode 27.1（27A9275）；macOS 27.0.1 |
| 命令 | `xcodebuild build-for-testing` 后分批 `test-without-building -parallel-testing-worker-count 1 -only-testing:"<目标>/<类>"`（`-parallel-testing-enabled NO` 在本工程会执行 0 用例，须保持并行克隆模式单 worker） |
| 单元测试 `IFC CamTests` | **15 个测试类、175 用例全部通过、0 失败**：RollStateMachine 8、EV/EVDevice/AppSettings/LanguageResolver/Localization/FilmPreviewConfiguration 20、LUTParser/GrainAndFallback/AtomicSave/FilmPaperPalette 66、HomeViewRendering/DevelopRecovery/NormalPhotoLibrary 12、PipelineParity 10、BundledFilmCatalog 59（参数化） |
| UI 测试 `IFC CamUITests` | **4 个测试类、11 用例全部通过、0 失败**：MainPathUITests 4（含普通模式拍摄→相册不崩溃）、G2InteractionTests 5（格子柜取出/减少动态效果/第七卷滚动）、HomeViewEntryTests 1、IFC_CamUITests 1 |
| 运行日志 | `/tmp/ifccam-b2.log`、`/tmp/ifccam-c1.log` … `/tmp/ifccam-c5.log`、`/tmp/ifccam-u1.log`、`/tmp/ifccam-u2.log`（临时目录，重启后需重跑生成） |

**未通过项 / 边界：** 无失败用例。相机硬件、真实曝光、Live Photo、后台行为与真机性能未验证（需真机走查）；测试日志在 `/tmp` 下为易失路径，长期留存以本记录为准。

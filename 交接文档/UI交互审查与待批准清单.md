# Web 样机 UI 与交互审查：U1–U6 执行记录

> 建档：2026-10-19；Web 复核：2026-10-20。用户已批准 U1–U6 先于 G0–G6 实施。此表保留原始提案，并记录实际修改与待验证项。Web 验收不代表 iOS 真机已验证。

## 审查边界

- 保留已成型的产品流程、导航去向、相机拍摄/封卷/冲扫语义、双主题和五语言要求。已满意的页面默认不重设计；仅修改用户批准的编号及其直接依赖。
- `apple-design` 看手势、动效和反馈；`emil-design-eng` 看组件与动效细节；`ui-ux-pro-max` 看界面层级、触控和可读性；`frontend-design` 看 Web 视觉方向；`canvas-design` 仅用于原创简笔画方案稿。skill 的通用样式和参数均须服从本项目设计文档。
- U1–U6 按本次授权实施；超出这六项的新候选仍需截图/录屏、最小范围与用户决定。

## 原始候选项与当前状态

| ID | 范围与当前证据 | 建议方案与需核对的点 | 预计改动边界 | 状态 |
| --- | --- | --- | --- | --- |
| U1 | 首页普通/胶片卡片右侧原为同类圆环 | 普通模式用取景构图，胶片模式用卷轴与胶片条；线稿不承载文字信息。 | 仅两个模式卡片的装饰；保留文案、尺寸与去向。 | Web 验收通过 |
| U2 | 图库顶栏原同时放返回、四分类、选择 | 四分类独立成行；检查 320/375/390/430px、五语言与双主题。 | 仅图库顶栏；分类和数据语义不变。 | Web 验收通过 |
| U3 | 长按选择缺少进行中反馈，键盘选择路径曾失效 | 长按描边反馈；Enter/空格在选择模式切换照片；指针点击和拖选继续由手势处理。 | 仅选择反馈与键盘路径。 | Web 验收通过 |
| U4 | 对焦进入/移动原约 260ms，锁定阴影偏重 | 160ms 位置过渡、140ms 淡入、收敛锁定反馈；检查点按、换点、长按、EV、双指冲突与减少动态效果。 | 仅对焦视觉与手势反馈。 | Web 验收通过；真实相机与真机双指待 iOS 阶段 |
| U5 | 设置、图库选择、弹层关闭及缩略图命中区偏小 | 统一到至少 44×44px，并检查相邻按钮间距。 | 只扩大命中区，不重排成熟页面。 | Web 验收通过；拇指真机体验待 iOS 阶段 |
| U6 | 首页平台字符图标与图库线稿不统一 | 设置、相册、胶卷册改成同线宽 SVG。 | 只改影响识别的首页图标。 | Web 验收通过 |

## 继续寻找其他候选的审查路径

1. 按首页→普通拍摄→胶片拍摄→选卷→胶卷架→图库/照片浏览→设置的主路径，在明暗主题与五语言下采集最新手机视口截图和短录屏。旧 `scripts/qa-ui/` 图片只作线索，不当作当前最终状态。
2. 对每页检查：信息层级、触控目标、返回路径、空/错误/加载状态、文字溢出、图标一致性、手势冲突、动效目的及减少动态效果。优先识别阻断或明显混淆，最多追加 5 个高置信候选；不要为了凑清单改成熟页面。
3. 每条新增项写源文件位置、可复现步骤、对照截图、最小修正方案与可能副作用。无法仅从代码确认的感受标“待实测”，不写成已证实缺陷。
4. 把完整候选表交给用户按编号批准；被拒绝的项标“不改”，批准项才进入方案制作和实现。每个批准项完成后单独复核 Web 主路径、两主题、五语言与相关动效。

## 用户审批记录

| 日期 | 编号 | 决定（批准/调整后批准/不改/延后） | 约束或选择的方案 | 完成证据 |
| --- | --- | --- | --- | --- |
| 2026-10-19 | U1–U6 | 批准 | 先完成 U1–U6，再做 G0–G6；其他成熟页面保留 | 代码改动与下方验收记录 |
| 2026-10-20 | C1–C4 | 批准 | 用户规则：不涉及整体流程/理念的程序修改设计由执行工具同意实施；四项均不改业务语义（选片/删除/过片规则/旁注数据规则保持不变） | `scripts/qa-ui/20261020-c1-c3-fixes.cjs` 4/4；C4 经代码核查全站无原生 prompt/alert/confirm |

## 2026-10-20 Web 验收环境与结果

- 使用隔离数据目录 `/private/tmp/djb-ui-u1-u6` 的本机预览，内有 4 张测试照片；没有更改用户主预览数据。
- `交接文档/U1-U6验收截图/` 保存首页和图库的五语言 × 双主题 320px 截图 20 张；`布局矩阵.json` 覆盖两页 × 五语言 × 双主题 × 320/375/390/430px 共 80 组，水平溢出、页签越界和小于 44px 的所测按钮均为 0。
- 浏览器实测有照片的长按选片、连续拖选至 4 张、滑动取消长按、取消选择，以及 Enter/空格切换选中；截图为 `U3-长按拖选-320.png`。
- 浏览器实测普通与胶片模式的对焦出现、换点、长按锁定和 EV 滑动；减少动态效果下对焦过渡为 `0s`。`U4-对焦动效.mov` 为普通模式 100 帧、约 4 秒的真实浏览器录屏；胶片模式及关键状态另有截图。双指介入让对焦让位由 `tests/js/camera-zoom.test.mjs` 验证；当前内置浏览器不提供双指触控注入，原生硬件结论留到 iOS 真机阶段。录屏中相机预览因当前浏览器未获得相机访问权限而为空，不能据此判断真实取景性能。
- 首页设置、图库选择、弹层关闭和照片缩略图在实际浏览器测量均为 44×44px；按钮图形与文案在明暗主题、五语言截图中复核。
- 回归：`node --test tests/js/*.test.mjs` 8/8；`APP_DATA_DIR=/private/tmp/djb-u1-u6-pytest .venv/bin/python -m pytest -q` 118/118（1 条依赖弃用警告）；`.venv/bin/python scripts/e2e_walkthrough.py` 43/43；`git diff --check` 通过。

### 对焦动效的前后对照

| Before | After | Why |
| --- | --- | --- |
| 对焦框进入/换点约 260ms，反复点按时反馈偏慢 | 位置过渡 160ms，透明度 140ms；下一次点按可立即改目标位置 | 保持点击位置稳定，同时让连续换点更直接 |
| 锁定时增加显眼阴影变化 | 边框轻微收紧并显示 AE/AF 锁定文字 | 让状态明确，减少取景时的视觉干扰 |
| 键盘进入图库选择模式后按 Enter 不会选中照片 | Enter/空格触发 `detail === 0` 的照片切换；指针拖选不重复触发 | 保留现有拖选行为，补齐键盘与辅助技术路径 |

## U 阶段之外的待批准候选

| ID | 复现与证据 | 最小方案 | 状态 |
| --- | --- | --- | --- |
| C1 | 320×700px 打开设置页，在靠近屏幕下方的“语言”行展开菜单，后面的语言选项落到视口之外；`交接文档/U1-U6验收截图/候选C1-语言菜单底部被裁切-320.png`。源文件 `app/static/js/pages/settings.js` 的 `popupMenu()` 固定放在触发行下方。 | 菜单根据上下剩余空间择向弹出，并限制最大高度供内部滚动；五语言复核。 | 已批准并实施（2026-10-20）：择向弹出 + 限高内滚；QA 实测 320×700 完整可见，证据 `交接文档/2026-10-20-C1-C4修复验收/` |

## U1–U6 实施与验收

| ID | 已实施 | 当前证据 | 仍需验证 |
| --- | --- | --- | --- |
| U1 | 两款原创 SVG 线稿；窄屏时挪至卡片右上，避免压住长日文标题 | `home.js`、`home.css`；20 张截图与 80 组布局矩阵 | iOS 原生布局另验 |
| U2 | 四分类单独成行，返回与选择各在顶栏一侧 | `album.js`、`album.css`；有 4 张照片的五语言双主题截图，320–430px 无页签越界 | 动态字号在 G3 再验 |
| U3 | 描边长按反馈；新增键盘/辅助技术点击切换 | `album.js`、`album.css`；浏览器长按、拖选、滚动、取消、Enter/空格实测；截图 | 真机拇指手势在 iOS 阶段再验 |
| U4 | 160ms 换点、轻量锁定反馈、减少动态效果 | `camera.css`、`camera-focus.js`；MOV 录屏、普通/胶片截图、JS 8/8 | 真相机权限、真实双指触控和硬件 AE/AF 在计划 F 验证 |
| U5 | 对应按钮的命中区扩大至至少 44px | `home.css`、`album.css`；浏览器测量四类按钮为 44×44px | 真机拇指舒适度在 iOS 阶段再验 |
| U6 | 首页少数图标统一为线宽 SVG | `home.js`、`home.css`；五语言双主题首页截图 | iOS 原生 SF Symbols 映射另验 |

## 2026-10-21 iOS 首页 U1/U6 同步验收

- 范围仅限 `HomeView`、新建 `HomeLineArt` 及首页测试；未改其他页面、导航去向、卡片文案或 `ActiveRollBanner` 数据逻辑，未新增用户可见文案。
- 环境：Xcode 27.1；干净 iPhone 17 模拟器 `IFC Home QA`（iOS 27.0，UDID `862729FB-E005-4904-BA0A-C655A88EF9B1`）。使用 SwiftUI `Path`、原生动态 `UIColor`、`UIHostingController`、`XCTAttachment` 与 `xcresulttool`，无新增依赖或位图图标。

| 验收项 | 结果与证据 |
| --- | --- |
| U1 两类模式线稿与主题 | 通过：普通=取景构图，胶片=卷轴/胶片条/齿孔；奶油 `#f8f4e9`、暗房 `#191714` 与琥珀 `#e8b34b` 已核对。真实启动图 `交接文档/2026-10-21-首页UI同步验收/home-simulator-zh-Hans-cream.png`、`交接文档/2026-10-21-首页UI同步验收/home-simulator-zh-Hans-darkroom.png` |
| U6 三入口线稿 | 通过：相册/胶卷册/设置保持原标识与 44pt 命中区；同上两张真实启动图 |
| 参考图布局复核 | 通过：按用户 2026-10-21 参考图修正后，两个模式卡在标准 iPhone 17 均为 157pt；设置位于右上原生工具栏，相册/胶卷册固定于底部；同上两张真实启动图 |
| 五语言 × 双主题 × 四宽度 | 通过：zh-Hans/zh-Hant/en/ja/ko × cream/darkroom × 320/375/390/430，共 40 组；逐图未见插画压标题、文字越界或横向溢出。原始图索引 `交接文档/2026-10-21-首页UI同步验收/渲染矩阵/manifest.json` |
| 长卷名 | 通过：卷名换行，已拍/剩余计数保持可见；`交接文档/2026-10-21-首页UI同步验收/home-long-roll-390.png` |
| 动态字号 | 通过：320px、日文、darkroom、Accessibility 2；模式文案正常换行，插画退避，导航大标题按系统规则缩略；`交接文档/2026-10-21-首页UI同步验收/home-large-type-ja-320.png` |
| 44pt 命中区与入口路由 | 通过：`HomeViewEntryTests` 1/1，两个模式卡高度均断言为 157pt，相册/胶卷册/设置命中高度 ≥44pt，三入口实际点按与返回通过；真实启动图同上 |

复核联系表（每张某宽度和主题下均含五语言）：

- `交接文档/2026-10-21-首页UI同步验收/复核-320-cream.png`
- `交接文档/2026-10-21-首页UI同步验收/复核-320-darkroom.png`
- `交接文档/2026-10-21-首页UI同步验收/复核-375-cream.png`
- `交接文档/2026-10-21-首页UI同步验收/复核-375-darkroom.png`
- `交接文档/2026-10-21-首页UI同步验收/复核-390-cream.png`
- `交接文档/2026-10-21-首页UI同步验收/复核-390-darkroom.png`
- `交接文档/2026-10-21-首页UI同步验收/复核-430-cream.png`
- `交接文档/2026-10-21-首页UI同步验收/复核-430-darkroom.png`

回归结果：

- `xcodebuild build` 通过；首页渲染 `HomeViewRenderingTests` 2/2，导出 40 组矩阵 + 长卷名 + 大字体共 42 张 PNG。
- `IFC CamTests` 分两批全量运行：批一覆盖 Pipeline/Grain/FilmPreview/EV/LUT/胶片目录，批二覆盖保存/恢复/照片库/卷状态机/本地化/首页；合计 77 通过、0 失败、1 跳过。跳过项为 `EVDeviceTests/hardwareBiasCapture()`，原因是模拟器无相机硬件，与首页无关。
- `HomeViewEntryTests` 1/1；既有 `MainPathUITests` 4/4（胶片完整流程、普通拍摄后立即进图库、普通图库与设置往返、设置入口）。
- 真机触控、真实相机硬件及 App Store 外观：待验证（本任务验收环境为模拟器）。

## 2026-10-21 iOS 首页回忆卡补同步验收

- 起因：首页 UI 同步（9a6ce1d）漏接 Web 参考稿中的「回忆」卡片（`app/static/js/pages/home.js` 的 `home-memory-card`）。本批按 Web 的按日分组基线补回首页回忆卡，并接通本地回忆列表与照片详情（提交 `9a98d0f`）。
- 范围：`MemoryGroup`（新增）、`MemoriesView`/`MemoryDetailView`（新增）、`HomeView`（回忆卡）、`NormalPhotoDetailView`（新增 `photoIDs` 子集翻页，nil 时行为不变）、`ContentView`（两条新路由）、`Localizable.xcstrings`（新增 memories / noMemories / memories.photoCount 三键五语言，文案对齐 Web locales）及对应测试。不引入网络服务，不改原图；place/album/trip/moment 等回忆类型待数据层就绪后补。
- 分组口径（对齐 `app/api/memories.py` 的 by_day 基线）：只收今天之前拍摄的照片，按当地日历日分组，组间日期倒序、组内新到旧，ID 为 `day:YYYY-MM-DD`。
- 与 Web 的一处刻意差异：Web 首页回忆卡在有回忆时直达最近一段详情；原生改为统一进回忆列表再进详情（列表页在原生端为正式页面，空库时卡片保留可见入口进空态列表）。
- 环境：Xcode 27.1；iPhone 17 模拟器（iOS 27.0，UDID `93712779-5055-413A-A2F4-D2E1FE22889E`）。验收期间工作区有并行会话开发相机/冲扫功能，其 WIP 曾数次打断编译；本批全部结论均在编译窗口内实际运行得出。

| 验收项 | 结果与证据 |
| --- | --- |
| 首页回忆卡（有封面） | 通过：封面 112pt、accent「回忆」、本地化日期、 › 箭头；`交接文档/2026-10-21-首页UI同步验收/回忆卡补同步/home-memory-card-zh-Hans-cream-390.png`、`home-memory-card-en-darkroom-390.png` |
| 首页回忆卡（空库入口） | 通过：空库显示「过去拍摄的照片会在这里组成回忆」，入口保留；渲染矩阵各语言/主题图（下） |
| 五语言 × 双主题 × 四宽度 | 通过：40 组重新生成（卡片可见于每组）；索引 `交接文档/2026-10-21-首页UI同步验收/回忆卡补同步/渲染矩阵/manifest.json` |
| 回忆列表 | 通过：1.55 封面卡 + 日期 + 张数（`memories.photoCount` 五语言）；`memories-list-zh-Hans-cream-390.png` |
| 回忆详情（子集翻页） | 通过：`MemoryDetailView` 复用 `NormalPhotoDetailView(photoIDs:)`，翻页范围限定该组；`memory-detail-zh-Hans-cream-390.png` |
| 分组逻辑 | 通过：`MemoryGrouperTests` 4/4（按日分组/排除今天/空输入/午夜边界） |
| 入口可达性与路由 | 通过：`HomeViewEntryTests` 2/2，新增 `testMemoryCardEntryKeepsVisibleAndRoutes`：回忆卡 ≥44pt、可点、进 Memories 页并返回 |
| 带封面渲染方法 | 照片经 SQLite 回填 createdAt 至昨日（Web 基线今天的照片不进回忆），缓存预热后截图，未截到占位符 |

回归结果（编译窗口内实际运行）：

- `IFC CamTests` 分批全量：MemoryGrouper 4、HomeViewRendering 3、Pipeline/Grain/LUT/FilmPreview 批约 30、AtomicSave 8、DevelopRecovery 5（重跑 6/6，初次 1 例失败重跑通过，判为并行会话负载下偶发）、NormalPhotoLibrary+RollStateMachine 13、目录/EV/调色板/本地化批 106 通过 1 跳过（`EVDeviceTests` 硬件项，模拟器无相机，与既往一致）。
- `HomeViewEntryTests` 2/2。
- `MainPathUITests` 4/4 通过（2026-10-21 17:15 补跑，`build-for-testing` 编译通过后执行；iPhone 17 模拟器）：`testFilmModeMainPath` 32.2s、`testNormalModeCaptureThenImmediateGalleryNavigationDoesNotCrash` 9.4s、`testNormalModeGalleryAndSettings` 25.2s、`testSettingsEntryReachable` 7.9s。
- 真机触控、真实相机硬件及 App Store 外观：待验证（本任务验收环境为模拟器）。

## 2026-10-21 首页模式卡配色统一（用户裁决）

- 裁决：两张模式卡统一跟随主题——浅色主题两张都浅、深色主题两张都深；胶片卡不再固定 `#242322` 深色（该规则来自 Web `home.css` 旧行，用户明确未曾批准一浅一深）。模式区分只依靠插画内容、线稿用色与文案（胶片卡线稿仍为强调色 0.42，普通卡为主题墨色 0.23，与 Web 一致）。
- 改动：iOS `HomeView`（删除 `filmCard`/`filmInk` 特判，两卡统一 `HomePalette.card` + primary/secondary 文字）；Web `app/static/css/home.css`（删除 `.home-action-film` 固定深色行）；设计文档 §2 记录该裁决。
- 证据：渲染矩阵已按新配色重新生成并覆盖归档（`交接文档/2026-10-21-首页UI同步验收/回忆卡补同步/渲染矩阵/`，40 组 + 长卷名 + 大字体）；Web 深色主题实拍 `交接文档/2026-10-21-首页UI同步验收/回忆卡补同步/web-home-统一配色-darkroom.png`（本地预览服务 http://127.0.0.1:8765/ 实开页面截图，两卡同为深色）。
- 回归：`HomeViewRenderingTests` 3/3、`HomeViewEntryTests` 2/2（含回忆卡用例），于并行会话编译窗口内实际运行。

## 2026-10-21 回忆文字/贴图本地持久化

- 范围：在既有按日回忆卡/列表/详情之上，补齐 Web 详情的核心记录能力——文字、预置表情贴图、自定义贴图、保存与历史记录。原生使用 `PhotoStore` 新增 `photo_memory_entries` 表与 `NormalPhotoLibrary` 可观察缓存；无网络依赖，不改原图或胶片参数。
- 校验：文字/贴图至少一项非空；贴图最多 20 个、每个最多 24 字符；缺失照片拒绝写入。启动时一次读入回忆记录，保存后立即更新详情，不靠截图前的异步时序。
- 五语言：`Localizable.xcstrings` 补齐 16 个回忆相关键 × zh-Hans/zh-Hant/en/ja/ko；JSON 结构与逐键语言覆盖检查通过。
- 证据：30 张原始截图与索引在 `交接文档/2026-10-21-首页UI同步验收/回忆记录持久化/渲染矩阵/manifest.json`；联系表为 `复核-回忆首页.png`、`复核-回忆列表.png`、`复核-回忆详情.png`（五语言 × 明暗两主题；详情含已持久化文字与贴图）。所有 PNG 已无损重压缩。
- 单元回归：`IFC CamTests` 分五批覆盖现有全部套件，合计 130 项、129 通过、0 失败、1 跳过；跳过项仍为 `EVDeviceTests/hardwareBiasCapture()`（模拟器无相机硬件）。回忆相关 `MemoryGrouperTests` 4/4、`MemoryEntryStoreTests` 2/2。
- UI/主路径：通过。干净 iPhone 17 模拟器 `IFC Memory QA`（iOS 27.0，UDID `9968FAB9-E9EF-489F-91AD-5D3839CC0D3D`）上 `HomeViewRenderingTests` 3/3、`HomeViewEntryTests` 2/2、`MainPathUITests` 4/4；设置入口可访问框恢复 44pt 后复跑通过。真机触控与真实相机硬件：待验证。

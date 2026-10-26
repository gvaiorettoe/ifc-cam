# 胶片相机 App：跨工具开发指引

本文件适用于在此仓库工作的 Codex、Kimi Code 和其他编码工具。用户的当前指令优先。只读取当前任务涉及的文档与 skill，避免每次载入整套计划。

## 正式名称

用户于 2026-10-20 确认 iOS App 的正式名称为 **IFC Cam**：IFC 是 **Instant Film Cabinet** 的缩写，Cam 是 **Camera** 的缩写。建立 Xcode 工程及配置面向用户的 App 显示名称时使用 `IFC Cam`。用户已注册域名 `ifccam.top`，Bundle Identifier 确定为 `top.ifccam.app`（未来子 target 在其后追加段，如 `top.ifccam.app.watchkitapp`）。

## 问题解决：优先复用开源方案（长期规则，2026-10-26 用户要求）

- 遇到任何功能或缺陷问题，**先到 GitHub 等开源社区检索现成解决方案**（关键词组合检索，如「AVCaptureDevice videoZoomFactor ultra wide virtual device」），优先采用经过验证的开源实现或社区公认修法（expo-camera、Exyte MediaPicker 等成熟仓库的同类修正常见），并在代码注释中注明来源（PR/issue 链接）；不要从零重复造轮子。
- 检索无果、开源方案与产品决策冲突或引入成本明显过高时，才允许自行实现，并在提交说明中注明检索过程与取舍理由。
- 每次接手新任务**自动执行本条**，无须用户重复提醒。
- 例子（已落地）：主摄 1× 归一化采用 Expo expo-camera PR #45409 的修法（虚拟多摄含超广+广角构成时 videoZoomFactor 1.0 = 超广角，主摄 = 首个切换点）。

## iOS 工程位置与署名

- 用户于 2026-10-20 确认：所有 iOS 开发任务（完整版、技术小样及后续原生工程）都在仓库根目录的 `ios program/` 文件夹内执行。完整版工程已建立于 `ios program/IFC Cam/IFC Cam.xcodeproj`。同日用户进一步拍板：**只保留 IFC Cam 单一工程**——技术小样 FilmProto 的 F1/F2 成果（Store/Capture/Engine、三款滤镜资源、全部测试）已 `git mv` 并入 IFC Cam，FilmProto 目录已删除；后续 F3/F4 及全部 iOS 工作均在 IFC Cam 内进行（计划 F 文件头部的路径叙述为合并前历史，以本句为准）。注意路径含空格，命令行引用时须加引号。
- git 提交署名统一为 `vaiorettoe <gvaiorettoe@gmail.com>`（已写入全局 git config 与 Xcode；Xcode 首次使用时登记的 Author 信息与此一致）。
- 本仓库根目录已是 git 仓库；在 `ios program/` 内新建 Xcode 工程时**不要**勾选 "Create Git repository"，由外层仓库统一追踪。`.gitignore` 需包含 Xcode 规则（`xcuserdata/`、`DerivedData/`、`*.xcuserstate` 等），缺失时先补齐再提交。

## 项目路线与依据

路线：Web 交互样机 → U1–U6 界面精修 → G0–G6（核心交互、胶卷架视觉、五语言与基准交接验收）→ iOS 技术小样验证原生风险 → iOS 完整版 → 真机测试和上架。Web 验证通过不等于原生相机、后台运行或 App Store 流程已验证。

1. 产品规则以 `docs/superpowers/specs/2026-10-18-胶片相机App-design.md` 中的当前决策为准。
2. 具体实施读取当前阶段对应的 `docs/superpowers/plans/` 文件。进入 iOS 开发前先执行 `2026-10-19-iOS开发前置工作-计划G.md` 并填写其中的验收证据；iOS 技术小样用 `2026-10-18-iOS技术小样-计划F.md`。
3. `交接文档/胶片相机App-完整实现方案.md` 是交接摘要；若其旧段落与当前设计文档冲突，以设计文档为准。
4. `交接文档/KimiCode-启动提示词.md` 针对 Web 计划 A 的原有执行提示，不作为 iOS 阶段的通用指令。

Web 预览依赖本机 API 服务。接手工具打开 `http://127.0.0.1:8765/` 前先确认 `/api/films` 可返回；若服务未启动，在仓库根目录运行 `zsh scripts/run_preview.sh`，使用工作区 `data/` 作为数据目录。不要把测试用 `/private/tmp/` 数据目录误当成用户数据。预览服务停止时首页的胶卷入口会显示可重试错误，但新浏览器仍须先启动服务才能加载页面。

## 按阶段使用 skill

每次接手先识别当前任务编号，并**主动**读取下表对应的 skill，无须用户提醒。Codex 与 Kimi Code 使用同一套任务编号、设计文档、验收标准；skill 在当前工具未安装时，先按下方上游链接尝试安装或读取原始 `SKILL.md`，若环境不允许则按本文件执行并在交接中注明。不要宣称已使用实际未读取的 skill。通用建议须以本项目设计、当前 iOS 目标版本和实测结果校正。

| 工作时机 | 优先参考的 skill | 本项目中的用途 |
| --- | --- | --- |
| U1 首页模式线稿 | `frontend-design`、`canvas-design`（仅静态视觉方案） | 两种模式分别使用原创取景与胶片意象；不改变卡片文案和去向 |
| U2–U3 图库分类、选片反馈 | `ui-ux-pro-max`、`apple-design` | 窄屏与五语言触控、分类可读性、长按/拖选反馈 |
| U4 对焦动效 | `apple-design`、`emil-design-eng` | 即时反馈、可打断、减少动态效果；保留 EV 与相机行为 |
| U5–U6 命中区和少量图标 | `ui-ux-pro-max`、`frontend-design` | 扩大可点范围，统一影响识别的符号图标 |
| G0 范围与运行基线 | `product-development` | 盘点实现、测试和验收状态，不重写现有 PRD |
| G1 核心交互 | `ui-ux-pro-max`；涉及动效时再用 `apple-design` | 补齐变焦、胶卷架功能、拉卷、体验卷和边界恢复 |
| G2 胶卷盒、层板与片头 | `frontend-design`、`ui-ux-pro-max`、`canvas-design`（方案稿） | 原创包装与适度拟物的成品视觉，五语言与明暗主题复核 |
| G3 五语言 | `localization-strategy`、`ui-ux-pro-max`、`ios-localization` | Web 字典、语义、版式及原生键名映射 |
| G4–G6 基准、回归、交接 | `product-development`、`swift-testing`（仅原生测试规划） | 可重跑基准、状态契约、回归证据和关口判断 |
| Web 样机完成后的迁移拆分、范围和验收规划 | `product-development` | 按设计文档与计划 F 把 Web 行为映射到原生模块，列出可复用数据、须重写的实现和验收条件 |
| iOS F1 拍摄与可靠保存、F3 对焦和 EV；完整版的导入、导出、相册权限 | `photokit`、`swift-testing` | AVFoundation/PhotoKit 的采集和权限、可靠保存测试；拍摄状态和文件保存以本地为准 |
| iOS F2 LUT、曲线、颗粒、光晕及预览/成片一致性 | `swift-testing` | Swift/Metal 或 Core Image 实现，并与 Web 基准样片逐项对照；`.cube` 文件需解析成原生 API 所需的数据 |
| iOS F4 冲扫中断恢复、后续后台传输 | `background-processing`、`swift-testing` | 持久化任务、检查点、超时/取消/重试；实际后台执行时机由系统决定 |
| iOS 完整版的界面、状态、导航和预览 | `swiftui-patterns` | SwiftUI 结构和状态所有权；以真机与可重复预览检查界面 |
| Xcode 工程建立时及每次新增用户可见文案 | `ios-localization` | 用 String Catalog 建立五种语言，处理复数、日期数字、系统语言与手动切换，并逐语言检查 SwiftUI 布局 |
| 每个原生功能的验证 | `swift-testing` | 测业务状态机、算法及错误恢复；相机硬件行为另做真机测试 |
| TestFlight 和 App Store 提交前 | `app-store-review` | 以提交当时的 Apple 官方要求检查隐私、权限、订阅、元数据和构建包 |

这些 skill 的上游链接见下文。不要在 Web 阶段为了“使用 skill”而强行引入原生实现，也不要一次安装与当前任务无关的整套 skill。

## 胶卷架视觉和多语言验收

- 胶卷架只在实体胶卷、层板、墙面阴影和片头处使用适度拟物。筛选、搜索、状态、导航保持清晰的现代扁平界面；不得把通用 skill 的重纹理建议套到全应用。
- 用户于 2026-10-20 提出胶卷架新形态（参考图 `参考素材/胶卷架参考-2026-10-20.jpg`）：**层板货架改为「格子柜」**——每卷胶卷独占一个浅色小格，竖放、盖朝上、标签朝前；点选某卷时有「从格子中拿出」的取出动画，且**片头随取出动作从出片口垂落掉出**。胶卷架其余验收规则（统一透视/光源/罐体比例/透明边缘、片头从选中卷出片口接出、不跨卷不遮卷名）继续有效。本决定与 DOM/CSS 方案 A 的最终确认已于 2026-10-20 并入设计文档 §2 与 §7。
- 先做至少两种胶卷包装构图并用真实页面尺寸比较，再制作统一透视、光源、罐体比例和透明边缘的三款胶卷素材。胶片片头必须从选中胶卷的出片口接出，不能跨到旁边胶卷或遮盖卷名。格子柜与罐体要有接触阴影和稳定对齐。
- 包装方针（2026-10-20 用户修订，取代此前「包装须原创不复刻」的要求）：**卷名一律原创；包装允许「神似」真实胶卷**——配色语言与版式气质可以靠拢（如暖黄彩负、绿色彩负这类一眼可辨的风格），但三条红线不碰：不用真实商标与 logo、不用真实卷名、不逐像素复刻真实包装图或照搬其字体。胶卷主体素材尽量不烘焙需翻译的名称、说明和状态；用可本地化文字图层，或在确需烘焙文字时提供每种语言的对应素材。
- Web 阶段逐一检查 `zh-CN`、`zh-TW`、`en`、`ja`、`ko` 的胶卷架、拍摄、封卷、冲扫与错误状态，包含长文案、动态字号和字体回退。迁移到 iOS 时重新接入原生本地化，不直接搬用 JavaScript 语言表；保存用户手动选择并保留跟随系统选项。

## UI 与交互改动审批边界

- 用户已于 2026-10-19 批准先实施 U1–U6，再做 G0–G6；无需再次询问 U1–U6 的一般实施许可。进一步发现的其他界面候选仍需编号、证据与用户批准。
- 首页右侧插画仅替换两个模式卡片的装饰圆环；图库优化保留既有分类和数据能力；对焦优化不改相机/EV 算法。其他已成型的页面和流程默认保持现状。
- 审批清单中新增的“待批准 / 延后 / 不改”均不构成修改授权。每项完成后回归对应主路径、两主题与五语言；未实际检查的维度明确写“待验证”。
- 用户于 2026-10-20 在真机上看过 iOS 骨架版后确认：设置、相册（四分类+空态）、胶卷册（三标签+搜索+空态）、选择胶卷四个页面的**原生 iOS 布局结构**（大标题、分组表单、分段选择器、空态文案）保持现状即可，不按 Web 视觉重做。边界：胶卷罐/胶卷盒的 G2 原创包装视觉仍是设计文档要求的内容本体（选卷页的纯色占位卡、胶卷册有数据后的罐体展示届时按 G2 落地），不受本条豁免；本骨架的 Mock 数据与占位图也不属成品视觉。

## Web 到 iOS 的迁移规则

- 可复用的是产品决策、测试样片、调色配方、`.cube` 数据、状态机行为和 API 契约。Python 引擎、浏览器相机、DOM/CSS 与 Web 地图的实现需要分别用原生能力实现；不能把 Web 演示效果当作 iOS 性能或硬件证据。
- iOS 端拥有拍摄、过片、封卷、原图/成片文件、本地数据库和持久化冲扫队列。网络与云同步不得成为拍照或浏览本地照片的前提。
- 原图保持可恢复；拍摄写入、数据库提交及启动修复必须处理文件/记录不一致。封卷时冻结应冻结的画格、配方和像素，保留失败状态及可重试记录。
- 拍摄期 EV 与软件渲染 EV 分开，避免重复补偿。预览与成片共用一份管线配置；用同一输入与 Web 基准图比较输出，记录容差与设备环境。
- 计划 F 的四项验证逐项完成：可靠保存、滤镜一致、EV 语义、冲扫恢复。每项记录机型、iOS/Xcode 版本、运行命令或操作、结果与未通过项。只有真实运行并看到结果，才标记为通过。
- 可以用 Xcode 或命令行构建，但必须实际构建与测试。模拟器适合界面和纯逻辑；拍摄、曝光、Live Photo、后台行为及性能结论需真机证据。没有设备或工具时写明“未验证”，不要代填结果。

## Skill 上游与安装位置

以下链接指向单个 skill 的源码目录，便于在不同工具中安装或审阅：

- `product-development`：https://github.com/rshankras/claude-code-apple-skills/tree/main/skills/product
- `photokit`：https://github.com/dpearson2699/swift-ios-skills/tree/main/skills/photokit
- `background-processing`：https://github.com/dpearson2699/swift-ios-skills/tree/main/skills/background-processing
- `swiftui-patterns`：https://github.com/dpearson2699/swift-ios-skills/tree/main/skills/swiftui-patterns
- `swift-testing`：https://github.com/dpearson2699/swift-ios-skills/tree/main/skills/swift-testing
- `app-store-review`：https://github.com/dpearson2699/swift-ios-skills/tree/main/skills/app-store-review
- `frontend-design`：https://github.com/anthropics/skills/tree/main/skills/frontend-design
- `ui-ux-pro-max`：https://github.com/nextlevelbuilder/ui-ux-pro-max-skill/tree/main/.claude/skills/ui-ux-pro-max
- `localization-strategy`：https://github.com/rshankras/claude-code-apple-skills/tree/main/skills/product/localization-strategy
- `ios-localization`：https://github.com/dpearson2699/swift-ios-skills/tree/main/skills/ios-localization
- `canvas-design`：https://github.com/anthropics/skills/tree/main/skills/canvas-design
- `apple-design`：https://github.com/emilkowalski/skills/tree/main/skills/apple-design
- `emil-design-eng`：https://github.com/emilkowalski/skills/tree/main/skills/emil-design-eng

本机 Codex 另有 `write-swift` 通用 Swift skill，可按需辅助编写 Swift；它不是上述跨工具流程的必需依赖。

Codex 的用户级 skill 目录与 Kimi Code 的用户级目录不是同一个。Kimi Code 可从项目 `.agents/skills/`、项目 `.kimi-code/skills/` 或其用户级 skill 目录发现 skill；安装后在新会话中确认名称可见。

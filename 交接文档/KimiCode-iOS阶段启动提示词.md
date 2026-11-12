# Kimi Code 启动提示词 · iOS 阶段（F2 滤镜引擎 + IFC Cam 完整版骨架）

> 生成：2026-10-20，用户已在主会话批准此并行方案。用法：在仓库根目录开新会话，粘贴下方「任务简报」全文。旧的《KimiCode-启动提示词.md》针对 Web 计划 A，不适用于本阶段。

## 任务简报（粘贴开始）

你在一个既有仓库工作，先按顺序读这些文件建立上下文：

1. `AGENTS.md`（仓库根目录）——跨工具开发指引，所有约定以它为准
2. `docs/superpowers/specs/2026-10-18-胶片相机App-design.md`——产品决策单一真源
3. `docs/superpowers/plans/2026-10-18-iOS技术小样-计划F.md`——F2 的验收标准与实现要点
4. `交接文档/iOS前置验收记录.md`——Web 阶段验收结论与未决项

项目现状（已核实，不必重查）：

- iOS 技术小样工程已建于 `ios program/FilmProto/FilmProto.xcodeproj`（Bundle ID `top.ifccam.app.filmproto`，显示名 IFC Cam，deployment target iOS 16，GRDB 7.11.1 via SPM，无内嵌 git 仓库）。F1「拍摄可靠保存」已完成：`Store/PhotoStore.swift`（tmp → F_FULLFSYNC → rename → 目录 fsync → DB 事务提交，失败整体回滚，启动 recover() 清 tmp/孤儿并报数）+ `Capture/CameraController.swift`（AVCaptureSession HEIF 照片流），Swift Testing 8/8 通过，提交 50313c3。真机验证部分待用户执行。
- 完整版工程空壳已建于 `ios program/IFC Cam/IFC Cam.xcodeproj`，Bundle ID 已纠正为 `top.ifccam.app`（提交 c1455d4），目前只有 Xcode 模板代码。
- Web 样机（`app/`）G0–G5 全部通过。Web→iOS 基准包在 `交接文档/iOS基准/`：10 张合成输入 + 每款滤镜 10 张输出 + `manifest.json`（含 SHA-256 与依赖版本），可用 `scripts/build_ios_reference.py` 重跑；容差定义见 `交接文档/iOS前置交接清单.md`。

本次两个任务，用户已批准并行：

### 任务一：F2 三款首发滤镜引擎（在 FilmProto 工程内）

管线数学以当前可运行的 `app/film_engine/pipeline.py`、`exposure.py` 为准，逐节对应：sRGB 输入 → 线性光 EV 乘算并回 sRGB → 响应曲线 → 3D LUT 三线性采样 → 可选光晕 → 质检（QC 分类）→ 颗粒；输入输出均 sRGB；`0.5+1EV≈0.6858`；失败分级回退。

要创建的文件（计划 F2 指定）：

- `ios program/FilmProto/FilmProto/Engine/LUTParser.swift`——对应 Web `parse_cube`：只收 3D .cube、严格校验、中文错误信息
- `ios program/FilmProto/FilmProto/Engine/Pipeline.swift`——完整管线（Core Image/Metal）；LUT 采样用 Metal compute shader 手写三线性插值，不用 CIFilter 的近似
- `ios program/FilmProto/FilmProto/Engine/Profiles.swift`——nuanyang400 / qingri100 / moji400 三款 profile，从 Web 原型 `data/films/` 原样拷贝 YAML + LUT。注意：当前 `.cube` 是恒等占位 LUT（G4-2），色彩差异全在 YAML 的曲线/颗粒/光晕参数；真实 LUT 入库后必须重跑对齐
- `ios program/FilmProto/FilmProtoTests/PipelineParityTests.swift`

验收（模拟器可跑部分必须真实运行）：

1. 恒等 LUT → 恒等输出；坏文件 / 1D LUT → 中文错误
2. 对基准包 10 张输入逐图跑三款滤镜，iOS 输出 vs Web 参考输出 mean |Δ| ≤ 2/255、分通道均值差 < 0.5/255，无系统性偏色；moji400 黑白输出 R=G=B
3. 颗粒用确定性种子（同一输入同一输出）；若不能跨平台逐像素复现，比对关闭颗粒的中间层，并单独验证颗粒统计
4. 预览与成片共用同一份管线配置（接口设计上就要能证明这一点）；30fps 实时预览接相机是 F2 Step 3，需要真机，本次只留好架构并在验证记录标「待真机」

测试/构建命令：`xcodebuild test -project "ios program/FilmProto/FilmProto.xcodeproj" -scheme FilmProto -destination 'platform=iOS Simulator,name=iPhone 17'`

完成后回填计划 F 的 F2 验证记录（环境 / 数据 / 结论），提交 `feat: 三款滤镜管线与一致性验证`。

### 任务二：IFC Cam 完整版 SwiftUI 骨架（在 IFC Cam 工程内）

在 `ios program/IFC Cam/IFC Cam/` 内搭建完整版界面骨架；数据层用内存 mock，并在代码里显式标注待接入（PhotoStore / 滤镜引擎 / 冲扫队列来自 FilmProto 验证成果）：

- 页面：首页（普通/胶片模式卡）、普通拍摄页、胶片拍摄页（含过片扳手位）、选卷、胶卷架（三标签 / 搜索 / 架子与列表切换）、拉卷（横向画格 + 缩略导航）、图库四分类、设置
- 状态模型按设计文档的状态机（拍摄 / 过片 / 封卷 / 冲扫 / 浏览）；导航用 SwiftUI 原生 NavigationStack
- 视觉先保持系统默认控件，不做胶卷盒拟物视觉（后续专项处理）
- 本地化：用 String Catalog（.xcstrings）建 zh-CN、zh-TW、en、ja、ko 五语言；键名与文案参考 `交接文档/多语言键与文案映射.md`，**不直接搬 JS 语言表**；用户手动选择的语言要持久化，并保留「跟随系统」选项
- 主动读 skill：`swiftui-patterns`（结构与状态所有权）、`ios-localization`（String Catalog 与五语言版式）；写测试时读 `swift-testing`
- 每个页面可 #Preview；构建后模拟器可跑、主路径可点通
- 不改签名团队（CZ8G4QYK99）、不改 Bundle ID、不新建 git 仓库

构建命令：`xcodebuild build -project "ios program/IFC Cam/IFC Cam.xcodeproj" -scheme "IFC Cam" -destination 'platform=iOS Simulator,name=iPhone 17'`

完成后提交 `feat: IFC Cam 完整版界面骨架与五语言底座`。

### 纪律（违反任何一条视为未完成）

- 工作目录是仓库根目录；路径含空格，命令行引用必须加引号
- git 提交署名 `vaiorettoe <gvaiorettoe@gmail.com>`（全局已配）；只提交本任务相关文件，工作树中既有未提交变更不要动
- 凡需要相机硬件 / 真机的结论一律写「待真机」，不得代填结果，不得把模拟器结论外推真机
- 通用 skill 建议须以本项目设计文档和实测结果校正；没读过的 skill 不得声称已使用
- 测试必须真实运行并在提交信息或验证记录中附命令与结果，禁止只写不跑

两个任务都完成后汇报：各任务提交哈希、测试输出摘要、「待真机」清单。由用户决定是否进入 F3（EV 语义）。

## 任务简报（粘贴结束）

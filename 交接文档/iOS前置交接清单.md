# Web → iOS 交接清单

> 2026-10-19。执行入口：先读根目录 `AGENTS.md`、`docs/superpowers/specs/2026-10-18-胶片相机App-design.md`、计划 G 与 `交接文档/iOS前置验收记录.md`。G6 未通过前不启动计划 F。

**iOS App 正式名称：IFC Cam。** IFC = Instant Film Cabinet，Cam = Camera。创建 Xcode 工程时将面向用户的 App 显示名称设为 `IFC Cam`；Bundle Identifier 已确定为 `top.ifccam.app`（子 target 追加段名；已注册域名 `ifccam.top`）。

## 可直接复用的输入

| 内容 | 路径 | 用途 |
| --- | --- | --- |
| 三款配方 | `data/films/{nuanyang400,qingri100,moji400}.yaml` | F2 参数来源；文件 SHA-256 在 manifest |
| 三款 LUT | `data/luts/{nuanyang400,qingri100,moji400}.cube` | F2 严格解析；文件 SHA-256 在 manifest |
| 10 输入和 30 输出 | `交接文档/iOS基准/`、`manifest.json` | F2 可共享、可重跑的合成色彩基准 |
| 生成器 | `scripts/build_ios_reference.py` | `.venv/bin/python scripts/build_ios_reference.py` |
| 五语言键 | `交接文档/多语言键与文案映射.md` | 建立 `.xcstrings`，再处理复数/动态字号 |
| Web 状态字段 | `app/api/rolls.py`、`app/rolls/machine.py`、`app/store/db.py` | F1/F4 行为契约；iOS 本地重写持久化 |
| 界面与动效 | `app/static/js/pages/`、`app/static/css/` | 产品交互参考，SwiftUI 原生重写 |

## F2 管线契约

输入：Pillow 将图片转换 RGB，uint8 → float32 `/255`，按 sRGB 三通道处理。EV 仅在 `apply_ev` 内转换到线性光、乘 `2**ev` 后回 sRGB；随后响应曲线、LUT 三线性插值、可选光晕、QC、颗粒、clip 到 `[0,1]`，最后以 `uint8` 截断存 PNG。LUT 索引为 `[b,g,r]`，R 最快。配方 `ev_bias` 与调用方 EV 相加。基准种子 `20261019`，EV=0。

QC 回退顺序：完整 → 去光晕/颗粒 → 安全配方（仅 LUT）→ 保留原图并标记 `unprocessed`。正常冲扫 API 当前 `process` 默认种子为 0；本基准特意固定为 20261019，因此 iOS 对齐需使用 manifest 种子。跨平台随机颗粒算法若不同，须先比对无颗粒中间层，再单独验证颗粒统计，不能用 PNG 容差直接宣称通过。

**容差定义（计划 F · F2 验证目标，基准包比对同样适用）：** iOS 输出 vs Web 基准输出 mean |Δ| ≤ 2/255、无系统性偏色（分通道均值差 < 0.5/255）；iOS 实时预览 vs 自身成片 mean |Δ| ≤ 1/255（允许 GPU/CPU 浮点差异，不允许管线分叉）。manifest.json 记录输入/输出 SHA-256、生成命令与依赖版本，数值容差以本条为准。

**已知占位事实（2026-10-20 复核）：** 三款首发卷的 `.cube` 均为恒等占位 LUT（`scripts/make_identity_luts.py` 生成，四份 `.cube` 哈希相同），色彩差异全部来自 YAML 的曲线/颗粒/光晕参数。F2 对齐验证因此覆盖 LUT 采样路径但色彩变换很浅；真实 LUT 入库后必须用本基准重跑并更新 manifest。

这 10 张为原创合成图，包含暗部、高光、逆光、肤色**色块**、高饱和、灰阶与边缘图。它们可分享和机器重跑，但没有真实人物皮肤、相机噪声或镜头逆光；F2 真机阶段另补取得授权的实拍，不将 `参考素材/` 的私人 HEIC 复制到公开基准包。

## 状态与 iOS 实现边界

| Web 字段/行为 | iOS 约定 |
| --- | --- |
| `rolls.capacity` 36 或体验卷 12；`virtual` 派生 | 本地持久化卷容量；虚拟卷标记须可恢复 |
| `half_mode`、`current_seq`、`current_slot`、`pending_advance` | 本地状态机；半格 A/B 与待过片不得用 UI 内存当唯一来源 |
| `frames.half_type`、`note_status`、`archive_note` | A/B 共用旁注；拍摄中的底片只经主动探视入口显示 |
| `rolls.status`、`develop_tasks`、`photos.render_status` | 逐张冲扫、持久化进度、失败帧重试且跳过已成功帧 |
| `photos.file_path`、`rendered_path` | iOS 沙盒文件与事务；原子保存、启动恢复由 F1 验证 |
| Web `display` 中文字符串 | 仅兼容 API；原生按 `.xcstrings` 的 `framePosition` 动态生成 |
| Web 相机/地图/系统照片 | AVFoundation、PhotoKit、MapKit、后台任务在 iOS 本地实现，不搬 Web API 环境假设 |

## 尚待验收

- ~~G2 胶卷盒方案最终视觉确认、明暗/五语言页面对照截图~~ → 2026-10-20 已补：`交接文档/2026-10-20-G3五语言版式/`（胶卷架五语言×两主题，含导入/自定义罐）；待用户最终视觉确认。
- ~~G3 全页面五语言~~ → 已补 110 态矩阵（0 溢出、0 运行时错误）；放大字号（Dynamic Type）与 String Catalog 接入要等 Xcode 工程建立。
- F2 真实场景输入授权和真机色彩差异数据；F1/F3/F4 实机可靠性数据（待用户授权样片 + 真机）。
- 格式支持矩阵已建：`交接文档/格式支持矩阵.md`（.3dl 已入库；HEIC/RAW 在 Web 明确拒绝，iOS 原生另验）。

## 2026-10-20 补充契约

- 普通模式复用胶片模式的紧凑画幅选择：取景器下方 `135画幅 / 半格相机` 互斥；实况保持独立开关。普通 135 拍摄保存后更新最近照片并短暂提示，失败可重试，保存中阻止重复快门。
- 提示/操作/导入统一玻璃材质、分隔操作行、取消区；系统减少透明度和提高对比度时使用可读实色回退。iOS 用原生材质重建，不复制 CSS。
- 胶卷架长按进入多选，继续拖动移动所选胶卷；点击增减选择，“前移/后移”是拖动的无障碍替代。Web 排序存本浏览器 `shelf.order`；iOS 须落本地数据库，不能把浏览器存储当跨设备同步。跨页排序可切换列表或使用前移/后移。
- 格式兼容新增待办 `G1-FMT1`（LUT）和 `G1-FMT2`（照片），细分步骤与验收矩阵在计划 G；**2026-10-20 已完成**：矩阵见 `交接文档/格式支持矩阵.md`，`.3dl` 已入库、`.cube` 变体兼容、照片 EXIF 转正与导入整体回滚；iOS 侧 UTType 与 HEIC/RAW 验证列入 iOS 完整版。
- 回忆功能的进一步演进（那年今日/手动回忆/持久化+seen 状态/Union-Find 聚类/收藏比例制/Ken Burns 幻灯片）经 2026-10-20 开源调研（Immich、phash-dedup、auto-curation 笔记）后**整体划入 iOS 完整版统一设计**，条目在《待办清单》阶段 2；Web 端现行 `app/api/memories.py` 为行为基线。

## 2026-10-27：首发三卷真实 LUT

上方 2026-10-20 的「恒等占位事实」保留为历史记录，不再描述当前文件。本次仅替换三款首发卷的 LUT；卷名、ISO、YAML 曲线、颗粒、光晕和 EV 参数均未改动。

| 胶卷 | 来源素材 | 当前 LUT |
| --- | --- | --- |
| `nuanyang400` | `0.1.0 lut/林馆长lightwarm暖调709.cube` | 33³ |
| `qingri100` | `0.1.0 lut/林馆长coolstyle清新-709.cube` | 33³ |
| `moji400` | `LUT合集/苹果709专用/胶片质感/CV2-胶片质感-柯达_Tri-X_BW.cube` | 65³ 经现有转换函数三线性重采样为 64³；所有节点 R=G=B |

转换复用 `scripts/convert_lab_luts.py` 的解析、重采样、数值截断与写出函数，无新增依赖。`data/luts/` 与 `ios program/IFC Cam/IFC Cam/Resources/Films/` 同名文件逐字节一致；真机 Debug 构建包内三份 LUT 的 SHA-256 也已逐一核对一致。

已实际重跑 `scripts/build_ios_reference.py`、`scripts/build_ios_reference_nograin.py` 和 `scripts/dump_lut_baseline.py`，更新完整成片、无颗粒与 LUT 数值基准。验证结果：

- Python：`tests` **153 passed**；`server/tests` **31 passed**。
- iOS 模拟器：全套 `IFC CamTests` **313 项 / 59 套件通过**；LUT 定向 **17 项通过**；普通模式无滤镜与取消选择 **2 项 UI 测试通过**。
- 30 张无颗粒基准图与 iOS 对照全部通过：nuanyang400 最差 mean |Δ| = 0.00004069（uint8），最大单像素差 1，最大分通道均值差 0.00012208；qingri100、moji400 均为 0。容差仍为 mean |Δ| ≤ 2、分通道均值差 < 0.5。
- 安全回退测试已按真实契约修正为「恒等曲线 + 无 EV + 仅 LUT」，对照 CPU/GPU 同语义输出，不再假设原图直通；恒等路径改用合成 LUT。生产回退逻辑未修改。首轮 Live Photo 测试遇既有模拟器解码错误 -11821/-16977，完整套件重跑通过。

真机构建与签名校验已成功；本次记录时手机处于 unavailable，尚未完成此版本的安装与主观色调复核。合成图和模拟器结果不替代真机实拍、肤色与观感验收。

**安装更新（2026-10-27 14:40）：** 设备已恢复为 available (paired)，`BUILD SUCCEEDED`、签名校验、`devicectl install` 与启动均成功。真机当前显示普通模式「暖色 400」实时取景，未出现滤镜加载错误；截图见 `tmp_verify/device/current-ifccam.png`。未使用清库测试夹具。日光 100、黑白 400 的实际观感仍待切换样片复核。

# 提示词：首页 UI 同步（U1/U6 线稿插画与统一线图标的原生复现）

> 2026-10-21 整理。发给 Kimi Code 新会话直接使用。范围只含首页（HomeView）；设置/相册/胶卷册/选卷四页的骨架布局已于 2026-10-20 由用户确认保持现状，不在本任务范围。可与「提示词-格子柜胶卷架视觉.md」「提示词-拍摄页滤镜预览.md」并行（本任务只动 HomeView 相关文件与 Localizable.xcstrings）。

---

先读仓库根目录 AGENTS.md，再读 docs/superpowers/specs/2026-10-18-胶片相机App-design.md 的 §2（双主题：奶油胶片 #f8f4e9 / 暗房 #191714+#e8b34b），交接文档/UI交互审查与待批准清单.md 的 U1、U6 两条（批准范围与验收记录）。

## 任务：把 Web 首页（U1/U6 定稿）的视觉同步到 iOS HomeView

### Web 侧参照（只读，不改动）
- app/static/js/pages/home.js：第 6–8 行为设置/相册/胶卷册三个 24×24 同线宽 SVG 图标；第 27 行为普通模式卡片线稿（取景构图，viewBox 146×108）；第 33 行为胶片模式卡片线稿（卷轴+胶片条+齿孔，viewBox 146×108）。
- app/static/css/home.css：卡片与线稿的配色/对比度规则（含窄屏下线稿退到右上、不穿过标题的处理）。
- 先看实际效果：仓库根目录 zsh scripts/run_preview.sh，浏览器开 http://127.0.0.1:8765/。

### iOS 侧改动（工程 ios program/IFC Cam/，路径含空格须加引号，模块名 IFC_Cam）
1. 把三段 SVG 线稿翻译成 SwiftUI Shape/Path 矢量组件（不导出 PNG/PDF 位图；线宽、端点、圆角与 Web 一致；颜色用语义色/主题色，明暗两主题各自对照）。
2. Views/HomeView.swift 的 ModeCard：右侧接入对应线稿插画（普通=取景构图，胶片=卷轴胶片条），替换现在的 SF Symbols 占位；卡片文案、尺寸、去向一律不变（U1 批准范围仅装饰）。
3. 三个入口行（相册/胶卷册/设置）的图标替换为同线宽线稿风格（U6），保持 44px 命中区与现有 accessibilityIdentifier。
4. 窄屏与长文案：320/375/390/430px 宽度下插画不挤压标题（参考 Web 的退避规则）；五语言（zh-Hans/zh-Hant/en/ja/ko）× 明暗两主题逐一出截图核对。
5. 拍摄中卷余量横幅（ActiveRollBanner）逻辑不动，只核对视觉与主题一致。

### 纪律
- 先读 skill：frontend-design（线稿转译），结构改动读 swiftui-patterns。
- 只动 HomeView 及新建的可复用线稿组件；不碰其他任何页面。
- 必须实际构建运行（iPhone 17 模拟器）；五语言 × 双主题截图存入 交接文档/ 作验收证据；长卷名/动态字号（大字体档）各至少一张。
- 新增用户可见文案进 Localizable.xcstrings 五语言（本任务原则上不应有新增文案）。
- 完成后跑 IFC CamTests 全量回归（分批跑，单次超 5 分钟会撞终端超时）；git 提交署名 vaiorettoe <gvaiorettoe@gmail.com>。
- 验收记录追加到 交接文档/UI交互审查与待批准清单.md：每项附截图路径，未验证项写「待验证」。

import fs from "node:fs";
import path from "node:path";
import {
  AlignmentType, Document, Footer, Header, HeadingLevel, ImportedXmlComponent,
  Packer, PageNumber, Paragraph, ShadingType, Table, TableCell, TableRow,
  TextRun, WidthType, convertInchesToTwip, LevelFormat,
} from "docx";

const outputPath = process.argv[2];
if (!outputPath) throw new Error("Usage: node create.js /abs/output.docx");
const assetDir = path.join(path.dirname(outputPath), "assets");
fs.mkdirSync(assetDir, { recursive: true });

const T = String.raw;
const title = T`胶片相机 App 设计说明`;
const palette = { dark: "3D372C", primary: "6A5F47", light: "A89A7C", border: "D8CFB8", fill: "F5F0E1", accent: "B05A28" };
const font = { ascii: "Times New Roman", hAnsi: "Times New Roman", cs: "Times New Roman", eastAsia: "宋体" };

const run = (text, options = {}) => new TextRun({ text, font, size: 24, ...options });
const para = (children, options = {}) => new Paragraph({
  spacing: { after: 160, line: 300 }, ...options,
  children: Array.isArray(children) ? children : [children],
});
const bodyPara = (text, options = {}) => para(run(text), { indent: { firstLine: convertInchesToTwip(0.33) }, ...options });
const bullet = (text) => para(run(text), { numbering: { reference: "b", level: 0 } });
const h1 = (text) => para(run(text, { bold: true, size: 30, color: palette.dark }), { heading: HeadingLevel.HEADING_1, spacing: { before: 320, after: 140 } });
const h2 = (text) => para(run(text, { bold: true, size: 26, color: palette.dark }), { heading: HeadingLevel.HEADING_2, spacing: { before: 240, after: 120 } });

const cell = (text, options = {}) => new TableCell({
  children: [para(run(text, options.bold ? { bold: true } : {}), { spacing: { after: 40, line: 260 } })],
  margins: { top: 100, bottom: 100, left: 120, right: 120 },
  ...options,
});
const table = (widths, rows) => new Table({
  width: { size: widths.reduce((a, b) => a + b, 0), type: WidthType.DXA },
  columnWidths: widths,
  rows: rows.map((r, i) => new TableRow({
    children: r.map((c, j) => cell(c, {
      bold: i === 0,
      shading: i === 0 ? { type: ShadingType.CLEAR, fill: palette.fill } : undefined,
      width: { size: widths[j], type: WidthType.DXA },
    })),
  })),
});

const xmlEscape = (v) => String(v).replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;").replaceAll('"', "&quot;");
const toc = (entries) => {
  const cached = entries.map(({ title: t, level, page }) => {
    const indent = Math.max(0, level - 1) * 360;
    return `<w:p><w:pPr><w:pStyle w:val="TOC${level}"/><w:tabs><w:tab w:val="right" w:leader="dot" w:pos="9000"/></w:tabs><w:ind w:left="${indent}"/></w:pPr><w:r><w:t>${xmlEscape(t)}</w:t></w:r><w:r><w:tab/></w:r><w:r><w:t>${page}</w:t></w:r></w:p>`;
  }).join("");
  return ImportedXmlComponent.fromXmlString(`<w:sdt xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:sdtPr><w:alias w:val="目录"/></w:sdtPr><w:sdtContent><w:p><w:r><w:fldChar w:fldCharType="begin" w:dirty="true"/><w:instrText xml:space="preserve"> TOC \\o &quot;1-3&quot; \\h \\z \\u </w:instrText><w:fldChar w:fldCharType="separate"/></w:r></w:p>${cached}<w:p><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p></w:sdtContent></w:sdt>`).root[0];
};

const tocEntries = [
  { title: "一、这是一个什么样的 App", level: 1, page: 2 },
  { title: "二、两种拍摄模式", level: 1, page: 2 },
  { title: "2.1 普通模式", level: 2, page: 2 },
  { title: "2.2 胶片模式", level: 2, page: 3 },
  { title: "三、胶卷", level: 1, page: 4 },
  { title: "四、相册", level: 1, page: 5 },
  { title: "五、有仪式感的细节", level: 1, page: 6 },
  { title: "六、视觉与主题", level: 1, page: 7 },
  { title: "七、实现方式与数据安全", level: 1, page: 7 },
  { title: "八、待办与未来候选", level: 1, page: 8 },
];

const children = [
  para(run(title, { bold: true, size: 40, color: palette.dark }), { heading: HeadingLevel.TITLE, alignment: AlignmentType.CENTER, spacing: { before: 600, after: 200 } }),
  para(run("把一整卷胶片，装进口袋", { size: 26, color: palette.primary }), { alignment: AlignmentType.CENTER, spacing: { after: 120 } }),
  para(run("2026 年 10 月 · 产品设计方案（内部讨论稿）", { size: 20, color: palette.light }), { alignment: AlignmentType.CENTER, spacing: { after: 480 } }),
  para(run("目录", { bold: true, size: 30, color: palette.dark }), { heading: HeadingLevel.HEADING_1, spacing: { before: 240, after: 120 } }),
  para(run(T`右键目录选择"更新域"可刷新页码。`, { italics: true, color: palette.light, size: 20 })),
  toc(tocEntries),

  // 一
  h1(T`一、这是一个什么样的 App`),
  bodyPara(T`这是一款文艺小清新风格的胶片相机 App。它做两件事：第一，让手机拍照拥有真实胶片的色彩和质感；第二，用一套完整还原真实胶片使用流程的方式，把"拍照"重新变成一件有仪式感的事。`),
  bodyPara(T`App 里有两种拍摄模式。「普通模式」轻快日常，随手拍、随手加胶片滤镜；「胶片模式」则完整模拟一台真实胶片相机——装卷、对焦、过片、拍满 36 张、送去冲扫，冲出来之前底片严格隐藏，你不知道自己拍成了什么样。`),
  bodyPara(T`开发分三步稳健推进：第一阶段做 Web 交互样机，验证算法与业务闭环；第二阶段提前做 iOS 技术小样（计划 F），在真机上攻克原子落盘、滤镜预览成片一致性、EV 语义与冲扫中断恢复四大硬指标；第三阶段开发 iOS 完整版，上架 App Store。`),

  // 二
  h1(T`二、两种拍摄模式`),
  h2(T`2.1 普通模式`),
  bodyPara(T`界面参考 iPhone 原生相机，布局干净：顶部是功能栏（闪光灯、实况照片、半格开关等），中间是取景器，底部从左到右依次是相册入口、快门键、胶片模拟入口。`),
  bullet(T`胶片模拟：首发 3 款原创精调（暖阳 400 / 晴日 100 / 墨纪 400）+ 订阅款，所见即所得；照片以"原图 + 滤镜参数"非破坏性保存，事后随时可以换滤镜或去掉滤镜。`),
  bullet(T`实况照片：总共约 3 秒（前后各约 1.5 秒）动态瞬间都做胶片调色，App 内呈现动态卡片；导出双轨分流：系统相册存 Live Photo，社交分享（微信/小红书）一键生成 3 秒无缝循环 MP4 或动态胶卷卡片。`),
  bullet(T`半格·随拍随记：灵感来自胶片时代的半格相机。开启后一张照片配一段文字，排成带齿孔的底片——竖拍（默认主流）上图下文、横拍左图右文（对齐手绘原稿）；照片保持原始比例不拉伸，可用语音、键盘或 emoji 随手记录当下的心情。`),
  h2(T`2.2 胶片模式`),
  bodyPara(T`这是对真实胶片拍摄流程的完整模拟，核心规则是"不反悔"：`),
  bullet(T`装卷：挑选胶卷（首发 3 款原创精调，后续订阅解锁），装入相机后 ISO 锁定，一卷 36 张。`),
  bullet(T`取景：取景画面不加任何滤镜（原色取景），冲扫之后才见真容。自动曝光联动测光，拍摄时 EV 滑杆直接控制硬件曝光补偿（杜绝后期管线重复变暗）。`),
  bullet(T`过片扳手：每按一次快门，必须用手指拨动屏幕上的过片扳手才能拍下一张。拨动时有棘轮的哒哒声和震动反馈，未过片快门锁定。`),
  bullet(T`半格三选一：整格（一图一格）、双影（拍 A 必拍 B）、随手记（一图一文，允许暂存空白、封卷前可补写，封卷后新增文字存为档案备注，原成片不可改）。`),
  bullet(T`冲洗与严格隐藏：拍完 36 张或随时点"冲洗"提前封卷；后台真实冲扫不人为延时，任务入库断点续冲。拍后底片严格隐藏；另设拟物暗房包装的「暗袋探视 / 掀盖验卷」主动入口，仅展示未调色潜影微缩底片，守护等待惊喜。`),
  bullet(T`机内功能保持克制：只有闪光灯、曝光补偿、半格、计数、冲洗、过片扳手，没有美颜、没有人像模式。`),

  // 三
  h1(T`三、胶卷`),
  bodyPara(T`两种模式共用同一套胶卷调色库。首版聚焦 3 款原创命名精调风格，通过 ≥30 场景样片集盲测后发布；完整 12 款作为订阅解锁内容陆续开放：`),
  table([3000, 6000], [
    [T`首发精调（3 款）`, T`风格特点与场景`],
    [T`暖阳 400（原创）`, T`人像肤色之王，暖调柔和细腻`],
    [T`晴日 100（原创）`, T`日系小清新，日光通透纯净`],
    [T`墨纪 400（原创黑白）`, T`黑白经典纪实，反差硬朗有力量`],
    [T`订阅扩展（9 款）`, T`风格方向`],
    [T`经典彩色系列（8 款）`, T`涵盖风景高饱和、空气感冷调、电影夜拍红光晕、正片浓郁等方向`],
    [T`经典黑白系列（1 款）`, T`细腻灰阶柔和黑白`],
  ]),
  para(run("")),
  bodyPara(T`此外支持免费导入用户自定义 .cube LUT，生成"我的胶卷"，与自带胶卷并列使用；导入时可选择直接使用或自动适配优化防死黑死白。全部胶卷使用原创名称与包装设计，避开商标侵权风险。`),

  // 四
  h1(T`四、相册`),
  bullet(T`时间流：参考 iPhone 相册，照片按"日期 + 拍摄地点"分组排列。`),
  bullet(T`旅拍：出发前创建旅行，期间照片自动归入；连续异地拍摄时智能建议创建旅行。`),
  bullet(T`地图足迹：照片钉在拍摄位置上，可在地图上查看足迹，支持按旅行过滤。`),
  bullet(T`胶卷架（现代拟物）：全 App 唯一现代拟物场景——预渲染 3D 实体胶卷盒素材站立在木层板上，当前正在拍摄的卷拉出暗色带齿孔独立片头，毛玻璃 chrome。点进卷内横向拉卷浏览，齿孔连看、序号 1·2·3 固定。`),
  bullet(T`导入真实胶卷：扫描件整卷导入，可记录底片型号、相机、画幅、冲洗工艺/店铺等档案信息，全部选填且日后可补。`),
  bodyPara(T`存储规则：本地原片必存；胶片模式成片只在胶卷册按卷欣赏。冲扫完成前，普通相册对拍摄中胶卷严格隐藏。`),

  // 五
  h1(T`五、有仪式感的细节`),
  h2(T`5.1 过片扳手`),
  bodyPara(T`按下快门取景器短暂黑屏模拟反光板；快门随即锁定，扳手呼吸亮起。用手指沿弧线拖动 120 度——棘轮声与一节节震动从指尖传来，到底自动弹回，计数器更新，快门上弦。未过片按快门轻晃拒绝。`),
  h2(T`5.2 随手记与半格文字`),
  bodyPara(T`半格随手记拍完弹出小浮层（不遮挡取景器），可用语音、打字或 emoji。允许暂存空白稍后再写，封卷前随时补齐；封卷后新增文字保存为档案备注，原定影成片不被修改。`),
  h2(T`5.3 震动反馈`),
  bodyPara(T`快门干脆咔哒；扳手过齿细震、到底重震；封卷和冲扫完成成功震动。整套触感按真实机械相机节奏设计，设置中可调节或关闭。`),
  h2(T`5.4 灵动岛（iPhone）`),
  bullet(T`冲扫进度：封卷后真实处理进度显示在灵动岛和锁屏上，冲扫完成本地通知。`),
  bullet(T`胶卷余量常显放在 App 首页与锁屏小组件；灵动岛仅承接冲扫、未过片提醒与录音等有明确时限的任务。`),
  h2(T`5.5 拍摄键与焦段`),
  bodyPara(T`支持 iPhone 16+ 侧边拍摄键：重按拍照、滑动切换焦段。焦段提供 13 至 200mm 定焦档位吸附，按机型动态隐藏画质不可接受的焦段。`),

  // 六
  h1(T`六、视觉与主题`),
  bodyPara(T`整体风格文艺小清新，克制不花哨。内置两套主题：浅色"奶油胶片"（米色暖调、衬线字体、圆角软控件）和深色"暗房"（炭黑底、琥珀高光），默认跟随系统，并支持自定义强调色。`),
  bodyPara(T`横竖屏全面适配：拍摄界面横屏控件转到侧边；随手记竖拍上图下文、横拍左图右文自适应；选卷界面保持竖屏沉浸。全 App 仅胶卷架采用现代拟物，其余全部界面保持扁平清爽。`),

  // 七
  h1(T`七、实现方式与数据安全`),
  bodyPara(T`架构遵循本地优先（Local-First）：本地状态机与数据库保障离线完全可用，文件写入先落盘、后事务提交，杜绝丢片；冲扫任务入库支持断点续冲。`),
  bodyPara(T`数据同步采用手动单选模式：自建云优先上线实现商业付费闭环，iCloud 后补。自建云实行分级备份套餐：标准档（¥6/月 20GB）备份定影成片、日记与档案元数据（单卷约 60~80MB，可存超 250 卷，毛利健康极高）；Pro 档提供无损 Raw 原片全量备份。`),

  // 八
  h1(T`八、待办与未来候选`),
  bullet(T`已落实：胶卷架确定采用预渲染 3D 实体素材 + 独立透明片头方案，彻底解决手绘质感不足问题。`),
  bullet(T`待办：首批 3 款精调胶卷参数通过 ≥30 场景样片集盲测验证。`),
  bullet(T`待办：iOS 技术小样（计划 F）真机调试与四大硬指标验证。`),
  bullet(T`未来候选（本期不做）：照片复古日期戳、随机漏光、双重曝光、鱼眼镜头。`),
];

const doc = new Document({
  features: { updateFields: true },
  numbering: { config: [{ reference: "b", levels: [{ level: 0, format: LevelFormat.BULLET, text: "•", alignment: AlignmentType.LEFT, style: { paragraph: { indent: { left: convertInchesToTwip(0.3), hanging: convertInchesToTwip(0.18) } } } }] }] },
  sections: [{
    properties: { page: { margin: { top: 1440, bottom: 1440, left: 1440, right: 1440 } } },
    headers: { default: new Header({ children: [para(run(title, { bold: true, color: palette.primary, size: 20 }), { alignment: AlignmentType.CENTER })] }) },
    footers: { default: new Footer({ children: [para(new TextRun({ children: [PageNumber.CURRENT] }), { alignment: AlignmentType.CENTER })] }) },
    children,
  }],
});

fs.writeFileSync(outputPath, await Packer.toBuffer(doc));

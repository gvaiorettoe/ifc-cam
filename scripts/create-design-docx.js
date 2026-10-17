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
  bodyPara(T`App 里有两种拍摄模式。「普通模式」轻快日常，随手拍、随手加胶片滤镜；「胶片模式」则完整模拟一台真实胶片相机——装卷、对焦、过片、拍满 36 张、送去冲扫，冲出来之前你不知道自己拍成了什么样。`),
  bodyPara(T`开发分两步走：先做一个网页版原型，把胶片调色算法和所有交互逻辑验证透；再开发 iOS 原生版本，上架 App Store。`),

  // 二
  h1(T`二、两种拍摄模式`),
  h2(T`2.1 普通模式`),
  bodyPara(T`界面参考 iPhone 原生相机，布局干净：顶部是功能栏（闪光灯、实况照片、半格开关等），中间是取景器，底部从左到右依次是相册入口、快门键、胶片模拟入口。`),
  bullet(T`胶片模拟：内置 12 款经典胶卷（10 彩色 + 2 黑白）滤镜，所见即所得；照片以"原图 + 滤镜参数"的方式保存，事后随时可以换滤镜或去掉滤镜，不会有"拍完救不回来"的遗憾。`),
  bullet(T`实况照片：快门前后 3 秒的动态瞬间也会一并做胶片调色，动起来也是胶片色。`),
  bullet(T`半格·随拍随记：灵感来自胶片时代的半格相机。开启后，一张照片配一段文字，排成一张带齿孔的"底片"——横拍的照片上图下文，竖拍的照片左图右文；可以用语音、键盘或 emoji 随手记录当下的心情。`),
  h2(T`2.2 胶片模式`),
  bodyPara(T`这是对真实胶片拍摄流程的完整模拟，核心规则是"不反悔"：`),
  bullet(T`装卷：先挑选胶卷（Portra 400、富士 C100 等 12 款，各有性格），装入相机后 ISO 锁定，一卷 36 张。`),
  bullet(T`取景：取景画面不加任何滤镜，跟真实胶片机的取景器一样——你看到的不是最终的胶片色，冲扫之后才见真容。曝光由系统自动保证准确，懂摄影的用户可以用 ±3 档曝光补偿玩"过曝半档"这类胶片技巧。`),
  bullet(T`过片扳手：每按一次快门，必须用手指拨动屏幕上的过片扳手才能拍下一张。拨动时有棘轮的哒哒声和震动反馈，和真实相机一样"上弦"。`),
  bullet(T`半格：可以选择一张底片装两张照片（双影），或一张底片一半照片一半文字（随手记）。`),
  bullet(T`冲洗：拍完 36 张，或者随时点"冲洗"提前结束。冲洗前会明确提醒：封卷后这卷不能再拍、也不能改。确认后照片在后台快速处理（不会故意让人等），冲扫完成后这卷胶卷进入"胶卷册"，永久只读。`),
  bullet(T`机内功能保持克制：只有闪光灯、曝光补偿、半格、计数、冲洗、过片扳手，没有美颜、没有人像模式。`),

  // 三
  h1(T`三、胶卷`),
  bodyPara(T`两种模式共用同一套胶卷调色库。首批 12 款在经典程度和色彩差异上都经过挑选：`),
  table([3000, 6000], [
    [T`彩色（10 款）`, T`特点`],
    [T`Kodak Portra 400 / 160`, T`人像肤色之王，暖调柔和`],
    [T`Kodak Gold 200`, T`暖阳金调，日常怀旧`],
    [T`Kodak Ektar 100`, T`高饱和风景卷，红绿极艳`],
    [T`Fujicolor C100`, T`日系小清新，青绿通透`],
    [T`Fuji Pro 400H`, T`冷淡空气感`],
    [T`CineStill 800T`, T`夜拍灯光卷，招牌红光晕`],
    [T`Kodak Ultramax 400`, T`高对比浓郁，街头感`],
    [T`Fuji Velvia 100（正片）`, T`风光之王，蓝绿浓烈`],
    [T`Kodak Ektachrome E100（正片）`, T`冷调通透`],
    [T`黑白（2 款）`, T`特点`],
    [T`Kodak Tri-X 400`, T`颗粒粗犷、高对比，街拍经典`],
    [T`Ilford HP5 Plus`, T`灰阶细腻柔和`],
  ]),
  para(run("")),
  bodyPara(T`此外，懂后期的用户还可以导入自己的 LUT 调色文件，生成"我的胶卷"，与自带胶卷并列使用；导入时可选择直接使用，或由 App 自动适配优化，防止套用后画面过暗过曝。`),
  bodyPara(T`版权说明：界面中胶卷的视觉只保留各品牌的标志性配色气质（如 Ektar 的黑身彩虹条、富士的绿），不复制真实包装与商标图形。`),

  // 四
  h1(T`四、相册`),
  bullet(T`时间流：参考 iPhone 相册，照片按"日期 + 拍摄地点"分组排列。`),
  bullet(T`旅拍：出发前创建一个旅行（如"京都 · 10.20–10.27"），这期间拍的照片自动归入；如果 App 检测到你在异地连续拍了几天，也会主动建议创建一个旅行相册。`),
  bullet(T`地图足迹：照片钉在拍摄时的位置上，可以在地图上看到"这趟旅行都在哪里拍了什么"，可按某次旅行单独过滤。`),
  bullet(T`胶卷册：胶片模式冲扫出来的作品，按"一卷一卷"收藏。点进一卷，像手里拉着一条真实的底片——横向拖动浏览，带齿孔和 1、2、3 的序号，顺序固定不能打乱。`),
  bullet(T`导入真实胶卷：在胶片机拍的真实胶卷（冲扫店的扫描件）也可以整卷导入，和 App 内拍摄的胶卷放在一起。导入时可记录底片型号、拍摄相机、画幅、冲洗工艺、冲洗机器、冲洗店铺、冲洗时间等档案信息，全部选填。`),
  bodyPara(T`存储规则：胶片模式的原始底片存在普通相册里；套用了胶片调色的成片只在胶卷册中按卷欣赏。所有数据只存在用户自己的设备上。`),

  // 五
  h1(T`五、有仪式感的细节`),
  h2(T`5.1 过片扳手`),
  bodyPara(T`按下快门，取景器会像真实相机的反光板一样短暂黑一下；快门随即锁定，右下角的扳手亮起。用手指沿弧线真的"拨"它 120 度——棘轮的哒哒声和一节一节的震动从指尖传来，到底自动弹回，计数器跳一格，快门重新上弦。没上弦就按快门，快门键会轻轻晃一下拒绝你。`),
  h2(T`5.2 随手记的文字规则`),
  bodyPara(T`半格模式下，只有一张底片的第一格能配文字：拍完会弹出一个小卡片（不遮挡取景画面），可以语音、打字或 emoji。如果第一格没写，第二格就永远是纯照片，不能再补——和真实胶片一样，落笔不悔。`),
  h2(T`5.3 震动反馈`),
  bodyPara(T`快门是干脆的一下"咔"；扳手是每过一齿一次细震、到底一次重震；封卷和冲扫完成有成功的震动反馈。整套触感按真实机械相机的节奏设计。`),
  h2(T`5.4 灵动岛（iPhone）`),
  bullet(T`冲扫进度：封卷后冲扫的过程会显示在灵动岛和锁屏上，像把胶卷送去冲扫店等取件，好了会收到"你的胶卷冲好了"的通知。`),
  bullet(T`拍摄中：灵动岛常显当前胶卷和剩余张数，抬眼可见。`),
  bullet(T`未过片提醒：拍完忘了拨扳手，灵动岛会出现一个小扳手图标提醒。`),
  h2(T`5.5 拍摄键与焦段`),
  bodyPara(T`支持 iPhone 16 及以后机型的侧边拍摄键：轻按对焦、重按拍照、滑动切换焦段。焦段提供 13 / 24 / 35 / 50 / 70 / 85 / 105 / 200mm 八个定焦档位（像拧定焦镜头一样逐档吸附，不做无级变焦）；App 会根据每台手机的镜头配置，只显示画质能接受的焦段。`),

  // 六
  h1(T`六、视觉与主题`),
  bodyPara(T`整体风格文艺小清新，克制不花哨。内置两套主题：浅色"奶油胶片"（米色暖调、衬线字体、圆角软控件，像一本旧相册）和深色"暗房"（炭黑底、琥珀高光，像冲洗胶卷的暗房），并支持用户自定义主题色。`),
  bodyPara(T`横竖屏全面适配：拍摄界面横屏时控件像 iPhone 一样转到侧边；随拍随记界面跟随手机旋转，但排版规则永远不变；选卷界面保持竖屏沉浸。布局自动避开灵动岛和刘海区域。`),

  // 七
  h1(T`七、实现方式与数据安全`),
  bodyPara(T`技术路线上，先用 Python 搭建网页版原型验证算法与交互，再用苹果原生技术（Swift / SwiftUI）开发正式版。胶卷调色的核心参数是标准格式文件，两个版本完全一致，保证网页版验证过的色彩就是最终上架版的色彩。`),
  bodyPara(T`所有照片和数据只存在用户自己的设备上，不需要注册账号，不上传服务器；后续将通过 iCloud 在用户自己的苹果设备间同步。原图永不修改，所有滤镜效果都可撤销。`),

  // 八
  h1(T`八、待办与未来候选`),
  bullet(T`待办：选卷界面的胶卷罐视觉需要重绘（当前版本写实度不满意，正式开发时用插画级素材重做）。`),
  bullet(T`待办：首批 12 款胶卷的调色参数需要用真实胶片扫描样片逐款校色，是开发期最大的工作量。`),
  bullet(T`未来候选功能（本期不做）：照片角落的复古日期戳、随机漏光效果、双重曝光、鱼眼镜头。`),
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

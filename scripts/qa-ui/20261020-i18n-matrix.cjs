// G3 五语言 × 双主题全页面版式走查 + G2.0 巡检证据 + G5 全页面截图。
// 每页：等就绪 → 溢出/截断扫描 → 截图。仅针对 8766 隔离 QA 库（已有多状态卷与自定义胶卷）。
const { chromium } = require('/Users/vaiorettoe/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright');
const fs = require('node:fs');
const BASE = process.env.QA_URL || 'http://127.0.0.1:8766';
if (!BASE.endsWith(':8766')) throw new Error('Use the isolated QA server on 8766');
const out = '交接文档/2026-10-20-G3五语言版式'; fs.mkdirSync(out, { recursive: true });

const LANGS = ['zhCN', 'zhTW', 'en', 'ja', 'ko'];
const THEMES = ['darkroom', 'cream'];
// 每页：hash、就绪选择器、就绪前可选操作
const PAGES = [
  { id: '首页', hash: '#/', ready: '.home-mode-card, .page' },
  { id: '普通拍摄', hash: '#/shoot/normal', ready: '#shutter:not([disabled])', timeout: 15000 },
  { id: '胶片拍摄', hash: '#/shoot/film?roll=1', ready: '#shutter:not([disabled])', timeout: 15000 },
  { id: '选卷', hash: '#/films', ready: '.film-picker, .page' },
  { id: '胶卷架-拍摄中', hash: '#/shelf', ready: '.shelf-roll-primary' },
  { id: '胶卷架-已成片', hash: '#/shelf', ready: '.shelf-roll-primary', act: "document.querySelector('[data-tab=developed]')?.click()" },
  { id: '胶卷架-导入卷', hash: '#/shelf', ready: '.shelf-roll-primary', act: "document.querySelector('[data-tab=imported]')?.click()" },
  { id: '拉卷', hash: '#/strip?roll=2', ready: '.strip-frame, .page' },
  { id: '图库', hash: '#/album', ready: '.photo-tile, .page' },
  { id: '导入', hash: '#/import', ready: '.page' },
  { id: '设置', hash: '#/settings', ready: '#settings' },
];

(async () => {
  const browser = await chromium.launch({ headless: true, args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream'] });
  const context = await browser.newContext({ viewport: { width: 390, height: 844 }, permissions: ['camera'] });
  const page = await context.newPage();
  const errors = [];
  page.on('pageerror', (e) => errors.push(`${page.url()}: ${e.message}`));
  const matrix = [];
  const overflowScan = () => page.evaluate(() => {
    const bad = [];
    if (document.documentElement.scrollWidth > window.innerWidth + 1) bad.push('document-horizontal-overflow');
    for (const n of document.querySelectorAll('.page *')) {
      const cs = getComputedStyle(n);
      if (cs.overflowX !== 'visible' || n.children.length) continue;   // 省略号是刻意设计
      if (n.scrollWidth > n.clientWidth + 1 && n.textContent.trim()) {
        bad.push(`${n.tagName}.${n.className}:${n.textContent.trim().slice(0, 24)}`);
      }
    }
    return bad;
  });

  await page.goto(BASE + '/#/');
  await page.waitForTimeout(500);
  for (const lang of LANGS) for (const theme of THEMES) {
    await page.evaluate(({ lang, theme }) => {
      localStorage.setItem('camera.captureLocation', 'off');
      localStorage.setItem('lang', lang); localStorage.setItem('theme', theme);
    }, { lang, theme });
    await page.reload();   // 重读语言与主题
    await page.waitForTimeout(400);
    for (const p of PAGES) {
      await page.goto(BASE + '/' + p.hash);
      try {
        await page.waitForSelector(p.ready, { timeout: p.timeout || 8000 });
      } catch { matrix.push({ page: p.id, lang, theme, issue: 'ready-timeout' }); }
      if (p.act) { await page.evaluate(p.act); }
      await page.waitForTimeout(700);
      const issues = await overflowScan();
      matrix.push({ page: p.id, lang, theme, issues });
      await page.screenshot({ path: `${out}/${p.id}-${lang}-${theme}.png` });
    }
  }
  fs.writeFileSync(out + '/matrix.json', JSON.stringify({ matrix, errors }, null, 2));
  const bad = matrix.filter((m) => m.issues?.length || m.issue);
  console.log(`pages: ${matrix.length}, with issues: ${bad.length}, pageerrors: ${errors.length}`);
  for (const b of bad) console.log('ISSUE', b.page, b.lang, b.theme, b.issue || b.issues.slice(0, 3));
  for (const e of errors.slice(0, 8)) console.log('PAGEERROR', e);
  await browser.close();
})().catch((e) => { console.error(e); process.exit(1); });

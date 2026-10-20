const { chromium } = require('/Users/vaiorettoe/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright');
const fs = require('node:fs');
const OUT = '交接文档/2026-10-20-权限与强调色验收';
fs.mkdirSync(OUT, { recursive: true });

(async () => {
  const browser = await chromium.launch({ headless: true });
  const context = await browser.newContext({
    viewport: { width: 390, height: 844 },
    permissions: ['geolocation'],
    geolocation: { latitude: 31.23, longitude: 121.47 },
  });
  await context.addInitScript(() => {
    if (!localStorage.getItem('theme')) localStorage.setItem('theme', 'darkroom');
    if (!localStorage.getItem('lang')) localStorage.setItem('lang', 'zhCN');
    localStorage.removeItem('camera.captureLocation');
  });
  const page = await context.newPage();
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  await page.goto('http://127.0.0.1:8765/#/settings');
  await page.locator('#settings').waitFor();
  await page.waitForTimeout(300);
  if (await page.locator('.location-choice-card').count()) throw new Error('Old permission gate is visible');
  if (await page.locator('.settings-accent-option').count() !== 5) throw new Error('Expected five accents');
  await page.locator('[data-accent="green"]').click();
  const state = await page.evaluate(() => ({
    accent: getComputedStyle(document.documentElement).getPropertyValue('--accent').trim(),
    selected: document.querySelector('[data-accent="green"]').getAttribute('aria-pressed'),
    location: document.querySelector('#locationVal').textContent,
    overflow: document.documentElement.scrollWidth > innerWidth,
  }));
  if (state.accent !== '#80c5b3' || state.selected !== 'true' || state.location !== '开启' || state.overflow) {
    throw new Error(`Dark settings state: ${JSON.stringify(state)}`);
  }
  await page.screenshot({ path: `${OUT}/设置-暗色.png` });
  await page.goto('http://127.0.0.1:8765/#/');
  await page.locator('.home-settings').waitFor();
  await page.waitForTimeout(300);
  await page.screenshot({ path: `${OUT}/首页-暗色.png` });
  await page.evaluate(() => localStorage.setItem('theme', 'cream'));
  await page.reload();
  await page.locator('.home-settings').waitFor();
  await page.waitForTimeout(300);
  await page.screenshot({ path: `${OUT}/首页-浅色.png` });
  await page.goto('http://127.0.0.1:8765/#/settings');
  await page.locator('#settings').waitFor();
  await page.waitForTimeout(300);
  await page.screenshot({ path: `${OUT}/设置-浅色.png` });
  for (const width of [320, 390]) {
    await page.setViewportSize({ width, height: 844 });
    for (const theme of ['cream', 'darkroom']) {
      for (const lang of ['zhCN', 'zhTW', 'en', 'ja', 'ko']) {
        await page.evaluate(({ theme, lang }) => {
          localStorage.setItem('theme', theme);
          localStorage.setItem('lang', lang);
        }, { theme, lang });
        await page.reload();
        await page.locator('#settings').waitFor();
        const layout = await page.evaluate(() => ({
          overflow: document.documentElement.scrollWidth > innerWidth,
          swatches: document.querySelectorAll('.settings-accent-option').length,
          chosen: document.querySelectorAll('.settings-accent-option[aria-pressed="true"]').length,
          language: document.documentElement.lang,
        }));
        const expectedLang = { zhCN: 'zh-CN', zhTW: 'zh-TW', en: 'en', ja: 'ja', ko: 'ko' }[lang];
        if (layout.overflow || layout.swatches !== 5 || layout.chosen !== 1 || layout.language !== expectedLang) {
          throw new Error(`${width}/${theme}/${lang}: ${JSON.stringify(layout)}`);
        }
      }
    }
  }
  const denied = await browser.newContext({ viewport: { width: 390, height: 844 }, permissions: [] });
  const deniedPage = await denied.newPage();
  await deniedPage.goto('http://127.0.0.1:8765/#/settings');
  await deniedPage.locator('#settings').waitFor();
  const deniedState = await deniedPage.evaluate(() => ({
    permission: document.querySelector('#locationVal').textContent,
    gate: !!document.querySelector('.location-choice-card'),
  }));
  if (deniedState.gate || deniedState.permission !== 'Not authorized') {
    throw new Error(`Denied location state: ${JSON.stringify(deniedState)}`);
  }
  await denied.close();
  if (errors.length) throw new Error(errors.join('\n'));
  console.log('PASS: entry, granted/denied location, five accents, persistence, 320/390px × two themes × five languages, no overflow or page errors');
  await browser.close();
})().catch(error => { console.error(error); process.exitCode = 1; });

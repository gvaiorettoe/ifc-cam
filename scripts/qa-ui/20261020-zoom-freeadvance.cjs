// G1 收尾验收：变焦成片裁切（W2 缺陷修复）+ 免过片状态同步（W8 缺陷修复）
// + 未过片退出重进恢复、拍满流程（W10-lite 页面路径）。
// 仅可针对 8766 隔离 QA 服务运行；fake 摄像头合成画面，不触用户数据。
const { chromium } = require('/Users/vaiorettoe/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const BASE = process.env.QA_URL || 'http://127.0.0.1:8766';
if (!BASE.endsWith(':8766')) throw new Error('Use the isolated QA server on 8766');
const out = '交接文档/2026-10-20-G1变焦过片验收'; fs.mkdirSync(out, { recursive: true });

(async () => {
  const browser = await chromium.launch({ headless: true, args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream'] });
  const context = await browser.newContext({ viewport: { width: 390, height: 844 }, permissions: ['camera'], isMobile: true, hasTouch: true });
  await context.addInitScript(() => {
    localStorage.setItem('camera.captureLocation', 'off');
    if (!localStorage.getItem('lang')) localStorage.setItem('lang', 'zhCN');
    if (!localStorage.getItem('theme')) localStorage.setItem('theme', 'darkroom');
    // 拍照证据：记录对 video 的 9 参数 drawImage（源裁切矩形）
    window.__frames = [];
    const orig = CanvasRenderingContext2D.prototype.drawImage;
    CanvasRenderingContext2D.prototype.drawImage = function (...args) {
      if (args.length === 9 && args[0] instanceof HTMLVideoElement) window.__frames.push(args.slice(1));
      return orig.apply(this, args);
    };
  });
  const page = await context.newPage();
  const errors = []; page.on('pageerror', (e) => errors.push(e.message));
  const results = []; const ok = (n) => { results.push(n); console.log('PASS ' + n); };
  const post = (p, data) => context.request.post(BASE + p, { data });
  const put = (p, data) => context.request.put(BASE + p, { data });
  const getJson = async (p) => (await context.request.get(BASE + p)).json();
  const counter = () => page.locator('#counter').textContent();
  const waitCounter = (exp) => page.waitForFunction((e) => document.querySelector('#counter')?.textContent === e, exp);
  const videoSize = () => page.evaluate(() => { const v = document.querySelector('.viewfinder video'); return [v.videoWidth, v.videoHeight]; });
  const lastFrame = () => page.evaluate(() => window.__frames.at(-1));
  const cropOf = (vw, vh, z) => { const s = Math.max(1, z), w = vw / s, h = vh / s; return [(vw - w) / 2, (vh - h) / 2, w, h]; };

  // ---- A. 普通模式：变焦后保存的照片 = 预览同一中心裁切 ----
  await page.goto(BASE + '/#/shoot/normal');
  await page.waitForFunction(() => !document.querySelector('#shutter')?.disabled);
  await page.locator('.camera-zoom-pill[data-group="tele"]').click();           // 100mm = 4x
  await page.waitForFunction(() => document.querySelector('.camera-zoom-readout')?.textContent === '100mm');
  await page.waitForTimeout(250);                                               // 等 transform 过渡落定
  assert.match(await page.evaluate(() => document.querySelector('.viewfinder video').style.transform), /scale\(4/);
  await page.locator('#shutter').click();
  await page.waitForFunction(() => document.querySelector('.capture-status')?.textContent === '已保存');
  let [vw, vh] = await videoSize();
  assert.deepEqual((await lastFrame()).slice(0, 4), cropOf(vw, vh, 4));
  await page.screenshot({ path: out + '/普通-变焦4x-390.png' });
  await page.locator('.camera-zoom-pill[data-group="wide"]').click();           // 13mm = 0.5x（预览不缩，成片全幅）
  await page.waitForFunction(() => document.querySelector('.camera-zoom-readout')?.textContent === '13mm');
  await page.locator('#shutter').click();
  await page.waitForFunction(() => document.querySelectorAll('.capture-status.visible').length >= 0
    && document.querySelector('.capture-status')?.textContent === '已保存');
  assert.deepEqual((await lastFrame()).slice(0, 4), [0, 0, vw, vh]);
  ok('普通模式：4x 成片中心裁切与预览一致；0.5x 全幅不虚构更广画面');

  // ---- B. 胶片模式：变焦成片裁切 ----
  const rollB = await (await post('/api/rolls', { film_id: 'moji400', name: 'QA 变焦卷', half_mode: 'full' })).json();
  await page.goto(BASE + '/#/shoot/film?roll=' + rollB.id);
  await page.waitForFunction(() => !document.querySelector('#shutter')?.disabled);
  await page.locator('.camera-zoom-pill[data-group="standard"]').click();       // 已激活→循环到 48mm = 2x
  await page.waitForFunction(() => document.querySelector('.camera-zoom-readout')?.textContent === '48mm');
  await page.waitForTimeout(250);
  await page.locator('#shutter').click();
  await waitCounter('第 1 格 ｜ 已拍 1 张');
  [vw, vh] = await videoSize();
  assert.deepEqual((await lastFrame()).slice(0, 4), cropOf(vw, vh, 2));
  ok('胶片模式：2x 成片中心裁切与预览一致');

  // ---- C. 免过片：半格位置与满卷提示实时同步 ----
  await put('/api/settings', { free_advance: true });
  const rollC = await (await post('/api/rolls', { film_id: 'moji400', name: 'QA 免过片双影', half_mode: 'twin', trial: true })).json();
  await page.goto(BASE + '/#/shoot/film?roll=' + rollC.id);
  await page.waitForFunction(() => !document.querySelector('#shutter')?.disabled);
  for (let i = 1; i <= 24; i++) {
    await page.locator('#shutter').click();
    const seq = i % 2 === 1 ? (i + 1) / 2 : i / 2 + 1;
    const slot = i % 2 === 1 ? '·B' : '';
    await waitCounter(`第 ${seq} 格${slot} ｜ 已拍 ${i} 张`);
    assert.equal(await page.locator('#lever').evaluate((n) => n.style.opacity), '0.45');  // 免过片：扳手不待命
    assert.equal(await page.locator('#shutter').isEnabled(), true);                       // 快门不锁定
  }
  await page.getByRole('dialog').waitFor();                                               // 拍满自动弹冲洗确认
  assert.match(await page.locator('.ifc-dialog header p').textContent(), /已拍 24\/12 张/);
  await page.screenshot({ path: out + '/免过片-拍满24张-390.png' });
  await page.locator('.ifc-dialog-cancel').click();
  await page.locator('#shutter').click();                                                 // 满卷再拍：409 提示
  await page.getByRole('dialog').waitFor();
  assert.match(await page.locator('.ifc-dialog header p').textContent(), /已拍满/);
  await page.locator('.ifc-dialog-cancel').click();
  assert.equal((await getJson('/api/rolls/' + rollC.id)).shot_count, 24);
  ok('免过片：24 张双影位置逐拍同步、拍满自动弹冲洗确认、满卷再拍被拒');
  await put('/api/settings', { free_advance: false });

  // ---- D. 未过片退出再进入：状态完整恢复 ----
  const rollD = await (await post('/api/rolls', { film_id: 'moji400', name: 'QA 恢复卷', half_mode: 'full', trial: true })).json();
  await page.goto(BASE + '/#/shoot/film?roll=' + rollD.id);
  await page.waitForFunction(() => !document.querySelector('#shutter')?.disabled);
  await page.locator('#shutter').click();
  await waitCounter('第 1 格 ｜ 已拍 1 张');
  assert.equal(await page.locator('#lever').evaluate((n) => n.style.opacity), '1');       // 扳手待命
  await page.goto(BASE + '/#/');
  await page.waitForTimeout(300);
  await page.goto(BASE + '/#/shoot/film?roll=' + rollD.id);
  await page.waitForFunction(() => !document.querySelector('#shutter')?.disabled);
  assert.equal(await counter(), '第 1 格 ｜ 已拍 1 张');
  assert.equal(await page.locator('#lever').evaluate((n) => n.style.opacity), '1');
  await page.locator('#shutter').click();                                                 // 未过片按快门：拒绝
  await page.waitForTimeout(400);
  assert.equal((await getJson('/api/rolls/' + rollD.id)).shot_count, 1);
  await page.locator('#lever').press('Enter');                                            // 键盘过片
  await waitCounter('第 2 格 ｜ 已拍 1 张');
  await page.locator('#shutter').click();
  await waitCounter('第 2 格 ｜ 已拍 2 张');
  ok('未过片退出再进入：计数/扳手/快门锁定准确恢复，拒绝拍摄不丢张');

  // ---- E. 默认模式拍满 12 格体验卷：过片后自动弹冲洗确认 ----
  const rollE = await (await post('/api/rolls', { film_id: 'moji400', name: 'QA 满卷', half_mode: 'full', trial: true })).json();
  await page.goto(BASE + '/#/shoot/film?roll=' + rollE.id);
  await page.waitForFunction(() => !document.querySelector('#shutter')?.disabled);
  for (let i = 1; i <= 12; i++) {
    await page.locator('#shutter').click();
    await waitCounter(`第 ${i} 格 ｜ 已拍 ${i} 张`);
    await page.locator('#lever').press('Enter');
    if (i < 12) await waitCounter(`第 ${i + 1} 格 ｜ 已拍 ${i} 张`);
  }
  await page.getByRole('dialog').waitFor();
  assert.match(await page.locator('.ifc-dialog h2').textContent(), /冲洗这卷胶卷/);
  assert.match(await page.locator('.ifc-dialog header p').textContent(), /已拍 12\/12 张/);
  await page.screenshot({ path: out + '/默认模式-拍满12格-390.png' });
  await page.locator('.ifc-dialog-cancel').click();                                       // 取消不越界
  await page.locator('#shutter').click();
  await page.getByRole('dialog').waitFor();
  assert.match(await page.locator('.ifc-dialog header p').textContent(), /已拍满/);
  await page.locator('.ifc-dialog-cancel').click();
  assert.equal((await getJson('/api/rolls/' + rollE.id)).shot_count, 12);
  ok('默认模式：12 格拍满过片后自动弹冲洗确认，取消后满卷再拍被拒、计数不越界');

  assert.deepEqual(errors, []);
  ok('全流程无浏览器运行时错误');
  fs.writeFileSync(out + '/results.json', JSON.stringify({ results }, null, 2));
  await browser.close();
})().catch((e) => { console.error(e); process.exit(1); });

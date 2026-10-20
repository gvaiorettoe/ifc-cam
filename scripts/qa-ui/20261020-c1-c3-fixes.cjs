// C1–C3 交互修复验收（C4 经代码核查已由并行会话完成：全站无原生 prompt/alert/confirm）。
// 仅可针对 8766 隔离 QA 服务运行；模拟相机合成画面，不触用户数据。
const { chromium } = require('/Users/vaiorettoe/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const BASE = process.env.QA_URL || 'http://127.0.0.1:8766';
if (!BASE.endsWith(':8766')) throw new Error('Use the isolated QA server on 8766');
const out = '交接文档/2026-10-20-C1-C4修复验收'; fs.mkdirSync(out, { recursive: true });

(async () => {
  const browser = await chromium.launch({ headless: true, args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream'] });
  const context = await browser.newContext({ viewport: { width: 320, height: 700 }, permissions: ['camera'] });
  await context.addInitScript(() => {
    localStorage.setItem('camera.captureLocation', 'off');
    localStorage.setItem('lang', 'zhCN'); localStorage.setItem('theme', 'darkroom');
  });
  const page = await context.newPage();
  const errors = []; page.on('pageerror', (e) => errors.push(e.message));
  const results = []; const ok = (n) => { results.push(n); console.log('PASS ' + n); };
  const post = (p, data) => context.request.post(BASE + p, { data });
  const popup = page.locator('div.glass.ifc-glass-surface[style*="position: fixed"], div.glass.ifc-glass-surface[style*="position:fixed"]');

  // ---- C1：设置页菜单按剩余空间择向弹出，底部行不再被裁切 ----
  await page.goto(BASE + '/#/settings');
  await page.locator('#settings').waitFor();
  // 顶部「外观」行：空间充足，仍向下展开
  const themeRow = page.locator('#settings [role="button"]', { hasText: '主题' }).first();
  await themeRow.click();
  let box = await popup.boundingBox();
  let rowBox = await themeRow.boundingBox();
  assert.ok(box.y > rowBox.y, '顶部行菜单仍在下方展开');
  await page.mouse.click(10, 10);   // 点空白关闭
  // 滚动到底，「语言」行贴近视口下沿：菜单须完整可见（向上弹出或限高滚动）
  await page.locator('#settings').evaluate((n) => { n.scrollTop = n.scrollHeight; });
  const langRow = page.locator('#settings [role="button"]', { hasText: '语言' }).first();
  await langRow.click();
  await popup.waitFor();
  box = await popup.boundingBox();
  assert.ok(box.y >= 0 && box.y + box.height <= 700, `菜单须完整落在视口内，实际 y=${box.y} bottom=${box.y + box.height}`);
  const metrics = await popup.evaluate((n) => ({ maxH: n.style.maxHeight, scroll: n.scrollHeight, client: n.clientHeight }));
  assert.ok(metrics.maxH, '菜单设置了最大高度');
  assert.ok(await popup.locator('text=한국어').isVisible() || metrics.scroll > metrics.client, '末项语言可达（可见或可滚动）');
  await page.screenshot({ path: out + '/C1-语言菜单-320x700.png' });
  ok('C1 设置菜单择向弹出：底部语言行完整可见、限高可滚，顶部行仍向下');

  // ---- C2：图库弹层拖动跟手 ----
  const png = fs.readFileSync('/tmp/qa-photo.png');   // PIL 生成的 640x480 噪声图
  const up = await context.request.post(BASE + '/api/photos', { multipart: { file: { name: 'qa.png', mimeType: 'image/png', buffer: png } } });
  assert.ok(up.ok(), 'photo upload ok');
  await page.goto(BASE + '/#/album');
  await page.locator('.photo-tile').first().waitFor();
  await page.locator('.photo-tile').first().click();
  await page.locator('[data-action="info"]').click();
  const panel = page.locator('.album-sheet-info');
  await panel.waitFor();
  const handle = panel.locator('.album-sheet-handle');
  const hb = await handle.boundingBox();
  const hx = hb.x + hb.width / 2, hy = hb.y + hb.height / 2;
  // 拖把手下移 100px：跟手 1:1
  await page.mouse.move(hx, hy);
  await page.mouse.down();
  await page.mouse.move(hx, hy + 100, { steps: 6 });
  assert.equal(await panel.evaluate((n) => n.style.transform), 'translateY(100px)');
  // 中途反向回到 20px：跟手回退
  await page.mouse.move(hx, hy + 20, { steps: 5 });
  assert.equal(await panel.evaluate((n) => n.style.transform), 'translateY(20px)');
  await page.screenshot({ path: out + '/C2-弹层跟手拖动中-320.png' });
  await page.mouse.up();   // 20px < 64 阈值：保持打开并回弹
  await page.waitForTimeout(350);
  assert.equal(await panel.evaluate((n) => n.style.transform), '');
  assert.equal(await panel.isVisible(), true);
  // 上甩展开
  await page.mouse.move(hx, hy);
  await page.mouse.down();
  await page.mouse.move(hx, hy - 120, { steps: 5 });
  await page.mouse.up();
  assert.equal(await panel.evaluate((n) => n.classList.contains('expanded')), true);
  // 下拉 200px 超过阈值：收起并再拖关闭（展开后把手随面板上移，重新量取位置）
  let hb2 = await handle.boundingBox();
  await page.mouse.move(hb2.x + hb2.width / 2, hb2.y + hb2.height / 2);
  await page.mouse.down();
  await page.mouse.move(hb2.x + hb2.width / 2, hb2.y + 220, { steps: 6 });
  await page.mouse.up();
  assert.equal(await panel.evaluate((n) => n.classList.contains('expanded')), false);
  await page.waitForTimeout(350);
  hb2 = await handle.boundingBox();
  await page.mouse.move(hb2.x + hb2.width / 2, hb2.y + hb2.height / 2);
  await page.mouse.down();
  await page.mouse.move(hb2.x + hb2.width / 2, hb2.y + 260, { steps: 6 });
  await page.mouse.up();
  await page.waitForTimeout(200);
  assert.equal(await page.locator('.album-sheet-backdrop').count(), 0);
  ok('C2 弹层 1:1 跟手、中途反向回退、释放按阈值展开/收起/关闭');

  // ---- C3：过片扳手取实际位移，来回搓动不能蒙混过片 ----
  const roll = await (await post('/api/rolls', { film_id: 'moji400', name: 'QA 扳手卷', half_mode: 'full', trial: true })).json();
  await page.goto(BASE + '/#/shoot/film?roll=' + roll.id);
  await page.waitForFunction(() => !document.querySelector('#shutter')?.disabled);
  await page.locator('#shutter').click();
  await page.waitForFunction(() => document.querySelector('#counter')?.textContent === '第 1 格 ｜ 已拍 1 张');
  const lever = page.locator('#lever');
  const lb = await lever.boundingBox();
  const cx = lb.x + lb.width / 2, cy = lb.y + lb.height / 2;
  const armAngle = () => page.locator('#lever .arm').evaluate((n) => n.style.transform);
  await page.mouse.move(cx, cy); await page.mouse.down();
  await page.mouse.move(cx + 50, cy, { steps: 4 });    // 50px ≈ 25°
  assert.match(await armAngle(), /rotate\(-1[01](\.\d+)?deg\)/);   // -35+25≈-10°
  await page.mouse.move(cx, cy, { steps: 4 });         // 回到起点：角度退回
  assert.match(await armAngle(), /rotate\(-35deg\)/);
  for (let i = 0; i < 6; i++) {                        // 来回搓 6 次，累计路程远超阈值
    await page.mouse.move(cx + 60, cy, { steps: 2 });
    await page.mouse.move(cx - 60, cy, { steps: 2 });
  }
  await page.mouse.up();                               // 实际位移为零：不得过片
  await page.waitForTimeout(400);
  assert.equal(await page.locator('#counter').textContent(), '第 1 格 ｜ 已拍 1 张');
  assert.equal((await (await context.request.get(BASE + '/api/rolls/' + roll.id)).json()).shot_count, 1);
  await page.mouse.move(cx, cy); await page.mouse.down();
  await page.mouse.move(cx + 240, cy, { steps: 8 });   // 一次到位 120°
  await page.mouse.up();
  await page.waitForFunction(() => document.querySelector('#counter')?.textContent === '第 2 格 ｜ 已拍 1 张');
  ok('C3 扳手跟手转动、回搓退进度、搓动不过片、一次到位才过片');

  assert.deepEqual(errors, []);
  ok('C1–C3 走查无浏览器运行时错误');
  fs.writeFileSync(out + '/results.json', JSON.stringify({ results }, null, 2));
  await browser.close();
})().catch((e) => { console.error(e); process.exit(1); });

// G1/W3 收尾证据（浏览器部分）：胶卷架三标签、冲洗中置灰进度、完成后转正常、长卷名、导入卷。
// 前置：8766 隔离库已由 bash curl 造好五支卷（拍摄中/冲洗中/已成片/导入/超长卷名）。
const { chromium } = require('/Users/vaiorettoe/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const BASE = process.env.QA_URL || 'http://127.0.0.1:8766';
if (!BASE.endsWith(':8766')) throw new Error('Use the isolated QA server on 8766');
const out = '交接文档/2026-10-20-G1胶卷架状态验收'; fs.mkdirSync(out, { recursive: true });

(async () => {
  const browser = await chromium.launch({ headless: true });
  const context = await browser.newContext({ viewport: { width: 390, height: 844 } });
  await context.addInitScript(() => {
    localStorage.setItem('camera.captureLocation', 'off');
    localStorage.setItem('lang', 'zhCN'); localStorage.setItem('theme', 'darkroom');
  });
  const page = await context.newPage();
  const errors = []; page.on('pageerror', (e) => errors.push(e.message));
  const results = []; const ok = (n) => { results.push(n); console.log('PASS ' + n); };

  // 自造慢卷：36 张 4000×3000 噪声（curl 上传，Playwright 对超大 Buffer 支持不佳）
  const { execSync } = require('node:child_process');
  execSync(`curl -s -X PUT ${BASE}/api/settings -H 'Content-Type: application/json' -d '{"free_advance":true}' -o /dev/null`);
  const slowId = Number(execSync(`curl -s -X POST ${BASE}/api/rolls -H 'Content-Type: application/json' -d '{"film_id":"moji400","name":"QA 冲扫卷(自造)","half_mode":"full"}'`).toString().match(/"id":(\d+)/)[1]);
  for (let i = 0; i < 36; i++) execSync(`curl -s -o /dev/null -X POST ${BASE}/api/rolls/${slowId}/shoot -F file=@/tmp/huge_noise.png -F ev=0`);
  execSync(`curl -s -X PUT ${BASE}/api/settings -H 'Content-Type: application/json' -d '{"free_advance":false}' -o /dev/null`);
  console.log('slow roll seeded:', slowId);

  // 拍摄中标签：在拍卷与超长卷名
  await page.goto(BASE + '/#/shelf');
  await page.locator('.shelf-roll-primary').first().waitFor();
  await page.waitForTimeout(900);   // 等页面入场过渡落定再截图
  await page.screenshot({ path: out + '/拍摄中标签-390.png' });
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth > 391);
  assert.equal(overflow, false, '长卷名不产生水平溢出');
  ok('拍摄中标签：在拍卷与超长卷名无溢出');

  // 已成片标签：先触发慢卷冲扫（36 张 4000×3000），再进胶卷架——页面初始渲染即见冲洗中，轮询自此开始
  const dev = await context.request.post(`${BASE}/api/rolls/${slowId}/develop`);   // QA 冲扫卷4
  assert.ok(dev.ok(), 'develop started');
  await page.reload();   // 同 hash 导航不触发重挂载；reload 强制重新渲染以进入冲洗中轮询
  await page.locator('[data-tab=developed]').click();
  let progText = '';
  for (let i = 0; i < 120; i++) {
    progText = await page.evaluate(() => document.body.textContent);
    if (/\d+\/36/.test(progText)) break;
    await page.waitForTimeout(500);
  }
  const gray = await page.locator('.shelf-can-developing').count();
  assert.ok(gray >= 1, '冲洗中的罐置灰');
  assert.match(progText, /\d+\/36/, '进度数字可见');
  await page.screenshot({ path: out + '/已成片-冲洗中置灰进度-390.png' });
  const m = progText.match(/(\d+)\/36/);
  ok(`已成片标签：冲洗中置灰 + 进度 ${m ? m[0] : '?'}（页面轮询实时刷新）`);

  // 等冲完：以 API 状态为准（Node 侧轮询），再留两轮页面轮询让翻篇重排落定
  let st = 'developing';
  for (let i = 0; i < 90 && st !== 'developed'; i++) {
    await page.waitForTimeout(2000);
    st = (await (await context.request.get(`${BASE}/api/rolls/${slowId}`)).json()).status;
  }
  assert.equal(st, 'developed');
  await page.waitForTimeout(4000);
  assert.equal(await page.locator('.shelf-can-developing').count(), 0);
  await page.screenshot({ path: out + '/已成片-冲扫完成转正常-390.png' });
  ok('冲扫完成自动转正常成色（轮询检测翻转）');

  // 导入卷标签
  await page.locator('[data-tab=imported]').click();
  await page.waitForTimeout(400);
  assert.match(await page.evaluate(() => document.body.textContent), /QA 导入卷/);
  await page.screenshot({ path: out + '/导入卷标签-390.png' });
  ok('导入卷标签：归档卷可见');

  // 浅色主题对照
  await page.evaluate(() => localStorage.setItem('theme', 'cream'));
  await page.goto(BASE + '/#/shelf?theme=cream');
  await page.locator('[data-tab=developed]').click();
  await page.waitForTimeout(500);
  await page.screenshot({ path: out + '/已成片-浅色-390.png' });
  ok('浅色主题对照截图已留存');

  assert.deepEqual(errors, []);
  fs.writeFileSync(out + '/results.json', JSON.stringify({ results }, null, 2));
  await browser.close();
})().catch((e) => { console.error(e); process.exit(1); });

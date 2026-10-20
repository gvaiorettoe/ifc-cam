const {chromium}=require('/Users/vaiorettoe/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright');
const assert=require('node:assert/strict'),fs=require('node:fs');
const BASE='http://127.0.0.1:8766',out='交接文档/2026-10-20-相机胶卷架验收';
(async()=>{
 const browser=await chromium.launch({headless:true,args:['--use-fake-device-for-media-stream','--use-fake-ui-for-media-stream']});
 const context=await browser.newContext({viewport:{width:390,height:844},hasTouch:true,isMobile:true,permissions:['camera']});
 await context.addInitScript(()=>{localStorage.setItem('camera.captureLocation','off');if(!localStorage.getItem('lang'))localStorage.setItem('lang','zhCN');localStorage.setItem('shelf.tab','shooting');});
 const p=await context.newPage(),errors=[];p.on('pageerror',e=>errors.push(e.message));
 await p.goto(BASE+'/#/shelf');await p.locator('.shelf-roll-primary').first().waitFor();
 const cd=await context.newCDPSession(p);
 const touch=async(type,x,y)=>cd.send('Input.dispatchTouchEvent',{type,touchPoints:type==='touchEnd'||type==='touchCancel'?[]:[{x,y,id:1,radiusX:2,radiusY:2}]});
 let a=await p.locator('.shelf-roll-primary').first().boundingBox(),b=await p.locator('.shelf-roll-primary').nth(2).boundingBox();
 const id=await p.locator('.shelf-roll-primary').first().getAttribute('data-roll-id'),target=await p.locator('.shelf-roll-primary').nth(2).getAttribute('data-roll-id');
 await touch('touchStart',a.x+a.width/2,a.y+a.height/2);await p.waitForTimeout(480);
 for(let i=1;i<=12;i++){await touch('touchMove',a.x+a.width/2+(b.x+b.width*.8-a.x-a.width/2)*i/12,a.y+a.height/2);await p.waitForTimeout(16);}
 await touch('touchEnd');const order=await p.evaluate(()=>JSON.parse(localStorage.getItem('shelf.order')));
 assert(order.indexOf(id)>order.indexOf(target));console.log('PASS real touch long-press drag');
 await p.locator('.shelf-select-button').click();await p.waitForTimeout(470);
 await p.locator('.shelf-roll-primary').first().focus();await p.keyboard.press('Space');assert.equal(await p.locator('.shelf-roll-primary.shelf-roll-selected').count(),1);await p.keyboard.press('Escape');assert.equal(await p.locator('.shelf-selection-toolbar').isVisible(),false);console.log('PASS keyboard select and Escape');
 const photos=(await(await context.request.get(BASE+'/api/photos')).json()).photos;const photo=photos[0];
 for(const theme of ['darkroom','cream'])for(const lang of ['zhCN','zhTW','en','ja','ko']) {
  await p.setViewportSize({width:320,height:740});await p.evaluate(({theme,lang})=>{localStorage.setItem('theme',theme);localStorage.setItem('lang',lang);},{theme,lang});
  await p.goto(BASE+`/?theme=${theme}#/note?photo=${photo.id}&mode=twin`);await p.locator('#note-back').click();await p.waitForTimeout(300);
  const metrics=await p.locator('.ifc-dialog').evaluate(n=>({width:n.scrollWidth,client:n.clientWidth,bottom:n.getBoundingClientRect().bottom}));assert(metrics.width<=metrics.client+1);assert(metrics.bottom<=740);
  await p.screenshot({path:`${out}/退出-${theme}-${lang}-320.png`});
  await p.keyboard.press('Escape');assert.equal(await p.locator('.ifc-dialog').count(),0);
 }
 console.log('PASS half-exit dialog five languages / two themes / 320px');
 await p.goto(BASE+'/#/films');await p.locator('#custom').click();await p.evaluate(()=>document.documentElement.dataset.glass='solid');assert.equal(await p.locator('.ifc-dialog-main').evaluate(n=>getComputedStyle(n).backdropFilter),'none');await p.keyboard.press('Escape');console.log('PASS transparency fallback');
 // Film controls remain on the original bottom mode row; empty-roll rewind uses shared glass.
 const roll=(await(await context.request.get(BASE+'/api/rolls')).json()).rolls.find(r=>r.shot_count===0);
 await p.goto(BASE+`/#/shoot/film?roll=${roll.id}`);await p.locator('.shoot-modes').waitFor();
 assert.equal(await p.locator('.shoot-modes [data-m=full]').count(),1);
 const buttons=await p.locator('button').allTextContents();
 fs.writeFileSync(out+'/film-buttons.json',JSON.stringify(buttons));
 // Trigger by the source's stable id, checked below during inspection.
 assert.deepEqual(errors,[]);await browser.close();
})().catch(e=>{console.error(e);process.exit(1)});

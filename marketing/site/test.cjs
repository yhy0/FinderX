const {chromium}=require('playwright');
const http=require('node:http');const fs=require('node:fs');
const {existsSync}=require('node:fs');
const assert=require('node:assert/strict');
const path=require('node:path');
const port=8878,url='http://127.0.0.1:'+port;
const server=http.createServer((req,res)=>{const p=path.join(__dirname,'dist',new URL(req.url,url).pathname==='/'?'index.html':new URL(req.url,url).pathname);if(!p.startsWith(path.join(__dirname,'dist')+path.sep)||!existsSync(p)){res.writeHead(404).end();return}const ext=path.extname(p);res.setHeader('Content-Type',({'.html':'text/html; charset=utf-8','.js':'text/javascript; charset=utf-8','.css':'text/css; charset=utf-8','.png':'image/png'})[ext]||'application/octet-stream');fs.createReadStream(p).pipe(res)});
const mac='/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
(async()=>{let browser;
try{
 await new Promise((resolve,reject)=>server.once('error',reject).listen(port,'127.0.0.1',resolve));
 browser=await chromium.launch({headless:true,...((process.env.CHROME_PATH||existsSync(mac))?{executablePath:process.env.CHROME_PATH||mac}:{}),args:['--no-sandbox']});
 const page=await browser.newPage({viewport:{width:1440,height:980}});page.setDefaultTimeout(4500);
 const errors=[];page.on('pageerror',e=>errors.push(String(e)));page.on('console',m=>{if(m.type()==='error')errors.push(m.text())});
 await page.goto(url);await page.locator('[data-testid=pane-0]').waitFor();
 const feature=id=>page.locator('[data-feature='+id+']').click();
 const button=(name,scope=page)=>scope.getByRole('button',{name,exact:true});
 const row=id=>page.locator('[data-file-row='+id+']');
 const check=async(name,fn)=>{await fn();console.log('PASS '+name)};
 await check('native reference: four panes and glass rendering',async()=>{
  assert.equal(await page.locator('.pane').count(),4);
  assert.equal(await page.locator('.workspace-tab').count(),2);
  assert.equal(await page.locator('[data-glass-host]').count(),15);
  const gpu=await page.evaluate(()=>!!document.createElement('canvas').getContext('webgl2'));
  if(gpu){
   await page.waitForFunction(()=>document.querySelectorAll('[data-glass-ready][data-glass-tone=dark]').length===15,{},{timeout:10000});
   await button('切换深浅色').click();
   await page.waitForFunction(()=>document.querySelectorAll('[data-glass-ready][data-glass-tone=light]').length===15,{},{timeout:10000});
   await button('切换深浅色').click();
   await page.waitForFunction(()=>document.querySelectorAll('[data-glass-ready][data-glass-tone=dark]').length===15,{},{timeout:10000});
  }else console.log('WebGL2 unavailable on this test machine; CSS fallback is exercised separately.');
 });
 await check('workspace navigation, preview, panes',async()=>{
  await row('hero').click();await row('hero').press('Space');await page.getByRole('dialog',{name:'快速预览'}).waitFor();await page.keyboard.press('Escape');
  await button('打开 Design').click();assert.equal(await page.locator('[data-testid=pane-0] .crumb-current').innerText(),'Design');
  await button('后退',page.locator('[data-testid=pane-0]')).click();assert.equal(await page.locator('[data-testid=pane-0] .crumb-current').innerText(),'Studio');
  await button('分区布局').click();await button('4 分区').click();assert.equal(await page.locator('.pane').count(),4);await button('分区布局').click();await button('2 分区').click();
 });
 await check('move, undo, trash cancellation',async()=>{
  await row('hero').click({button:'right'});await button('移至另一分区',page.locator('.context-menu')).click();await page.locator('[data-testid=pane-1] [data-file-row=hero]').waitFor();await button('撤销').click();await page.locator('[data-testid=pane-0] [data-file-row=hero]').waitFor();
  await row('hero').click();await button('移到废纸篓').click();await button('取消').click();assert.equal(await row('hero').count(),1);
  await row('hero').dragTo(page.locator('[data-testid=pane-1] .pane-footer'));await page.locator('[data-testid=pane-1] [data-file-row=hero]').waitFor();await button('撤销').click();
 });
 await check('spotlight search and locate',async()=>{
  await feature('spotlight');await page.getByRole('textbox',{name:'聚焦搜索'}).fill('roadmap');assert.equal(await page.locator('.spot-row').count(),1);await page.getByRole('textbox',{name:'聚焦搜索'}).press('Enter');await page.locator('[data-feature=workspace][aria-selected=true]').waitFor();assert.equal(await page.locator('.file-row.selected').count(),1);
 });
 await check('shelf drop, pin, clear without deleting',async()=>{
  await feature('shelf');await row('hero').dragTo(page.locator('.shelf-drop'));assert.equal(await page.locator('.shelf-item').count(),2);await page.locator('.shelf-item').filter({hasText:'Hero concept.png'}).getByRole('button',{name:'固定',exact:true}).click();await button('清空未固定').click();assert.equal(await page.locator('.shelf-item').count(),1);assert.equal(await row('hero').count(),1);
 });
 await check('clipboard filter and reuse',async()=>{
  await feature('clipboard');await button('文本',page.locator('.clipboard-drawer')).click();assert.ok(await page.locator('.clip-card').count()>0);await button('复用到演示剪贴板').click();assert.match(await page.locator('.demo-toast').innerText(),/已复用/);
 });
 await check('diff confirmation and cancel',async()=>{
  await feature('diff');const sync=page.getByRole('button',{name:/同步至右侧/}).first();await sync.click();await button('取消').click();await sync.click();await button('确认').click();assert.match(await page.locator('.demo-toast').innerText(),/同步完成/);
 });
 await check('space category and cleanup protection',async()=>{
  await feature('space');await button('大文件',page.locator('.native-page')).click();await page.locator('.ranking').waitFor();
  await feature('cleanup');assert.ok(await page.locator('.cleanup-row input:disabled').count()>0);const before=await page.locator('.cleanup-row').count();await page.getByRole('button',{name:/立即安全清理/}).click();await button('取消').click();assert.equal(await page.locator('.cleanup-row').count(),before);await page.getByRole('button',{name:/立即安全清理/}).click();await button('确认').click();assert.ok(await page.locator('.cleanup-row').count()<before);await button('撤销',page.locator('.native-page')).click();assert.equal(await page.locator('.cleanup-row').count(),before);
 });
 await check('status eight cards and port list; agent tabs',async()=>{
  await feature('status');assert.equal(await page.locator('.status-card').count(),8);await button('监听端口').click();assert.equal(await page.locator('.process-table.alt>div').count(),3);
  await feature('agent');await button('MCP',page.locator('.native-page')).click();assert.ok(await page.locator('.agent-list button').count()>0);await page.getByRole('combobox',{name:'Agent 筛选'}).selectOption('Codex');await page.locator('.agent-detail').waitFor();
 });
 await check('Dock app follows current desktop',async()=>{
  await feature('dock');await button('桌面 2').click();await button('终端',page.locator('.spatial-dock')).click();assert.match(await page.locator('.sample-app .dialog-head').innerText(),/桌面 2/);await button('桌面 1').click();assert.equal(await page.locator('.sample-app').count(),0);await button('终端',page.locator('.spatial-dock')).click();assert.match(await page.locator('.sample-app .dialog-head').innerText(),/桌面 1/);
 });
 await check('reset, theme, English, responsive modes',async()=>{
  await button('重置演示数据').click();await button('切换深浅色').click();assert.equal(await page.locator('.demo-light').count(),1);await button('切换深浅色').click();assert.equal(await page.locator('.demo-dark').count(),1);await button('English').click();assert.match(await page.locator('h1').innerText(),/Finder X/);assert.equal(await page.locator('[data-feature=workspace]').innerText(),'Workspace');
  await page.setViewportSize({width:390,height:844});
  for(const id of ['workspace','spotlight','shelf','clipboard','diff','space','cleanup','status','agent','dock']){await feature(id);assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth),390,id+' overflow');}
  assert.equal(errors.length,0,errors.join('\n'));
 });
 // Prove that the same controls still work without WebGL; do not silently
 // conflate this with a successful hardware optical render.
 const fallback=await chromium.launch({headless:true,...((process.env.CHROME_PATH||existsSync(mac))?{executablePath:process.env.CHROME_PATH||mac}:{}),args:['--no-sandbox','--disable-webgl']});
 try{const q=await fallback.newPage({viewport:{width:1280,height:900}});await q.goto(url);await q.locator('[data-testid=pane-0]').waitFor();assert.equal(await q.evaluate(()=>!!document.createElement('canvas').getContext('webgl2')),false);assert.equal(await q.locator('[data-glass-ready]').count(),0);await q.getByRole('button',{name:'切换深浅色',exact:true}).click();await q.locator('[data-file-row=hero]').click();await q.locator('[data-file-row=hero]').press('Space');await q.getByRole('dialog',{name:'快速预览'}).waitFor();console.log('PASS forced no-WebGL fallback: dark layout and Quick Look');}finally{await fallback.close()}
 console.log('12 browser suites passed; no browser errors.');
}catch(e){console.error(e);process.exitCode=1}finally{await browser?.close();server.close()}})();

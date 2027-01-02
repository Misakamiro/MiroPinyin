// Disposable GitHub-hosted Windows: actual public v1.6.0 settings manager.
const { chromium } = require('playwright-core');
const assert = require('node:assert/strict');
const { setTimeout: delay } = require('node:timers/promises');
assert.equal(process.env.RUNNER_ENVIRONMENT,'github-hosted');
assert.equal(process.env.GITHUB_REPOSITORY,'Misakamiro/MiroPinyin');
assert.equal(process.env.MIRO_SETUP_ACCEPTANCE,'1');
const port=Number(process.argv[2]); assert(Number.isInteger(port)&&port>1024&&port<65536);
const version=process.argv[3]; assert(['1.6.0','1.6.2'].includes(version));
(async()=>{
  let browser,page; const until=Date.now()+60000;
  while(!browser&&Date.now()<until){try{browser=await chromium.connectOverCDP('http://127.0.0.1:'+port,{timeout:2500})}catch{await delay(500)}}
  assert(browser,'WebView2 did not start');
  while(!page&&Date.now()<until){page=browser.contexts().flatMap(c=>c.pages()).find(p=>/^https?:\/\/tauri\.localhost\//.test(p.url())); if(!page)await delay(250)}
  assert(page,'Settings window missing');page.setDefaultTimeout(30000);
  try {
    await page.locator('#note').filter({hasText:'设置已加载'}).waitFor();
    await page.locator('#version').filter({hasText:version}).waitFor();
    await page.getByRole('button',{name:'安装 Miro 拼音',exact:true}).click();
    await page.getByRole('heading',{name:'确认操作',exact:true}).waitFor();
    await page.locator('dialog').getByRole('button',{name:'继续',exact:true}).click();
    await page.locator('dialog h2').filter({hasText:/^操作(完成|未完成)$/}).waitFor({timeout:240000});
    assert.equal(await page.locator('dialog h2').innerText(),'操作完成');
    await page.locator('dialog').getByRole('button',{name:'关闭',exact:true}).click();
    await page.locator('#status').filter({hasText:'Miro 拼音已安装'}).waitFor();
    console.log('PASS actual public '+version+' settings installation');
  }catch(e){if(!page.isClosed()&&await page.locator('dialog[open]').count())console.log('Application message:',(await page.locator('dialog[open]').innerText()).slice(0,400));throw e}
})().then(()=>process.exit(0)).catch(e=>{console.error(e.message);process.exit(1)});

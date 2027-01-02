const { chromium } = require('playwright-core');
const assert = require('node:assert/strict');
const { setTimeout: delay } = require('node:timers/promises');
assert.equal(process.env.RUNNER_ENVIRONMENT,'github-hosted');
assert.equal(process.env.GITHUB_REF,'refs/heads/test/windows-v163-audit-acceptance');
const port=Number(process.argv[2]), version=process.argv[3], mode=process.argv[4];
assert(Number.isInteger(port)&&port>1024&&port<65536);
assert((version==='1.6.2'&&mode==='install')||(version==='1.6.3'&&['blocked','upgrade'].includes(mode)));
(async()=>{
  let browser,page; const until=Date.now()+60000;
  while(!browser&&Date.now()<until){try{browser=await chromium.connectOverCDP('http://127.0.0.1:'+port,{timeout:2500})}catch{await delay(500)}}
  assert(browser,'WebView2 did not start');
  while(!page&&Date.now()<until){page=browser.contexts().flatMap(c=>c.pages()).find(p=>/^https?:\/\/tauri\.localhost\//.test(p.url())); if(!page)await delay(250)}
  assert(page,'Settings window missing');page.setDefaultTimeout(30000);
  try{
    await page.locator('#note').filter({hasText:'设置已加载'}).waitFor();
    await page.locator('#version').filter({hasText:version}).waitFor();
    await page.getByRole('button',{name:mode==='install'?'安装 Miro 拼音':'更新 Miro 拼音',exact:true}).click();
    await page.getByRole('heading',{name:'确认操作',exact:true}).waitFor();
    await page.locator('dialog').getByRole('button',{name:'继续',exact:true}).click();
    await page.locator('dialog h2').filter({hasText:/^操作(完成|未完成)$/}).waitFor({timeout:240000});
    if(mode==='blocked'){
      assert.equal(await page.locator('dialog h2').innerText(),'操作未完成');
      assert.match(await page.locator('dialog').innerText(),/旧输入组件.*退出/);
      console.log('PASS incompatible real client prevented the switch');
    }else{
      assert.equal(await page.locator('dialog h2').innerText(),'操作完成');
      await page.locator('dialog').getByRole('button',{name:'关闭',exact:true}).click();
      await page.locator('#status').filter({hasText:'Miro 拼音已安装'}).waitFor();
      console.log('PASS actual manager installation '+version);
    }
    if(mode==='blocked')await page.locator('dialog').getByRole('button',{name:'关闭',exact:true}).click();
  }catch(e){if(!page.isClosed()&&await page.locator('dialog[open]').count())console.log('Application message:',(await page.locator('dialog[open]').innerText()).slice(0,400));throw e}
})().then(()=>process.exit(0)).catch(e=>{console.error(e.message);process.exit(1)});

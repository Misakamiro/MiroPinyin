const { chromium } = require('playwright-core');
const assert = require('node:assert/strict');
const { setTimeout: delay } = require('node:timers/promises');
assert.equal(process.env.RUNNER_ENVIRONMENT,'github-hosted');
assert.equal(process.env.GITHUB_REF,'refs/heads/test/windows-v163-signed-update');
const port=Number(process.argv[2]), version=process.argv[3], mode=process.argv[4];
assert(Number.isInteger(port)&&port>1024&&port<65536);
assert((version==='1.6.2'&&['install','online'].includes(mode))||(version==='1.6.3'&&mode==='latest'));
(async()=>{
  let browser,page; const until=Date.now()+60000;
  while(!browser&&Date.now()<until){try{browser=await chromium.connectOverCDP('http://127.0.0.1:'+port,{timeout:2500})}catch{await delay(500)}}
  assert(browser,'WebView2 did not start');
  while(!page&&Date.now()<until){page=browser.contexts().flatMap(c=>c.pages()).find(p=>/^https?:\/\/tauri\.localhost\//.test(p.url())); if(!page)await delay(250)}
  assert(page,'Settings window missing');page.setDefaultTimeout(30000);
  try{
    await page.locator('#note').filter({hasText:'设置已加载'}).waitFor();
    await page.locator('#version').filter({hasText:version}).waitFor();
    if(mode==='install'){
      await page.getByRole('button',{name:'安装 Miro 拼音',exact:true}).click();
      await page.getByRole('heading',{name:'确认操作',exact:true}).waitFor();
      await page.locator('dialog').getByRole('button',{name:'继续',exact:true}).click();
      await page.locator('dialog h2').filter({hasText:/^操作(完成|未完成)$/}).waitFor({timeout:240000});
      assert.equal(await page.locator('dialog h2').innerText(),'操作完成');
      await page.locator('dialog').getByRole('button',{name:'关闭',exact:true}).click();
      await page.locator('#status').filter({hasText:'Miro 拼音已安装'}).waitFor();
      console.log('PASS actual stable manager installation '+version); return;
    }
    await page.locator('nav button[data-page="6"]').click();
    await page.getByText('当前版本 '+version+' · Windows x64',{exact:true}).waitFor();
    await page.getByRole('button',{name:'检查更新',exact:true}).click();
    if(mode==='latest'){
      await page.getByText('当前已是最新版本。',{exact:true}).waitFor({timeout:75000}); return;
    }
    await page.locator('article p').filter({hasText:/^新版 1\.6\.3 /}).waitFor({timeout:75000});
    console.log('PASS old stable offered verified public stable 1.6.3');
    await page.getByRole('button',{name:'立即更新',exact:true}).click();
    await page.getByRole('heading',{name:'更新至 1.6.3',exact:true}).waitFor();
    const closed=Promise.race([page.waitForEvent('close',{timeout:240000}),new Promise(resolve=>browser.once('disconnected',resolve))]);
    await page.locator('dialog').getByRole('button',{name:'继续',exact:true}).click();
    await closed; console.log('PASS confirmed signed download and old settings UI closed');
  }catch(e){if(!page.isClosed()&&await page.locator('dialog[open]').count())console.log('Application message:',(await page.locator('dialog[open]').innerText()).slice(0,400));throw e}
})().then(()=>process.exit(0)).catch(e=>{console.error(e.message);process.exit(1)});

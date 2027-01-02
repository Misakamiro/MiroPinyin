// Exercise public old/new managers via their real software-update pages.
const { chromium }=require('playwright-core');
const assert=require('node:assert/strict');
const {setTimeout:delay}=require('node:timers/promises');
assert.equal(process.env.RUNNER_ENVIRONMENT,'github-hosted');
assert.equal(process.env.GITHUB_REPOSITORY,'Misakamiro/MiroPinyin');
assert.equal(process.env.MIRO_SETUP_ACCEPTANCE,'1');
const port=Number(process.argv[2]),version=process.argv[3],mode=process.argv[4],target=process.argv[5];
assert(Number.isInteger(port)&&port>1024&&port<65536);
assert(/^\d+\.\d+\.\d+$/.test(target));assert(mode==='online'?['1.6.0','1.6.2'].includes(version):mode==='latest'&&version===target);
(async()=>{
  let browser,page; const until=Date.now()+60000;
  while(!browser&&Date.now()<until){try{browser=await chromium.connectOverCDP('http://127.0.0.1:'+port,{timeout:2500})}catch{await delay(500)}}
  assert(browser,'WebView2 did not start');
  while(!page&&Date.now()<until){page=browser.contexts().flatMap(c=>c.pages()).find(p=>/^https?:\/\/tauri\.localhost\//.test(p.url()));if(!page)await delay(250)}
  assert(page,'Settings window missing');page.setDefaultTimeout(30000);
  try{
    await page.locator('#note').filter({hasText:'设置已加载'}).waitFor();
    await page.locator('nav button[data-page="6"]').click();
    await page.getByText((mode==='latest'?'当前已安装版本 ':'当前版本 ')+version+' · Windows x64',{exact:true}).waitFor();
    await page.getByRole('button',{name:'检查更新',exact:true}).click();
    if(mode==='latest'){
      await page.getByText('当前已是最新版本。',{exact:true}).waitFor({timeout:75000});
      console.log('PASS new stable manager verified its current signed release');return;
    }
    await page.locator('article p').filter({hasText:'新版 '+target+' ·'}).waitFor({timeout:75000});
    await page.getByRole('button',{name:'立即更新',exact:true}).click();
    await page.getByRole('heading',{name:'更新至 '+target,exact:true}).waitFor();
    const closed=Promise.race([page.waitForEvent('close',{timeout:240000}),new Promise(resolve=>browser.once('disconnected',resolve))]);
    await page.locator('dialog').getByRole('button',{name:'继续',exact:true}).click();
    await closed;console.log('PASS old settings UI confirmed actual signed higher-version update and closed');
  }catch(e){if(!page.isClosed()&&await page.locator('dialog[open]').count())console.log('Application message:',(await page.locator('dialog[open]').innerText()).slice(0,400));throw e}
})().then(()=>process.exit(0)).catch(err=>{console.error(err.message);process.exit(1)});

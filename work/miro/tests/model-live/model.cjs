// Real settings window and live model URL on the disposable test machine.
const { chromium } = require('playwright-core');
const assert = require('node:assert/strict');
const { setTimeout: delay } = require('node:timers/promises');
const port = Number(process.argv[2]);
const old = process.argv[3] === "1.6.1";
assert(old || process.argv[3] === "1.6.2");
assert.equal(process.env.RUNNER_ENVIRONMENT, 'github-hosted');
assert.equal(process.env.GITHUB_REF, 'refs/heads/test/windows-wanxiang-162');
assert(Number.isInteger(port) && port > 1024 && port < 65536);

async function run() {
  const address = 'http://127.0.0.1:' + port;
  let browser;
  const until = Date.now() + 60000;
  while (!browser && Date.now() < until) {
    try { browser = await chromium.connectOverCDP(address, { timeout: 2500 }); }
    catch { await delay(500); }
  }
  assert(browser, 'Miro WebView2 did not start');
  let page;
  while (!page && Date.now() < until) {
    page = browser.contexts().flatMap(ctx => ctx.pages()).find(p => /^https?:\/\/tauri\.localhost\//.test(p.url()));
    if (!page) await delay(250);
  }
  assert(page, 'Missing local Miro settings window');
  page.setDefaultTimeout(30000);
  try {
    await page.locator('#note').filter({ hasText: '设置已加载' }).waitFor();
    await page.locator('#version').filter({hasText:process.argv[3]+' · Windows x64'}).waitFor();
    const toggle=page.locator('article label').filter({has:page.getByText('智能模式',{exact:true})}).locator('input');
    async function apply(button) {
      await page.getByRole('button',{name:button,exact:true}).click();
      await page.getByRole('heading',{name:'确认操作',exact:true}).waitFor();
      await page.locator('dialog').getByRole('button',{name:'继续',exact:true}).click();
      await page.locator('dialog h2').filter({hasText:/^操作(完成|未完成)$/}).waitFor({timeout:480000});
      assert.equal(await page.locator('dialog h2').innerText(),'操作完成');
      await page.locator('dialog').getByRole('button',{name:'关闭',exact:true}).click();
      await page.locator('#status').filter({hasText:'Miro 拼音已安装'}).waitFor();
    }
    assert.equal(await toggle.isChecked(),false);
    await apply(old?'安装 Miro 拼音':'更新 Miro 拼音');
    assert.equal(await toggle.isChecked(),false);
    console.log(old?'PASS clean installation in lightweight mode':'PASS official 1.6.2 upgraded 1.6.1 and preserved lightweight mode');
    await page.getByText('智能模式',{exact:true}).click();
    assert.equal(await toggle.isChecked(),true);
    if(old){
      await page.getByRole('button',{name:'应用设置',exact:true}).click();
      await page.getByRole('heading',{name:'确认操作',exact:true}).waitFor();
      await page.locator('dialog').getByRole('button',{name:'继续',exact:true}).click();
      await page.locator('dialog h2').filter({hasText:/^操作(完成|未完成)$/}).waitFor({timeout:480000});
      const detail=await page.locator('dialog p').innerText();
      if(!detail.includes('万象模型校验失败'))throw Error('Expected the original verification error');
      console.log('PASS old release reproduced the reported verification failure');
      await page.locator('dialog').getByRole('button',{name:'关闭',exact:true}).click();
      return;
    }
    await apply('应用设置');
    assert.equal(await toggle.isChecked(),true);
    console.log('PASS UI enabled smart mode with live Wanxiang download');
    await apply('应用设置');
    assert.equal(await toggle.isChecked(),true);
    console.log('PASS smart mode reapplied');
  } catch (e) {
    if (!page.isClosed() && await page.locator('dialog[open]').count()) {
      console.log('Application message:', (await page.locator('dialog[open]').innerText()).slice(0,400));
    }
    throw e;
  }
}
run().then(() => process.exit(0)).catch(err => {console.error(err.message); process.exit(1);});

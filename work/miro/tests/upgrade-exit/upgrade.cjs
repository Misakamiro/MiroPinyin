// Exercise public release UIs with no synthetic feed or application changes.
const { chromium } = require('playwright-core');
const assert = require('node:assert/strict');
const { setTimeout: delay } = require('node:timers/promises');
const port = Number(process.argv[2]);
assert.equal(process.env.RUNNER_ENVIRONMENT, 'github-hosted');
assert.equal(process.env.GITHUB_REF, 'refs/heads/test/windows-update-exit-161');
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
    const version = '1.6.1 测试版';
    await page.locator('#version').filter({hasText:version+' · Windows x64'}).waitFor();
    await page.getByRole('button',{name:'安装 Miro 拼音',exact:true}).click();
    await page.getByRole('heading',{name:'确认操作',exact:true}).waitFor();
    await page.locator('dialog').getByRole('button',{name:'继续',exact:true}).click();
    await page.locator('dialog h2').filter({hasText:/^操作(完成|未完成)$/}).waitFor({timeout:240000});
    assert.equal(await page.locator('dialog h2').innerText(),'操作完成');
    await page.locator('dialog').getByRole('button',{name:'关闭',exact:true}).click();
    await page.locator('#status').filter({hasText:'Miro 拼音已安装'}).waitFor();
    console.log('PASS installer UI activated '+version);
    await page.locator('nav button[data-page="6"]').click();
    await page.getByText('当前版本 '+version+' · Windows x64', {exact:true}).waitFor();
    await page.getByRole('button', {name:'检查更新', exact:true}).click();
    await page.locator('article p').filter({hasText:/^新版 1\.6\.1 /}).waitFor({timeout:75000});
    console.log('PASS '+version+' UI offered public stable 1.6.1');
    await page.getByRole('button', {name:'立即更新', exact:true}).click();
    await page.getByRole('heading', {name:'更新至 1.6.1', exact:true}).waitFor();
    const closed = Promise.race([
      page.waitForEvent('close', {timeout: 240000}),
      new Promise(resolve => browser.once('disconnected', resolve))
    ]);
    await page.locator('dialog').getByRole('button', {name:'继续', exact:true}).click();
    await closed;
    console.log('PASS user confirmation submitted and old settings UI closed');
  } catch (e) {
    if (!page.isClosed() && await page.locator('dialog[open]').count()) {
      console.log('Application message:', (await page.locator('dialog[open]').innerText()).slice(0,400));
    }
    throw e;
  }
}
run().then(() => process.exit(0)).catch(err => {console.error(err.message); process.exit(1);});

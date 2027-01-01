// No synthetic feed or application changes. Exercise the 1.5.0 release's own UI.
const { chromium } = require('playwright-core');
const assert = require('node:assert/strict');
const { setTimeout: delay } = require('node:timers/promises');
const port = Number(process.argv[2]);
assert.equal(process.env.RUNNER_ENVIRONMENT, 'github-hosted');
assert.equal(process.env.GITHUB_REF, 'refs/heads/test/windows-v150-to-v160-public');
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
    await page.locator('nav button[data-page="6"]').click();
    await page.getByText('当前版本 1.5.0 · Windows x64', {exact:true}).waitFor();
    await page.getByRole('button', {name:'检查更新', exact:true}).click();
    await page.locator('article p').filter({hasText:/^新版 1\.6\.0 /}).waitFor({timeout:75000});
    console.log('PASS official 1.5.0 UI offered public stable 1.6.0');
    await page.getByRole('button', {name:'立即更新', exact:true}).click();
    await page.getByRole('heading', {name:'更新至 1.6.0', exact:true}).waitFor();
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

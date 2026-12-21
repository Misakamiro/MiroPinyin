const {chromium}=require('playwright-core');
const assert=require('node:assert/strict');
const {pathToFileURL}=require('node:url');
const path=require('node:path');
require('node:fs').mkdirSync('dist',{recursive:true});
(async()=>{
 const browser=await chromium.launch({channel:'msedge',headless:true});
 try{
  const page=await browser.newPage({viewport:{width:1030,height:755}});
  page.setDefaultTimeout(4000);
  const errors=[];
  page.on('pageerror',error=>errors.push(error.message));
  await page.goto(pathToFileURL(path.join(__dirname,'ui/index.html')).href);
  const nav=async name=>page.locator('nav button').filter({hasText:name}).click();
  await nav('更新');
  assert.deepEqual(await page.locator('article h2').allTextContents(),['软件更新','词库更新','最近记录']);
  await page.getByRole('button',{name:'检查更新',exact:true}).click();
  assert.match(await page.locator('dialog p').textContent(),/预览模式/);
  await page.locator('dialog button').first().click();
  await page.screenshot({path:'dist/update-preview.png'});
  await nav('配置编辑器');
  const editor=page.locator('textarea.editor');
  await editor.fill('customization:\n  test: abc\npatch:\n  style/layout:\n    candidate_spacing: 19\n    custom_key: keep\n');
  await nav('候选窗口');
  const spacing=page.locator('label').filter({hasText:'候选间距'}).locator('input');
  assert.equal(await spacing.inputValue(),'19');
  await spacing.fill('23');
  for(const tab of ['字体','配色','交互','布局'])await page.locator('.dock button').filter({hasText:tab}).click();
  await page.screenshot({path:'dist/candidate.png'});
  await nav('配置编辑器');
  const data=await editor.inputValue();
  assert.match(data,/candidate_spacing: 23/);assert.match(data,/custom_key: keep/);assert.match(data,/test: abc/);
  await editor.fill('patch: [broken');await nav('概览');
  assert.equal(await page.locator('dialog[open]').count(),1);
  assert.equal(await editor.inputValue(),'patch: [broken');
  await page.locator('dialog button').first().click();await editor.fill(data);
  for(const width of [1030,720,390]){
   await page.setViewportSize({width,height:720});
   for(const button of await page.locator('nav button').all()){
    await button.click();
    assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1));
   }
  }
  assert.deepEqual(errors,[]);console.log('PASS YAML round trip, invalid draft, tabs, 3 widths');
 }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});

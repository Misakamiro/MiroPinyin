const {chromium}=require('playwright-core');
const assert=require('node:assert/strict');
const {pathToFileURL}=require('node:url');
const path=require('node:path');
const output=process.env.MIRO_TEST_OUTPUT||'dist';
require('node:fs').mkdirSync(output,{recursive:true});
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
  await page.screenshot({path:path.join(output,'update-preview.png')});
  await page.evaluate(()=>{
    window.operations=[];
    invoke=async(_,args)=>{
      window.operations.push(args.action);
      if(args.action==='software-notes')return {ok:true};
      if(args.action==='software-install')return {restart:true};
      if(args.action==='software-restart')return {deferred:true};
      throw Error(args.action);
    };
    state.cached=release={available:true,downloaded:true,version:'1.6.1',size:124000000,notes:'test'};
    draw(6);
  });
  await page.getByRole('button',{name:'发布说明'}).click();
  await page.waitForFunction(()=>operations.includes('software-notes'));
  await page.evaluate(()=>{operations.length=0});
  await page.getByRole('button',{name:'立即更新'}).click();
  await page.getByRole('button',{name:'取消',exact:true}).click();
  assert.deepEqual(await page.evaluate(()=>operations),[]);
  await page.evaluate(()=>{dirty=true});
  await page.getByRole('button',{name:'立即更新'}).click();
  await page.getByText('有未保存的更改',{exact:true}).waitFor();
  await page.locator('dialog button').first().click();
  assert.deepEqual(await page.evaluate(()=>operations),[]);
  await page.evaluate(()=>{dirty=false});
  await page.getByRole('button',{name:'立即更新'}).click();
  await page.getByRole('button',{name:'继续',exact:true}).click();
  await page.getByText('等待输入结束',{exact:true}).waitFor();
  assert.deepEqual(await page.evaluate(()=>operations),['software-install','software-restart']);
  await page.locator('dialog button').first().click();
  // The backend clears its offer before a new check; 403 must invalidate
  // previously rendered install/notes actions and cached-ready wording.
  await page.evaluate(()=>{
    window.checks=[];
    window.previousInvoke=invoke;
    invoke=async(_,args)=>{
      checks.push(args.action);
      if(args.action==='software-check')throw Error('HTTP 403');
      throw Error('Unexpected stale action: '+args.action);
    };
    state.cached=release={available:true,downloaded:true,version:'1.6.3',size:10,notes:'mock cached'};
    draw(6);
  });
  await page.getByRole('button',{name:'检查更新',exact:true}).click();
  await page.getByText('软件更新未完成',{exact:true}).waitFor();
  await page.getByRole('button',{name:'关闭',exact:true}).click();
  assert.equal(await page.getByRole('button',{name:'立即更新',exact:true}).count(),0);
  assert.equal(await page.getByRole('button',{name:'发布说明',exact:true}).count(),0);
  assert.equal(await page.getByText('新版已准备好，稍后仍可在这里安装。',{exact:true}).count(),0);
  assert.deepEqual(await page.evaluate(()=>checks),['software-check']);
  // A successful recheck restores only the new verified offer.
  await page.evaluate(()=>{invoke=async(_,args)=>{
    checks.push(args.action);
    return {available:true,version:'1.6.4',size:50,notes:'verified fixture'};
  }});
  await page.getByRole('button',{name:'检查更新',exact:true}).click();
  await page.getByRole('button',{name:'立即更新',exact:true}).waitFor();
  assert.match(await page.locator('article p').allTextContents().then(x=>x.join(' ')),/1\.6\.4/);
  assert.equal(await page.getByText('新版已准备好，稍后仍可在这里安装。',{exact:true}).count(),0);

  await page.evaluate(()=>{invoke=async(_,args)=>{
    checks.push(args.action);
    if(args.action==='software-cancel')return {cancelled:true,message:'已取消检查'};
    return {busy:true,cancelable:true,message:'测试检查'};
  }});
  await page.getByRole('button',{name:'检查更新',exact:true}).click();
  await page.getByRole('button',{name:'取消',exact:true}).click();
  await page.getByText('已取消',{exact:true}).waitFor();
  await page.getByRole('button',{name:'关闭',exact:true}).click();
  assert.equal(await page.getByRole('button',{name:'立即更新',exact:true}).count(),0);
  assert.equal(await page.getByRole('button',{name:'发布说明',exact:true}).count(),0);
  // A regular status refresh also invalidates a previously verified cache
  // when the backend no longer reports it, but leaves a fresh feed offer.
  await page.evaluate(async()=>{
    const previous=structuredClone(state);
    invoke=async(_,args)=>{
      if(args.action==='status')return {...previous,cached:null};
      throw Error(args.action);
    };
    state.cached=release={available:true,downloaded:true,version:'1.6.3',size:10,notes:'cached'};
    await load(true);
  });
  assert.equal(await page.getByRole('button',{name:'立即更新',exact:true}).count(),0);
  assert.equal(await page.getByRole('button',{name:'发布说明',exact:true}).count(),0);
  await page.evaluate(async()=>{
    release={available:true,version:'1.6.4',size:10,notes:'feed'};
    await load(true);
  });
  assert.equal(await page.getByRole('button',{name:'立即更新',exact:true}).count(),1);
  await page.evaluate(()=>{invoke=previousInvoke;delete window.previousInvoke;state.cached=release=null;});
  console.log('PASS failed/cancelled check and missing cached package clear stale actions, verified recheck restores offer');
  // After a released older updater closes its UI and starts the signed
  // target, the target must display the actual active version and its wait.
  await page.evaluate(()=>{
    window.beforeHandoff={state:structuredClone(state),release,invoke};
    const cached={available:true,downloaded:true,pending:true,approved:true,version:'1.6.4',size:100,reason:'请正常关闭记事本后重试。'};
    state={...state,ready:false,upgrading:true,awaitingRelease:true,version:'1.6.0',targetVersion:'1.6.4',cached};
    release=cached;
    window.handoffCalls=[];
    invoke=async(_,args)=>{
      handoffCalls.push(args.action);
      if(args.action==='software-install')return {restart:true};
      if(args.action==='software-restart')return {deferred:true,version:'1.6.4',installedVersion:'1.6.0',reason:'请正常关闭记事本后重试。'};
      if(args.action==='status')return {...state,cached:null};
      throw Error(args.action);
    };
    draw(6);
  });
  assert.match(await page.locator('article p').allTextContents().then(lines=>lines.join(' ')),/当前已安装版本 1.6.0.*目标版本 1.6.4.*尚未安装/s);
  assert.equal(await page.getByRole('button',{name:'检查更新',exact:true}).count(),0);
  assert.equal(await page.locator('#apply').textContent(),'继续更新');
  await page.getByRole('button',{name:'重试安装',exact:true}).click();
  assert.match(await page.locator('dialog p').textContent(),/无需再次下载/);
  await page.getByRole('button',{name:'继续',exact:true}).click();
  await page.getByText('等待输入结束',{exact:true}).waitFor();
  await page.locator('dialog button').first().click();
  assert.deepEqual(await page.evaluate(()=>handoffCalls),['software-install','software-restart']);
  await page.getByRole('button',{name:'稍后安装',exact:true}).click();
  assert.match(await page.locator('dialog p').textContent(),/正常关闭设置中心/);
  await page.locator('dialog button').first().click();
  // The global footer must go through the signed update route, not the
  // ordinary direct installer operation.
  await page.locator('#apply').click();
  await page.getByText('重试安装 1.6.4',{exact:true}).waitFor();
  await page.getByRole('button',{name:'取消',exact:true}).click();
  assert.deepEqual(await page.evaluate(()=>handoffCalls),['software-install','software-restart']);
  await page.evaluate(async()=>await load(true));
  assert.equal(await page.getByRole('button',{name:'重试安装',exact:true}).count(),0);
  assert.match(await page.locator('article p').allTextContents().then(lines=>lines.join(' ')),/无法重新校验/);
  await page.locator('#apply').click();
  await page.getByText('无法继续安装',{exact:true}).waitFor();
  await page.getByRole('button',{name:'关闭',exact:true}).click();
  assert.deepEqual(await page.evaluate(()=>handoffCalls),['software-install','software-restart','status']);
  await page.evaluate(()=>{({state,release,invoke}=beforeHandoff);delete window.beforeHandoff;draw(6)});
  console.log('PASS verified target wait page, actual old version, signed retry route and missing-cache guard');
  await page.evaluate(()=>{state.canRestore=true;state.shared=true;draw(7)});
  await page.getByRole('button',{name:'停用小狼毫全机自启'}).click();
  assert.match(await page.locator('dialog p').textContent(),/所有账户/);
  await page.getByRole('button',{name:'取消',exact:true}).click();
  assert.deepEqual(await page.evaluate(()=>operations),['software-install','software-restart']);
  await page.evaluate(()=>{state.ready=false;state.upgrading=true;state.cached=release=null;draw(0)});
  assert.equal(await page.locator('h1').textContent(),'更新 Miro 拼音');
  assert.equal(await page.locator('#status').textContent(),'Miro 拼音已安装');
  assert.equal(await page.locator('#apply').textContent(),'更新 Miro 拼音');
  await page.locator('#apply').click();
  assert.match(await page.locator('dialog p').textContent(),/保留现有设置、词库和学习记录/);
  await page.getByRole('button',{name:'取消',exact:true}).click();
  assert.deepEqual(await page.evaluate(()=>operations),['software-install','software-restart']);
  await page.evaluate(()=>{invoke=null;state.upgrading=false;draw(0)});
  assert.equal(await page.locator('#apply').textContent(),'安装 Miro 拼音');
  await page.locator('#apply').click();
  assert.equal(await page.locator('#apply').textContent(),'应用设置');
  console.log('PASS install entry, update consent, dirty guard, deferred activation and shared startup confirmation');
  await page.evaluate(()=>{
    window.installRequests=[];
    window.beforeLegacyFixture={state:structuredClone(state),settings:structuredClone(settings),words,dirty,smartOverride};
    const docs=structuredClone(documents());
    const legacyState={...state,ready:false,upgrading:false,legacy:true,options:{...settings,Smart:true},documents:docs};
    state=legacyState;settings={...structuredClone(legacyState.options),Documents:structuredClone(docs)};smartOverride=null;draw(0);
    invoke=async(_,args)=>{
      if(args.action==='install'){installRequests.push(args.request);return {message:'安装完成'}};
      if(args.action==='status')return {...legacyState,ready:true,options:{...legacyState.options,Smart:false}};
      throw Error(args.action);
    };
  });
  await page.locator('label.row').filter({hasText:'智能模式'}).locator('input').uncheck();
  await page.locator('#apply').click();
  await page.getByRole('button',{name:'继续',exact:true}).click();
  await page.getByText('操作完成',{exact:true}).waitFor();
  assert.deepEqual(await page.evaluate(()=>installRequests.map(x=>[x.settings.Smart,x.smartOverride])),[[false,false]]);
  await page.locator('dialog button').first().click();
  await page.evaluate(()=>{invoke=null;({state,settings,words,dirty,smartOverride}=beforeLegacyFixture);delete window.beforeLegacyFixture;draw(0)});
  console.log('PASS explicit legacy Smart override sent only for installation');

  await nav('配置编辑器');
  const editor=page.locator('textarea.editor');
  await editor.fill('customization:\n  test: abc\npatch:\n  style/layout:\n    candidate_spacing: 19\n    custom_key: keep\n');
  await nav('候选窗口');
  const spacing=page.locator('label').filter({hasText:'候选间距'}).locator('input');
  assert.equal(await spacing.inputValue(),'19');
  await spacing.fill('23');
  for(const tab of ['字体','配色','交互','布局'])await page.locator('.dock button').filter({hasText:tab}).click();
  await page.screenshot({path:path.join(output,'candidate.png')});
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
  await page.evaluate(()=>{
    window.fixtureChoices=[
      {text:'还有',code:'haiy',accepted:6,rejected:0,updated:1797708000},
      {text:'还要',code:'haiy',accepted:2,rejected:1,updated:1797704400},
      {text:'还有',code:'haiyou',accepted:1,rejected:2,updated:1797700800},
      {text:'灰原',code:'huiyuan',accepted:4,rejected:1,updated:1797610800},
      {text:'提示一下',code:'tishiyixia',accepted:5,rejected:0,updated:1797602400},
      {left:'帮我检查',text:'提示一下',code:'tishiyixia',accepted:3,rejected:0,updated:1797602400},
      {left:'请问',text:'提示一下',code:'tishiyixia',accepted:4,rejected:0,updated:1797602400}
    ];
    window.forgetRequests=[];
    invoke=async (_,args)=>{
      if(args.action==='learning')return {version:'v1',status:'学习已开启',rows:window.fixtureChoices,hasData:window.fixtureChoices.length>0};
      if(args.action==='status')return structuredClone(state);
      if(!['forget-one','forget-all'].includes(args.action))throw Error('Unexpected request');
      const key=args.request.name;
      window.forgetRequests.push([args.action,key.version,key.text,key.code,key.left||'']);
      window.fixtureChoices=window.fixtureChoices.filter(x=>args.action==='forget-one'&&(x.text!==key.text||x.code!==key.code||x.left!==key.left));
      return {message:'已更新'};
    };
  });
  await nav('学习记录');
  const search=page.getByRole('searchbox'),entries=page.locator('.learning tbody tr');
  await entries.first().waitFor();
  assert.equal(await entries.count(),7);
  assert.match(await page.locator('nav .active').textContent(),/学习记录/);
  for(const width of [390,720,1030]){
    await page.setViewportSize({width,height:755});
    assert.ok(await page.locator('.learning').evaluate(el=>el.scrollWidth<=el.clientWidth+1));
  }
  if(process.env.MIRO_LEARNING_PREVIEW)await page.screenshot({path:process.env.MIRO_LEARNING_PREVIEW});
  await search.fill('HAI Y');assert.equal(await entries.count(),3);
  await search.fill('还有');assert.equal(await entries.count(),2);
  const forget=page.getByRole('button',{name:'忘记 还有 haiy',exact:true});
  await forget.click();await page.locator('dialog button').first().click();
  assert.equal(await page.evaluate(()=>window.forgetRequests.length),0);
  await forget.click();await page.locator('dialog button.primary').click();
  await page.getByText('操作完成',{exact:true}).waitFor();await page.locator('dialog button').first().click();
  assert.deepEqual(await page.evaluate(()=>window.forgetRequests[0]),['forget-one','v1','还有','haiy','']);
  assert.equal(await entries.count(),6);
  assert.equal(await page.getByRole('button',{name:'忘记 还要 haiy',exact:true}).count(),1);
  await search.fill('帮我检查');assert.equal(await entries.count(),1);
  assert.equal(await entries.locator('b').textContent(),'帮我检查 → 提示一下');
  await search.fill('提示一下');assert.equal(await entries.count(),3);
  await search.fill('TI SHI YI XIA');assert.equal(await entries.count(),3);
  await search.fill('帮我检查提示一下');assert.equal(await entries.count(),1);
  await search.fill('帮我检查 → 提示一下');assert.equal(await entries.count(),1);
  await page.getByRole('button',{name:'忘记 帮我检查 → 提示一下 tishiyixia',exact:true}).click();
  assert.match(await page.locator('dialog').textContent(),/帮我检查 → 提示一下/);
  await page.locator('dialog button.primary').click();
  await page.getByText('操作完成',{exact:true}).waitFor();await page.locator('dialog button').first().click();
  assert.deepEqual(await page.evaluate(()=>window.forgetRequests[1]),['forget-one','v1','提示一下','tishiyixia','帮我检查']);
  await search.fill('提示一下');
  assert.deepEqual(await entries.locator('b').allTextContents(),['提示一下','请问 → 提示一下']);
  await search.fill('无匹配');assert.equal(await entries.count(),0);
  await page.getByRole('button',{name:'全部清除',exact:true}).click();
  await page.locator('dialog button.primary').click();
  await page.getByText('操作完成',{exact:true}).waitFor();await page.locator('dialog button').first().click();
  await page.getByText('暂无已保存的学习记录。').waitFor();
  assert.ok(await page.getByRole('button',{name:'全部清除',exact:true}).isDisabled());
  console.log('PASS learning search, exact removal, cancel, clear and three widths');
  await page.evaluate(()=>{
    const list=[['灰原','hui yuan'],['灰原哀','hui yuan ai'],['御坂美琴','yu ban mei qin'],['柯南','ke nan']].map(([text,code])=>({text,code,key:text+'\t'+code,weight:100}));
    window.dropped=[];
    invoke=async(_,args)=>{
      if(args.action==='dictionary-open')return {info:{Id:'test',Name:'动漫角色词库.csv',Enabled:true,Count:list.length,Priority:1,Pins:[]},sample:list,duplicates:1,skipped:1,inferred:2,reasons:{'拼音缺失或不匹配':1}};
      if(args.action==='dictionary-discard'){window.dropped.push(args.request.id);return {}}
      if(args.action==='dictionary-search')return {rows:list.filter(t=>t.text.includes(args.request.query)||t.code.replace(/ /g,'').includes(args.request.query)),more:false};
      throw Error(args.action);
    };
  });
  await nav('词库管理');
  const command=name=>page.getByRole('button',{name,exact:true});
  await command('导入词库').click();await command('取消').click();
  assert.deepEqual(await page.evaluate(()=>window.dropped),['test']);
  await command('导入词库').click();await command('添加词库').click();
  await command('导入词库').click();await page.getByText('词库已存在',{exact:true}).waitFor();await command('关闭').click();
  assert.equal(await page.locator('.dict-line').count(),1);
  await page.locator('.dict-line select').selectOption('2');await command('管理词条').click();
  await command('置顶 灰原 hui yuan').click();await command('只看置顶').click();
  assert.equal(await page.locator('.dict-term').count(),1);
  await command('只看置顶').click();await page.getByRole('searchbox').fill('HUI YUAN');
  await page.waitForFunction(()=>document.querySelectorAll('.dict-term').length===2);
  await page.getByRole('searchbox').fill('');await page.waitForFunction(()=>document.querySelectorAll('.dict-term').length===4);
  for(const width of [390,720,1030]){
    await page.setViewportSize({width,height:755});
    assert.ok(await page.locator('.user-dictionaries').evaluate(el=>el.scrollWidth<=el.clientWidth+1));
  }
  if(process.env.MIRO_DICT_PREVIEW)await page.screenshot({path:process.env.MIRO_DICT_PREVIEW});
  await nav('概览');await nav('词库管理');
  assert.deepEqual(await page.evaluate(()=>[settings.Dictionaries[0].Priority,settings.Dictionaries[0].Pins,window.dropped]),[2,['灰原\thui yuan'],['test']]);
  await page.locator('.dict-line input').uncheck();assert.equal(await page.evaluate(()=>settings.Dictionaries[0].Enabled),false);
  await command('移除 动漫角色词库.csv').click();await command('继续').click();
  assert.equal(await page.locator('.dict-line').count(),0);
  console.log('PASS dictionary preview, cancel, duplicate, pin, search, priority, toggle, removal and three widths');
  await nav('概览');
  await page.evaluate(()=>{
    invoke=async (_,args)=>args.action==='job-cancel'?{cancelled:true,message:'取消成功'}:
      {busy:true,stage:'下载模型',message:'10 / 40 MiB',percent:25,cancelable:true};
    void execute('apply','');
  });
  await page.locator('dialog progress[value="25"]').waitFor();
  await page.getByRole('button',{name:'取消',exact:true}).click();
  await page.getByText('已取消',{exact:true}).waitFor();
  await page.locator('dialog button').first().click();
  await page.evaluate(()=>{
    invoke=async (_,args)=>{if(args.action==='apply')throw '万象模型下载失败';return {}};
    void execute('apply','');
  });
  await page.getByRole('button',{name:'改用轻量模式'}).click();
  assert.equal(await page.evaluate(()=>settings.Smart),false);
  assert.deepEqual(errors,[]);console.log('PASS drafts, tabs, 3 widths, progress, cancellation and lightweight fallback');
 }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});

const $=s=>document.querySelector(s);
let invoke=window.__TAURI__?.core.invoke;
const pages=['概览','输入习惯','词库管理','候选窗口','应用与游戏','个人短语','更新','备份与帮助','配置编辑器','学习记录'];
const icons=[0xe80f,0xe765,0xe8f1,0xe7f4,0xe7fc,0xe734,0xe895,0xe897,0xe70f,0xe81c];
const groups={general:'日常用语',anime:'二次元',game:'游戏',ai:'AI 与大模型',dev:'程序开发',hardware:'电脑硬件',performance:'游戏性能',windows:'Windows 系统',internet:'网络用语'};
const defaults={Ice:true,Smart:true,Mixed:true,Skin:true,Games:true,Coding:true,Right:true,Emoji:false,Import:false,Count:7,Font:11,Gap:25,Radius:8,Theme:0,Days:7,Apps:'',Groups:Object.keys(groups)};
let state={ready:location.hash!=='#new',current:'Miro 拼音 · 小狼毫 0.18.0',enhanced:true,options:defaults,words:'',backups:[],log:'',schedule:'每 7 天自动检查'},settings=structuredClone(defaults),page=0,dirty=false;
let words='',openedUpdates=false,smartOverride=null;
const area=$('article'),dialog=$('dialog');
function add(tag,text,parent=area){const node=document.createElement(tag);node.textContent=text??'';parent.append(node);return node}
function btn(parent,title,fn,primary=false){const node=add('button',title,parent);node.onclick=fn;if(primary)node.className='primary';return node}
function actions(){const node=add('div');node.className='buttons';return node}
function mark(){dirty=true;$('#note').textContent=invoke?'有未应用的设置':'预览模式 · 设置仅在当前页面生效'}
function row(title,desc){const node=add('label');node.className='row';const label=add('div','',node);add('b',title,label);if(desc)add('small',desc,label);return node}
function toggle(key,title,desc,value=settings[key],change=val=>settings[key]=val){const el=add('input','',row(title,desc));el.type='checkbox';el.checked=value;el.onchange=()=>{change(el.checked);mark()}}
function chooseSmart(value){settings.Smart=value;if(!state.ready)smartOverride=value}
function select(key,title,labels,values){const el=add('select','',row(title));labels.forEach((name,i)=>el.add(new Option(name,values[i])));el.value=settings[key];el.onchange=()=>{settings[key]=Number(el.value);mark();if(key==='Theme'){scheme=settings.Theme===2||(!settings.Theme&&matchMedia('(prefers-color-scheme: dark)').matches)?'win_dark':'win_light';draw(3)}}}
function range(key,title,min,max){const node=row(`${title} · ${settings[key]}`);const el=add('input','',node);Object.assign(el,{type:'range',min,max,value:settings[key]});el.oninput=()=>{settings[key]=Number(el.value);node.querySelector('b').textContent=title+' · '+el.value;mark();sample()}}
function sample(){const node=$('#candidate');if(!node)return;node.replaceChildren();node.className=['','light','dark'][settings.Theme];node.style.fontSize=settings.Font+'pt';node.style.borderRadius=settings.Radius+'px';['你好','拟好','你','尼','泥','逆','拟','妳','霓'].slice(0,settings.Count).forEach((text,i)=>add('span',`${i+1} ${text}`,node).style.marginRight=settings.Gap/2+'px')}
function edit(value,rows,change){const el=add('textarea');el.value=value;el.rows=rows;el.oninput=()=>{change(el.value);mark()};el.onkeydown=e=>{if(e.key==='Tab'&&!e.shiftKey){e.preventDefault();el.setRangeText('\t',el.selectionStart,el.selectionEnd,'end');el.dispatchEvent(new Event('input'))}}}
function draw(index){page=state.awaitingRelease?6:index;area.replaceChildren();area.scrollTop=0;document.querySelectorAll('nav button').forEach(button=>{button.classList.toggle('active',Number(button.dataset.page)===page);button.disabled=!!state.awaitingRelease&&Number(button.dataset.page)!==6;});const setup=state.upgrading?'更新 Miro 拼音':'安装 Miro 拼音';$('h1').textContent=page===0&&!state.ready?setup:pages[page];$('#status').textContent=state.ready||state.upgrading?'Miro 拼音已安装':'尚未安装独立版';$('#notice').hidden=!state.hint;$('#notice').textContent=state.hint||'';$('#apply').textContent=state.awaitingRelease?'继续更新':state.ready?'应用设置':setup;
  if(page===0){
    if(!state.ready){add('p',state.upgrading?state.current:'独立版内置 Rime 和增强候选框。安装后按 Win + 空格选择「Miro 拼音」。');btn(actions(),'重新检测',()=>load())}
    else{add('p',state.current);add('h2','输入方案')}
    toggle('Ice','雾凇拼音','简体中文，支持全拼和简拼。');toggle('Smart','智能模式','在本机根据拼音和近期用词调整候选。首次启用需下载约 366 MiB 的语言模型。',settings.Smart,chooseSmart);toggle('Mixed','中英文混输','支持 API、SDK 和中英文组合词。');add('h2','常用设置');toggle('Skin','微软风格候选窗','跟随系统切换浅色和深色外观。');toggle('Import','迁移微软拼音词汇','仅导入本机个人词汇，保留原文件。');toggle('Days','公共词库自动更新','空闲时检查更新，更新前自动备份。',settings.Days>0,val=>settings.Days=val?7:0);
  }else if(page===1){toggle('Ice','雾凇拼音','关闭后保留现有拼音方案。');toggle('Smart','智能模式','关闭后使用轻量模式。',settings.Smart,chooseSmart);toggle('Mixed','中英文混输');toggle('Emoji','表情候选');add('h2','语言模型');add('p','模型在本机运行。增强组件可在支持的输入框中临时参考刚输入的文字。')}
  else if(page===2) dictionaries();
  else if(page===3) appearance();
  else if(page===8) editor();
  else if(page===4){toggle('Games','游戏默认英文','CS2、无畏契约等游戏中手动切换中文。增强候选窗定位失败时显示在左下方。');toggle('Coding','开发与聊天预设','终端和编辑器默认英文，微信、QQ 等默认中文。');add('h2','应用语言');add('p','每行一项：code.exe=英、notepad.exe=中。使用“跟随”取消指定语言。');edit(settings.Apps,9,v=>settings.Apps=v)}
  else if(page===5){add('p','每行填写短语、拼音和权重，用 Tab 分隔。收藏使用 10，置顶使用 100。');edit(words,13,v=>words=v);btn(actions(),'保存短语',()=>run('words'));add('h2','快捷输入');add('p','rq 日期　sj 时间　xq 星期　R12345 金额大写\n;jc 检查项目　;yh 优化需求　;cs 测试要求')}
  else if(page===6) updates();
  else if(page===9) learning();
  else{add('p','备份包含设置、词库和收藏。自动备份最多保留五份。');const panel=actions();for(const [key,label] of [['backup','创建备份'],['reload','重新部署'],['folder','用户目录'],['reset','恢复初始配置']])btn(panel,label,()=>run(key));if(state.canRestore)btn(panel,'恢复小狼毫',()=>run('restore-legacy'));if(state.shared)btn(panel,'停用小狼毫全机自启',()=>run('disable-shared'));for(const name of state.backups)btn(row(name),'恢复',()=>run('restore',name));add('h2','Miro 拼音 '+(state.version||'预览'));add('p','Windows x64 · Miro 拼音 · 小狼毫 0.18.0 · 雾凇拼音 · 万象语言模型\n安装后使用 Win + 空格切换到 Miro 拼音，按 F4 选择雾凇拼音。')}
  $('#version').textContent=(state.version||'预览')+' · Windows x64';
  if(page===1) inputSettings();
}
function message(title,text,confirm){dialog.querySelector('h2').textContent=title;dialog.querySelector('p').textContent=text;dialog.querySelector('progress').hidden=true;const panel=dialog.querySelector('.buttons');panel.replaceChildren();btn(panel,confirm?'取消':'关闭',()=>dialog.close());if(confirm)btn(panel,'继续',()=>{dialog.close();confirm()},true);dialog.showModal()}
async function run(action,name=''){
  if(!invoke){if(action==='install'){state.ready=true;draw(0)}else message('界面预览','仅展示设置流程，未更改系统。');return}
  if(['install','reset','restore','apply','restore-legacy','disable-shared'].includes(action))message('确认操作',({'restore-legacy':'重新启用原先的小狼毫入口和后台设置，保留 Miro 当前的数据。','disable-shared':'此启动项由本机所有账户共用。停用后其他用户登录时也不会自动启动小狼毫，需要管理员权限。',install:state.upgrading?'更新时会短暂重启 Miro 输入服务，保留现有设置、词库和学习记录。请先完成当前输入，再确认 Windows 权限提示。':'安装独立版需要 Windows 管理员权限。将迁移已有设置、个人词库和学习记录。验证成功后默认停用旧小狼毫，保留恢复能力。',reset:'恢复初始配置并关闭公共词库自动更新，保留已安装输入法。',restore:'恢复所选备份并重新部署。',apply:'应用前会自动备份。'})[action],()=>execute(action,name));else await execute(action,name)
}
async function execute(action,name){
  message('正在准备','正在检查当前设置。');
  const panel=dialog.querySelector('.buttons'),bar=dialog.querySelector('progress');
  const title=dialog.querySelector('h2'),detail=dialog.querySelector('p');
  panel.replaceChildren();bar.hidden=false;bar.max=100;bar.removeAttribute('value');
  let cancel=false,stage='',started=Date.now();
  const stop=btn(panel,'取消',()=>{cancel=true;stop.disabled=true;detail.textContent='正在取消，请稍候。'});
  stop.hidden=true;
  dialog.oncancel=e=>{e.preventDefault();if(!stop.hidden&&!stop.disabled)stop.click()};
  try{
    const request=action==='dictionary-open'?{}:action.startsWith('forget')?{name}:{settings,words,original:state.words,documents:state.documents,name,...(action==='install'?{smartOverride}:{})};
    let response=await invoke('manage',{action,request});
    while(response.busy){
      if(stage!==response.stage){stage=response.stage;started=Date.now()}
      const elapsed=Math.floor((Date.now()-started)/1000);
      title.textContent=stage;
      detail.textContent=cancel?'正在取消，请稍候。':response.message+(elapsed>=3?` · 已用 ${elapsed} 秒`:'');
      if(response.percent==null)bar.removeAttribute('value');else bar.value=response.percent;
      stop.hidden=!response.cancelable;
      await new Promise(resolve=>setTimeout(resolve,150));
      response=await invoke('manage',{action:cancel&&response.cancelable?'job-cancel':'job-progress',request:{}});
    }
    if(response.cancelled){dialog.close();if(response.message)message('已取消',response.message);return}
    if(action==='dictionary-open'){dialog.close();previewDictionary(response);return}
    stop.hidden=true;bar.removeAttribute('value');
    title.textContent='操作已完成';detail.textContent='正在重新读取设置。';
    try{await load(!['apply','reset','restore','install'].includes(action),action==='words')}
    catch(e){response.message+='\n重新读取设置失败：'+String(e)}
    dialog.close();message('操作完成',response.message);
    if(action==='install'&&state.shared)btn(panel,'查看共用启动项',()=>{dialog.close();run('disable-shared')});
  }catch(error){
    dialog.close();
    const retry=['apply','install'].includes(action)&&settings.Smart&&String(error).includes('万象模型');
    message('操作未完成',String(error));
    if(retry){
      btn(panel,'重试下载',()=>{dialog.close();run(action)},true);
      btn(panel,'改用轻量模式',()=>{dialog.close();chooseSmart(false);mark();draw(page);run(action)});
    }
  }finally{dialog.oncancel=null}
}
async function load(keep=false,savedWords=false){
  if(invoke){
    let data;
    try{data=await invoke('manage',{action:'status',request:{}})}catch(e){if(e==='preview'){invoke=null;return load()}throw e}
    if(!savedWords&&words!==state.words)data.words=state.words;else words=data.words;
    if(keep&&dirty)data.documents=state.documents;
    state=data;
    if(data.cached)release=data.cached;
    else if(release?.downloaded)release=null; // Backend no longer verifies the cached package.
    if(data.updates&&!openedUpdates){page=6;openedUpdates=true}
    if(!keep){smartOverride=null;settings=structuredClone(state.options);settings.Documents=structuredClone(state.documents);dirty=false;for(const key of Object.keys(drafts))delete drafts[key]}
    $('#note').textContent=dirty?'有未应用的设置':'设置已加载'
  }else if(!$('#simulate')){$('#note').textContent='界面预览 · 不写入系统';btn($('aside'),'切换安装状态',()=>{if(page===8&&!validateEditor())return;state.ready=!state.ready;draw(0)}).id='simulate'}
  draw(page)
}
pages.forEach((text,i)=>{const item=btn($('nav'),text,()=>{if(page!==8||validateEditor())draw(i)});item.dataset.page=i;if(i===9)$('nav').insertBefore(item,$('nav').children[6]);const icon=document.createElement('i');icon.textContent=String.fromCodePoint(icons[i]);icon.ariaHidden='true';item.prepend(icon)});
$('#apply').onclick=()=>{if(!validateEditor())return;if(state.awaitingRelease){draw(6);if(release?.available)confirmSoftwareInstall();else message('无法继续安装','更新包无法重新校验，请正常关闭设置中心后重新下载安装。');return}run(state.ready?'apply':'install')};load().catch(e=>message('读取设置失败',String(e)));

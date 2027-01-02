let release;
function confirmSoftwareInstall(){
  if(!release?.available)return message('无法安装','请先检查更新或重新校验安装包。');
  if(dirty||words!==state.words)return message('有未保存的更改','请先应用设置并保存个人短语。');
  const pending=release.pending;
  message(pending?'重试安装 '+release.version:'更新至 '+release.version,
    pending?'已下载的程序将重新校验，无需再次下载。请先完成正在输入的拼音，并正常关闭必须关闭的应用。不会强制退出应用或重启 Windows。':
    '将一起更新输入引擎和增强候选框，保留设置与词库。兼容的旧组件会在应用下次打开时更新。完成前如有不兼容的应用，程序会提示等待。',()=>software('install'));
}
function updates(){
  add('h2','软件更新');
  add('p',(state.ready||state.upgrading?'当前已安装版本 ':'当前程序版本 ')+(state.version||'预览')+' · Windows x64');
  const pending=!!release?.pending;
  const info=add('p',release?.message||'每天检查 Miro 正式版，空闲时下载并校验。确认安装后自动应用配置。');
  info.style.cssText='white-space:pre-wrap;overflow-wrap:anywhere;max-height:11em;overflow:auto';
  if(release?.available)info.textContent=pending?
    '目标版本 '+release.version+' · 已下载并校验，尚未安装。\n'+(release.reason||'可立即重试安装，无需重新下载。'):
    '新版 '+release.version+' · '+(release.size/1048576).toFixed(1)+' MiB\n'+release.notes;
  const buttons=actions();
  if(release?.available)btn(buttons,pending?'重试安装':'立即更新',confirmSoftwareInstall,true);
  if(!pending&&!state.awaitingRelease)btn(buttons,'检查更新',()=>software('check'),!release?.available);
  if(release?.available)btn(buttons,'发布说明',async()=>{try{await invoke('manage',{action:'software-notes',request:{}})}catch(error){message('无法打开发布说明',String(error))}});
  if(pending){
    add('p',release.approved?'已保留安装确认。你可以稍后重试，或正常关闭此窗口，等待空闲时安装。':'已保留下载包。需要手动重试时，可正常关闭此窗口，稍后再打开更新页。');
    btn(buttons,'稍后安装',()=>message('已保留更新',release.approved?
      '旧版本仍可继续使用。可点击右上角 × 正常关闭设置中心，空闲时自动重试；也可稍后打开更新页手动重试。':
      '旧版本仍可继续使用。可正常关闭设置中心，稍后打开更新页重试。'));
  }else if(state.awaitingRelease&&!release?.available){
    info.textContent='目标更新包无法重新校验，尚未安装。请正常关闭设置中心，重新下载安装包后再试。';
  }else if(state.cached)add('p','新版已准备好，稍后仍可在这里安装。');
  add('h2','词库更新');
  add('p',state.schedule);
  select('Days','检查周期',['关闭','每天','每 3 天','每周','每 14 天','每月'],[0,1,3,7,14,30]);
  add('p','更新公共中英文词库和智能索引，保留个人短语和学习记录。');
  const panel=actions();
  btn(panel,'检查词库',()=>run('update'));
  btn(panel,'修复更新任务',()=>run('repair'));
  add('h2','最近记录');add('p',state.log||'暂无记录');
}
async function software(operation){
  if(!invoke)return message('界面预览','预览模式不会连接 GitHub。');
  // A new check invalidates the backend's previous offer immediately. A
  // failed or cancelled check must not leave its install/notes buttons active.
  if(operation==='check'){release=null;state.cached=null;draw(6)}
  message(operation==='check'?'正在检查软件更新':release?.downloaded?'正在校验更新包':'正在下载更新',release?.downloaded?'正在重新校验本地安装包。':'正在连接 GitHub。');
  const progress=dialog.querySelector('progress');
  progress.hidden=false;progress.removeAttribute('value');
  const panel=dialog.querySelector('.buttons');panel.replaceChildren();
  let cancel=false;
  const stop=btn(panel,'取消',()=>{cancel=true;stop.disabled=true});
  dialog.oncancel=e=>{e.preventDefault();if(!stop.disabled)stop.click()};
  const send=action=>invoke('manage',{action:'software-'+action,request:{}});
  try{
    let data=await send(operation);
    while(data.busy){
      dialog.querySelector('p').textContent=data.message;
      if(data.percent!=null){progress.max=100;progress.value=data.percent}
      else progress.removeAttribute('value');
      stop.disabled=!data.cancelable||cancel;
      await new Promise(r=>setTimeout(r,160));
      data=await send(cancel&&data.cancelable?'cancel':'progress');
    }
    dialog.close();
    if(data.restart){
      message('正在安装更新','完成后将自动重新打开 Miro。');
      panel.replaceChildren();
      const launch=await send('restart');
      if(launch.deferred){
        dialog.close();
        release={...release,available:true,downloaded:true,pending:true,approved:true,
          version:launch.version||release?.version,reason:launch.reason||'请先完成当前输入，或正常关闭需要关闭的旧应用。'};
        state.cached=release;
        if(launch.installedVersion)state.version=launch.installedVersion;
        draw(6);
        message('等待输入结束','新版已下载并校验，尚未安装。'+release.reason+' 已保留安装确认，无需重新下载。');
        return;
      }
      if(!launch.ok)throw Error('无法确认新设置中心是否已启动。请稍后重试。');
      window.close();
    }else if(data.cancelled){
      if(operation==='check'){release={message:'检查已取消，请重新检查更新。'};draw(6)}
      message('已取消',data.message)
    }else{
      release=data;
      if(operation==='check')state.cached=data.downloaded?data:null;
      draw(6)
    }
  }catch(e){
    dialog.close();
    if(operation==='check'){release={message:'检查更新未完成，请重新检查。'};state.cached=null;draw(6)}
    message('软件更新未完成',String(e))
  }
  finally{dialog.oncancel=null;progress.removeAttribute('value')}
}

function dictionaries(){
  const list=settings.Dictionaries??=[];
  const header=actions();header.classList.add('dict-heading');
  add('h2','个人词库',header);
  btn(header,'导入词库',()=>run('dictionary-open'),true);
  if(!settings.Ice)add('p','请在「输入习惯」开启雾凇拼音后应用个人词库。');
  if(!list.length)add('p','支持 TXT、CSV、TSV、Excel、Rime 和搜狗 SCEL。纯中文可每行一个词，拼音和词频可选。');
  const root=add('section');root.className='user-dictionaries';
  for(const entry of list){
    const node=add('div','',root);node.className='dict-line';
    const label=add('label','',node);
    const enabled=add('input','',label);enabled.type='checkbox';enabled.checked=entry.Enabled;
    enabled.setAttribute('aria-label','启用 '+entry.Name);
    enabled.onchange=()=>{entry.Enabled=enabled.checked;mark()};
    const caption=add('span','',label);add('b',entry.Name,caption);
    const count=add('small','',caption);
    const showCount=()=>count.textContent=entry.Count.toLocaleString('zh-CN')+' 条 · 置顶 '+entry.Pins.length+' 条';
    showCount();
    const priority=add('select','',node);priority.setAttribute('aria-label',entry.Name+' 优先级');
    ['低优先级','普通优先级','高优先级'].forEach((name,i)=>priority.add(new Option(name,i)));
    priority.value=entry.Priority;
    priority.onchange=()=>{entry.Priority=Number(priority.value);mark()};
    const manage=btn(node,'管理词条',()=>{
      if(!detail.hidden){detail.hidden=true;manage.textContent='管理词条';manage.setAttribute('aria-expanded','false');return}
      detail.hidden=false;manage.textContent='收起词条';manage.setAttribute('aria-expanded','true');
      if(!detail.childElementCount)dictionaryTerms(entry,detail,showCount);
    });
    manage.setAttribute('aria-expanded','false');
    const remove=btn(node,String.fromCodePoint(0xe74d),()=>message('移除词库','应用设置后将移除「'+entry.Name+'」及其中的置顶，原文件会保留。',()=>{
      list.splice(list.indexOf(entry),1);mark();draw(2);discardDictionary(entry.Id);
    }));
    remove.className='dict-remove';remove.title='移除词库';remove.setAttribute('aria-label','移除 '+entry.Name);
    const detail=add('div','',root);detail.hidden=true;detail.className='dict-detail';
  }
  add('h2','内置扩展词库');
  add('p','导出仅包含选中的扩展词库和通用混输词汇。');
  const panel=actions();
  for(const [title,selection] of [['全选',Object.keys(groups)],['取消全选',[]]])btn(panel,title,()=>{settings.Groups=selection;mark();draw(page)});
  btn(panel,'导出词库',()=>run('export'));
  for(const [key,label] of Object.entries(groups))toggle(key,label,'',settings.Groups.includes(key),v=>settings.Groups=v?[...settings.Groups,key]:settings.Groups.filter(k=>k!==key));
}

function discardDictionary(id){
  if(invoke)invoke('manage',{action:'dictionary-discard',request:{id}}).catch(()=>{});
}

function previewDictionary(result){
  const {info,sample,duplicates,skipped,inferred,reasons}=result;
  if(settings.Dictionaries.some(d=>d.Id===info.Id)){
    message('词库已存在','相同内容已经在个人词库中。');return;
  }
  const lines=[info.Name,`可导入 ${info.Count} 条，自动注音 ${inferred} 条`,`重复 ${duplicates} 条，跳过 ${skipped} 条`];
  for(const [reason,n] of Object.entries(reasons))lines.push(reason+'：'+n);
  lines.push('',...sample.map(x=>`${x.text}　${x.code}`),'','添加后点击「应用设置」生效。');
  const cancel=()=>discardDictionary(info.Id);
  message('导入预览',lines.join('\n'),()=>{
    dialog.removeEventListener('cancel',cancel);
    settings.Dictionaries.unshift(info);mark();draw(2);
  });
  dialog.querySelector('button.primary').textContent='添加词库';
  dialog.addEventListener('cancel',cancel,{once:true});
  dialog.querySelector('button:not(.primary)').onclick=()=>{
    dialog.removeEventListener('cancel',cancel);dialog.close();cancel();
  };
}

function dictionaryTerms(entry,root,showCount){
  const bar=add('div','',root);bar.className='buttons';
  const search=add('input','',bar);search.type='search';search.placeholder='搜索词语或拼音';search.setAttribute('aria-label',search.placeholder);
  const pins=btn(bar,'只看置顶',()=>{onlyPins=!onlyPins;pins.setAttribute('aria-pressed',String(onlyPins));refresh(0)});
  pins.setAttribute('aria-pressed','false');
  const result=add('div','',root),pager=add('div','',root);pager.className='buttons';
  let seq=0,timer,onlyPins=false;
  async function refresh(offset){
    const ticket=++seq,query=search.value.trim().replace(/\s/g,'').toLowerCase();
    result.textContent='正在读取词条';pager.replaceChildren();
    try{
      let data;
      if(onlyPins){
        const filtered=entry.Pins.filter(key=>key.replace(/ /g,'').includes(query));
        data={rows:filtered.slice(offset,offset+30).map(key=>{const [text,code]=key.split('\t');return {text,code,key}}),more:filtered.length>offset+30};
      }else data=await invoke('manage',{action:'dictionary-search',request:{id:entry.Id,query,offset}});
      if(seq!==ticket||!root.isConnected)return;
      result.replaceChildren();
      if(!data.rows.length)add('p',onlyPins?'没有匹配的置顶词。':'没有匹配的词条。',result);
      for(const item of data.rows){
        const line=add('div','',result);line.className='dict-term';
        add('b',item.text,line);add('span',item.code,line);
        const toggle=btn(line,'',()=>{
          const i=entry.Pins.indexOf(item.key);
          if(i!==-1)entry.Pins.splice(i,1);
          else{
            const conflict=settings.Dictionaries.find(d=>d.Enabled&&entry.Enabled&&d.Pins.some(key=>key!==item.key&&key.split('\t')[1].replace(/ /g,'')===item.code.replace(/ /g,'')));
            if(conflict){message('已有同音置顶词','请在「'+conflict.Name+'」中取消该拼音的置顶，再选择此词。');return}
            entry.Pins.push(item.key);
          }
          mark();showCount();update();
          if(onlyPins)refresh(data.rows.length===1?Math.max(0,offset-30):offset);
        });
        function update(){const pinned=entry.Pins.includes(item.key);toggle.textContent=pinned?'取消置顶':'置顶';toggle.setAttribute('aria-pressed',String(pinned));toggle.setAttribute('aria-label',toggle.textContent+' '+item.text+' '+item.code)}
        update();
      }
      if(offset||data.more){
        btn(pager,'上一页',()=>refresh(offset-30)).disabled=!offset;
        add('span','第 '+(offset/30+1)+' 页',pager);
        btn(pager,'下一页',()=>refresh(offset+30)).disabled=!data.more;
      }
    }catch(e){if(ticket===seq)result.textContent='读取失败：'+String(e)}
  }
  search.oninput=()=>{clearTimeout(timer);seq++;timer=setTimeout(()=>refresh(0),180)};
  refresh(0);
}

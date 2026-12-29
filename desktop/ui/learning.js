function learning(){
  const root=add('section');root.className='learning';
  const status=add('div','',root);status.className='learn-summary';
  const mode=add('b','',status),total=add('span','',status);
  total.setAttribute('aria-live','polite');
  const tools=add('div','',root);tools.className='buttons';
  const search=add('input','',tools);search.type='search';search.placeholder='搜索词语或拼音';
  search.setAttribute('aria-label',search.placeholder);search.autocomplete='off';search.spellcheck=false;
  const refresh=btn(tools,String.fromCodePoint(0xe72c),loadRows);
  refresh.className='learn-refresh';refresh.title='刷新记录';refresh.setAttribute('aria-label',refresh.title);
  const clear=btn(tools,'全部清除',()=>remove(null));
  const info=add('p','',root),result=add('div','',root);
  const date=new Intl.DateTimeFormat('zh-CN',{year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hour12:false});
  let snapshot;
  async function loadRows(){
    refresh.disabled=clear.disabled=search.disabled=true;
    mode.textContent='正在读取';total.textContent=info.textContent='';result.replaceChildren();
    try{
      snapshot=invoke?await invoke('manage',{action:'learning',request:{}}):{rows:[],status:'预览模式',hasData:false};
      if(!root.isConnected)return;
      mode.textContent=snapshot.status;
      clear.disabled=!snapshot.hasData;search.disabled=false;
      info.textContent='搭配显示为「前词 → 后词」，下方是后词的拼音。计数会随时间减少，最近的选择可能还没保存。'+(snapshot.skipped?' 已略过 '+snapshot.skipped+' 条过期或无效记录。':'');
      render();
    }catch(e){mode.textContent='无法读取学习记录';info.textContent=String(e)}
    finally{refresh.disabled=false}
  }
  function termName(entry){return entry.left?entry.left+' → '+entry.text:entry.text}
  function remove(entry){
    const label=entry?'忘记「'+termName(entry)+' · '+entry.code+'」？':'清除全部学习记录？';
    const scope=entry?(entry.left?'只删除这个搭配，保留其他同音词和搭配。':'只删除这一组拼音和词语的偏好。'):'所有 Miro 选词和搭配记录都会被删除，包括搜索结果以外的记录。';
    const selection={version:snapshot.version};
    if(entry)Object.assign(selection,{code:entry.code,text:entry.text,left:entry.left});
    message(label,scope+'将重新加载输入法，保留个人短语和 Rime 词频。',()=>execute(entry?'forget-one':'forget-all',selection));
    dialog.querySelector('.primary').textContent=entry?'忘记':'全部清除';
  }
  function render(){
    const q=search.value.trim().toLowerCase().replace(/[\s'→]/g,'');
    const rows=snapshot.rows.filter(x=>((x.left||'')+x.text).includes(q)||x.code.includes(q));
    total.textContent=(q?'找到 '+rows.length+' 条 · ':'')+'共 '+snapshot.rows.length+' 条';
    result.replaceChildren();
    if(!rows.length){add('p',q?'没有匹配的词语或拼音。':'暂无已保存的学习记录。',result).className='learn-empty';return}
    const table=add('table','',result);table.setAttribute('aria-label','学习记录');
    const head=table.createTHead().insertRow();
    for(const title of ['词语和拼音','选用','拒绝','最近更新','操作'])add('th',title,head).scope='col';
    const body=table.createTBody();
    for(const x of rows){
      const tr=body.insertRow(),term=tr.insertCell();
      add('b',termName(x),term);add('small',x.code,term);
      tr.insertCell().textContent=x.accepted;tr.insertCell().textContent=x.rejected;
      tr.insertCell().textContent=date.format(new Date(x.updated*1000));
      const forget=btn(tr.insertCell(),'忘记',()=>remove(x));
      forget.setAttribute('aria-label','忘记 '+termName(x)+' '+x.code);
    }
  }
  search.oninput=render;loadRows();
}

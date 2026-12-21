let group=0,scheme='win_light',fileKey='weasel';
const drafts={};
const filenames={weasel:'weasel.custom.yaml',default:'default.custom.yaml',rime_ice:'rime_ice.custom.yaml'};
function documents(){return settings.Documents??={weasel:{patch:{}},default:{patch:{}},rime_ice:{patch:{}}}}
function doc(key){return documents()[key].patch}
const owns=(obj,key)=>Object.prototype.hasOwnProperty.call(obj,key);
function fieldRef(obj,path,create){
  if(owns(obj,path))return [obj,path];
  const parts=path.split('/');
  for(let n=parts.length-1;n>0;n--){
    const prefix=parts.slice(0,n).join('/');
    if(owns(obj,prefix)&&obj[prefix]&&typeof obj[prefix]==='object'&&!Array.isArray(obj[prefix]))return fieldRef(obj[prefix],parts.slice(n).join('/'),create);
  }
  return [obj,path];
}
function read(key,path,fallback){const [obj,name]=fieldRef(doc(key),path,false);return obj[name]??fallback}
function write(key,path,value){const [obj,name]=fieldRef(doc(key),path,true);obj[name]=value;delete drafts[key];mark();paint()}
function field(key,path,title,fallback,choices,min,max){
  const line=row(title);const current=read(key,path,fallback);
  const item=add(choices?'select':'input','',line);
  if(choices){for(const [value,label] of Object.entries(choices))item.add(new Option(label,value));item.value=current}
  else if(typeof fallback==='boolean'){item.type='checkbox';item.checked=current}
  else if(typeof fallback==='number'){Object.assign(item,{type:'number',value:current,min,max,step:1})}
  else item.value=current;
  item.oninput=()=>{if(!item.checkValidity()||(item.type==='number'&&item.value===''))return;
    const value=item.type==='checkbox'?item.checked:typeof fallback==='number'?Number(item.value):item.value;
    write(key,path,value);syncOptions()};
  return item
}
function syncOptions(){for(const [option,key,path] of [['Count','default','menu/page_size'],['Font','weasel','style/font_point'],['Radius','weasel','style/layout/corner_radius'],['Gap','weasel','style/layout/candidate_spacing']])settings[option]=read(key,path,settings[option])}
const colors={back_color:'窗口背景',border_color:'窗口边框',shadow_color:'阴影',text_color:'拼音',candidate_text_color:'候选字',candidate_back_color:'候选背景',label_color:'序号',comment_text_color:'注释',hilited_candidate_text_color:'选中文字',hilited_candidate_back_color:'选中背景',hilited_mark_color:'选中指示条',hilited_label_color:'选中序号',hilited_comment_text_color:'选中注释',hilited_text_color:'高亮拼音',hilited_back_color:'高亮拼音背景',prevpage_color:'上一页',nextpage_color:'下一页'};
function reverseColor(value){return value.slice(4,6)+value.slice(2,4)+value.slice(0,2)}
function color(name){
  const dark=scheme==='win_dark';
  const fallback=({back_color:dark?'2C2C2C':'F9F9F9',border_color:dark?'383838':'E5E5E5',hilited_candidate_back_color:dark?'3C3C3C':'EFEFEF',hilited_mark_color:dark?'FFCD60':'C06700',shadow_color:'28000000',candidate_back_color:'00000000'})[name]??(dark?'FFFFFF':'191919');
  const value=String(read('weasel',`preset_color_schemes/${scheme}/${name}`,fallback)).replace(/^0x/i,'');
  return '#'+reverseColor(value.slice(-6))+(value.length===8?value.slice(0,2):'ff');
}
function paint(){
  const box=$('#candidate');if(!box)return;
  const style=(key,fallback)=>read('weasel','style/'+key,fallback),layout=(key,fallback)=>style('layout/'+key,fallback);
  const type=layout('type','horizontal'),vertical=type==='vertical_text';
  const px=(key,fallback)=>layout(key,fallback)+'px';
  box.replaceChildren();
  Object.assign(box.style,{background:color('back_color'),border:`${px('border',1)} solid ${color('border_color')}`,borderRadius:px('corner_radius',settings.Radius),boxShadow:`${px('shadow_offset_x',0)} ${px('shadow_offset_y',3)} ${px('shadow_radius',7)} ${color('shadow_color')}`,padding:`${px('margin_y',7)} ${px('margin_x',14)}`,flexDirection:type.startsWith('vertical')&&!vertical?'column':'row',gap:px('candidate_spacing',settings.Gap),alignItems:({top:'flex-start',center:'center',bottom:'flex-end'})[layout('align_type','center')],fontSize:style('font_point',settings.Font)+'pt',fontFamily:style('font_face','Microsoft YaHei UI')});
  const count=read('default','menu/page_size',settings.Count);
  ['你好','拟好','你','尼','泥','逆','拟','妳','霓'].slice(0,count).forEach((text,idx)=>{
    const node=add('span','',box);node.style.writingMode=vertical?'vertical-rl':'horizontal-tb';
    const label=add('i',String(style('label_format','%s')).replace('%s',idx+1),node);
    Object.assign(label.style,{fontSize:style('label_font_point',10)+'pt',color:color(idx?'label_color':'hilited_label_color'),fontFamily:style('label_font_face','Segoe UI')});
    add('em',text,node);
    if(idx===0){node.className='highlight';node.style.borderColor=color('hilited_mark_color');if(group===1){const comment=add('small','ni hao',node);comment.className='comment';Object.assign(comment.style,{fontFamily:style('comment_font_face','Segoe UI'),fontSize:style('comment_font_point',9)+'pt',color:color('hilited_comment_text_color')})}}
    Object.assign(node.style,{color:color(idx?'candidate_text_color':'hilited_candidate_text_color'),background:color(idx?'candidate_back_color':'hilited_candidate_back_color'),borderRadius:px('hilited_corner_radius',4),gap:px('hilite_spacing',4),padding:`${px('hilite_padding_y',4)} ${px('hilite_padding_x',9)}`});
  })
}
function appearance(){
  const dock=add('div');dock.className='dock';const stage=add('div','',dock);stage.className='stage';add('div','',stage).id='candidate';
  const tabs=add('div','',dock);tabs.className='buttons';
  ['布局','字体','配色','交互'].forEach((title,index)=>btn(tabs,title,()=>{group=index;draw(3)}).setAttribute('aria-pressed',index===group));
  const style=(key,...args)=>field('weasel','style/'+key,...args);
  if(group===0){toggle('Skin','微软风格主题');field('default','menu/page_size','每页候选数',settings.Count,null,1,9);
    style('layout/type','排列方式','horizontal',{horizontal:'横排',vertical:'竖排',vertical_text:'竖写','horizontal+fullscreen':'横排全屏','vertical+fullscreen':'竖排全屏'});
    style('layout/align_type','文字对齐','center',{top:'顶部',center:'居中',bottom:'底部'});
    for(const [key,label,initial,max] of [['candidate_spacing','候选间距',settings.Gap,80],['corner_radius','外框圆角',settings.Radius],['hilited_corner_radius','选中圆角',4],['margin_x','左右边距',14],['margin_y','上下边距',7],['border','边框宽度',1],['spacing','拼音区间距',6],['hilite_spacing','序号间距',4],['hilite_padding_x','高亮水平内边距',11],['hilite_padding_y','高亮垂直内边距',4],['shadow_radius','阴影半径',7],['shadow_offset_x','阴影水平偏移',0],['shadow_offset_y','阴影垂直偏移',3],['min_width','最小宽度',0,4096],['max_width','最大宽度',1080,4096],['min_height','最小高度',0,4096],['max_height','最大高度',0,4096]])style('layout/'+key,label,initial,null,key.includes('offset')?-48:0,max??48);
  }else if(group===1){for(const [prefix,title,point] of [['','候选',settings.Font],['label_','序号',10],['comment_','注释',9]]){style(prefix+'font_face',title+'字体','Microsoft YaHei UI');style(prefix+'font_point',title+'字号',point,null,prefix?0:6,48)}
    style('label_format','序号格式','%s',{'%s':'1','%s.':'1.','%s、':'1、','(%s)':'(1)'});style('mark_text','选中标记','');style('antialias_mode','字体平滑','default',{default:'系统默认',cleartype:'ClearType',grayscale:'灰度',aliased:'关闭'});
    style('layout/baseline','基线',0,null,0,100);style('layout/linespacing','行距',0,null,0,100);
  }else if(group===2){select('Theme','应用主题',['跟随系统','浅色','深色'],[0,1,2]);const panel=actions();for(const [name,title] of [['win_light','编辑浅色'],['win_dark','编辑深色']])btn(panel,title,()=>{scheme=name;draw(3)},scheme===name);
    for(const [name,title] of Object.entries(colors)){
      const line=row(title),picker=add('input','',line),opacity=add('input','',line);picker.type='color';picker.value=color(name).slice(0,7);Object.assign(opacity,{type:'range',min:0,max:255,value:parseInt(color(name).slice(-2),16),title:'不透明度'});
      picker.oninput=opacity.oninput=()=>write('weasel',`preset_color_schemes/${scheme}/${name}`,'0x'+Number(opacity.value).toString(16).padStart(2,'0')+reverseColor(picker.value.slice(1)))
    }
  }else{toggle('Enhanced',state.olderEnhanced?'更新增强候选窗':'增强候选窗','在支持的输入框中点拼音改字，也可翻页、收藏和展开候选。安装或更新后需要重启电脑。',native??state.enhanced,v=>native=v);
    style('hover_type','鼠标悬停','semi_hilite',{none:'无',semi_hilite:'半高亮',hilite:'高亮'});style('preedit_type','拼音显示','composition',{composition:'输入编码',preview:'首选预览',preview_all:'全部预览'});
    for(const [key,label,initial] of [['inline_preedit','输入框内显示拼音',true],['paging_on_scroll','滚轮翻页',true],['click_to_capture','点击捕获候选窗',false],['enhanced_position','增强光标定位',false],['vertical_auto_reverse','竖排自动反转',false],['vertical_text_left_to_right','竖写从左到右',false],['vertical_text_with_wrap','竖写换行',false],['display_tray_icon','显示托盘图标',true],['ascii_tip_follow_cursor','英文状态提示跟随光标',false]])style(key,label,initial);
    style('candidate_abbreviate_length','长候选截断长度',0,null,0,200);
  }
  paint()
}
function inputSettings(){
  add("h2","智能输入");
  add("p",state.smartStatus||'智能模式在本机按拼音和前文排序。轻量模式使用基础拼音。');
  toggle("Predict","下一词联想","智能模式下确认词语后显示常用搭配。数字选择，空格和继续输入会退出联想。",settings.Predict??true);
  toggle("Remember","记住纠错选择","仅在本机保存短词、错拼和接受或跳过的次数。",settings.Remember??true);
  btn(actions(),"清除纠错偏好",()=>message("清除纠错偏好","将清除 Miro 的纠错统计并重新部署，保留个人短语和 Rime 学习记录。",()=>run("forget")));
  add('h2','按键与标点');
  for(const key of ['Shift_L','Shift_R','Control_L','Control_R','Caps_Lock'])field('default','ascii_composer/switch_key/'+key,({Shift_L:'左 Shift',Shift_R:'右 Shift',Control_L:'左 Ctrl',Control_R:'右 Ctrl',Caps_Lock:'大写锁定'})[key],key.startsWith('Shift')?'commit_code':'noop',{noop:'不切换',commit_code:'提交编码',commit_text:'提交候选',inline_ascii:'临时英文',clear:'清空输入'});
  field('default','ascii_composer/good_old_caps_lock','保留大写锁定行为',true);
  field('default','switcher/caption','方案菜单标题','方案选单');
  field('rime_ice','translator/enable_user_dict','个人词频学习',true);
  field('rime_ice','translator/enable_sentence','自动组句',true);
  field('rime_ice','translator/enable_completion','拼音补全',true);
  field('rime_ice','punctuator/half_shape/,','半角模式逗号','，',{'，':'中文逗号',',':'英文逗号'});
  field('rime_ice','punctuator/half_shape/.','半角模式句号','。',{'。':'中文句号','.':'英文句号'});
}
function validateEditor(){
  for(const [key,text] of Object.entries(drafts)){
    try{
      const data=YAML.parse(text,{maxAliasCount:0,uniqueKeys:true});
      if(!data||typeof data.patch!=='object'||!data.patch||Array.isArray(data.patch))throw Error('patch 必须是映射');
      const count=data.patch['menu/page_size'];
      if(count!=null&&(!Number.isInteger(count)||count<1||count>9))throw Error('每页候选数应为 1 到 9');
      documents()[key]=data;
    }
    catch(error){message('配置格式错误',filenames[key]+'\n'+error.message);return false}
  }
  syncOptions();return true
}
function editor(){
  const buttons=actions();for(const [key,title] of Object.entries(filenames))btn(buttons,title,()=>{if(validateEditor()){fileKey=key;draw(8)}},fileKey===key);
  add('p','Rime 自定义配置 · YAML');
  const text=add('textarea');text.className='editor';text.spellcheck=false;text.value=drafts[fileKey]??YAML.stringify(documents()[fileKey]);
  text.oninput=()=>{drafts[fileKey]=text.value;mark()};
  const panel=actions();btn(panel,'检查格式',()=>{if(validateEditor())message('格式正确',filenames[fileKey])});btn(panel,'导出当前配置',()=>{if(!validateEditor())return;const link=document.createElement('a');link.download=filenames[fileKey];link.href=URL.createObjectURL(new Blob([text.value],{type:'text/yaml'}));link.click();setTimeout(()=>URL.revokeObjectURL(link.href),1000)})
}

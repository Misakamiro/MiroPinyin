local M={}
local lattice=require("miro_lattice")
local memory=require("miro_memory")
local completions={
  ["大数据"]="分析:fen.xi 平台:ping.tai",["我觉得"]="这个:zhe.ge 还是:hai.shi 应该:ying.gai",["能不能"]="帮我:bang.wo 再:zai 直接:zhi.jie",
  ["输入法"]="词库:ci.ku 设置:she.zhi 候选框:hou.xuan.kuang",["帮我检查"]="一下:yi.xia 代码:dai.ma",["灰原"]="哀:ai",
  ["大语言"]="模型:mo.xing",["显卡"]="驱动:qu.dong 温度:wen.du 占用率:zhan.yong.lv",["上下文"]="理解:li.jie 窗口:chuang.kou 长度:chang.du",
  ["人工智能"]="模型:mo.xing 助手:zhu.shou",["代码"]="审查:shen.cha 补全:bu.quan",["游戏"]="性能:xing.neng 设置:she.zhi",
  ["安装"]="完成:wan.cheng 路径:lu.jing",["请帮我"]="看看:kan.kan 检查:jian.cha",["我想"]="问一下:wen.yi.xia 试试:shi.shi",
  ["怎么"]="回事:hui.shi 解决:jie.jue",["有没有"]="办法:ban.fa 时间:shi.jian",["明天"]="早上:zao.shang 晚上:wan.shang",
  ["今天"]="下午:xia.wu 晚上:wan.shang",["系统"]="设置:she.zhi 更新:geng.xin",["内存"]="占用:zhan.yong 频率:pin.lv",
  ["编译"]="失败:shi.bai 通过:tong.guo",["测试"]="结果:jie.guo 报告:bao.gao",["错误"]="提示:ti.shi 信息:xin.xi"
}
local function allowed(ctx)
  return ctx:get_option("miro_local_context") and not ctx:get_option("ascii_mode") and not ctx:get_option("traditionalization")
end
local function shortHan(text)
  if not utf8.len(text) then return false end
  for _,cp in utf8.codes(text) do if cp<0x3400 or cp>0x9fff then return false end end
  return true
end

-- Keep only the readings of the last few confirmed chunks. The host must
-- corroborate their text before the filter can use them for dictionary lookup.
local function readings(ctx,prior,text,confirmed)
  local code=confirmed or ctx.input
  local value=''
  if #text<=12 and #text>=3 and shortHan(text) and #code<=24 and code:match('^[a-z]+$') then
    if not confirmed then code=lattice.confirmed(code,text) end
    for spelling,word in ctx:get_property('miro_preceding'):gmatch('([a-z]+):([^|]+)|') do
      if #text+#word<=12 and #spelling+#code<=24 and prior:sub(-#word)==word then
        value=value..spelling..code..':'..word..text..'|'
      end
    end
    value=value..code..':'..text..'|'
  end
  ctx:set_property('miro_preceding',value)
  if value~='' then return code end
end

local function sentence(prior)
  return (prior:gsub("^.*[,.!?;\r\n]",""):gsub("^.*。",""):gsub("^.*？",""):gsub("^.*！",""):gsub("^.*；",""):gsub("^.*，",""):gsub("^.*、",""))
end
local function learnPair(env,prior,code,text,selected,spelling,reading)
  prior=sentence(prior)
  if #prior<3 or #text<3 or #text>12 or #code<2 or #code>16 or not code:match('^[a-z]+$') then return end
  local tail=prior:sub(-6)
  if tail==text or not shortHan(tail) or not shortHan(text) then return end
  -- The short-lived context vote is learning too: don't add it before the
  -- host has confirmed this commit. Confirmed prior readings can be used
  -- immediately for presentation without publishing a new vote.
  if memory.hostDefer(function() learnPair(env,prior,code,text,selected,spelling,reading) end) then return spelling end
  local count,choices=1,selected and 1 or 0
  for i,entry in ipairs(env.recent) do
    if entry.context==prior and entry.code==code then
      if spelling and not selected and entry.choices>0 and entry.word~=text then return end
      if entry.word==text then
        spelling=spelling or entry.spelling
        reading=reading or entry.reading
        count=math.min(3,entry.count+1)
        choices=math.min(2,entry.choices+choices)
      end
      table.remove(env.recent,i)
      break
    end
  end
  table.insert(env.recent,1,{context=prior,code=code,word=text,count=count,choices=choices,spelling=spelling,reading=reading})
  env.recent[49]=nil
  return spelling
end

local function remembered(entry,prior)
  return entry.context==prior and (entry.choices>0 or entry.count>=2)
end
-- The leading dictionary pair (!) and other unshown pairs (+) both need
-- at least two matching keys. Never expose them in the initial popup.
local function prefixHints(env,size,hints,related,shown)
  if related then
    local mark="!"
    for word in related:gmatch("%S+") do
      local reading=env.sounds[word]
      if reading and (not shown or not shown:find(" "..word.." ",1,true)) then
        hints[#hints+1]=mark..reading..":"..word.."|"
      end
      mark="+"
    end
  end
  if #hints>0 then return size.."|"..table.concat(hints) end
end
local function predict(env,prior,text,quiet)
  local combined=sentence(prior..text)
  if not utf8.len(combined) then return end
  local personal={}
  for _,entry in ipairs(env.recent) do
    if (not entry.spelling or entry.spelling==entry.code) and remembered(entry,combined) then
      local reading=entry.reading
      if not reading then
        local _,parts=lattice.learnedReading(entry.code,entry.word)
        reading=parts
      end
      personal[#personal+1]=reading and entry.word..":"..reading or entry.word
    end
    if #personal==3 then break end
  end
  local related
  for size=math.min(8,utf8.len(combined)),#personal>0 and 1 or 2,-1 do
    local tail=combined:sub(utf8.offset(combined,-size))
    related=related or env.related[tail]
    local bucket=env.common[tail:sub(-3)]
    local options=completions[tail]
    if not options and bucket then
      local _,stop=bucket:find("|"..tail.."=",1,true)
      if stop then options=bucket:match("^[^|]+",stop+1) end
    end
    if #personal>0 and (options or size==1) then
      options=table.concat(personal," ").." "..(options or "")
    end
    if options then
      local chosen,hints={},{}
      for item in options:gmatch("%S+") do
        local word,reading=item:match("^([^:]+):?([a-z.]*)$")
        if word and tail:sub(-#word)~=word and chosen[1]~=word and chosen[2]~=word then
          chosen[#chosen+1]=word
          if reading=="" then reading=env.sounds[word] or "" end
          if reading~="" then hints[#hints+1]=(quiet and "+" or "")..reading..":"..word.."|" end
        end
        if #chosen==3 then break end
      end
      if #chosen>0 then
        local menu=table.concat(chosen," ")
        return not quiet and menu or nil,prefixHints(env,quiet and 0 or size,hints,related," "..menu.." ")
      end
    end
  end
  if related then return nil,prefixHints(env,0,{},related) end
end

local function hintReading(hints,text)
  if not hints then return end
  for reading,word in hints:gmatch('([a-z.]+):([^|]+)|') do
    if word==text then return (reading:gsub('%.','')),reading end
  end
end

local function afterCommit(env,ctx,prior,text,spelling,quiet,manual)
  local code=readings(ctx,prior,text,spelling)
  if env.predict then env.pending,env.hints=predict(env,prior,text,quiet) end
  -- The field text only validates adjacency. Both words come from our
  -- actual commits, never from a substring of the host's input field.
  local eligible=env.remember and manual~=nil and code
  local anchor=(env.hints or eligible) and (prior..text):sub(-96):gsub("^[\128-\191]+","")
  env.anchor=env.hints and anchor or nil
  local typed=eligible and #text>3 and ctx.input==code
  if eligible and (typed or env.pairAnchor==prior) then
    local exact,parts=lattice.learnedReading(code,text,true)
    if typed and parts then
      local cand=ctx:get_selected_candidate()
      local kind=cand and cand:get_genuine().type
      if kind=='phrase' or kind=='user_phrase' or kind=='miro_context' or kind=='miro_favorite' then
        local first=parts:match('^([a-z]+)%.')
        local last=parts:match('%.([a-z]+)$')
        local undoFirst=first and #first>=2 and memory.noteSingle(first,text:sub(1,3),false,'first')
        local undoLast=last and #last>=2 and memory.noteSingle(last,text:sub(-3),false,'last')
        if env.last and (undoFirst or undoLast) then
          -- The two edges may share a syllable or even be the same character.
          env.last.undoSingle=function()
            if undoLast then undoLast() end
            if undoFirst then undoFirst() end
          end
        end
      end
    end
    if exact==code and env.pairAnchor==prior then
      local undo=memory.pair(ctx:get_property("miro_left"),code,text,manual)
      if env.last then env.last.undoPair=undo end
    end
  end
  env.pairAnchor=eligible and anchor or nil
  if env.remember then ctx:set_property("miro_left",eligible and text or "") end
end

-- Hold a snapshot only during a local edit. A choice here is not a commit.
local function restore(ctx,env,word,preedit)
  local edit=env.edit
  env.edit=nil
  local code,text,display=edit.raw,edit.text,edit.display
  if word then
    local localCode=ctx.input
    code=code:sub(1,edit.lo)..localCode..code:sub(edit.hi+1)
    text=edit.left..word..edit.right
    display=edit.before..preedit..edit.after
    if edit.original~=word then
      env.vote={raw=code,text=text,code=localCode,word=word}
    end
  end
  ctx:set_property("miro_edit","")
  ctx:set_property("miro_surround","")
  ctx:set_property("miro_locked",code.."|"..text.."|"..display)
  ctx.input=code
  ctx:refresh_non_confirmed_composition()
end
-- Rotate only Miro's generated candidates on the current page. Keep native
-- words in place and the original first choice in the first three slots.
local function promoteSentence(ctx,request)
  local raw,first,word=request:match("^([a-z]+)|[~!]([^|]+)|([^|]+)$")
  if not raw or raw~=ctx.input or #first~=#word or not ctx:get_option("miro_neural") or
     ctx.caret_pos~=#raw or ctx:get_property("miro_best")~=request.."|"..word then return end
  local seg=not ctx.composition:empty() and ctx.composition:back()
  if not seg or not seg.menu or seg.start~=0 or seg.selected_index~=0 then return end
  local page={}
  for i=0,math.min(3,seg.menu:candidate_count()-1) do
    local c=seg:get_candidate_at(i)
    if c and (c.type=="miro_context" or c.type=="miro_suggestion") and
       c.start==0 and c._end==#raw and c:get_dynamic_type()=="Simple" then
      page[#page+1]=c
      if c.text==word then
        if i==0 or page[1].text~=first or (i==3 and #page==2) then return end
        local display=c.preedit
        for j=#page,2,-1 do
          local dest,src=page[j],page[j-1]
          dest.text,dest.preedit,dest.comment,dest.type=src.text,src.preedit,src.comment,src.type
        end
        page[1].text,page[1].preedit,page[1].comment,page[1].type=word,display,"","miro_context"
        ctx:set_property("miro_span","")
        return
      end
    elseif i==0 then return end
  end
end

-- Reuse the current native translations only for short exact inputs.
-- Longer spellings can acquire new repairs when the leading term changes.
local function promoteOnPage(ctx,request,page)
  local raw,first=request:match('^([a-z]+)|([^|]+)|')
  local result=ctx:get_property('miro_best')
  if not raw or #raw>=8 or (#first~=3 and #first~=6) or raw~=ctx.input or ctx.caret_pos~=#raw or
     not ctx:get_option('miro_neural') or result:sub(1,#request+1)~=request..'|' or
     ctx:get_property('miro_span'):sub(1,#raw+1)==raw..'|' or ctx:get_property('miro_edit')~='' or
     ctx:get_property('miro_locked')~='' or ctx:get_property('miro_retry')~='' then return end
  local word=result:sub(#request+2)
  if #word~=#first or word==first or not (request..'|'):find('|'..word..'|',1,true) then return end
  if #word==3 and not lattice.onlyReading(raw,word) then return end
  local seg=not ctx.composition:empty() and ctx.composition:back()
  if not seg or not seg.menu or seg.start~=0 or seg._end~=#raw or seg.selected_index~=0 then return end
  local old=seg.menu
  local stop=math.min(page,old:candidate_count())
  if #word==6 and stop<page then return end
  local index,chosen
  for i=0,stop-1 do
    local c=old:get_candidate_at(i)
    if not c or i==0 and c.text~=first then return end
    -- A partial translation or a spare completion slot can acquire a
    -- different spelling suggestion when a two-character word wins.
    if #word==6 and (c._end~=#raw or #c.text<6 or
       i>=stop-2 and c:get_genuine().type=='completion') then return end
    if i==0 or c.text==word then
      if c.start~=0 or c._end~=#raw or c.type~='phrase' and c.type~='user_phrase' then return end
      if i>0 then
        chosen=Candidate('miro_context',0,#raw,c.text,c.comment)
        chosen.preedit=c.preedit
        index=i
        if #word==3 then break end
      end
    end
  end
  if not chosen then return end
  -- Keep native objects for manual selection and learning. The model
  -- winner alone gets a temporary wrapper, as in a full refresh.
  local nextMenu=Menu()
  nextMenu:add_translation(Translation(function()
    yield(chosen)
    local i=0
    while true do
      local c=old:get_candidate_at(i)
      if not c then return end
      if i~=index then yield(c) end
      i=i+1
    end
  end))
  nextMenu:prepare(stop)
  if nextMenu:candidate_count()~=stop then return end
  seg.menu=nextMenu
  return true
end

local function editKey(ctx,env,key)
  if ctx:get_property("miro_refresh")=="1" then
    ctx:set_property("miro_refresh","")
    if allowed(ctx) and not env.edit then
      local request=ctx:get_property("miro_pool")
      if request:match("^[a-z]+|[~!]") then promoteSentence(ctx,request)
      elseif not promoteOnPage(ctx,request,env.engine.schema.page_size or 7) then
        ctx:refresh_non_confirmed_composition()
      end
    end
    return 1
  end
  local at=ctx:get_property("miro_click")
  if at~="" then
    ctx:set_property("miro_click","")
    if not allowed(ctx) or env.edit then return 1 end
    local raw,pos=at:match("^([a-z]+):(%d+)$")
    if raw~=ctx.input or not pos then return 1 end
    local current=ctx:get_selected_candidate()
    if not current or current.start~=0 or current._end~=#raw then return 1 end
    local display=current.preedit or ""
    local text=current.text
    if display:gsub(" ","")~=raw or not utf8.len(text) then return 1 end
    local words,count,edge={},0,0
    for start,syllable,finish in display:gmatch("()([a-z]+)()") do
      count=count+1
      words[count]={lo=edge,hi=edge+#syllable,start=start,finish=finish}
      edge=edge+#syllable
    end
    if count~=utf8.len(text) then return 1 end
    for index,part in ipairs(words) do
      if part.lo<=tonumber(pos) and part.hi>tonumber(pos) then
        local a,b=utf8.offset(text,index),utf8.offset(text,index+1)
        env.edit={raw=raw,text=text,display=display,lo=part.lo,hi=part.hi,
          before=display:sub(1,part.start-1),after=display:sub(part.finish),
          left=text:sub(1,a-1),right=text:sub(b),original=text:sub(a,b-1)}
        ctx:set_property("miro_locked","")
        ctx:set_property("miro_edit","1")
        ctx:set_property("miro_surround",env.edit.before.."|"..env.edit.after)
        ctx.input=raw:sub(part.lo+1,part.hi)
        break
      end
    end
    return 1
  end
  if not env.edit then return end
  local name=key:repr()
  if name=="Escape" or name=="BackSpace" and #ctx.input<=1 then
    restore(ctx,env)
  elseif name:match("^[a-z]$") and not env.edit.typing then
    env.edit.typing=true
    ctx.input=name
  elseif name=="space" or name:match("^[1-9]$") then
    local segment=ctx.composition:back()
    if not segment then return 1 end
    local page=env.engine.schema.page_size or 7
    local id=segment.selected_index
    if name~="space" then
      if tonumber(name)>page then return 1 end
      id=id-id%page+tonumber(name)-1
    end
    local cand=segment:get_candidate_at(id)
    if cand and cand.start==0 and cand._end==#ctx.input then
      local preedit=cand.preedit or ""
      if preedit:gsub(" ","")~=ctx.input then preedit=ctx.input end
      restore(ctx,env,cand.text,preedit)
    end
  elseif name:match("^[a-z]$") or name=="BackSpace" or name=="Up" or name=="Down" or name=="Page_Up" or name=="Page_Down" then
    return 2
  else
    restore(ctx,env)
  end
  return 1
end
function M.init(env)
  local ctx=env.engine.context
  ctx:set_property("miro_ready","1")
  ctx:set_property("miro_model",env.engine.schema.config:get_bool("miro/neural") and "1" or "")
  env.predict=env.engine.schema.config:get_bool("miro/predict")~=false
  env.remember=env.engine.schema.config:get_bool("miro/remember")
  env.common,env.recent,env.sounds,env.related={},{},{},{}
  local file=env.predict and io.open(rime_api.get_user_data_dir().."/miro_rank.tsv","r")
  if file then
    for row in file:lines() do
      local word,choices=row:match("^!([^\t]+)\t([^\t]+)$")
      if word then
        local bin=word:sub(-3)
        env.common[bin]=(env.common[bin] or "").."|"..word.."="..choices
      elseif row:sub(1,1)=="?" then
        local term,reading=row:match("^%?([^\t]+)\t([a-z.]+)$")
        if term then env.sounds[term]=reading end
      elseif row:sub(1,1)=="@" then
        local cue,terms=row:match("^@([^\t]+)\t([^\t]+)$")
        if cue then env.related[cue]=terms end
      end
    end
    file:close()
  end
  env.hook=ctx.commit_notifier:connect(function(context)
    memory.withHostCommit(context,function()
    local vote,rewrite,retry=env.vote,env.rewrite,env.retry
    local menuHints=env.hints
    env.rewrite,env.retry,env.last=nil,nil,nil
    if retry then context:set_property('miro_retry','') end
    env.edit,env.vote,env.pending,env.hints,env.anchor=nil,nil,nil,nil,nil
    context:set_property("miro_locked","")
    context:set_property("miro_edit","")
    if not allowed(context) then return end
    local text=context:get_commit_text()
    local prior=context:get_property("miro_previous") or ""
    local confirmed=env.confirming or context:get_property('miro_mouse_select')=='1'
    local segment=not context.composition:empty() and context.composition:back()
    local manual
    if context.input=="~" then
      if confirmed and segment then manual=segment.selected_index>0 end
      context:set_property("miro_next","")
      afterCommit(env,context,prior,text,hintReading(menuHints,text),true,manual)
      return
    end
    if vote and env.remember and vote.raw==context.input and vote.text==text then
      memory.remember(vote.code,vote.word,true)
    end
    local spelling,reading
    local hints=context:get_property('miro_prefix')
    if hints~='' then
      local selected=context:get_selected_candidate()
      if selected and selected.type=='miro_prefix' and text==selected.text then
        spelling,reading=hintReading(hints,text)
      end
    end
    if spelling then
      -- A selected completion supplies its full reading, not a typo vote.
      if env.remember then
        if confirmed and segment and segment.start==0 then manual=segment.selected_index>0 end
        learnPair(env,prior,spelling,text,context.composition:back().selected_index>0,nil,reading)
      end
    elseif env.remember then
      if segment and segment.start==0 then
        local raw=context.input
        local cand=confirmed and context:get_selected_candidate()
        if cand and cand.type=='miro_fragment' then
          afterCommit(env,context,prior,text,nil,false)
          return
        end
        local whole=cand and cand.start==0 and cand._end==#raw and text==cand.text
        if whole and not vote and not retry then manual=segment.selected_index>0 end
        local elapsed=rewrite and os.time()-rewrite.time
        if whole and rewrite and prior==rewrite.prior and elapsed>=0 and elapsed<=12 and
           lattice.retyped(rewrite.code,raw,cand) then
          local function acceptRewrite()
            if learnPair(env,prior,rewrite.code,text,false,raw) then
              memory.remember(rewrite.code,text,true)
            end
          end
          if not memory.hostDefer(acceptRewrite) then acceptRewrite() end
        end
        local replaced=whole and retry and raw==retry.code and prior==retry.prior and
                       text~=retry.word and cand.type=='miro_retry'
        local counted
        if replaced and retry.undoPair then retry.undoPair() end
        if replaced and retry.undoSingle then retry.undoSingle() end
        if replaced and retry.counted then memory.remember(raw,retry.word,false) end
        if whole and (cand.type=='miro_practice' or replaced) then
          counted=memory.remember(raw,text,true)
        end
        spelling=learnPair(env,prior,raw,text,replaced or segment.selected_index>0,replaced and raw or nil)
        if whole and cand.type=='miro_habit' then spelling=lattice.learnedReading(raw,text) end
        if whole and #raw>=2 and #raw<=16 and raw:match('^[a-z]+$') and #text<=12 and shortHan(text) then
          env.last={code=raw,word=text,prior=prior,preceding=context:get_property('miro_preceding'),
                    manual=segment.selected_index>0 and cand.type~='miro_retry' and cand.type~='miro_session',
                    counted=counted,
                    deleted=0,time=os.time()}
          if #text==3 and (manual~=nil or replaced) and cand.type~='miro_fixed' and
             lattice.learnedReading(raw,text,true)==raw then
            env.last.undoSingle=memory.noteSingle(raw,text,manual or replaced,false,prior=='')
            if cand.type=='miro_session' then manual=nil end
          end
        end
      end
    end
    afterCommit(env,context,prior,text,spelling,false,manual)
    end)
  end)
  env.focus=ctx.option_update_notifier:connect(function(context,name)
    memory.hostSignal(context,name)
    if name=="miro_local_context" or name=="ascii_mode" or name=="traditionalization" then
      -- Rime also scores from commit_history, independently of miro_previous.
      context.commit_history:clear()
      if not allowed(context) then
        env.recent={}
        context:set_property('miro_recent','')
        local editing=env.edit
        env.edit,env.vote,env.rewrite=nil,nil,nil
        env.last,env.retry,env.pairAnchor=nil,nil,nil
        lattice.forget()
        for _,property in ipairs({"miro_locked","miro_click","miro_edit","miro_surround","miro_previous","miro_preceding","miro_left","miro_span","miro_pool","miro_best","miro_refresh","miro_retry","miro_erased","miro_counted"}) do
          context:set_property(property,"")
        end
        if editing then context:clear() end
      end
      env.pending,env.hints,env.anchor,env.activePrior=nil,nil,nil,nil
      context:set_property("miro_prefix","")
      if context:get_property("miro_next")~="" then
        context:set_property("miro_next","")
        if context.input=="~" then context:clear() end
      end
    end
  end)
  env.post=ctx.update_notifier:connect(function(context)
    if context:get_option("miro_neural") then
      for _,field in ipairs({"miro_best","miro_pool"}) do
        local value=context:get_property(field)
        if value~="" and value:match("^([a-z]+)|")~=context.input then context:set_property(field,"") end
      end
    end
    local locked=context:get_property("miro_locked")
    if locked~="" and locked:match("^([a-z]+)|")~=context.input then
      context:set_property("miro_locked","")
      env.vote=nil
    end
    if context.input=="" then
      if env.activePrior then
        env.activePrior=nil
        context:set_property("miro_prefix","")
      end
      env.edit,env.rewrite=nil,nil
      if env.retry then env.retry=nil context:set_property('miro_retry','') end
      context:set_property("miro_surround","")
      context:set_property("miro_edit","")
      context:set_property("miro_span","")
      context:set_property("miro_pool","")
    end
    if context.input~="~" and context:get_property("miro_next")~="" then
      -- An external cancellation can clear the menu without a key event.
      context:set_property("miro_next","")
      env.hints,env.anchor=nil,nil
    end
    if env.pending and context.input=="" and allowed(context) then
      local choices=env.pending
      env.pending=nil
      context:set_property("miro_next",choices)
      context:push_input("~")
    end
  end)
end
function M.fini(env)
  env.engine.context:set_property('miro_prefix','')
  env.engine.context:set_property('miro_recent','')
  env.engine.context:set_property('miro_preceding','')
  env.engine.context:set_property('miro_left','')
  env.engine.context:set_property('miro_erased','')
  env.engine.context:set_property('miro_retry','')
  env.engine.context:set_property('miro_counted','')
  env.engine.context:set_property("miro_model","")
  env.engine.context:set_property("miro_ready","")
  env.hook:disconnect()
  env.focus:disconnect()
  env.post:disconnect()
end
local moves={BackSpace=true,Delete=true,Left=true,Right=true,Up=true,Down=true,
             Home=true,End=true,Return=true,KP_Enter=true,Tab=true}
local function shortcutEdit(name)
  if not name:find("+",1,true) then return false end
  local key=name:match("([^+]+)$")
  return moves[key] or name=="Shift+Insert" or
         name:find("Control+",1,true) and name:lower():match("%+[avxzy]$")
end
function M.func(key,env)
  local ctx=env.engine.context
  if key:release() then return 2 end
  lattice.begin()
  local k=key.keycode
  if env.pairAnchor or env.activePrior then
    local name,prior=key:repr(),ctx:get_property('miro_previous')
    local edited=ctx:get_property('miro_click')~='' or shortcutEdit(name)
    local navigating=(name=='Up' or name=='Down') and ctx.input~='' and ctx.input~='~'
    if env.pairAnchor and k~=0xff60 and (env.pairAnchor~=prior or edited or moves[name] and not navigating) then
      env.pairAnchor=nil
      ctx:set_property("miro_left","")
    end
    if env.activePrior and (env.activePrior~=prior or edited or not allowed(ctx) or name=='Left' or
       name=='Right' or name=='Home' or name=='End' or name=='Delete') then
      env.activePrior=nil
      ctx:set_property('miro_prefix','')
    end
  end
  env.confirming=(k==32 or k>=49 and k<=57) and (key:repr()=='space' or key:repr():match('^[1-9]$'))
  if not allowed(ctx) and not ctx.commit_history:empty() then ctx.commit_history:clear() end
  if env.retry and ctx:get_property('miro_refresh')~='1' then
    local age=os.time()-env.retry.time
    if age<0 or age>12 or not (env.confirming or key:repr():match('^[a-z]$') and
       env.retry.code:sub(1,#ctx.input+1)==ctx.input..key:repr()) then
      env.retry=nil
      ctx:set_property('miro_retry','')
    end
  end
  if env.remember and (env.rewrite or key.keycode==0xff08) and ctx:get_property('miro_refresh')~='1' then
    local name,raw=key:repr(),ctx.input
    if env.edit or raw=='' or raw=='~' or not allowed(ctx) or
       ctx:get_property('miro_locked')~='' or ctx.caret_pos~=#raw then
      env.rewrite=nil
    elseif name=='BackSpace' then
      if not env.rewrite or env.rewrite.typing then
        local seg=not ctx.composition:empty() and ctx.composition:back()
        local prior=ctx:get_property('miro_previous')
        env.rewrite=nil
        if seg and seg.start==0 and prior~='' and #raw>=3 and #raw<=16 and raw:match('^[a-z]+$') then
          env.rewrite={code=raw,prior=prior,time=os.time()}
        end
      end
    elseif name:match('^[a-z]$') then
      env.rewrite.typing=true
    elseif name~='space' and not name:match('^[1-9]$') then
      env.rewrite=nil
    end
  end
  if ctx.input=='' or ctx.input=='~' then
    local name=key:repr()
    -- A key alone cannot prove what the host actually deleted. Only the
    -- input component can confirm an uninterrupted sequence of deletions.
    local last=env.last
    local erased=ctx:get_property('miro_erased')
    if erased~='' then ctx:set_property('miro_erased','') end
    if last and k~=0xff60 then
      if name=='BackSpace' then
        if last.deleted==0 and last.manual then last.counted=ctx:get_property('miro_counted')=='1' end
        last.deleted=last.deleted+1
      else
        local age=os.time()-last.time
        if tonumber(erased)==last.deleted and last.deleted*3==#last.word and age>=0 and age<=5 and
           name==last.code:sub(1,1) and allowed(ctx) then
          env.retry=last
          env.retry.time=os.time()
          ctx:set_property('miro_retry',last.code)
          ctx:set_property('miro_previous',last.prior)
          ctx:set_property('miro_preceding',last.preceding)
        end
        env.last=nil
      end
    end
    if moves[name] or shortcutEdit(name) then
      ctx.commit_history:clear()
      ctx:set_property('miro_previous','')
      ctx:set_property('miro_preceding','')
    end
    local nextWord=''
    if env.remember and #env.recent>0 and allowed(ctx) then
      local prior=sentence(ctx:get_property('miro_previous'))
      for _,entry in ipairs(env.recent) do
        if remembered(entry,prior) or entry.spelling and entry.context==prior then
          if nextWord=='' then nextWord=prior..'|' end
          local mark=entry.spelling and 'r' or entry.choices
          nextWord=nextWord..entry.code..':'..mark..':'..entry.word..'|'
        end
      end
    end
    if ctx:get_property('miro_recent')~=nextWord then ctx:set_property('miro_recent',nextWord) end
  end
  local result=editKey(ctx,env,key)
  if result then return result end
  if ctx.input~="~" and ctx:get_property("miro_next")~="" then ctx:set_property("miro_next","") end
  local shown=ctx.input=="~" and ctx:get_property("miro_next")~=""
  if not shown and (ctx.input~="" or not env.hints) then return 2 end
  -- The TSF client sends VK_SELECT to fetch a mouse commit. It must not
  -- dismiss the suggestions just produced by that same selection.
  if k==0xff60 then return shown and 1 or 2 end
  local choices=ctx:get_property("miro_next")
  local hints=env.hints
  local anchor=env.anchor
  env.hints,env.anchor=nil,nil
  if shown then
    ctx:set_property("miro_next","")
    ctx:clear()
  end
  if not allowed(ctx) then return 2 end
  -- A later letter cannot repair a mismatched initial. Drop the whole list
  -- before the ranking filter starts its per-key work.
  local name=key:repr()
  if hints and anchor==ctx:get_property('miro_previous') and
     name:match("^[a-z]$") and hints:find("[|!+]"..name) then
    env.activePrior=anchor
    ctx:set_property("miro_prefix",hints)
  end
  if not shown then return 2 end
  local num=tonumber(name)
  local idx=0
  for option in choices:gmatch("%S+") do
    idx=idx+1
    if idx==num then
      local prior=ctx:get_property('miro_previous')
      env.engine:commit_text(option)
      memory.withHostCommit(ctx,function()
        afterCommit(env,ctx,prior,option,hintReading(hints,option),true,idx>1)
      end)
      return 1
    end
  end
  if name=="Escape" then return 1 end
  return 2
end
return M

local M={}
local lattice=require("miro_lattice")
local memory=require("miro_memory")
local completions={
  ["大数据"]="分析 平台",["我觉得"]="这个 还是 应该",["能不能"]="帮我 再 直接",
  ["输入法"]="词库 设置 候选框",["帮我检查"]="一下 代码",["灰原"]="哀",
  ["大语言"]="模型",["显卡"]="驱动 温度 占用率",["上下文"]="理解 窗口 长度",
  ["人工智能"]="模型 助手",["代码"]="审查 补全",["游戏"]="性能 设置",
  ["安装"]="完成 路径",["请帮我"]="看看 检查",["我想"]="问一下 试试",
  ["怎么"]="回事 解决",["有没有"]="办法 时间",["明天"]="早上 晚上",
  ["今天"]="下午 晚上",["系统"]="设置 更新",["内存"]="占用 频率",
  ["编译"]="失败 通过",["测试"]="结果 报告",["错误"]="提示 信息"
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
end

local function sentence(prior)
  return (prior:gsub("^.*[,.!?;\r\n]",""):gsub("^.*。",""):gsub("^.*？",""):gsub("^.*！",""):gsub("^.*；",""):gsub("^.*，",""):gsub("^.*、",""))
end
local function learnPair(env,prior,code,text,selected,spelling)
  prior=sentence(prior)
  if #prior<3 or #text<3 or #text>12 or #code<2 or #code>16 or not code:match('^[a-z]+$') then return end
  local tail=prior:sub(-6)
  if tail==text or not shortHan(tail) or not shortHan(text) then return end
  local count,choices=1,selected and 1 or 0
  for i,entry in ipairs(env.recent) do
    if entry.context==prior and entry.code==code then
      if spelling and not selected and entry.choices>0 and entry.word~=text then return end
      if entry.word==text then
        spelling=spelling or entry.spelling
        count=math.min(3,entry.count+1)
        choices=math.min(2,entry.choices+choices)
      end
      table.remove(env.recent,i)
      break
    end
  end
  table.insert(env.recent,1,{context=prior,code=code,word=text,count=count,choices=choices,spelling=spelling})
  env.recent[49]=nil
  return spelling
end

local function remembered(entry,prior)
  return entry.context==prior and (entry.choices>0 or entry.count>=2)
end
local function predict(env,prior,text)
  local combined=sentence(prior..text)
  if not utf8.len(combined) then return end
  local personal={}
  for _,entry in ipairs(env.recent) do
    if (not entry.spelling or entry.spelling==entry.code) and remembered(entry,combined) then personal[#personal+1]=entry.word end
    if #personal==3 then break end
  end
  for size=math.min(8,utf8.len(combined)),#personal>0 and 1 or 2,-1 do
    local tail=combined:sub(utf8.offset(combined,-size))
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
      local chosen={}
      for word in options:gmatch("%S+") do
        if tail:sub(-#word)~=word and chosen[1]~=word and chosen[2]~=word then chosen[#chosen+1]=word end
        if #chosen==3 then break end
      end
      if #chosen>0 then return table.concat(chosen," ") end
    end
  end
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
local function editKey(ctx,env,key)
  if ctx:get_property("miro_refresh")=="1" then
    ctx:set_property("miro_refresh","")
    if allowed(ctx) and not env.edit then ctx:refresh_non_confirmed_composition() end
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
  env.common,env.recent={},{}
  local file=io.open(rime_api.get_user_data_dir().."/miro_rank.tsv","r")
  if file then
    for row in file:lines() do
      local word,choices=row:match("^!([^\t]+)\t([^\t]+)$")
      if word then
        local bin=word:sub(-3)
        env.common[bin]=(env.common[bin] or "").."|"..word.."="..choices
      end
    end
    file:close()
  end
  env.hook=ctx.commit_notifier:connect(function(context)
    local vote,rewrite,retry=env.vote,env.rewrite,env.retry
    env.rewrite,env.retry,env.last=nil,nil,nil
    if retry then context:set_property('miro_retry','') end
    env.edit,env.vote,env.pending=nil,nil,nil
    context:set_property("miro_locked","")
    context:set_property("miro_edit","")
    if not allowed(context) or context.input=="~" then return end
    local text=context:get_commit_text()
    if vote and env.remember and vote.raw==context.input and vote.text==text then
      memory.remember(vote.code,vote.word,true)
    end
    local prior=context:get_property("miro_previous") or ""
    local spelling
    if env.remember then
      local segment=not context.composition:empty() and context.composition:back()
      if segment and segment.start==0 then
        local raw=context.input
        local confirmed=env.confirming or context:get_property('miro_mouse_select')=='1'
        local cand=confirmed and context:get_selected_candidate()
        local whole=cand and cand.start==0 and cand._end==#raw and text==cand.text
        local elapsed=rewrite and os.time()-rewrite.time
        if whole and rewrite and prior==rewrite.prior and elapsed>=0 and elapsed<=12 and
           lattice.retyped(rewrite.code,raw,cand) then
          if learnPair(env,prior,rewrite.code,text,false,raw) then
            memory.remember(rewrite.code,text,true)
          end
        end
        local replaced=whole and retry and raw==retry.code and prior==retry.prior and
                       text~=retry.word and cand.type=='miro_retry'
        local counted
        if replaced and retry.counted then memory.remember(raw,retry.word,false) end
        if whole and (cand.type=='miro_practice' or replaced) then
          counted=memory.remember(raw,text,true)
        end
        spelling=learnPair(env,prior,raw,text,replaced or segment.selected_index>0,replaced and raw or nil)
        if whole and cand.type=='miro_habit' then spelling=lattice.learnedReading(raw,text) end
        if whole and #raw>=2 and #raw<=16 and raw:match('^[a-z]+$') and #text<=12 and shortHan(text) then
          env.last={code=raw,word=text,prior=prior,preceding=context:get_property('miro_preceding'),
                    manual=segment.selected_index>0 and cand.type~='miro_retry',counted=counted,
                    deleted=0,time=os.time()}
        end
      end
    end
    readings(context,prior,text,spelling)
    if env.predict then env.pending=predict(env,prior,text) end
  end)
  env.focus=ctx.option_update_notifier:connect(function(context,name)
    if name=="miro_local_context" or name=="ascii_mode" or name=="traditionalization" then
      -- Rime also scores from commit_history, independently of miro_previous.
      context.commit_history:clear()
      if not allowed(context) then
        env.recent={}
        context:set_property('miro_recent','')
        local editing=env.edit
        env.edit,env.vote,env.rewrite=nil,nil,nil
        env.last,env.retry=nil,nil
        lattice.forget()
        for _,property in ipairs({"miro_locked","miro_click","miro_edit","miro_surround","miro_previous","miro_preceding","miro_span","miro_pool","miro_best","miro_refresh","miro_retry","miro_erased","miro_counted"}) do
          context:set_property(property,"")
        end
        if editing then context:clear() end
      end
      env.pending=nil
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
      env.edit,env.rewrite=nil,nil
      if env.retry then env.retry=nil context:set_property('miro_retry','') end
      context:set_property("miro_surround","")
      context:set_property("miro_edit","")
      context:set_property("miro_span","")
      context:set_property("miro_pool","")
    end
    if context.input~="~" and context:get_property("miro_next")~="" then context:set_property("miro_next","") end
    if env.pending and context.input=="" and allowed(context) then
      local choices=env.pending
      env.pending=nil
      context:set_property("miro_next",choices)
      context:push_input("~")
    end
  end)
end
function M.fini(env)
  env.engine.context:set_property('miro_recent','')
  env.engine.context:set_property('miro_preceding','')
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
function M.func(key,env)
  local ctx=env.engine.context
  if key:release() then return 2 end
  lattice.begin()
  local k=key.keycode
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
    if moves[name] or name:match('^Control%+[vxzy]$') then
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
  if ctx.input~="~" or ctx:get_property("miro_next")=="" then return 2 end
  local choices=ctx:get_property("miro_next")
  ctx:set_property("miro_next","")
  ctx:clear()
  if not allowed(ctx) then return 2 end
  local num=tonumber(key:repr())
  local idx=0
  for option in choices:gmatch("%S+") do
    idx=idx+1
    if idx==num then env.engine:commit_text(option) return 1 end
  end
  if key:repr()=="Escape" then return 1 end
  return 2
end
return M

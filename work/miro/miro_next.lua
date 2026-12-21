local M={}
local lattice=require("miro_lattice")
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
local function predict(env,prior,text)
  local combined=(prior..text):gsub("^.*[.!?;\r\n]",""):gsub("^.*。",""):gsub("^.*？",""):gsub("^.*！","")
  if not utf8.len(combined) then return end
  for size=math.min(8,utf8.len(combined)),2,-1 do
    local tail=combined:sub(utf8.offset(combined,-size))
    local options=completions[tail] or env.common[tail]
    if options then
      local chosen={}
      for word in options:gmatch("%S+") do
        if tail:sub(-#word)~=word then chosen[#chosen+1]=word end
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
  env.common={}
  local file=io.open(rime_api.get_user_data_dir().."/miro_rank.tsv","r")
  if file then
    for row in file:lines() do
      local word,choices=row:match("^!([^\t]+)\t([^\t]+)$")
      if word then env.common[word]=choices end
    end
    file:close()
  end
  env.hook=ctx.commit_notifier:connect(function(context)
    local vote=env.vote
    env.edit,env.vote,env.pending=nil,nil,nil
    context:set_property("miro_locked","")
    context:set_property("miro_edit","")
    if not allowed(context) or context.input=="~" then return end
    local text=context:get_commit_text()
    if vote and env.remember and vote.raw==context.input and vote.text==text then
      require("miro_memory").remember(vote.code,vote.word,true)
    end
    if env.predict then env.pending=predict(env,context:get_property("miro_previous") or "",text) end
  end)
  env.focus=ctx.option_update_notifier:connect(function(context,name)
    if name=="miro_local_context" or name=="ascii_mode" or name=="traditionalization" then
      if not allowed(context) then
        local editing=env.edit
        env.edit,env.vote=nil,nil
        lattice.forget()
        for _,property in ipairs({"miro_locked","miro_click","miro_edit","miro_surround","miro_previous","miro_span","miro_pool","miro_best","miro_refresh"}) do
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
      env.edit=nil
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
  env.engine.context:set_property("miro_model","")
  env.engine.context:set_property("miro_ready","")
  env.hook:disconnect()
  env.focus:disconnect()
  env.post:disconnect()
end
function M.func(key,env)
  local ctx=env.engine.context
  if key:release() then return 2 end
  lattice.begin()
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

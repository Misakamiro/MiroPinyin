local M={}
local records,epoch,dirty={},nil,0
local confirmed={}
local path=rime_api.get_user_data_dir().."/miro_choices.stats"
local function index(row)
  local code,word=row[1],row[2]
  if row[3]-row[4]>=3 then
    confirmed[code]=confirmed[code] or {}
    confirmed[code][word]=row
  elseif confirmed[code] then
    confirmed[code][word]=nil
  end
end
local function load()
  records,confirmed={},{}
  local file=io.open(path,"r")
  if not file then epoch="" return end
  epoch=file:read("*l") or ""
  for line in file:lines() do
    local code,text,yes,no,stamp=line:match("^([a-z]+)\t([^\t]+)\t(%d+)\t(%d+)\t(%d+)$")
    if code and #code<=20 and #text<=15 then records[code..":"..text]={code,text,tonumber(yes),tonumber(no),tonumber(stamp)} end
  end
  file:close()
  for _,entry in pairs(records) do index(entry) end
end
local function allowed(ctx)
  return ctx:get_option("miro_local_context") and not ctx:get_option("ascii_mode") and not ctx:get_option("traditionalization")
end
local function remember(code,text,accepted)
  if #code>20 or #code<2 or not code:match("^[a-z]+$") or #text<3 or #text>15 then return end
  for _,cp in utf8.codes(text) do if cp<0x4e00 or cp>0x9fff then return end end
  local check=io.open(path,"r")
  local generation=""
  if check then generation=check:read("*l") or "" check:close() end
  if generation~=epoch then dirty=0 load() end
  local now=os.time()
  local key=code..":"..text
  local row=records[key] or {code,text,0,0,now}
  local halves=math.floor(math.max(0,now-row[5])/5184000)
  if halves>0 then
    row[3],row[4]=math.floor(row[3]/2^halves),math.floor(row[4]/2^halves)
  end
  if row[3]+row[4]>=32 then row[3],row[4]=math.floor(row[3]/2),math.floor(row[4]/2) end
  local column=accepted and 3 or 4
  row[column]=row[column]+1
  row[5]=now
  records[key]=row
  index(row)
  dirty=dirty+1
  if dirty>=3 then M.flush() end
  return true
end
M.remember=remember
function M.flush()
  if dirty==0 then return end
  local current=io.open(path,"r")
  if current then
    local generation=current:read("*l") or ""
    current:close()
    if generation~=epoch then dirty=0 load() return end
  end
  local now=os.time()
  local sorted={}
  for _,entry in pairs(records) do sorted[#sorted+1]=entry end
  table.sort(sorted,function(a,b)return a[5]>b[5] end)
  local tmp=path..".pending"
  local file=io.open(tmp,"w")
  if not file then return end
  if epoch=="" then epoch=tostring(now) end
  file:write(epoch,"\n")
  for idx,entry in ipairs(sorted) do
    if idx<=512 and now-entry[5]<15552000 then file:write(table.concat(entry,"\t"),"\n")
    else
      records[entry[1]..":"..entry[2]]=nil
      if confirmed[entry[1]] then confirmed[entry[1]][entry[2]]=nil end
    end
  end
  if not file:close() then return end
  if os.getenv("MIRO_NATIVE_STATS")=="1" then dirty=0 return end
  if not os.rename(tmp,path) then
    local old=path..".previous"
    os.remove(old)
    if not os.rename(path,old) then return end
    if not os.rename(tmp,path) then os.rename(old,path) return end
    os.remove(old)
  end
  dirty=0
end
function M.init(env)
  env.learn=env.engine.schema.config:get_bool("miro/remember")
  if not env.learn then return end
  if not epoch then load() end
  env.choices=env.engine.context.commit_notifier:connect(function(ctx)
    local option=env.offered
    env.offered=nil
    if not allowed(ctx) or ctx:get_property("miro_locked")~="" or ctx:get_property("miro_edit")~="" then return end
    local chosen=ctx:get_commit_text()
    local seg=not ctx.composition:empty() and ctx.composition:back()
    if not seg or seg.start~=0 or seg.selected_index==0 then return end
    local cand=ctx:get_selected_candidate()
    if cand and (cand.type=='miro_retry' or cand.type=='miro_prefix') then return end
    local counted
    if option and ctx.input==option.code and (chosen==option.text or chosen==option.original) then
      local accepted=chosen==option.text
      counted=remember(option.code,option.text,accepted) and accepted
    elseif #ctx.input<=20 then
      counted=remember(ctx.input,chosen,true)
    end
    -- Only the most recent manual choice can be neutralised by a verified
    -- immediate replacement. Never undo a rejection or an older preference.
    ctx:set_property('miro_counted',counted and '1' or '')
  end)
end
function M.preference(env,code)
  local group=confirmed[code]
  if not group or not env.learn or not allowed(env.engine.context) then return end
  local best,votes,now=nil,2,os.time()
  for word,entry in pairs(group) do
    local age=now-entry[5]
    if age>=0 and age<15552000 then
      local net=(entry[3]-entry[4])/2^math.floor(age/5184000)
      if net>=3 and net>votes then best,votes=word,net
      elseif net==votes then best=nil end
    end
  end
  return best
end
function M.adjust(env,raw,text,original,slot)
  if not env.learn or not allowed(env.engine.context) or #raw>20 or #text>15 or text==original then return slot end
  env.offered={code=raw,text=text,original=original}
  local choice=records[raw..":"..text]
  if choice and os.time()-choice[5]<15552000 then
    local votes=(choice[3]-choice[4])/2^math.floor(math.max(0,os.time()-choice[5])/5184000)
    if votes>=3 then return 1 end
    if votes<=-2 then return 3 end
  end
  return slot
end
function M.fini(env)
  if env.choices then env.choices:disconnect() end
  M.flush()
end
return M

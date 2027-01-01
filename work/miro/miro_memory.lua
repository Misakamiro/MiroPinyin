local M={}
local records,epoch,dirty={},nil,0
local sequence=0
local confirmed,pending,singles,characterVotes={},{},{},{}
local maxRecords=512
local function scope(code,left)
  return left and code..":"..left or code
end
local function shortHan(word)
  if #word<3 or #word>12 or not utf8.len(word) then return false end
  for _,cp in utf8.codes(word) do if cp<0x4e00 or cp>0x9fff then return false end end
  return true
end
local path=rime_api.get_user_data_dir().."/miro_choices.stats"
local function index(row)
  local code,word=scope(row[1],row[6]),row[2]
  if row[3]-row[4]>=3 then
    confirmed[code]=confirmed[code] or {}
    confirmed[code][word]=row
  elseif confirmed[code] then
    confirmed[code][word]=nil
  end
end
local function load()
  records,confirmed,pending,singles,characterVotes={},{},{},{},{}
  sequence=0
  local file=io.open(path,"r")
  if not file then epoch="" return end
  epoch=file:read("*l") or ""
  local order=0
  for line in file:lines() do
    local code,text,yes,no,stamp,tail=line:match("^([a-z]+)\t([^\t]+)\t(%d+)\t(%d+)\t(%d+)(.*)$")
    local left=tail and tail:match("^\t([^\t]+)$")
    if code and (tail=="" and #code>=2 and #code<=20 and #text<=15 or
       left and #code<=24 and shortHan(left) and shortHan(text)) then
      -- The file is newest first. Keep that order for tied timestamps.
      order=order-1
      records[scope(code,left)..":"..text]={code,text,tonumber(yes),tonumber(no),tonumber(stamp),left,order=order}
    end
  end
  file:close()
  for _,entry in pairs(records) do index(entry) end
end
local function allowed(ctx)
  return ctx:get_option("miro_local_context") and not ctx:get_option("ascii_mode") and not ctx:get_option("traditionalization")
end
local function remember(code,text,accepted,left,count)
  if (left and #code>24 or not left and (#code>20 or #code<2)) or
     not code:match("^[a-z]+$") or #text<3 or #text>15 then return end
  for _,cp in utf8.codes(text) do if cp<0x4e00 or cp>0x9fff then return end end
  local check=io.open(path,"r")
  local generation=""
  if check then generation=check:read("*l") or "" check:close() end
  if generation~=epoch then
    dirty=0
    load()
    if left then return end
  end
  local now=os.time()
  local key=scope(code,left)..":"..text
  local row=not count and records[key] or {code,text,0,0,now,left}
  if left and not count then row={table.unpack(row)} end
  local halves=math.floor(math.max(0,now-row[5])/5184000)
  if halves>0 then
    row[3],row[4]=math.floor(row[3]/2^halves),math.floor(row[4]/2^halves)
  end
  if row[3]+row[4]>=32 then row[3],row[4]=math.floor(row[3]/2),math.floor(row[4]/2) end
  local column=accepted and 3 or 4
  row[column]=row[column]+(count or 1)
  row[5]=now
  sequence=sequence+1
  row.order=sequence
  records[key]=row
  index(row)
  dirty=dirty+1
  if dirty>=3 or count then M.flush() end
  return true
end
M.remember=remember

-- Below the threshold keep only bounded votes in this process. An
-- automatic first choice alone cannot create a persistent pair.
function M.pair(left,code,text,manual)
  if not shortHan(left) or not shortHan(text) then return end
  local key=scope(code,left)..":"..text
  local saved=records[key]
  local count,previous,nextVote=1
  if saved and os.time()-saved[5]<15552000 then
    if not manual then return end
    count=nil
  else
    saved=nil
    for i,entry in ipairs(pending) do
      if entry.key==key then
        previous=table.remove(pending,i)
        count=math.min(3,entry.count+1)
        manual=manual or entry.manual
        break
      end
    end
  end
  if not count or count==3 and manual then
    if not remember(code,text,true,left,count) then return end
    nextVote=records[key]
  else
    nextVote={key=key,count=count,manual=manual}
    table.insert(pending,1,nextVote)
    pending[maxRecords+1]=nil
  end
  -- The processor keeps this receipt only for a verified immediate
  -- replacement. Do not undo a different session's later choice.
  return function()
    if nextVote and records[key]==nextVote then
      records[key]=saved
      if saved then index(saved) else confirmed[scope(code,left)][text]=nil end
      dirty=dirty+1
      M.flush()
    else
      if pending[1]~=nextVote then return end
      table.remove(pending,1)
    end
    if previous then table.insert(pending,1,previous) pending[maxRecords+1]=nil end
  end
end
-- Keep up to ten eligible characters per syllable in memory. A page
-- holds at most nine. Copy on change so a replacement can undo its vote.
local function recent(list,word)
  if list and list[1]==word then return list end
  local nextList={word}
  for _,other in ipairs(list or {}) do
    if other~=word then nextList[#nextList+1]=other end
    if #nextList==10 then break end
  end
  return nextList
end

function M.noteSingle(code,word,manual,edge,opening)
  local key=code..word
  local prior=characterVotes[key]
  local count=prior and prior.count or 0
  local ends=prior and prior.ends or 0
  if edge=='first' and count>=3 or edge=='last' and ends>=2 then return end
  local vote={count=count+(edge=='first' and 1 or 0),ends=ends+(edge=='last' and 1 or 0),
              single=not edge or prior and prior.single}
  characterVotes[key]=vote
  local old=singles[code]
  local item=old
  local linked=edge~='last' and vote.single and vote.count==3
  local ending=edge~='first' and vote.single and vote.ends==2
  if not edge or linked or ending then
    item=old and {chosen=old.chosen,repeated=old.repeated,linked=old.linked,opening=old.opening,
                  last=old.last,consecutive=old.consecutive,endings=old.endings} or {}
    if not edge then
      if item.last==word then item.consecutive=word end
      item.last=word
      if prior and prior.single then item.repeated=recent(item.repeated,word) end
      if manual then
        item.chosen=word
        if opening then item.opening=true end
      end
    end
    if linked then item.linked=recent(item.linked,word) end
    if ending then item.endings=recent(item.endings,word) end
    singles[code]=item
  end
  return function()
    if characterVotes[key]~=vote then return end
    characterVotes[key]=prior
    if singles[code]==item then singles[code]=old end
  end
end

local function wordStart(raw,word)
  local vote=word and characterVotes[raw..word]
  return vote and vote.single and vote.count==3
end

function M.missingStart(raw,starts,shown,text)
  for i,word in ipairs(starts) do
    if not shown[word] and wordStart(raw,word) then
      if i>1 then
        -- Older word starts must not displace a recent manual choice,
        -- a repeated single or a frequently committed word start.
        local current,item=characterVotes[raw..text],singles[raw]
        if current and current.count==3 or item.chosen==text then return end
        for _,used in ipairs(item.repeated or {}) do
          if used==text then return end
        end
      end
      return word
    end
  end
end

function M.single(env,raw)
  local item=singles[raw]
  if item and env.learn and allowed(env.engine.context) then
    return item,item.linked,wordStart(raw,item.chosen)
  end
end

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
  -- Named fields do not enter the tab-separated array written below.
  table.sort(sorted,function(a,b)
    if a[5]==b[5] then return a.order>b.order end
    return a[5]>b[5]
  end)
  local tmp=path..".pending"
  local file=io.open(tmp,"w")
  if not file then return end
  if epoch=="" then epoch=tostring(now) end
  file:write(epoch,"\n")
  for idx,entry in ipairs(sorted) do
    if idx<=maxRecords and now-entry[5]<15552000 then file:write(table.concat(entry,"\t"),"\n")
    else
      local code=scope(entry[1],entry[6])
      records[code..":"..entry[2]]=nil
      if confirmed[code] then confirmed[code][entry[2]]=nil end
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
  if not env.learn then singles,characterVotes={},{} return end
  if not epoch then load() end
  env.choices=env.engine.context.commit_notifier:connect(function(ctx)
    local option=env.offered
    env.offered=nil
    if not allowed(ctx) or ctx:get_property("miro_locked")~="" or ctx:get_property("miro_edit")~="" then return end
    local chosen=ctx:get_commit_text()
    local seg=not ctx.composition:empty() and ctx.composition:back()
    if not seg or seg.start~=0 or seg.selected_index==0 then return end
    local cand=ctx:get_selected_candidate()
    if cand and (cand.type=='miro_retry' or cand.type=='miro_prefix' or cand.type=='miro_fragment' or cand.type=='miro_session') then return end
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
function M.preference(env,code,left)
  local group=confirmed[scope(code,left)]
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

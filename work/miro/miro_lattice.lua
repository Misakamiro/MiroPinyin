local M={}
local buckets=26*26*26
local keyStart=nil
local sessions=setmetatable({},{__mode="k"})
local syllables={}
local function loadSyllables()
  if next(syllables) then return end
  local file=io.open(rime_api.get_user_data_dir().."/cn_dicts/8105.dict.yaml","r")
  if not file then return end
  for row in file:lines() do
    local code,n=row:match("^[^#\t]+\t([a-z]+)\t(%d+)")
    if code and #code<=6 and (code:find("[aeiouv]") or code=="er") then
      syllables[code]=math.max(syllables[code] or 0,tonumber(n))
    end
  end
  file:close()
end
function M.begin() keyStart=os.clock() end
function M.forget()
  keyStart=nil
  for env in pairs(sessions) do
    env.previous,env.exact,env.prefixRaw,env.graph={},{},nil,nil
    env.resolver=nil
  end
end
local function bin(key,suffix)
  local id=0
  for i=1,3 do
    local p=suffix and #key-i+1 or i
    id=id*26+((p>0 and key:byte(p) or 97)-97)
  end
  return suffix and id+buckets or id
end

function M.init(env)
  env.lex_path=rime_api.get_user_data_dir().."/miro_lex.idx"
  local f=io.open(env.lex_path,"rb")
  if not f then return end
  if f:read(7)=="MLEX15\n" then
    local offsets=f:read(4*(2*buckets+1))
    if offsets and #offsets==4*(2*buckets+1) then env.offsets=offsets end
  end
  f:close()
  loadSyllables()
  env.cache,env.bytes,env.previous,env.exact={},0,{},{}
  env.recent,env.oldest={},1
  sessions[env]=true
end

local function bucket(env,key,suffix)
  local id=bin(key,suffix)
  if env.cache[id] then return env.cache[id] end
  local start,stop=string.unpack("<I4I4",env.offsets,id*4+1)
  if start>=stop or stop-start>4194304 then return "" end
  local f=io.open(env.lex_path,"rb")
  if not f then return "" end
  local block=f:seek("set",start) and f:read(stop-start) or ""
  f:close()
  if #block>4194303 then return "\n"..block end
  while env.bytes+#block>4194304 and env.oldest<=#env.recent do
    local drop=env.recent[env.oldest]
    env.bytes=env.bytes-#env.cache[drop]+1
    env.cache[drop]=nil
    env.oldest=env.oldest+1
  end
  if env.oldest>512 then
    local keep={}
    for i=env.oldest,#env.recent do keep[#keep+1]=env.recent[i] end
    env.recent,env.oldest=keep,1
  end
  env.recent[#env.recent+1]=id
  env.bytes=env.bytes+#block
  env.cache[id]="\n"..block
  return env.cache[id]
end

local function lookup(env,key,limit)
  local hit=env.exact[key]
  if hit and hit.limit>=limit then return hit end
  local data=bucket(env,key,false)
  local res={limit=limit}
  local pos=1
  while #res<limit do
    local _,last=data:find("\n"..key..":",pos,true)
    if not last then break end
    local word,weight=data:match("^([^:\n]+):(%d+):",last+1)
    if word then res[#res+1]={word,tonumber(weight)} end
    pos=last+1
  end
  if not env.count or env.count>=384 then env.exact={} env.count=0 end
  env.count=env.count+1
  env.exact[key]=res
  return res
end

function M.contains(env,key,word)
  if not env.offsets then return false end
  return bucket(env,key,false):find("\n"..key..":"..word..":",1,true)~=nil
end
local actions="插拔切关开拆删扔拿去取挪压放洗擦扯撕改抹吃打换砍划抛卖倒拉推移收清剪剥吹刷抓烧丢卸拧拷砸碰带弄写读拼修装补画拍贴穿脱锁盖封刮搬退冲捡挂扣转揪按充戳夹折点拖扫"
local results="掉完开好走回到过下上出进来去住光错清坏散断满空"
local function compose(env,syllables,prior)
  if #syllables~=2 then return end
  local left,right=lookup(env,syllables[1],12),lookup(env,syllables[2],6)
  local best,score=nil,0
  for _,b in ipairs(right) do
    if b[2]>2000 and #b[1]==3 and results:find(b[1],1,true) then
      for _,a in ipairs(left) do
        local strength=a[2]*b[2]
        if #a[1]==3 and actions:find(a[1],1,true) and strength>score then
          best,score=a[1]..b[1],strength
        end
      end
    end
  end
  if not best then return end
  for cue in ("全部 都 给我 需要 先 一起 把它 直接 重新 再 全都 已经"):gmatch("%S+") do
    if prior:sub(-#cue)==cue then return best,true end
  end
  return best,false
end

local near={}
for i,row in ipairs({"qwertyuiop","asdfghjkl","zxcvbnm"}) do
  for j=1,#row do
    local t=""
    for k,other in ipairs({"qwertyuiop","asdfghjkl","zxcvbnm"}) do
      if math.abs(i-k)<=1 then t=t..other:sub(math.max(1,j-1),j+1) end
    end
    near[row:sub(j,j)]=t
  end
end
local function distance(a,b)
  if math.abs(#a-#b)>1 or a==b then return end
  local p=1
  while a:byte(p)==b:byte(p) do p=p+1 end
  if #a==#b then
    if a:sub(p+1)==b:sub(p+1) and near[a:sub(p,p)]:find(b:sub(p,p),1,true) then return 1.6 end
    if a:sub(p,p+1):reverse()==b:sub(p,p+1) and a:sub(p+2)==b:sub(p+2) then return 1 end
  else
    if #a<#b then a,b=b,a end
    if a:sub(p+1)==b:sub(p) then
      local pair=a:sub(math.max(1,p-1),p)
      if pair=="ng" or pair:match("^[csz]h$") or (#pair==2 and pair:byte(1)==pair:byte(2)) then return 0.8 end
      return 1.5
    end
  end
end

-- Reuse the evidence for unchanged spans; never cache a context-dependent winner.
local function variants(env,raw,limit)
  if env.previous[raw] then return env.previous[raw] end
  local seen,out={},{}
  local scanned=0
  for _,reverse in ipairs({false,true}) do
    local block=bucket(env,raw,reverse)
    local stop=0
    -- Only decode the Chinese text and weight for keys within edit distance.
    for key,pos in block:gmatch("\n([a-z]+):()") do
      if math.abs(#key-#raw)<=1 then
        local cost=distance(raw,key)
        if cost then
          local word,n=block:match("^([^:\n]+):(%d+):",pos)
          if word and #word>=6 and not seen[word] then
            seen[word]=true
            out[#out+1]={word=word,cost=cost,weight=tonumber(n)}
          end
        end
      end
      scanned=scanned+1
      stop=stop+1
      if stop>=256 or (#out>=12) or (scanned%16==0 and os.clock()>limit) then break end
    end
    if os.clock()>limit then break end
  end
  if os.clock()<=limit then
    if env.cache_count==nil or env.cache_count>=72 then env.previous={} env.cache_count=0 end
    env.previous[raw]=out
    env.cache_count=env.cache_count+1
  end
  return out
end

-- Each node ends at an original keystroke, not a character of the replacement.
-- Keep the best two paths across an invalid syllable, and continue the graph
-- from that point on the next key. Only the native translator generates text.
local function insertPath(paths,prev,code,from,to,cost)
  local changes=prev.changes+(cost>0 and 1 or 0)
  if changes>2 then return end
  local score=prev.score+cost+1.1-math.log(1+syllables[code])*0.038
  if paths[2] and paths[2].score<=score then return end
  local candidate={prev=prev,code=code,from=from,to=to,score=score,changes=changes,changed=cost>0,repeatKey=cost==1.1}
  if not paths[1] or score<paths[1].score then
    paths[2],paths[1]=paths[1],candidate
  elseif paths[1].code~=code or paths[1].prev~=prev then
    paths[2]=candidate
  end
end

-- Invert the small syllable inventory once. The table contains public pinyin
-- only, not fragments of the user's current sentence.
local corrections
local penalties={1.1,1.7,2.4,2.65}
local function buildCorrections()
  if corrections then return end
  local grouped={}
  local function add(typed,code,penalty)
    if #typed<2 or typed==code then return end
    local rows=grouped[typed]
    if not rows then rows={} grouped[typed]=rows end
    rows[code]=math.min(rows[code] or penalty,penalty)
  end
  local all={}
  for code in pairs(syllables) do all[#all+1]=code end
  table.sort(all)
  for _,code in ipairs(all) do
    for i=1,#code do
      local left,k,right=code:sub(1,i-1),code:sub(i,i),code:sub(i+1)
      add(left..k..k..right,code,1)
      if #right>0 then add(left..right:sub(1,1)..k..right:sub(2),code,2) end
      for alt in near[k]:gmatch(".") do add(left..alt..right,code,3) end
      add(left..right,code,4)
    end
  end
  -- Keep only 676 packed strings reachable by the collector, not a table
  -- per possible misspelling. Alternatives stay in deterministic order.
  corrections={}
  for typed,rows in pairs(grouped) do
    local keys={}
    for code in pairs(rows) do keys[#keys+1]=code end
    table.sort(keys)
    for i,code in ipairs(keys) do keys[i]=code..rows[code] end
    local pair=typed:sub(1,2)
    corrections[pair]=(corrections[pair] or "").."|"..typed..":"..table.concat(keys)..";"
  end
end

local function extend(graph,raw,last)
  local paths={}
  graph[last]=paths
  for start=math.max(0,last-6),last-1 do
    local code=raw:sub(start+1,last)
    if syllables[code] then
      if graph[start].valid then paths.valid=true end
      for _,prev in ipairs(graph[start]) do insertPath(paths,prev,code,start,last,0) end
    end
  end
  if paths.valid then return end
  for start=math.max(0,last-7),last-2 do
    local bucket=corrections[raw:sub(start+1,start+2)]
    if bucket and graph[start][1] then
      local options=bucket:match("|"..raw:sub(start+1,last)..":([^;]+)")
      if options then
      for _,prev in ipairs(graph[start]) do
        if prev.changes<2 then
          for code,cost in options:gmatch("([a-z]+)([1-4])") do
            insertPath(paths,prev,code,start,last,penalties[tonumber(cost)])
          end
        end
      end
      end
    end
  end
end
function M.prepare()
  loadSyllables()
  buildCorrections()
end
function M.track(env,raw)
  if not env.offsets or not next(syllables) then return end
  local last=env.prefixRaw or ""
  if #raw<2 or #raw>240 or not raw:match("^[a-z]+$") then
    env.prefixRaw,env.graph=nil,nil
    return
  end
  local graph=env.graph or {[0]={{score=0,changes=0},valid=true}}
  local common=math.min(#raw,#last)
  while common>0 and raw:sub(1,common)~=last:sub(1,common) do common=common-1 end
  for i=common+1,#last do graph[i]=nil end
  for i=common+1,#raw do extend(graph,raw,i) end
  env.prefixRaw,env.graph=raw,graph
end
local function translate(env,code)
  if not env.resolver then
    local schema=Schema(env.engine.schema.schema_id)
    schema.config:set_bool("translator/enable_user_dict",false)
    schema.config:set_bool("translator/enable_completion",false)
    env.resolver=Component.Translator(env.engine,schema,"translator","script_translator")
  end
  local segment=Segment(0,#code)
  segment.tags=Set{"abc"}
  local query=env.resolver:query(code,segment)
  if not query then return end
  for cand in query:iter() do
    if cand.start==0 and cand._end==#code and cand.type~="completion" then return cand.text end
    break
  end
end
function M.sentence(env,raw,first)
  if env.prefixRaw~=raw or not env.graph or env.unsupported or #raw<13 then return end
  local paths=env.graph[#raw]
  if not paths or paths.valid or not paths[1] or paths[1].changes==0 then return end
  if first:get_genuine().type=="phrase" and first._end==#raw then return end
  local chosen,limit=nil,os.clock()+0.0014
  for _,path in ipairs(paths) do
    local node=path
    local parts,original,edits={},{},{}
    while node.prev do
      table.insert(parts,1,node.code)
      table.insert(original,1,raw:sub(node.from+1,node.to))
      if node.changed then table.insert(edits,1,{lo=node.from,hi=node.to,repeatKey=node.repeatKey}) end
      node=node.prev
    end
    local last=edits[#edits]
    if last and (#raw-last.hi>=2 or raw:sub(last.lo+1,last.hi):match("(.)%1")) and #parts>=4 then
      local fixed=table.concat(parts)
      local ok,text=pcall(translate,env,fixed)
      if not ok then env.unsupported=true return end
      if text and text~=first.text and utf8.len(text)==#parts then
        if not chosen then
          local confident=#edits==1 and last.repeatKey and #raw-last.hi>=2 and
            raw:sub(last.lo+1,last.hi):match("([bcdfhjklmpqstwxzy])%1") and
            (first._end<#raw or utf8.len(first.text)>#parts)
          chosen={text=text,slot=confident and 1 or 2,lo=edits[1].lo,hi=edits[1].hi,second=edits[2],
                  display=table.concat(original," ")}
        elseif text~=chosen.text then
          chosen.alternate=text
        end
      end
      if (chosen and chosen.slot==1) or os.clock()>limit then break end
    end
  end
  return chosen
end

local function aligned(raw,first)
  local all,edges={}, {0}
  for syllable in (first.preedit or ""):gmatch("[a-z]+") do
    all[#all+1]=syllable
    edges[#edges+1]=edges[#edges]+#syllable
  end
  if table.concat(all)~=raw or #all~=utf8.len(first.text) then return end
  return all,edges
end
function M.pair(env,raw,first,prior)
  if not env.offsets or first._end~=#raw or #raw>12 or #first.text~=6 then return end
  local kind=first:get_genuine().type
  if kind~="phrase" and kind~="sentence" then return end
  local syllables=aligned(raw,first)
  if not syllables or #syllables~=2 then return end
  local exact=lookup(env,raw,2)
  if exact[1] and exact[1][2]>=150 then return end
  local word,strong=compose(env,syllables,prior)
  if word and word~=first.text then return {text=word,slot=strong and 1 or 2,lo=0,hi=#raw} end
end
local function span(text,a,b)
  return text:sub(utf8.offset(text,a),utf8.offset(text,b+1)-1)
end
local function replace(text,a,b,value)
  return text:sub(1,utf8.offset(text,a)-1)..value..text:sub(utf8.offset(text,b+1))
end

function M.search(env,raw,first,prior,started)
  if not env.offsets or first.start~=0 or #raw<4 then return end
  local kind=first:get_genuine().type
  if kind=="custom_phrase" or kind=="miro" or kind=="user_phrase" or first.type=="miro_suggestion" then return end
  local full=first._end==#raw
  if full and kind=="phrase" then return end
  if keyStart and started-keyStart>=0.0035 and full and #raw>12 then return end
  if #raw>16 and env.graph and env.graph[#raw] and env.graph[#raw].valid then return end
  if full and kind=="sentence" and #raw>12 and not raw:find("[aeiouvng]$") then return end
  if not full and #raw>24 then return end
  if #raw>18 and not raw:match("(.)%1") and not (first.preedit or ""):find(" [a-z] ") then return end
  local syllables,edges=aligned(raw,first)
  local deadline=started+0.0015
  local exact=full and #raw<=16 and lookup(env,raw,2) or {}
  local weight=exact[1] and exact[1][2] or 0
  if (full and weight>=300) or #raw<5 then return end
  local choices,used={},{}
  local function examine(key,a,b,lo,hi)
    if #key<5 or os.clock()>deadline then return end
    local existing=a and span(first.text,a,b) or first.text
    for _,v in ipairs(variants(env,key,deadline)) do
      if v.word~=existing and not used[v.word..":"..lo] then
        used[v.word..":"..lo]=true
        local hits=0
        for _,c in utf8.codes(v.word) do if existing:find(utf8.char(c),1,true) then hits=hits+1 end end
        local size=utf8.len(v.word)
        local same=not a or b-a+1==size
        local certain=hits>=2 and same and v.cost<=1 and #key>=8 and v.weight>=500
        local score=math.log(v.weight+1)*0.56+math.min(4,hits)*1.25+math.min(12,#key)*0.13-v.cost
        if (not a or (hits>=1 and same)) and (v.weight>=180 or hits>=2) then
          choices[#choices+1]={word=v.word,score=score,lo=lo,hi=hi,a=a,b=b,strong=certain,
            text=a and replace(first.text,a,b,v.word) or v.word}
        end
      end
    end
  end
  if #raw<=21 then examine(raw,nil,nil,0,#raw) end
  if #raw<=12 and #choices<3 then
    -- A middle transposition can break both three-letter bucket keys.
    -- Probe exact keys for dropped duplicates and reversed pairs as well.
    for pos=1,#raw-1 do
      if os.clock()>deadline then break end
      local a,b=raw:sub(pos,pos),raw:sub(pos+1,pos+1)
      local key=raw:sub(1,pos-1)..(a==b and a or b..a)..raw:sub(pos+2)
      if a==b or pos~=3 or #raw<=7 then
        local block=bucket(env,key,pos<4)
        local _,last=block:find("\n"..key..":",1,true)
        if last then
          local word,n=block:match("^([^:\n]+):(%d+):",last+1)
          if word and #word>=6 and word~=first.text and not used[word..":0"] and tonumber(n)>120 then
            used[word..":0"]=true
            choices[#choices+1]={text=word,word=word,lo=0,hi=#raw,score=math.log(tonumber(n)+1)*0.56,
              strong=a==b and not full and tonumber(n)>3000}
          end
        end
      end
    end
  end
  if full and syllables and #syllables>=4 then
    local weak={}
    for i=1,#syllables do
      if #syllables[i]==1 or syllables[i]:match("(.)%1") then weak[#weak+1]=i end
    end
    if #weak==0 and #syllables<=5 then weak[1]=#syllables end
    local seen={}
    for index,i in ipairs(weak) do
      if index>2 then break end
      for width=3,2,-1 do
        for a=math.max(1,i-width+1),math.min(i,#syllables-width+1) do
          local b=a+width-1
          if not seen[a*4+width] then
            seen[a*4+width]=true
            examine(raw:sub(edges[a]+1,edges[b+1]),a,b,edges[a],edges[b+1])
          end
        end
      end
      if os.clock()>deadline then break end
    end
  end
  table.sort(choices,function(l,r) return l.score>r.score end)
  local best=choices[1]
  if not best or best.score<3 then return end
  local runner=choices[2]
  best.slot=best.strong and (not runner or best.score-runner.score>=0.7) and 1 or 2
  for i=2,#choices do
    if choices[i].text~=best.text and choices[i].score>=3 then best.alternate=choices[i].text break end
  end
  if best.a and best.strong then
    for i=2,#choices do
      local other=choices[i]
      if other.strong and other.a and (best.b<other.a or other.b<best.a) then
        best.text=replace(best.text,other.a,other.b,other.word)
        best.second=other
        break
      end
    end
  end
  return best
end
return M

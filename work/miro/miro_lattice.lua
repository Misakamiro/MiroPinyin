local M={}
local buckets=26*26*26
local keyStart=nil
local sessions=setmetatable({},{__mode="k"})
local syllables,prefixes,readings={},{},{}
local results="掉完开好走回到过下上出进来去住光错清坏散断满空"
local resultCodes={}
local function loadSyllables()
  if next(syllables) then return end
  local file=io.open(rime_api.get_user_data_dir().."/cn_dicts/8105.dict.yaml","r")
  if not file then return end
  for row in file:lines() do
    local char,code,n=row:match("^([^#\t]+)\t([a-z]+)\t(%d+)")
    if code and #code<=6 and (code:find("[aeiouv]") or code=="er") then
      syllables[code]=math.max(syllables[code] or 0,tonumber(n))
      if results:find(char,1,true) then resultCodes[code]=true end
      local bin=char:sub(1,2)
      readings[bin]=(readings[bin] or "")..char..code.." "
      for i=1,#code-1 do prefixes[code:sub(1,i)]=true end
    end
  end
  file:close()
end
function M.begin() keyStart=os.clock() end
function M.forget()
  keyStart=nil
  for env in pairs(sessions) do
    env.previous,env.exact,env.prefixRaw,env.graph={},{},nil,nil
    env.resolver,env.wordResolver,env.mixedResolver=nil,nil,nil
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

-- SLEX1 follows the original primary and optional RLEX1 sections.
-- Keep it in a packed string; never expand all of the words into Lua tables.
local mask,bitBytes=0x7fffff,1048576
local directory=bitBytes*2+bitBytes//2
local shortStart=directory+4*65537
local function readShort(f,start)
  if f:seek('set',start)~=start or f:read(6)~="SLEX1\n" then return end
  local size=f:read(4)
  if not size or #size~=4 then return end
  local n=string.unpack("<I4",size)
  if n<=shortStart or n>25165824 or f:seek('end')~=start+26+n then return end
  if not f:seek('set',start+10) then return end
  local generation=f:read(16)
  if not generation or #generation~=16 then return end
  for other in pairs(sessions) do
    if other.shortId==generation and #other.short==n then return other.short,generation end
  end
  local body=f:read(n)
  if not body or #body~=n or string.unpack("<I4",body,directory+1)~=shortStart or
     string.unpack("<I4",body,shortStart-3)~=n then return end
  return body,generation
end

local function fingerprint(key)
  local value=0
  for i=1,#key do value=(value*131+key:byte(i))&mask end
  return value
end
local function possible(body,value,offset)
  return body:byte(offset+(value>>3)+1)&(1<<(value&7))~=0
end
local function hasPrefix(env,key)
  return not env.short or #key<4 or possible(env.short,fingerprint(key),0)
end
local function mayContinue(env,key)
  return not env.short or possible(env.short,fingerprint(key)&0x3fffff,bitBytes*2)
end
local function shortBlock(body,value)
  local first,last=string.unpack("<I4I4",body,directory+1+4*(value&65535))
  if first<shortStart or last<first or last>#body then return end
  return "\n"..body:sub(first+1,last)
end

-- Keep a public index block on the active spelling node. Editing that
-- prefix or forgetting the input context discards the node and the block.
local function wordBlock(env,key)
  local state=env.prefixRaw==key and env.graph[#key]
  if state and state.wordBlock then return state.wordBlock end
  local hash=fingerprint(key)
  local block=''
  if possible(env.short,hash,bitBytes) then block=shortBlock(env.short,hash) end
  if state then state.wordBlock=block end
  return block
end

function M.init(env)
  env.lex_path=rime_api.get_user_data_dir().."/miro_lex.idx"
  local f=io.open(env.lex_path,"rb")
  if not f then return end
  if f:read(7)=="MLEX15\n" then
    local offsets=f:read(4*(2*buckets+1))
    if offsets and #offsets==4*(2*buckets+1) then
      env.offsets=offsets
      local start=string.unpack("<I4",offsets,#offsets-3)
      if f:seek('set',start) and f:read(6)=="RLEX1\n" then
        local extra=f:read(4*65537)
        if extra and #extra==4*65537 then
          env.recovery=extra
          start=string.unpack("<I4",extra,#extra-3)
        end
      end
      env.short,env.shortId=readShort(f,start)
    end
  end
  f:close()
  loadSyllables()
  env.cache,env.bytes,env.previous,env.exact={},0,{},{}
  env.recent,env.oldest={},1
  sessions[env]=true
end

local function bucket(env,key,suffix,cap)
  local id=bin(key,suffix)
  local hit=env.cache[id]
  if hit then return cap and hit:sub(1,cap+1) or hit end
  local start,stop=string.unpack("<I4I4",env.offsets,id*4+1)
  if start>=stop or stop-start>4194304 then return "" end
  local size=stop-start
  if cap and size>cap then
    local wider=cap<32768 and env.cache[id+32768*2*buckets]
    if wider then return wider:sub(1,cap+1) end
    id=id+cap*2*buckets
    if env.cache[id] then return env.cache[id] end
  end
  local f=io.open(env.lex_path,"rb")
  if not f then return "" end
  local block=f:seek("set",start) and f:read(cap and math.min(size,cap) or size) or ""
  f:close()
  if #block~=(cap and math.min(size,cap) or size) then return "" end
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
  if hit and hit.limit>=limit then
    if #hit<=limit then return hit end
    return table.move(hit,1,limit,1,{limit=limit})
  end
  if not hasPrefix(env,key) then return {} end
  local data=env.short and #key<=12 and shortBlock(env.short,fingerprint(key)) or bucket(env,key,false)
  local res,seen={limit=limit},{}
  local pos=1
  while #res<limit do
    local _,last=data:find("\n"..key..":",pos,true)
    if not last then break end
    local word,weight=data:match("^([^:\n]+):(%d+)[:\n]",last+1)
    if word and not seen[word] then
      seen[word]=true
      res[#res+1]={word,tonumber(weight)}
    end
    pos=last+1
  end
  if not env.count or env.count>=384 then env.exact={} env.count=0 end
  env.count=env.count+1
  env.exact[key]=res
  return res
end

-- Exact readings cannot match an incomplete pinyin syllable. Keep the
-- prefix, abbreviation and correction searches independent of this check.
local function complete(env,raw)
  local state=env.graph and env.graph[#raw]
  return not state or state.valid
end

function M.contains(env,key,word)
  if not env.offsets or (env.prefixRaw==key and not complete(env,key)) then return false end
  local needle="\n"..key..":"..word..":"
  if env.short and #key<=12 then
    local block=wordBlock(env,key)
    if block then return block:find(needle,1,true)~=nil end
  end
  return bucket(env,key,false):find(needle,1,true)~=nil
end

-- The next character can start a longer word. Check a bounded number
-- of rows and require exact syllable boundaries on both sides.
local function continuationHead(block,code,left,raw,width,limit)
  local needle="\n"..code..raw
  local start=#code+#left//3+1
  local stop=start+#raw+width-2
  local pos,weights=1,nil
  for i=1,limit or 20 do
    local _,at=block:find(needle,pos,true)
    if not at then break end
    pos=at+1
    local word,n,reading=block:match("^[a-z]*:([^:\n]+):(%d+):([a-z ]+)\n",pos)
    if word and word:sub(1,#left)==left and #word>=#left+3*width and
       reading:sub(start-1,start-1)==" " and (#reading==stop or reading:sub(stop+1,stop+1)==" ") and
       reading:sub(start,stop):gsub(" ","")==raw and reading:sub(1,start-2):gsub(" ","")==code then
      local char=word:sub(#left+1,#left+3*width)
      weights=weights or {}
      weights[char]=math.max(weights[char] or 0,tonumber(n))
    end
  end
  if not weights then return end
  local best,score,runner=nil,0,0
  for char,n in pairs(weights) do
    if n>score then best,score,runner=char,n,score
    elseif n>runner then runner=n end
  end
  if not best or score==runner or score<(#left==3 and 3000 or 100) then return end
  if score<2*runner and score<120000 then return end
  return best,weights
end

function M.recall(env,raw,prior,confirmed,width)
  width=width or 1
  if not env.offsets or (width==1 and not syllables[raw]) then return end
  for code,left in confirmed:gmatch("([a-z]+):([^|]+)|") do
    if prior:sub(-#left)==left and (width==1 and mayContinue(env,left..raw) or
       width>1 and #left>=6 and hasPrefix(env,code..raw)) then
      local key=code..raw
      local block=env.cache[bin(key,false)]
      if not block and env.short and hasPrefix(env,key) then
        if env.exact[key] then block=bucket(env,key,false)
        elseif width==1 and #left>=6 then
          -- A connector can skip follow(). Check the confirmed prefix
          -- even if no earlier input has warmed this bucket.
          block=bucket(env,key,false,65536)
        end
      end
      if block then
        local char,weights=continuationHead(block,code,left,raw,width)
        if char and width>1 then return char,weights,left end
        if char then
          local sounds=readings[char:sub(1,2)]
          if sounds and sounds:find(char..raw.." ",1,true) then return char,weights,left end
          return
        end
      end
    end
  end
end

local function recoveryRange(env,raw,size,side)
  local id=size*2+side
  for j=1,math.min(6,math.floor((size-1)/2)) do
    id=(id*31+raw:byte(side==0 and j or #raw-j+1)-97)%65536
  end
  return string.unpack("<I4I4",env.recovery,id*4+1)
end

-- A matching bucket alone says nothing about the reading or the context.
-- Only a unique one-character extension of the exact committed text qualifies.
local function extension(env,key,left)
  if not env.recovery or #key<5 or #key>36 or not mayContinue(env,key) then return end
  local start,stop=recoveryRange(env,key,#key,0)
  if stop<=start or stop-start>16384 then return end
  local file=io.open(env.lex_path,'rb')
  if not file then return end
  local block=file:seek('set',start) and file:read(stop-start)
  file:close()
  if not block or #block~=stop-start then return end
  local best
  for spelling,word in block:gmatch('([a-z]+):([^\n]+)\n') do
    if spelling==key and #word==#left+3 and word:sub(1,#left)==left then
      if best and best~=word:sub(-3) then return end
      best=word:sub(-3)
    end
  end
  return best
end

-- A word may straddle several space presses. Query only the prefix buckets
-- for the exact readings already committed, longest suffix first.
local connectors="和与或而但也就都又及"
function M.follow(env,raw,prior,confirmed,seen,first)
  if not env.offsets or confirmed=='' or #raw>12 or not complete(env,raw) then return end
  if #first.text==3 and first._end==#raw and connectors:find(first.text,1,true) then return end
  local alternative
  for code,left in confirmed:gmatch('([a-z]+):([^|]+)|') do
    if prior:sub(-#left)==left then
      local best,score,runner,current=nil,0,0,false
      for _,hit in ipairs(lookup(env,code..raw,8)) do
        local word,weight=hit[1],hit[2]
        if word:sub(1,#left)==left and #word>#left and #word<=#left+9 then
          local right=word:sub(#left+1)
          if right==first.text then current=true end
          if weight>score then
            if right~=best then runner=score end
            best,score=right,weight
          elseif right~=best then runner=math.max(runner,weight) end
        end
      end
      if score==0 and #left==12 and syllables[raw] and #first.text==3 and first._end==#raw then
        local extra=extension(env,code..raw,left)
        if extra and M.contains(env,raw,extra) then return extra end
      end
      if best and score>=3*runner then
        local minimum=#left==3 and (#best==3 and 120000 or 1000) or 100
        if #best==3 and #left>3 then minimum=3000 end
        -- With a single confirmed character, a frequent pair can fall
        -- beyond the page. Do not displace a competing dictionary pair.
        local restore=#left==3 and #best==3 and not seen[best] and not current and
            score>=minimum and #first.text==3 and first._end==#raw and
            syllables[raw] and M.contains(env,raw,best)
        if score>=minimum and (seen[best] or restore or (#left>=6 and score>=30000)) then
          -- A short suffix such as 地址 can favour 码 while the full
          -- question calls for 吗. Retain the dictionary order on timeout.
          local review=false
          if #best==3 and #left==6 and score<30000 then
            local previous=prior:sub(-9,-7)
            local cp=utf8.len(previous)==1 and utf8.codepoint(previous)
            review=cp and cp>=0x3400 and cp<=0x9fff
          end
          return best,review,nil,score
        end
        if not alternative and #left>=6 and #best==3 and score>=100 and syllables[raw] then
          alternative=best
        end
      end
    end
  end
  return nil,false,alternative
end

-- A confirmed compound can justify a missing ending even when the typed
-- prefix is itself a word. Only consult the same bucket used by follow().
function M.finish(env,raw,prior,confirmed,first)
  if not env.offsets or #raw<4 or #raw>14 or first._end~=#raw then return end
  for code,left in confirmed:gmatch('([a-z]+):([^|]+)|') do
    if #left>=6 and prior:sub(-#left)==left and #code+#raw<=28 and hasPrefix(env,code..raw) then
      local block=bucket(env,code..raw,false)
      local prefix="\n"..code..raw
      local pos,best,score,runner,literal=1,nil,0,0,0
      for i=1,10 do
        local _,last=block:find(prefix,pos,true)
        if not last then break end
        pos=last+1
        local extra,word,n,reading=block:match("^([a-z]*):([^:\n]+):(%d+):([a-z ]+)",pos)
        if word and word:sub(1,#left)==left then
          local right=word:sub(#left+1)
          local weight=tonumber(n)
          if extra=='' then
            literal=math.max(literal,weight)
          elseif weight>=1000 and #right>=6 and #right<=12 then
            local ending=reading:match('[a-z]+$')
            local partial=#extra<=2 and #extra<#ending
            local extension=extra==ending and env.terms[right]==raw..extra and #first.text>=6 and #right==#first.text+3
                and right:sub(1,#first.text)==first.text
            if (partial or extension) and M.contains(env,raw..extra,right) and best~=right then
              if weight>score then best,runner,score=right,score,weight
              else runner=math.max(runner,weight) end
            end
          end
        end
      end
      if literal>0 or best then
        if best and score>literal*1.25 and score>=runner*3 then return best end
        return
      end
    end
  end
end

local function competes(seen,first,bridge)
  for word,candidate in pairs(seen) do
    if #word==6 and word~=first.text and (not bridge or
        candidate.type~='completion' and word:sub(1,3)~=first.text:sub(1,3)) then return true end
  end
  return false
end

-- Use the existing exact-reading index, not a second in-memory dictionary.
function M.dominant(env,raw,first,seen)
  if not env.offsets or #raw<4 or #raw>12 or #first.text~=6 or first._end~=#raw or not complete(env,raw) then return end
  if not competes(seen,first) then return end
  local exact=lookup(env,raw,6)
  local lead=exact[1]
  if not lead or lead[1]==first.text or #lead[1]~=6 or not seen[lead[1]] then return end
  if lead[2]<(env.special[lead[1]] and 20000 or 100000) then return end
  if lead[2]<400000 and not env.special[lead[1]] then
    -- A shared ending often marks two valid verb compounds. Frequency
    -- of the leading verb alone is weak evidence without a topical cue.
    if lead[1]:sub(-3)==first.text:sub(-3) then return end
    local continuations=env.links[lead[1]:sub(-3)]
    if not continuations or not continuations:find('|'..lead[1]..'=',1,true) then return end
  end
  local matched=false
  for i=2,#exact do
    local other=exact[i]
    if other[1]~=lead[1] and other[2]*4>lead[2] then return end
    if other[1]==first.text then matched=true end
  end
  if matched then return lead[1] end
end
local actions="插拔切关开拆删扔拿去取挪压放洗擦扯撕改抹吃打换砍划抛卖倒拉推移收清剪剥吹刷抓烧丢卸拧拷砸碰带弄写读拼修装补画拍贴穿脱锁盖封刮搬退冲捡挂扣转揪按充戳夹折点拖扫"
local function compose(env,syllables,prior)
  if #syllables~=2 then return end
  local left
  local right=lookup(env,syllables[2],6)
  local best,score=nil,0
  for _,b in ipairs(right) do
    if b[2]>2000 and #b[1]==3 and results:find(b[1],1,true) then
      left=left or lookup(env,syllables[1],12)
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
local function distance(a,b,lo,hi)
  if math.abs(#a-#b)>1 or a==b then return end
  local p=1
  while a:byte(p)==b:byte(p) do p=p+1 end
  if lo and (p>hi or p+1<lo) then return end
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

-- Evaluate a single edit using rolling hashes. Only build a spelling
-- when its bit is set, then verify the exact dictionary row and edit.
local powers={[0]=1}
for i=1,12 do powers[i]=(powers[i-1]*131)&mask end
function M.corrections(env,raw)
  local body=env.short
  local n=#raw
  if not body or n<4 or n>13 or syllables[raw] then return end
  local state=env.graph and env.graph[n]
  if not state then return end
  if state.edits then return state.edits end
  local out,seen={},{}
  local function probe(hash,i,change,j)
    hash=hash&mask
    if not possible(body,hash,bitBytes) then return end
    local key=raw:sub(1,i-1)..change..raw:sub(j)
    if seen[key] then return end
    seen[key]=true
    local cost=distance(raw,key)
    local block=cost and shortBlock(body,hash)
    if not block then return end
    local words={}
    for word,weight in block:gmatch("\n"..key..":([^:\n]+):(%d+)") do
      if #word>=6 and not words[word] then
        words[word]=true
        out[#out+1]={word=word,weight=tonumber(weight),cost=cost,key=key}
      end
    end
  end
  local whole,head=fingerprint(raw),0
  for i=1,n+1 do
    local a,b=raw:byte(i,i+1)
    if n<12 then
      local power=powers[n-i+1]
      local base=whole+((head*130)&mask)*power
      for c=97,122 do
        local hash=(base+c*power)&mask
        if possible(body,hash,bitBytes) then probe(hash,i,string.char(c),i) end
      end
    end
    if not a then break end
    local power=powers[n-i]
    probe(whole-((head*130+a)&mask)*power,i,"",i+1)
    if n<=12 then
      if b and a~=b then probe(whole+(b-a)*130*powers[n-i-1],i,string.char(b,a),i+2) end
      for c in near[raw:sub(i,i)]:gmatch('.') do
        if c:byte()~=a then probe(whole+(c:byte()-a)*power,i,c,i+1) end
      end
    end
    head=(head*131+a)&mask
  end
  state.edits=out
  return out
end

-- Rime can commit a complete abbreviation. Only learn a spelling edit
-- when every syllable of the replacement is a full reading of its Han.
function M.retyped(bad,raw,cand)
  if not cand or cand.start~=0 or cand._end~=#raw or #raw>16 or
     not raw:match('^[a-z]+$') or not distance(bad,raw) then return false end
  -- Extending a word or trimming its last letter is normal editing. Accept
  -- a pure deletion only for an accidental repeated key at the end.
  if raw:sub(1,#bad)==bad or bad:sub(1,#raw)==raw and bad:sub(-2,-2)~=bad:sub(-1) then return false end
  local kind=cand:get_genuine().type
  if kind~='phrase' and kind~='user_phrase' and kind~='sentence' then return false end
  local text,pre=cand.text,cand.preedit or ''
  if #text>12 or pre:gsub(' ','')~=raw then return false end
  local at=1
  for syl in pre:gmatch('[a-z]+') do
    local char=text:sub(at,at+2)
    local block=readings[char:sub(1,2)]
    if not block or not block:find(char..syl..' ',1,true) then return false end
    at=at+3
  end
  return at==#text+1
end

-- The persisted record has only the typed code and the chosen word.
-- Check a bounded number of dictionary readings before restoring a word
-- that is no longer on the page. Never invent a reading for a name.
function M.learnedReading(raw,word,exactOnly)
  if #raw>(exactOnly and 24 or 16) or #word>12 or #word%3~=0 or word:find('[%z\1-\127]') then return end
  local remaining,found,ambiguous=32
  local function match(at,key)
    if at>#word then
      remaining=remaining-1
      if key==raw then return key end
      if not exactOnly and distance(raw,key) then
        if found and key~=found then ambiguous=true end
        found=key
      end
      return
    end
    local char=word:sub(at,at+2)
    local block=readings[char:sub(1,2)]
    if not block then return end
    for syl in block:gmatch(char..'([a-z]+) ') do
      if remaining<=0 then break end
      local value,tail=match(at+3,key..syl)
      if value then return value,tail and syl..'.'..tail or syl end
    end
  end
  -- Only an exact match supplies syllable boundaries for prediction.
  local exact,parts=match(1,'')
  if exact then return exact,parts end
  if not ambiguous and remaining>0 then return found end
end

-- A confirmed correction is the next segment's left context. Reconstruct
-- only an unambiguous reading, never the text of an unconfirmed candidate.
function M.confirmed(code,text)
  local spelling,last='',nil
  for _,cp in utf8.codes(text) do
    local char=utf8.char(cp)
    local block=readings[char:sub(1,2)]
    if not block then return code end
    local _,stop,sound=block:find(char..'([a-z]+) ')
    if not sound or block:find(char,stop+1,true) then return code end
    spelling,last=spelling..sound,sound
  end
  if spelling~=code and (distance(code,spelling) or
      spelling:sub(1,#code)==code and #spelling-#code<=#last) then return spelling end
  return code
end

-- Reuse the evidence for unchanged spans; never cache a context-dependent winner.
local function variants(env,raw,limit,lo,hi)
  -- A page fallback inspects only the highest-weight rows from each end.
  -- Its fixed work cap must not depend on the OS timer or warm bucket cache.
  if env.short and raw==env.prefixRaw and #raw<=11 then
    local indexed=M.corrections(env,raw)
    if indexed and #indexed==0 then return indexed end
    local state=env.graph[#raw]
    if limit and indexed and state[1] and state[1].changes==1 and not raw:find("(.)%1") then
      local usable={}
      for _,v in ipairs(indexed) do
        if (#v.key>=#raw or v.cost==0.8) and distance(raw,v.key,lo,hi) then
          usable[#usable+1]=v
        end
      end
      if #usable>0 then return usable end
    end
  end
  local quick=not limit
  local cached=env.previous[raw]
  if not quick and cached and cached.lo==lo and cached.hi==hi then return cached end
  local seen,out={},{lo=lo,hi=hi}
  local scanned=0
  -- For one insertion, deletion, substitution or adjacent swap at least one
  -- outer half survives. Exclude the middle boundary so a swap cannot hit both.
  local half=math.floor((#raw-1)/2)
  local state=quick and env.graph and env.graph[#raw]
  local boundary=hi or state and state.broken
  local leading=boundary and boundary<=4 and #raw>=7 and #raw<=12
  for _,reverse in ipairs({false,true}) do
    -- Without a longer anchor we visit at most 256 rows. Even the
    -- largest MLEX15 row fits in 128 bytes (8 Han and 48 code bytes).
    local cap=quick and (reverse and leading and 16384 or 8192) or half<4 and 32768
    local block=bucket(env,raw,reverse,cap)
    -- A transposition near the start destroys the forward bucket key.
    -- Probe at most three exact keys in the common part of the intact suffix.
    if reverse and leading then
      local window=block:sub(1,16384)
      for pos=math.max(1,(lo or 1)-1),math.min(boundary,3) do
        local pair=raw:sub(pos,pos+1)
        if pair:reverse()~=pair then
          local key=raw:sub(1,pos-1)..pair:reverse()..raw:sub(pos+2)
          local word,n=window:match("\n"..key..":([^:\n]+):(%d+):")
          if word and #word>=6 and tonumber(n)>=50000 and not seen[word] then
            seen[word]=true
            out[#out+1]={word=word,cost=1,weight=tonumber(n)}
          end
        end
      end
    end
    local stop=0
    local cursor,anchor=1,nil
    if half>=4 and not quick then anchor=reverse and raw:sub(-half)..":" or "\n"..raw:sub(1,half) end
    local function nextKey()
      if not anchor then return block:gmatch("\n([a-z]+):()") end
      return function()
        while true do
          local at,last=block:find(anchor,cursor,true)
          if not at then return end
          cursor=last+1
          if not reverse then
            local key,pos=block:match("^([a-z]+):()",at+1)
            if key then return key,pos end
          else
            -- The complete key has n-1, n or n+1 letters. Only accept a row
            -- boundary, never a suffix of some longer spelling.
            for first=last-#raw-2,last-#raw do
              if first>=1 and block:byte(first)==10 then
                local key=block:sub(first+1,last-1)
                if key:match("^[a-z]+$") then return key,last+1 end
              end
            end
          end
          if os.clock()>limit then return end
        end
      end
    end
    for key,pos in nextKey() do
      if math.abs(#key-#raw)<=1 then
        local cost=distance(raw,key,lo,hi)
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
      if stop>=(quick and 128 or 256) or (#out>=12) or (limit and scanned%16==0 and os.clock()>limit) then break end
    end
    if limit and os.clock()>limit then break end
  end
  if limit and os.clock()<=limit then
    if env.cache_count==nil or env.cache_count>=72 then env.previous={} env.cache_count=0 end
    env.previous[raw]=out
    env.cache_count=env.cache_count+1
  end
  return out
end

-- Probe just the left and right index for each of the three possible
-- corrected lengths. A hash collision never bypasses the edit check.
local function unmarked(env,raw)
  if not env.recovery or #raw<5 then return end
  local file=io.open(env.lex_path,'rb')
  if not file then return end
  local best,alternate,spelling,score,tied=nil,nil,nil,math.huge,false
  for size=math.max(5,#raw-1),math.min(36,#raw+1) do
    -- One edit (even a swap) leaves at least one of the indexed ends
    -- intact. Skip collisions before decoding any rows or allocating words.
    local half=math.min(6,(size-1)//2)
    for side=0,1 do
      local start,stop=recoveryRange(env,raw,size,side)
      if stop>start and stop-start<=65536 and file:seek('set',start) then
        local block=file:read(stop-start) or ''
        local anchor=side==0 and raw:sub(1,half) or raw:sub(-half)..':'
        local pos=1
        while true do
          local at=block:find(anchor,pos,true)
          if not at then break end
          pos=at+1
          local first=side==0 and at or at+half-size
          local last=first+size
          if (first==1 or first>1 and block:byte(first-1)==10) and block:byte(last)==58 then
            local key=block:sub(first,last-1)
            local cost=distance(raw,key)
            if cost and cost<=score then
              local word=block:match('^([^\n]+)\n',last+1)
              if word then
                if cost<score then
                  best,alternate,spelling,score,tied=word,nil,key,cost,false
                elseif spelling~=key then tied=true
                elseif word~=best and not alternate then alternate=word end
              end
            end
          end
        end
      end
    end
  end
  file:close()
  if not tied then return best,alternate end
end

-- The rows in each bucket are ordered by frequency. A spare page slot
-- can complete the last syllable without guessing an entire next word.
local function finishSyllable(env,raw,seen)
  if not hasPrefix(env,raw) then return end
  local cap=not seen and (#raw>=9 and 65536 or 8192)
  local block=bucket(env,raw,false,cap)
  local pos=1
  for i=1,10 do
    local _,last=block:find("\n"..raw,pos,true)
    if not last then return end
    pos=last+1
    local suffix,word,n,code=block:match("^([a-z]+):([^:\n]+):(%d+):([a-z ]+)\n",pos)
    if word and #word>=6 then
      if seen then
        if #suffix==1 and not seen[word] and tonumber(n)>=350 then return word end
      elseif #word<=12 and #suffix<=2 and tonumber(n)>=500 and #suffix<#(code:match('[a-z]+$') or '') then
        return word,suffix
      end
    end
  end
end

-- On legal readings a rare spelling fix needs two matching characters.
-- Only a dictionary compound with an intact prefix can outrank a sentence.
function M.rescue(env,raw,top)
  local state=env.graph and env.graph[#raw]
  if not env.offsets or #raw<4 or #raw>36 or not state then return end
  local first=top[1]
  if state.valid or state.open then
    if not first or first.start~=0 or first._end~=#raw then return end
    local kind=first:get_genuine().type
    if kind~='sentence' and kind~='phrase' then return end
    local word,strong
    if state.valid and #raw>=9 and kind=='sentence' then
      local hit,other=unmarked(env,raw)
      if hit and not other and (hit:sub(1,6)==first.text:sub(1,6) or hit:sub(-6)==first.text:sub(-6)) then
        word=hit
      end
    end
    -- A repeated key can itself form a valid syllable. Keep the literal
    -- sentence first and use only a spare slot for a common short reading.
    if not word and state.valid and kind=='sentence' and #first.text>=12 and #raw>=7 and #raw<=12 then
      local pos=raw:find('([a-z])%1')
      if pos and pos<=4 then
        local key=raw:sub(1,pos)..raw:sub(pos+2)
        local hit,n=bucket(env,key,false,8192):match("\n"..key..":([^:\n]+):(%d+):")
        if hit and #hit==6 and tonumber(n)>=50000 then word=hit end
      end
    end
    if not word and state.open and #raw<=18 and raw:match('[aeiouvng]$') then
      local suffix
      word,suffix=finishSyllable(env,raw)
      strong=word and kind=='sentence' and #word>=9 and #word==#first.text and
        suffix=='g' and raw:sub(-1)=='n' and word:sub(1,-4)==first.text:sub(1,-4)
    end
    if not word or word==first.text then return end
    for _,cand in ipairs(top) do
      if cand.text==word and (not strong or cand._end<#raw) then return end
    end
    return word,nil,strong
  end
  if not state.broken then return end
  if first and (first.type=='miro' or first.type=='miro_favorite' or first.type=='custom_phrase' or
      first:get_genuine().type=='user_phrase' or first.text:find('[a-zA-Z]')) then return end
  local full=first and first._end-first.start==#raw
  if full and first:get_genuine().type=='phrase' and
      (first.preedit or ''):match(' [a-z] [a-z]$') then return end
  -- When a bad key fragments a word, give the intact final syllable the
  -- same weight as one matching character in the longer search below.
  local sentence=full and first:get_genuine().type=='sentence'
  local ending=sentence and (first.preedit or ''):match(' ([a-z][a-z]+)$')
  local best,value,runner,frequency,second
  local function consider(word,weight,cost)
    if #word<6 or #word>12 or weight<500 then return end
    local score=math.log(1+weight)*0.56-cost
    if ending and #first.text>#word and word:sub(-3)==first.text:sub(-3) then
      local char=word:sub(-3)
      local sounds=readings[char:sub(1,2)]
      if sounds and sounds:find(char..ending..' ',1,true) then score=score+1.25 end
    end
    if not value or score>value then
      if best~=word then runner,second=value,best end
      best,value,frequency=word,score,weight
    elseif word~=best and (not runner or score>runner) then runner,second=score,word end
  end
  if #raw<=12 then
    local options=not first and M.corrections(env,raw) or variants(env,raw)
    for _,v in ipairs(options) do
      consider(v.word,v.weight,v.cost)
    end
  end
  -- In a short spelling one swap can damage both three-letter keys.
  if #raw<=6 then
    for i=math.max(1,#raw-3),3 do
      local a,b=raw:sub(i,i),raw:sub(i+1,i+1)
      if a~=b then
        local key=raw:sub(1,i-1)..b..a..raw:sub(i+2)
        local text,n=bucket(env,key,false,8192):match("\n"..key..":([^:\n]+):(%d+):")
        if text then consider(text,tonumber(n),1) end
      end
    end
  end
  -- A doubled key has one direct lookup even when a low-frequency term
  -- did not fit in the capped scan (e.g. a three-character place name).
  if not best and #raw<=16 then
    local pos=raw:find('([a-z])%1')
    if pos then
      local key=raw:sub(1,pos)..raw:sub(pos+2)
      for _,v in ipairs(lookup(env,key,3)) do consider(v[1],v[2],0.8) end
    end
  end
  local alternate
  if not best then best,alternate=unmarked(env,raw)
  elseif sentence and #raw>=5 and runner and value-runner<0.7 then alternate=second end
  if not best then return end
  -- Only displace a partial translation or a sentence inflated by a bad
  -- key. A complete Rime phrase can be an intentional abbreviation.
  local weak=first and (not full or
    first:get_genuine().type=='sentence' and #first.text>#best)
  local strong=frequency and #raw>=5 and frequency>=50000 and (not runner or value-runner>=0.7)
    or not frequency and #raw>=9 and not alternate
  return best,alternate,weak and strong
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
  -- Small packed buckets keep the collector from walking every spelling.
  corrections={}
  for typed,rows in pairs(grouped) do
    local keys={}
    for code in pairs(rows) do keys[#keys+1]=code end
    table.sort(keys)
    for i,code in ipairs(keys) do keys[i]=code..rows[code] end
    local bin=typed:sub(1,2)
    corrections[bin]=(corrections[bin] or "").."|"..typed..":"..table.concat(keys)..";"
  end
end

local function extend(graph,raw,last)
  local paths={broken=graph[last-1].broken}
  graph[last]=paths
  for start=math.max(0,last-6),last-1 do
    local code=raw:sub(start+1,last)
    if graph[start].valid and prefixes[code] then paths.open=true end
    -- Prefer fewer initials, then fewer syllables. Keep initials separate
    -- from spelling edits and share the incremental graph across keys.
    if last<=48 and graph[start].mix then
      local cost=syllables[code] and 1 or
                 ((#code==1 and prefixes[code] or code:match("^[zcs]h$")) and 49)
      if cost and (not paths.mix or graph[start].mix+cost<paths.mix) then
        paths.mix,paths.part=graph[start].mix+cost,code
      end
    end
    if syllables[code] then
      if graph[start].valid then paths.valid=true end
      for _,prev in ipairs(graph[start]) do insertPath(paths,prev,code,start,last,0) end
    end
  end
  if paths.valid then return end
  if not paths.open and not paths.broken then paths.broken=last end
  for start=math.max(0,last-7),last-2 do
    if graph[start][1] then
      local block=corrections[raw:sub(start+1,start+2)]
      local pos=block and block:find("|"..raw:sub(start+1,last)..":",1,true)
      if pos then
        local options=block:match("^[^;]+",pos+last-start+2)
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
  local graph=env.graph or {[0]={{score=0,changes=0},valid=true,mix=0}}
  local common=math.min(#raw,#last)
  while common>0 and raw:sub(1,common)~=last:sub(1,common) do common=common-1 end
  for i=common+1,#last do graph[i]=nil end
  for i=common+1,#raw do extend(graph,raw,i) end
  env.prefixRaw,env.graph=raw,graph
end

-- A single edit must touch both the first unparseable prefix and the last
-- unparseable suffix. Use raw byte positions so a swap can cross a syllable.
local function bounds(env,raw)
  local graph=env.graph
  local state=graph and graph[#raw]
  if env.prefixRaw~=raw or not state or not state.broken then return end
  if state.left then return state.left,state.broken end
  local suffix={[#raw+1]=true}
  local left=#raw+1
  for i=#raw,math.max(1,state.broken-7),-1 do
    for j=i,math.min(i+5,#raw) do
      if suffix[j+1] and syllables[raw:sub(i,j)] then
        suffix[i]=true
        left=i
        break
      end
    end
    if left-i>=6 then break end
  end
  if left>state.broken+7 then return end
  state.left=math.max(1,left-6)
  return state.left,state.broken
end

-- Only consider a promotion when the original cannot be a regular full or
-- abbreviated reading. A missing reading means we have insufficient evidence.
local function protected(first,raw)
  if first._end<#raw then return false end
  local pre=first.preedit or ""
  if pre:gsub(" ","")~=raw then return true end
  local i,plain=1,""
  for s in pre:gmatch("[a-z]+") do
    local j=utf8.offset(first.text,2,i) or #first.text+1
    local char=first.text:sub(i,j-1)
    local block=readings[char:sub(1,2)]
    if not block or char=="" then return true end
    if block:find(char..s.." ",1,true) then
      plain=plain..s
    else
      local form=block:match(char.."([a-z]+) ")
      if not form then return true end
      if (#s==1 or j>#first.text or s:match("^[zcs]h$")) and block:find(char..s,1,true) then return true end
      plain=plain..form
    end
    i=j
  end
  return i~=#first.text+1 or raw==plain or distance(raw,plain)~=nil
end

-- Search one sorted prefix bucket, including rare words below the fuzzy scan
-- limit. Only the added letter may be missing, never the following syllable.
function M.tail(env,raw,first,seen,started)
  if not env.offsets or #raw<4 or #raw>20 or os.clock()-started>0.0012 then return end
  local state=env.graph and env.graph[#raw]
  if not state or state.broken or not state.open or first:get_genuine().type=="phrase" then return end
  return finishSyllable(env,raw,seen)
end

local function translations(env,code,resolver,homophones)
  if not env[resolver] then
    -- Schema(id) shares its config with the active session. Keep the
    -- helper's lookup options out of the main translator and its siblings.
    local cfg=env.engine.schema.config
    local source,options=cfg:get_map("translator"),ConfigMap()
    for _,key in ipairs(source:keys()) do options:set(key,source:get(key)) end
    options:set("enable_user_dict",ConfigValue(false).element)
    options:set("enable_completion",ConfigValue(false).element)
    if resolver=="wordResolver" then options:set("enable_sentence",ConfigValue(false).element) end
    if resolver=="mixedResolver" then
      -- Keep the alternative independent of the last accepted sentence.
      -- The main translator still scores the current context.
      options:set("contextual_suggestions",ConfigValue(false).element)
      options:set("max_sentences",ConfigValue(8).element)
      options:set("sentence_cutoff_threshold",ConfigValue(0.5).element)
    end
    local name="miro/"..resolver
    cfg:set_map(name,options)
    env[resolver]=Component.Translator(env.engine,name,"script_translator")
  end
  if homophones then env[resolver].max_homophones=homophones end
  local segment=Segment(0,#code)
  segment.tags=Set{"abc"}
  return env[resolver]:query(code,segment)
end
local function translate(env,code,wordOnly,preferred)
  local query=translations(env,code,wordOnly and "wordResolver" or "resolver")
  if not query then return end
  local first,seen=nil,0
  for cand in query:iter() do
    if cand.start~=0 or cand._end~=#code or cand.type=="completion" then break end
    if not preferred or cand.type~="phrase" or cand.text==preferred then return cand.text,cand.type end
    first=first or cand.text
    seen=seen+1
    if seen==6 then break end
  end
  if first then return first,"phrase" end
end
-- A partial candidate may leave the vowel of an unfinished syllable
-- behind. Require a change from the dictionary leader or an attested
-- compound across the commit boundary. Keep the original menu position.
function M.contextTail(env,raw,prior,confirmed,top)
  if env.unsupported or #raw<4 or #raw>16 or not raw:match('[aeiouvng]$') then return end
  local code,left=confirmed:match('^([a-z]+):([^|]+)|')
  if not left or #left<6 or prior:sub(-#left)~=left or #code+#raw>26 then return end
  local key,word
  for i,cand in ipairs(top) do
    local pre=cand.preedit or ''
    if cand.start==0 and cand._end<#raw and #cand.text>=6 and pre:match(' [a-z]h?$') and
       pre:gsub(' ','')==raw:sub(1,cand._end) then
      if not key then
        -- The translator sees commit history even for an isolated word.
        -- Use the frequency-ordered dictionary as the neutral comparison.
        local plain,suffix=finishSyllable(env,raw)
        if not suffix then return end
        key=raw..suffix
        local ok,full=pcall(translate,env,code..key)
        if not ok then env.unsupported=true return end
        if not full or full:sub(1,#left)~=left then return end
        word=full:sub(#left+1)
        if #plain~=#word then return end
        if plain==word then
          local joined=false
          for spelling,prefix in confirmed:gmatch('([a-z]+):([^|]+)|') do
            if #prefix>=6 and prior:sub(-#prefix)==prefix and
               M.contains(env,spelling..key,prefix..word) then joined=true break end
          end
          if not joined then return end
        end
      end
      if cand.text==word and M.contains(env,key,word) then
        local complete=Candidate('miro_suggestion',0,#raw,word,cand.comment)
        complete.preedit=pre..raw:sub(cand._end+1)
        top[i]=complete
        return
      end
    end
  end
end

-- Ask the existing Rime translator about one ambiguous two-character word.
-- The preceding text must survive the joint reading exactly. Only reorder
-- complete alternatives already on the page, never rewrite committed text.
function M.bridge(env,raw,prior,confirmed,seen,first)
  if env.unsupported or not env.offsets or #raw<4 or #raw>12 or first._end~=#raw or #first.text~=6 or confirmed=='' then return end
  if not complete(env,raw) then return end
  local spelling,left=confirmed:match('^([a-z]+):([^|]+)|')
  if not left or #left<6 or prior:sub(-#left)~=left or #spelling+#raw>28 then return end
  if not competes(seen,first,true) then return end
  local exact=lookup(env,raw,6)
  local current,other=nil,0
  for _,hit in ipairs(exact) do
    local word,weight=hit[1],hit[2]
    if word==first.text then current=current or weight
    elseif #word==6 and seen[word] and seen[word].type~='completion' and word:sub(1,3)~=first.text:sub(1,3) then
      other=math.max(other,weight)
    end
  end
  if not current or other*4<current or (keyStart and os.clock()-keyStart>0.002) then return end
  local ok,full=pcall(translate,env,spelling..raw)
  if not ok then env.unsupported=true return end
  if not full or full:sub(1,#left)~=left then return end
  local word=full:sub(#left+1)
  if not seen[word] or seen[word].type=='completion' or #word~=6 or word:sub(1,3)==first.text:sub(1,3) then return end
  for _,hit in ipairs(exact) do
    if hit[1]==word and hit[2]*4>=current then return word end
  end
end
local function mixedParts(graph,pos)
  local parts,short,consecutive={},0,false
  while pos>0 do
    local code=graph[pos].part
    if not code then return end
    if not syllables[code] then
      short=short+1
      if parts[1] and not syllables[parts[1]] then consecutive=true end
    end
    table.insert(parts,1,code)
    pos=pos-#code
  end
  if #parts>=short+2 then return parts,short,consecutive end
end

local function soundOf(char,part)
  local bin=readings[char:sub(1,2)]
  if not bin then return end
  if syllables[part] then return bin:find(char..part.." ",1,true) and part end
  return bin:match(char.."("..part.."[a-z]*) ")
end

-- A fragment can have two common readings of the same intact pair,
-- e.g. 参观的 and 餐馆的. Check the syllable boundaries for both.
local function publicWord(env,key,word)
  if #key>24 then return end
  local block=wordBlock(env,key)
  if not block then return end
  local needle="\n"..key..":"..word..":"
  local weight=block:match(needle.."(%d+)\n")
  -- Mixed entries carry overall and public weight independently. Never
  -- use the private frequency as evidence for an invented compound.
  weight=weight or block:match(needle.."%d+:(%d+)\n")
  return weight and tonumber(weight)
end

-- Ambiguous readings still need the full contextual checks on refresh.
function M.onlyReading(raw,word)
  local bin=readings[word:sub(1,2)]
  if not bin then return end
  local pos,last=bin:find(word,1,true)
  return pos and bin:find(word..raw..' ',1,true)==pos and not bin:find(word,last+1,true)
end

-- The text model cannot tell which pronunciation gave a character its
-- frequency. Only check polyphones when a model win would move one.
function M.rareReading(env,raw,char)
  local sounds=env.short and readings[char:sub(1,2)]
  if not sounds then return end
  local _,last=sounds:find(char,1,true)
  if not last or not sounds:find(char,last+1,true) then return end
  local weight=publicWord(env,raw,char)
  if not weight then return end
  for code in sounds:gmatch(char.."([a-z]+) ") do
    if code~=raw and (publicWord(env,code,char) or 0)>weight*30 then return true end
  end
end

function M.comparableFrequency(env,raw,head,current,factor)
  if not env.short or #current~=3 then return false end
  local a,b=publicWord(env,raw,head),publicWord(env,raw,current)
  if not a or not b then return false end
  -- A spaced repeat alone should not displace a very common reading.
  if factor==4 and b>=1000000 then factor=3 end
  return a*(factor or 4)>=b
end

-- Locate the literal pinyin prefix before parsing any row. Pattern
-- matching a whole high-frequency bucket is expensive on the key path.
local function competingWord(env,code,left,raw,manual,whole)
  local key=code..raw
  if not hasPrefix(env,key) then return end
  local block=bucket(env,key,false)
  local needle,at="\n"..key,1
  local row="^[a-z]*:"..left.."([^:\n]+):%d+:([a-z ]+)"
  local start=#code+#left//3
  while true do
    local _,last=block:find(needle,at,true)
    if not last then return end
    at=last+1
    local tail,reading=block:match(row,at)
    if tail and (tail:sub(1,3)==manual or whole and #tail==6 and tail~=whole) and
       reading:sub(start,start)==' ' and reading:match('^([a-z]+)',start+1)==raw then return true end
  end
end

-- Only the short index has all exact spellings. Keep a manual choice
-- when another word fits or the chosen character starts a longer phrase.
local function endingConflict(env,code,left,raw,word,manual)
  local key=code..raw
  local block=#key<=12 and wordBlock(env,key)
  if not block then return true end
  for other in block:gmatch("\n"..key..":"..left.."(...):") do
    if other~=word then return true end
  end
  return competingWord(env,code,left,raw,manual)
end

-- A word ending is only a last-slot hint. Require an exact public pair
-- with a verified suffix of the most recent Miro commit.
function M.confirmedEnding(env,raw,prior,confirmed,endings,shown,manual)
  if not env.short or not syllables[raw] then return end
  local code,left=confirmed:match('([a-z]+):([^|]+)|$')
  if not left or prior:sub(-#left)~=left then return end
  local _,parts=M.learnedReading(code,left,true)
  if not parts then return end
  local last=left:sub(-3)
  local sound=parts:match('([a-z]+)$')
  -- A suffix alone cannot displace a character the user selected.
  local best
  for _,char in ipairs(endings) do
    if not shown[char] and (publicWord(env,code..raw,left..char) or
       not manual and #left>3 and publicWord(env,sound..raw,last..char)) then
      if best then return end
      best=char
    end
  end
  if best and manual and best~=manual then
    if #left>3 and endingConflict(env,sound,last,raw,best,manual) then return end
    for prefix,word in confirmed:gmatch('([a-z]+):([^|]+)|') do
      if prior:sub(-#word)==word and endingConflict(env,prefix,word,raw,best,manual) then return end
    end
  end
  return best
end

function M.commonOpening(env,raw,word,current)
  if not env.short or not syllables[raw] or #word~=3 then return end
  local a,b=publicWord(env,raw,word),publicWord(env,raw,current)
  return a and b and a>=50000 and a>=b*5 and not M.rareReading(env,raw,word)
end

-- Rank a four-initial suffix only among real phrases. If the phrase lacks
-- a frequency, require separate support for both two-character words.
local function suffixWeight(env,parts,word)
  if #word~=12 then return 0 end
  local codes={}
  for i=1,4 do
    codes[i]=soundOf(word:sub(3*i-2,3*i),parts[#parts-4+i])
    if not codes[i] then return 0 end
  end
  if (publicWord(env,table.concat(codes),word) or 0)>=3000 then return math.huge end
  local left=publicWord(env,codes[1]..codes[2],word:sub(1,6))
  local right=publicWord(env,codes[3]..codes[4],word:sub(7))
  return math.min(left or 0,right or 0)
end

local function newReading(text,parts,top)
  if #text~=3*#parts then return end
  for _,item in ipairs(top) do if item.text==text then return end end
  for i,part in ipairs(parts) do
    if not soundOf(text:sub(3*i-2,3*i),part) then return end
  end
  return text
end

-- Reuse an intact phrase in the menu, e.g. t jian cai + shi shen m.
-- Two final initials may also finish a phrase already started on the page.
local function alternative(env,parts,top,short)
  local n,first=#parts,top[1].text
  local tail
  for i=2,#top do
    local item=top[i]
    local size=#item.text//3
    if size>=3 and size<n and item:get_genuine().type=="phrase" and
       item._end==#table.concat(parts,"",1,size) then
      if short>=2 and size>=4 and n-size>=2 and n-size<=5 and
         syllables[parts[n-1]] and syllables[parts[n]] and
         (syllables[parts[1]] or first:sub(1,6)==item.text:sub(1,6)) then
        -- Prefer the part the original sentence already got right if the
        -- dictionary confirms it (e.g. 是什么 before an extra final letter).
        local suffix=#first>n*3 and first:sub(1,#item.text)==item.text and first:sub(#item.text+1,n*3)
        local word,kind=translate(env,table.concat(parts,"",size+1),true,suffix)
        if kind~="phrase" then return end
        local text=newReading(item.text..word,parts,top)
        if not text then return end
        -- Both pieces must be dictionary phrases. Only correct an extra
        -- split in the last full syllable, never two valid syllables.
        local a,b=(top[1].preedit or ""):match("([a-z]+) ([a-z]+)$")
        local split=b and #b<#parts[n] and parts[n]:sub(-#b)==b and
                    not (syllables[a] and syllables[b])
        return text,split and #first>#text and first:sub(1,6)==text:sub(1,6)
      elseif short>=3 and size>=4 and n-size==2 and syllables[parts[size]] and
             syllables[parts[n-1]] and not syllables[parts[n]] then
        -- A verified prefix can also end in a two-character word with
        -- just the last initial, e.g. 推动新技术 + ying y.
        local word,kind=translate(env,parts[n-1]..parts[n],true)
        if kind=="phrase" and #word==6 then
          local text=newReading(item.text..word,parts,top)
          if text then return text end
        end
      elseif size<=n-2 and not syllables[parts[1]] and syllables[parts[size-1]] and syllables[parts[size]] then
        local text=newReading(item.text..first:sub(3*size+1),parts,top)
        if text then return text end
      elseif #first==n*3 and size==n-1 and not syllables[parts[n]] and not syllables[parts[n-1]] and
             syllables[parts[n-2]] and item.text==first:sub(1,-4) then
        tail=first:sub(-9,-4)
      end
    end
  end
  if short>10 then return end
  -- Only the secondary query sees separators. Rime can still split a
  -- syllable inside them, so check its actual preedit as well.
  local initials=short==4 and n>=6 and env.short and #first==n*3 and
    not syllables[parts[n-3]] and not syllables[parts[n-2]] and
    not syllables[parts[n-1]] and not syllables[parts[n]] and
    (publicWord(env,table.concat(parts,"",1,n-4),first:sub(1,-13)) or 0)>=3000
  local code=table.concat(parts,"'",initials and n-3 or tail and n-2 or 1)
  -- When initials outnumber full syllables, bound the number of different
  -- readings at each word boundary before the grammar scores the sentence.
  local query=translations(env,code,"mixedResolver",short*2>n and 1 or 2)
  if not query then return end
  local seen,best,weight=0,nil,0
  for cand in query:iter() do
    if cand._end~=#code or seen==8 then break end
    seen=seen+1
    if cand.preedit==code then
      local text
      if initials then
        if cand.type=="phrase" then
          local score=suffixWeight(env,parts,cand.text)
          if score>weight then best,weight=cand.text,score end
          if weight==math.huge then break end
        end
      elseif tail then
        if cand.type=="phrase" and cand.text:sub(1,6)==tail then
          text=first:sub(1,-10)..cand.text
        end
      elseif cand.type=="sentence" or cand.type=="phrase" then text=cand.text end
      if text and newReading(text,parts,top) then return text end
    end
  end
  if best and weight>=3000 then return newReading(first:sub(1,-13)..best,parts,top) end
end

-- Only score two complete readings of the same typed parts. Mark a
-- dictionary term that would be lost so the model needs stronger evidence.
local function reviewMark(env,parts,first,other)
  if #first~=#other or #parts>16 or not env.short then return end
  local codes={}
  for i,part in ipairs(parts) do
    codes[i]=soundOf(first:sub(3*i-2,3*i),part)
    if not codes[i] then return end
  end
  for i=3,#parts do
    for j=math.max(1,i-3),i-2 do
      local word=first:sub(3*j-2,3*i)
      if word~=other:sub(3*j-2,3*i) and
         (publicWord(env,table.concat(codes,"",j,i),word) or 0)>=3000 then return "!" end
    end
  end
  return "~"
end

-- Subtracting two clock readings can put an exact millisecond boundary
-- just over the limit. Compare elapsed time in whole microseconds.
local function elapsedUs(seconds)
  return math.floor(seconds*1000000+0.5)
end

function M.mixedAlternative(env,raw,top)
  -- Reserve time for the service response. A synchronous Rime query can
  -- finish late, in which case it must leave the menu unchanged.
  if env.noAlternative or keyStart and elapsedUs(os.clock()-keyStart)>10000 then return end
  local parts,short=mixedParts(env.graph,#raw)
  if not parts or #parts<5 or (#raw<10 and short<2) then return end
  local ok,text,strong=pcall(alternative,env,parts,top,short)
  if not ok then env.noAlternative=true return end
  if text and (not keyStart or elapsedUs(os.clock()-keyStart)<=13000) then
    local ctx=env.engine.context
    local mark
    if not strong and top[1]:get_genuine().type~="user_phrase" and
       ctx:get_option("miro_neural") and ctx:get_option("miro_local_context") then
      mark=reviewMark(env,parts,top[1].text,text)
    end
    return text,table.concat(parts," "),strong,mark
  end
end

-- The last character of a confirmed word can begin the next compound.
-- A missing head only fills the last slot. A visible one can be reviewed.
function M.suffixHead(env,raw,prior,confirmed)
  if not env.short or not syllables[raw] then return end
  local last=prior:sub(-3)
  if not mayContinue(env,last..raw) then return end
  local code,word=confirmed:match("([a-z]+):([^|]+)|$")
  if not word or prior:sub(-#word)~=word or (#word>3 and #prior<9) then return end
  local _,parts=M.learnedReading(code,word,true)
  if not parts then return end
  if #word==3 then
    -- A prefix of a longer phrase can obscure a clear two-character
    -- reading. This fallback has no vote for the first position.
    local best,score,rival
    for _,hit in ipairs(lookup(env,code..raw,8)) do
      if #hit[1]==6 and hit[1]:sub(1,3)==last then
        local char=hit[1]:sub(-3)
        if not best then best,score=char,hit[2]
        elseif char~=best and hit[2]*2>score then
          -- If two common pairs compete, keep the other one visible.
          if #prior<6 or hit[2]<90000 then return end
          rival=char
          break
        end
      end
    end
    if best and score>=30000 and M.contains(env,raw,best) then
      return best,#prior>=6 and score or nil,rival
    end
    return
  end
  local sound=parts:match("%.([a-z]+)$")
  if not sound or not hasPrefix(env,sound..raw) then return end
  local block=bucket(env,sound..raw,false,65536)
  local head,weights=continuationHead(block,sound,last,raw,1,32)
  if head and M.contains(env,raw,head) then return head,weights[head] end
end

-- For a public four-character term, the first two committed characters
-- can disambiguate the next single syllable. Never insert the fourth.
function M.publicHead(env,raw,prior,confirmed)
  if not env.short or not env.recovery or not syllables[raw] then return end
  for code,left in confirmed:gmatch('([a-z]+):([^|]+)|') do
    if #left==6 and prior:sub(-6)==left then
      local prefix=code..raw
      if #prefix<5 or not mayContinue(env,prefix) or not publicWord(env,code,left) then return end
      local file=io.open(env.lex_path,'rb')
      if not file then return end
      local head,whole,only
      for size=#prefix+1,#prefix+6 do
        local start,stop=recoveryRange(env,prefix,size,0)
        if stop<start or stop-start>16384 then file:close() return end
        if stop>start and mayContinue(env,prefix..(size-#prefix)) then
          local block=file:seek('set',start) and file:read(stop-start)
          if not block or #block~=stop-start then file:close() return end
          for tail,right in ('\n'..block):gmatch('\n'..prefix..'([a-z]+):'..left..'([^\n]+)') do
            local key=raw..tail
            if #right==6 and #prefix+#tail==size then
              local _,parts=M.learnedReading(key,right,true)
              if parts==raw..'.'..tail then
                if only==nil then only=right elseif only~=right then only=false end
                if (publicWord(env,key,right) or 0)>=3000 then
                  local char=right:sub(1,3)
                  if head and head~=char then file:close() return end
                  if not head then whole=right elseif whole~=right then whole=nil end
                  head=char
                end
              end
            end
          end
        end
      end
      file:close()
      return head,whole,whole and only==whole and code
    end
  end
end

-- A personal word start yields only to one verified four-character
-- phrase. Check explicitly spelt entries as well as inferred readings.
function M.competingHead(env,raw,prior,confirmed,code,whole,personal)
  local left=prior:sub(-6)
  local _,parts=M.learnedReading(code,left,true)
  if not parts then return true end
  if competingWord(env,code,left,raw,personal,whole) or
     competingWord(env,parts:match('([a-z]+)$'),left:sub(-3),raw,personal) then return true end
  for prefix,word in confirmed:gmatch('([a-z]+):([^|]+)|') do
    if #word>6 and prior:sub(-#word)==word and
       competingWord(env,prefix,word,raw,personal) then return true end
  end
end

-- A doubled final can start another word, e.g. 平衡感. Keep the last
-- letter if it continues an attested reading of the selected prefix.
function M.continuesWord(env,raw,word)
  return hasPrefix(env,raw) and bucket(env,raw,false):find("\n"..raw.."[a-z]+:"..word.."[^:\n]")~=nil
end

-- Longer confirmed spans come first. Require the exact compound in the
-- public short index and do not choose between competing completions.
function M.compoundRepair(env,prior,confirmed,fixes)
  for code,left in confirmed:gmatch("([a-z]+):([^|]+)|") do
    if #code<=12 and prior:sub(-#left)==left then
      local choice
      for _,v in ipairs(fixes) do
        if v.weight>=100 then
          local weight=publicWord(env,code..v.key,left..v.word)
          if weight and weight>=(#left==3 and 10000 or 3000) then
            if choice and (choice.word~=v.word or choice.key~=v.key) then return end
            choice=v
          end
        end
      end
      if choice then return choice end
    end
  end
end

local function pairVariant(env,a,b,original)
  for _,entry in ipairs(lookup(env,a..b,6)) do
    local word=entry[1]
    if entry[2]<10000 then break end
    if #word==6 and word~=original and soundOf(word:sub(1,3),a) and soundOf(word:sub(4),b) and
       (publicWord(env,a..b,word) or 0)>=10000 then
      return word
    end
  end
end

local function fragment(env,a,b,c)
  local key=a..b..c
  local ok,text=pcall(translate,env,key)
  if not ok then env.unsupported=true return end
  if not text or #text~=9 or not soundOf(text:sub(1,3),a) or not soundOf(text:sub(4,6),b) or
     not soundOf(text:sub(7),c) then return end
  if publicWord(env,a..b,text:sub(1,6)) then
    local alt=pairVariant(env,a,b,text:sub(1,6))
    if alt then return text,alt..text:sub(7) end
    local endWord=lookup(env,c,1)[1]
    if endWord and endWord[2]>=1000000 and #endWord[1]==3 and endWord[1]~=text:sub(7) and
       (publicWord(env,c,endWord[1]) or 0)>=1000000 then
      return text,text:sub(1,6)..endWord[1]
    end
    return text
  elseif publicWord(env,b..c,text:sub(4)) then
    local alt=pairVariant(env,b,c,text:sub(4))
    return text,alt and text:sub(1,3)..alt
  end
end

-- Reuse a single-edit path and accept only an attested two-character
-- word plus a single syllable. Never treat it as a learnt phrase.
function M.fragment(env,raw,fixes,firstWord)
  if not env.short or env.unsupported or #raw<6 or #raw>13 then return end
  local state=env.graph[#raw]
  if not state or not state.broken and (not state.valid or #firstWord.text~=9 or firstWord:get_genuine().type~='sentence') then return end
  for _,last in ipairs(state) do
    local mid=last.prev
    local first=mid and mid.prev
    if state.broken and last.changes==1 and first and first.prev and not first.prev.prev then
      local a,b,c=first.code,mid.code,last.code
      if distance(raw,a..b..c) and (possible(env.short,fingerprint(a..b),bitBytes) or
         possible(env.short,fingerprint(b..c),bitBytes)) then
        return fragment(env,a,b,c)
      end
    end
  end
  -- A swap can straddle two syllables. The short index still knows
  -- the corrected spelling even if the segmented path missed the cut.
  for _,v in ipairs(fixes) do
    if #v.word==9 and v.cost<=1 then
      local _,parts=M.learnedReading(v.key,v.word,true)
      if parts then return fragment(env,parts:match("^([a-z]+)%.([a-z]+)%.([a-z]+)$")) end
    end
  end
  -- The final syllable can be a separate word. Reuse the correction
  -- candidates computed before the typist entered that last syllable.
  for cut=math.max(4,#raw-6),#raw-2 do
    local ending=raw:sub(cut+1)
    if syllables[ending] and (state.broken or soundOf(firstWord.text:sub(-3),ending)) then
      local prefix=raw:sub(1,cut)
      local choices=M.corrections(env,prefix)
      local best,score=nil,-1
      for _,v in ipairs(choices or {}) do
        if #v.word==6 and v.weight>=(state.valid and 200000 or 10000) then
          local rank=math.log(v.weight)*0.56-v.cost
          if rank>score then best,score=v,rank end
        end
      end
      if best then
        local _,parts=M.learnedReading(best.key,best.word,true)
        if parts then
          local a,b=parts:match("^([a-z]+)%.([a-z]+)$")
          return fragment(env,a,b,ending)
        end
      end
      break
    end
  end
end

local function fits(part,code)
  return part==code or not syllables[part] and code:sub(1,#part)==part
end

-- Read a bounded number of public entries around an abbreviated run.
-- Two matching ends can support different words between them.
local function around(env,parts,start,at)
  local prefix=table.concat(parts,"",start,at)
  if #prefix<3 or not hasPrefix(env,prefix) then return end
  local block=bucket(env,prefix,false)
  local needle="\n"..prefix
  local pos,best,quality=1,nil,0
  for n=1,112 do
    local _,last=block:find(needle,pos,true)
    if not last then break end
    pos=last+1
    local text,w,reading=block:match("^[a-z]*:([^:\n]+):(%d+):([a-z ]+)",pos)
    if not w or tonumber(w)<100 then break end
    if #text>=(at-start+1)*3 then
      local sounds={}
      for code in reading:gmatch("[a-z]+") do sounds[#sounds+1]=code end
      local head,tail=0,0
      while head<#sounds and parts[start+head] and fits(parts[start+head],sounds[1+head]) do head=head+1 end
      if start+head>at and #sounds*3==#text then
        while tail<2 and head+tail+1<#sounds and start+head+tail<#parts and
              fits(parts[#parts-tail],sounds[#sounds-tail]) do tail=tail+1 end
        if tail<2 then tail=0 end
        local strength=(head+tail)*4+math.log(tonumber(w))
        if strength>quality then
          best={word=text,sounds=sounds,head=head,tail=tail,weight=tonumber(w)}
          quality=strength
        end
      end
    end
  end
  return best
end

-- A native phrase can resolve consecutive initials against the next one
-- or two syllables. Never trust a sentence that split the anchor again.
local function fragment(env,parts,at)
  local last=at
  while parts[last+1] and not syllables[parts[last+1]] do last=last+1 end
  local stop=last
  while stop<last+2 and syllables[parts[stop+1]] do stop=stop+1 end
  if last==at and stop==last then return end
  for n=1,2 do
    local code=table.concat(parts,"",at,stop)
    local ok,text,kind=pcall(translate,env,code,true)
    if not ok then env.unsupported=true return end
    if kind=="phrase" and #text==3*(stop-at+1) then
      local sounds={}
      for i=at,stop do
        local c=text:sub((i-at)*3+1,(i-at)*3+3)
        local sound=soundOf(c,parts[i])
        if not sound then return end
        sounds[#sounds+1]=sound
      end
      return {word=text,sounds=sounds,head=#sounds,tail=0,weight=3000,phrase=true}
    end
    if stop==last or last==at then return end
    stop=last
  end
end

-- Check consecutive initials against an explicitly typed neighbouring
-- word before merging e.g. z + hua into zhua. An ambiguous cue cannot win.
local function topicEnding(env,raw,topics)
  local at=env.graph[#raw].broken
  if not at or at<2 or not env.graph[at-2].valid or #raw-at<3 or #raw-at>12 then return end
  local a,b=raw:sub(at-1,at-1),raw:sub(at,at)
  local tail=raw:sub(at+1)
  local matched,display
  for key,options in pairs(topics) do
    if key:sub(1,1)==a and key:find(b,2,true) then
      for word,cues in pairs(options) do
        local _,reading=M.learnedReading(key,word,true)
        if reading and reading:match("^"..a.."[a-z]*%."..b.."[a-z]*$") then
          for cue in cues:gmatch("%S+") do
            local _,parts=M.learnedReading(tail,cue,true)
            if parts then
              if matched then return end
              matched,display=word..cue,a.." "..b.." "..parts
            end
          end
        end
      end
    end
  end
  if not matched then return end
  if at>2 then
    local prefix=raw:sub(1,at-2)
    local ok,left=pcall(translate,env,prefix)
    if not ok or not left then return end
    local _,parts=M.learnedReading(prefix,left,true)
    if not parts then return end
    matched,display=left..matched,parts.." "..display
  end
  return matched,(display:gsub("%."," "))
end

function M.mixed(env,raw,first,topics)
  if not env.offsets or env.unsupported or not env.graph then return end
  local state=env.graph[#raw]
  local kind=first:get_genuine().type
  if not state or first._end~=#raw or kind~="sentence" and kind~="user_phrase" and kind~="phrase" then return end
  if (state.valid and #raw<14) or (kind=="phrase" and not state.broken) then return end
  local parts,short,multiple=mixedParts(env.graph,#raw)
  if not parts then return end
  state.longMixed=short>0 and #parts>=5 and #raw>=10 and state.broken~=nil
  -- The expansion limit must not disable the no-learning guard above.
  if short>5 then return end
  local matched,display=topicEnding(env,raw,topics)
  if matched then return {matched},{},display,kind=="sentence" and #first.text>#matched end
  if kind=="phrase" then return end
  local spelling,letters,original={},{},{}
  local split=#first.text>#parts*3
  if not split and not state.broken and not state.valid then return end
  local solid,groups=false,0
  local pos,idx=1,1
  for s in (first.preedit or ""):gmatch("[a-z]+") do
    original[pos]={s,first.text:sub(idx,idx+2)}
    pos,idx=pos+#s,idx+3
  end
  if idx~=#first.text+1 or pos~=#raw+1 then return end
  local frame=false
  if short==0 then
    if #parts<6 or split or #first.text~=#parts*3 then return end
    local hit=around(env,parts,1,3)
    if not hit or hit.tail==0 or hit.head<3 then return end
    for i=1,hit.head do letters[i]=hit.word:sub(3*i-2,3*i) end
    for i=1,hit.tail do letters[#parts-i+1]=hit.word:sub(-3*i,-3*i+2) end
    frame=true
  end
  pos=1
  for i,part in ipairs(parts) do
    if syllables[part] then
      spelling[i]=part
    elseif not spelling[i] then
      local hit,from
      if i>1 and syllables[parts[i-1]] then
        from=i>2 and syllables[parts[i-2]] and i-2 or i-1
        hit=around(env,parts,from,i)
        if not hit and from==i-2 then from=i-1 hit=around(env,parts,from,i) end
      end
      local single=syllables[parts[i+1]] and original[pos] and original[pos][1]==part
      if split and not single and not spelling[i+1] and (not hit or hit.tail==0 and (hit.head<=i-from+1 or from==i-1 and not syllables[parts[i+1]])) then
        local phrase=fragment(env,parts,i)
        -- Two bare initials may straddle a boundary (chi c | y shen me).
        -- Do not split a phrase anchored by later full syllables (s d shi feng).
        if phrase and phrase.head==2 and hit and hit.weight>=3000 and hit.head==#hit.sounds and
           hit.head==i-from+1 and first.text:sub(3*from-2,3*i)==hit.word and
           not syllables[parts[i+1]] and syllables[parts[i+2]] and syllables[parts[i+3]] then
          local right=fragment(env,parts,i+1)
          if right and right.head>=3 then
            for j,sound in ipairs(right.sounds) do
              spelling[i+j]=sound
              letters[i+j]=right.word:sub(j*3-2,j*3)
            end
          end
        end
        if phrase and not spelling[i+1] then hit,from=phrase,i end
      end
      if hit and single and hit.tail==0 and hit.head<#hit.sounds and from+hit.head-1==i and
         hit.word:sub(hit.head*3-2,hit.head*3)~=original[pos][2] then hit=nil end
      if hit and (hit.weight>=3000 or hit.tail>0 or hit.head>=3) then
        if hit.head>=3 then
          groups=groups+1
          if multiple and (hit.head>=5 or groups>=2 and hit.weight>=1000) then solid=true end
        end
        for j=1,hit.head do
          if spelling[from+j-1] and spelling[from+j-1]~=hit.sounds[j] then break end
          spelling[from+j-1]=hit.sounds[j]
          if hit.tail>0 or hit.phrase and hit.head>=3 or (from==1 and hit.head>=3) then letters[from+j-1]=hit.word:sub(j*3-2,j*3) end
        end
        for j=1,hit.tail do
          spelling[#parts-j+1]=hit.sounds[#hit.sounds-j+1]
          letters[#parts-j+1]=hit.word:sub(-3*j,-3*j+2)
          frame=true
        end
      elseif original[pos] and original[pos][1]==part then
        spelling[i]=soundOf(original[pos][2],part)
      end
      if frame and syllables[parts[i-1]] and spelling[i+1] then
        local prefix=parts[i-1]..part
        local match
        for code in pairs(topics) do
          local tail=code:sub(#parts[i-1]+1)
          if code:sub(1,#prefix)==prefix and syllables[tail] then
            if match then match=nil break end
            match=tail
          end
        end
        if match then spelling[i],letters[i-1],letters[i]=match,nil,nil end
      end
      if not spelling[i] then return end
    end
    pos=pos+#part
  end
  if not split and not frame and groups==0 then return end
  local ok,text=true,first.text
  if short>0 then ok,text=pcall(translate,env,table.concat(spelling)) end
  if not ok then env.unsupported=true return end
  if not text or #text~=#parts*3 then return end
  for i,code in ipairs(spelling) do
    local ch=letters[i] or text:sub(i*3-2,i*3)
    if not soundOf(ch,code) then return end
    letters[i]=ch
  end
  -- A nasal ending may instead be a real initial (na n z dao).
  if #first.text==#parts*3+3 and first.preedit:match("[aeiou] [ng] ") then split=false end
  return letters,spelling,table.concat(parts," "),frame or kind~="user_phrase" and (split or solid)
end

function M.sentence(env,raw,first)
  if env.prefixRaw~=raw or not env.graph or env.unsupported or #raw<13 then return end
  local paths=env.graph[#raw]
  if not paths or not paths.broken or not paths[1] or paths[1].changes==0 then return end
  if first:get_genuine().type=="phrase" and first._end==#raw then return end
  local chosen,limit=nil,os.clock()+0.0014
  local lo,hi=bounds(env,raw)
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
    if last and (#edits>1 or not lo or (last.lo<hi and last.hi>=lo-1)) and
       (#raw-last.hi>=2 or raw:sub(last.lo+1,last.hi):match("(.)%1")) and #parts>=4 then
      local fixed=table.concat(parts)
      local ok,text=pcall(translate,env,fixed)
      if not ok then env.unsupported=true return end
      if text and text~=first.text and utf8.len(text)==#parts then
        if not chosen then
          local confident=#edits==1 and last.repeatKey and #raw-last.hi>=2 and
            raw:sub(last.lo+1,last.hi):match("([bcdfhjklmpqstwxzy])%1") and
            (first._end<#raw or utf8.len(first.text)>#parts)
          local rare=not paths[2] or paths[2].score-path.score>=0.45
          local certain=lo and rare and #edits==1 and #raw-last.hi>=3 and
            (first._end<#raw or utf8.len(first.text)>#parts) and not protected(first,raw)
          if certain and first._end==#raw then
            -- Require evidence outside the changed span on both readings.
            local prefix=utf8.offset(text,2)
            local suffix=utf8.offset(text,-1)
            local left=last.lo==0 or (prefix and first.text:sub(1,prefix-1)==text:sub(1,prefix-1))
            local right=suffix and first.text:sub(-(#text-suffix+1))==text:sub(suffix)
            certain=left and right
          end
          chosen={text=text,slot=(confident or certain) and 1 or 2,lo=edits[1].lo,hi=edits[1].hi,second=edits[2],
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
  local parts=aligned(raw,first)
  if not parts or #parts~=2 or not syllables[parts[1]] or not resultCodes[parts[2]] then return end
  local exact=lookup(env,raw,2)
  if exact[1] and exact[1][2]>=150 then return end
  local word,strong=compose(env,parts,prior)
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
  local state=env.graph and env.graph[#raw]
  local unfinished=state and state.open and not state.valid and not state.broken
  if unfinished and (#raw>16 or #raw>8 and not raw:match("[aeiouvng]$")) then return end
  if keyStart and started-keyStart>=0.0035 and full and #raw>12 then return end
  if #raw>16 and state and state.valid then return end
  if full and kind=="sentence" and #raw>12 and not raw:find("[aeiouvng]$") then return end
  if not full and #raw>24 then return end
  if #raw>18 and not raw:match("(.)%1") and not (first.preedit or ""):find(" [a-z] ") then return end
  local syllables,edges=aligned(raw,first)
  local deadline=started+(#raw<=16 and 0.0025 or 0.0015)
  if keyStart then deadline=math.min(deadline,keyStart+0.008) end
  local exact=full and #raw<=16 and lookup(env,raw,2) or {}
  local weight=exact[1] and exact[1][2] or 0
  if (full and weight>=300) or #raw<5 then return end
  local choices,used={},{}
  local left,right=bounds(env,raw)
  local guarded
  -- A single bad key can expand a common two-character word into a
  -- sentence of initials. Keep valid spellings and unfinished tails intact.
  local function shortRepair(word,weight)
    return state and state.broken and not state.valid and #raw>=6 and #raw<=12 and
      #word==6 and weight>=3000 and (not full or #first.text>#word) and
      (not full or kind=="sentence") and not (first.preedit or ""):match(" [a-z]$")
  end
  local function examine(key,a,b,lo,hi)
    if #key<5 or os.clock()>deadline then return end
    local existing=a and span(first.text,a,b) or first.text
    local from,to
    if not a then from,to=left,right end
    for _,v in ipairs(variants(env,key,deadline,from,to)) do
      if v.word~=existing and not used[v.word..":"..lo] then
        local hits=0
        for _,c in utf8.codes(v.word) do if existing:find(utf8.char(c),1,true) then hits=hits+1 end end
        local size=utf8.len(v.word)
        local same=not a or b-a+1==size
        local certain=not a and shortRepair(v.word,v.weight) or hits>=2 and same and v.cost<=1 and #key>=8 and v.weight>=500
        if from and to<#raw and #key>=6 and v.weight>=2500 then
          if guarded==nil then guarded=protected(first,raw) end
          if not guarded and (not full or hits>0 or v.cost<=1) then certain=true end
        end
        local score=math.log(v.weight+1)*0.56+math.min(4,hits)*1.25+math.min(12,#key)*0.13-v.cost
        -- A weak indexed hit must not suppress the stronger exact
        -- insertion or transposition check below.
        if (not v.key or score>=3) and (not a or (hits>=1 and same)) and (v.weight>=180 or hits>=2) then
          used[v.word..":"..lo]=true
          choices[#choices+1]={word=v.word,score=score,lo=from and math.max(0,from-1) or lo,hi=to or hi,a=a,b=b,strong=certain,
            text=a and replace(first.text,a,b,v.word) or v.word}
        end
      end
    end
  end
  if #raw<=21 then examine(raw,nil,nil,0,#raw) end
  if #raw<=12 and #choices<3 then
    -- A middle transposition can break both three-letter bucket keys.
    -- Probe exact keys for dropped duplicates and reversed pairs as well.
    for pos=math.max(1,(left or 1)-1),math.min(right or #raw,#raw-1) do
      if os.clock()>deadline then break end
      local a,b=raw:sub(pos,pos),raw:sub(pos+1,pos+1)
      local key=raw:sub(1,pos-1)..(a==b and a or b..a)..raw:sub(pos+2)
      if a==b or pos~=3 or #raw<=7 then
        local block=env.short and shortBlock(env.short,fingerprint(key)) or bucket(env,key,pos<4)
        local _,last=block:find("\n"..key..":",1,true)
        if last then
          local word,n=block:match("^([^:\n]+):(%d+)[:\n]",last+1)
          if word and #word>=6 and word~=first.text and not used[word..":0"] and tonumber(n)>120 then
            used[word..":0"]=true
            choices[#choices+1]={text=word,word=word,lo=0,hi=#raw,score=math.log(tonumber(n)+1)*0.56,
              strong=shortRepair(word,tonumber(n)) or a==b and not full and tonumber(n)>3000}
          end
        end
      end
    end
  end
  -- One missing letter often leaves several legal syllables. For a short
  -- broken word, inspect the remaining rows of the intact three-letter bin.
  -- Long inputs and clean full pinyin never pay for this second pass.
  if right and #raw>=5 and #raw<=16 and #choices<2 and os.clock()<deadline then
    for pos=right,math.max(1,left-1,right-5),-1 do
      if os.clock()>=deadline then break end
      local prefix,suffix=raw:sub(1,pos-1),raw:sub(pos)
      local reverse=#suffix>#prefix
      local block=bucket(env,raw,reverse)
      local anchor=reverse and suffix..":" or "\n"..prefix
      local cursor=1
      for attempt=1,8 do
        local at=block:find(anchor,cursor,true)
        if not at then break end
        cursor=at+#anchor
        local begin=reverse and at-#prefix-2 or at
        local last=begin+#raw+2
        if begin>=1 and block:sub(begin,begin+#prefix)=="\n"..prefix and
            block:sub(last-#suffix,last)==suffix..":" then
          local word,freq=block:match("^([^:\n]+):(%d+):",last+1)
          if word and word~=first.text and #word>=6 and tonumber(freq)>=150 and not used[word..":0"] then
            used[word..":0"]=true
            choices[#choices+1]={word=word,text=word,lo=math.max(0,pos-2),hi=math.min(#raw,pos),
              score=math.log(tonumber(freq)+1)*0.56+0.4,strong=false}
          end
          break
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
  best.slot=not unfinished and best.strong and (not runner or best.score-runner.score>=0.7) and 1 or 2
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

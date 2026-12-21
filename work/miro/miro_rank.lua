local M = {}
local memory=require("miro_memory")
M.fini=memory.fini
local assist=require("miro_assist")
local lattice=require("miro_lattice")
local neighbors = {}
local keyboard = {'qwertyuiop','asdfghjkl','zxcvbnm'}
for row,keys in ipairs(keyboard) do
  for col=1,#keys do
    local near = ''
    for other=math.max(1,row-1),math.min(#keyboard,row+1) do
      near = near..keyboard[other]:sub(math.max(1,col-1),col+1)
    end
    neighbors[keys:sub(col,col)] = near
  end
end

local function index(map,key,value)
  map[key]=(map[key] or '')..value
end

function M.init(env)
  assist.init(env)
  lattice.init(env)
  if env.offsets then lattice.prepare() end
  memory.init(env)
  env.acronyms={}
  if env.engine.schema.config:get_bool('miro/mixed') then
    local terms=io.open(rime_api.get_user_data_dir()..'/miro_terms.txt','r')
    if terms then
      for row in terms:lines() do
        local word,code=row:match('^([A-Z]+)\t([a-z]+)\t')
        if code and #code>=3 and word:lower()==code then env.acronyms[code]=word end
      end
      terms:close()
    end
  end
  env.words,env.prefix,env.suffix,env.pairs = {},{},{},{}
  local prefix,suffix={},{}
  env.abbrev={}
  local file=io.open(rime_api.get_user_data_dir()..'/miro_rank.tsv','r')
  if not file then return end
  for line in file:lines() do
    local text,code,weight=line:match('^([^\t]+)\t([a-z ]+)\t(%d+)')
    if text then
      local key=code:gsub(' ','')
      assist.add(env,text,code,key,tonumber(weight))
      local word=text..':'..key..':'..weight..';'
      if #key>=7 then
        local initials=code:gsub('([a-z])[a-z]*','%1'):gsub(' ','')
        if #initials>=3 then
          local short=code:match('^[a-z]+')..initials:sub(2)
          index(env.abbrev,short:sub(1,2),'|'..short..'='..text..';')
        end
      end
      if text=='灰原' or text=='提示一下' or text=='提示一些' then env.words[text]=true end
      index(prefix,key:sub(1,4),word)
      if #key>=7 then index(suffix,key:sub(-4),word) end
    else
      local before,after=line:match('^@([^\t]+)\t([^\t]+)')
      if before then index(env.pairs,before:sub(-3),'|'..before..'='..after) end
    end
  end
  file:close()
  for key,words in pairs(prefix) do index(env.prefix,key:sub(1,2),'|'..key..'='..words) end
  for key,words in pairs(suffix) do index(env.suffix,key:sub(-2),'|'..key..'='..words) end
end

local function edit(raw,key)
  if math.abs(#raw-#key)>1 or raw==key then return end
  if #key>=9 and #key-#raw==1 then
    local normal=key:gsub('([aei]n)g','%1',1)
    if #normal==#raw and normal~=raw then
      local pos=1
      while raw:byte(pos)==normal:byte(pos) do pos=pos+1 end
      if normal:sub(pos+1)==raw:sub(pos+1) and (neighbors[raw:sub(pos,pos)] or ''):find(normal:sub(pos,pos),1,true) then return 1.9 end
    end
  end
  local pos=1
  while pos<=math.min(#raw,#key) and raw:byte(pos)==key:byte(pos) do pos=pos+1 end
  local left,right=raw:sub(pos),key:sub(pos)
  if #raw~=#key then
    if #left<#right then left,right=right,left end
    if left:sub(2)==right then
      if pos==#key and #raw<#key then return 1 end
      return left:sub(1,1)=='g' and key:sub(pos-1,pos-1)=='n' and 4 or 2
    end
  elseif left:sub(2)==right:sub(2) and (neighbors[left:sub(1,1)] or ''):find(right:sub(1,1),1,true) then
    return 2
  elseif left:sub(3)==right:sub(3) and left:sub(1,2)==right:sub(2,2)..right:sub(1,1) then
    return 3
  end
end

local topics={
  jishi={["及时"]="没办法 没有 需要 尽快 务必 必须",["即使"]="哪怕 就算",["即时"]="实时 在线 网络",["计时"]="开始 倒数 秒表"},
  huiyuan={['灰原']='柯南 工藤 毛利 名侦探 小兰 阿笠 黑衣组织',['会员']='充值 开通 续费 注册 购买 到期'},
  queshi={['却是']='结果 没想到 原以为 反倒 真相 本来',['确实']='这 的确 说得 看来 其实 我觉得 真的'},
  haiy={['还有']='除此之外 另外 除了 顺便 这里 是否 其他',['还要']='办完 做完 完成 到达 修好 装完 下载完 等到 弄好'},
  tishiyix={['提示一些']='分别 批量 几条 列表 多个',['提示一下']='帮我 麻烦 请 能不能'},
  shishi={['试试']='想 再 去 可以 不妨 先',['事实']='客观 符合 尊重 查明',['实施']='组织 开始 批准 正式'},
  daima={['代码']='编写 编译 运行 修改 提交',['代买']='帮忙 能否 请人'},
  yijing={['意境']='诗歌 画面 描写 诗词',['已经']='我 他们 我们 现在 刚才'},
  yujing={['语境']='语言 结合 联系 当前 上下文',['预警']='天气 风险 暴雨 高温 地震'},
  shijian={['时间']='花费 需要 多少 预约',['事件']='突发 发生 响应 触发',['实践']='理论 社会 付诸'}
}

local function preference(raw,prior,env,seen)
  local best,last,span=nil,0,0
  for word,tokens in pairs(topics[raw] or {}) do
    if seen[word] or env.words[word] or (prior~="" and lattice.contains(env,raw,word)) then
      for token in tokens:gmatch('%S+') do
        local start=1
        while true do
          local _,finish=prior:find(token,start,true)
          if not finish then break end
          if #prior-finish<=24 and (finish>last or (finish==last and #token>span)) then
            best,last,span=word,finish,#token
          end
          start=finish+1
        end
      end
    end
  end
  return best
end

local function rank(top,raw,env,head,tail,prior)
  local ctx=env.engine.context
  local started=os.clock()
  local seen={}
  for _,cand in ipairs(top) do if cand._end==#raw then seen[cand.text]=cand end end
  local first=top[1]
  if not first or first.start~=0 or first.type=='miro' or first.type=='custom_phrase' or first:get_genuine().type=='user_phrase' then return end
  local wanted=env.acronyms[raw] or preference(raw,prior,env,seen)
  local repair=not wanted and (lattice.pair(env,raw,first,prior) or assist.repair(env,raw,first,prior))
  local mixed=env.abbrev[raw:sub(1,2)]
  local short=mixed and mixed:match('|'..raw..'=([^;]+);')
  if prior~='' and not wanted then
    local bucket=env.pairs[prior:sub(-3)]
    for length=12,6,-3 do
      local left=prior:sub(-length)
      local pairsForContext=bucket and #left==length and not left:find('[%z\1-\127]') and bucket:match('|'..left..'=([^|]+)')
      if pairsForContext then
        for word in pairsForContext:gmatch('[^ ]+') do
          if seen[word] then wanted=word break end
        end
      end
      if wanted then break end
    end
  end
  local exact=head and head:match('([^:;]+):'..raw..':')
  local function promote(text,slot,display)
    local selected=seen[text]
    if not selected and not env.acronyms[raw] and not wanted and first._end==#raw then
      slot=memory.adjust(env,raw,text,first.text,slot)
    end
    if not selected then
      selected=Candidate('miro_suggestion',0,#raw,text,'')
      if display then selected.preedit=display
      elseif first.preedit and first.preedit:gsub(" ","")==raw then selected.preedit=first.preedit end
    end
    for idx,cand in ipairs(top) do
      if cand.text==text then table.remove(top,idx) break end
    end
    table.insert(top,math.min(#top+1,slot),selected)
  end
  if wanted and (env.acronyms[raw] or seen[wanted] or env.words[wanted] or raw=='haiy' or raw=='queshi' or raw=='huiyuan' or lattice.contains(env,raw,wanted)) then
    promote(wanted,1)
  elseif repair and not (exact and first._end==#raw and first.text==exact) then
    if repair.lo then
      local mark=repair.lo..":"..repair.hi
      if repair.second then mark=mark..","..repair.second.lo..":"..repair.second.hi end
      ctx:set_property("miro_span",raw.."|"..mark)
    end
    promote(repair.text,repair.slot)
  elseif first._end<#raw and exact then
    local full=exact
    for _,cand in ipairs(top) do
      if cand._end==#raw and cand:get_genuine().type=='phrase' then full=cand.text break end
    end
    promote(full,1)
  elseif short and first._end<#raw and not seen[short] then
    promote(short,2)
  elseif raw=='nihao' and first.text=='你还' then
    promote('你好',1)
  elseif #raw>=6 and not exact and first.type~='user_phrase' then
    local best,bestScore,second=nil,0,0
    local examined={}
    local firstType=first:get_genuine().type
    local function scan(bucket)
      if not bucket then return end
      for text,key,weight in bucket:gmatch('([^:;]+):([a-z]+):(%d+);') do
        if not examined[text] and not seen[text] then
          examined[text]=true
          local cost=edit(raw,key)
          if cost then
            local score=cost+1.6+math.log(1+tonumber(weight))/7
            local pairsForContext=env.pairs[prior:sub(-3)]
            if pairsForContext then
              for left,right in pairsForContext:gmatch('|([^=]+)=([^|]+)') do
                if prior:sub(-#left)==left and (' '..right..' '):find(' '..text..' ',1,true) then score=score+1.5 break end
              end
            end
            if score>bestScore then second,bestScore,best=bestScore,score,text
            elseif score>second then second=score end
          end
        end
      end
    end
    scan(head)
    scan(tail)
    if best and os.clock()-started<0.002 then
      local strong=bestScore>=4.5 and bestScore-second>0.5 and (firstType=='sentence' or first._end<#raw)
      promote(best,strong and 1 or 2)
    end
  end
  if not wanted and not exact and first==top[1] and os.clock()-started<0.0012 then
    local extra=lattice.sentence(env,raw,first) or lattice.search(env,raw,first,prior,started)
    if extra and extra.text~=first.text and not (repair and repair.text==extra.text) then
      local mark=extra.lo..":"..extra.hi
      if extra.second then mark=mark..","..extra.second.lo..":"..extra.second.hi end
      ctx:set_property("miro_span",raw.."|"..mark)
      promote(extra.text,repair and 3 or extra.slot,extra.display)
      if extra.alternate and not seen[extra.alternate] and extra.alternate~=first.text then
        local candidate=Candidate('miro_suggestion',0,#raw,extra.alternate,'')
        if first.preedit and first.preedit:gsub(" ","")==raw then candidate.preedit=first.preedit end
        table.insert(top,math.min(3,#top+1),candidate)
      end
    end
  end
  if raw=='huiyuan' and env.words['灰原'] and top[1].text~='灰原' then promote('灰原',2) end
  if not wanted and not repair and first==top[1] and not env.offered then
    local learned=memory.preference(env,raw,top)
    if learned then promote(learned,1) end
  end
end

function M.func(input,env)
  local ctx=env.engine.context
  local raw=ctx.input
  env.offered=nil
  lattice.track(env,raw)
  local locked,word,display=ctx:get_property("miro_locked"):match("^([a-z]+)|([^|]+)|([a-z ]+)$")
  if locked==raw and ctx:get_option("miro_local_context") then
    local fixed=Candidate("miro_fixed",0,#raw,word,"")
    fixed.preedit=display
    yield(fixed)
    for cand in input:iter() do if cand.text~=word then yield(cand) end end
    return
  end
  if raw=="~" and ctx:get_property("miro_next")~="" then
    for cand in input:iter() do if cand.type=="miro_predict" then yield(cand) end end
    return
  end
  if (#raw<4 and not env.acronyms[raw]) or not raw:match('^[a-z]+$') or ctx:get_option('traditionalization') then
    for cand in input:iter() do yield(cand) end
    return
  end
  local head=env.prefix[raw:sub(1,2)]
  local tail=env.suffix[raw:sub(-2)]
  head=head and head:match('|'..raw:sub(1,4)..'=([^|]+)')
  tail=tail and tail:match('|'..raw:sub(-4)..'=([^|]+)')
  local prior=ctx:get_option("miro_local_context") and ctx:get_property('miro_previous') or ''
  prior=prior:gsub('^.*[.!?;\n]',''):gsub('^.*。',''):gsub('^.*！',''):gsub('^.*？',''):gsub('^.*；','')
  if not env.acronyms[raw] and not head and not tail and not topics[raw] and raw~="nihao" and prior=="" and not assist.possible(env,raw) and (#raw>10 or not env.abbrev[raw:sub(1,2)]) and (not env.offsets or (#raw>12 and not raw:match("[aeiouvng]$"))) then
    for cand in input:iter() do yield(cand) end
    return
  end
  local top,emitted={},{}
  local function flush()
    rank(top,raw,env,head,tail,prior)
    if #top>1 and ctx:get_option("miro_local_context") and ctx:get_option("miro_neural") and
        top[1].start==0 and top[1]._end==#raw and ctx:get_property("miro_edit")=="" then
      local kind=top[1]:get_genuine().type
      if kind=="sentence" or (kind=="phrase" and prior~="" and not topics[raw]) then
        local pool={raw}
        for _,c in ipairs(top) do
          if c.start==0 and c._end==#raw and #c.text==#top[1].text and c.type~="completion" and c.text:match("^[\128-\255]+$") then
            pool[#pool+1]=c.text
          end
        end
        if #pool>=3 then
          local request=table.concat(pool,"|")
          ctx:set_property("miro_pool",request)
          local best=ctx:get_property("miro_best")
          if best:sub(1,#request+1)==request.."|" then
            local word=best:sub(#request+2)
            for i,c in ipairs(top) do
              if c._end==#raw and c.text==word then
                table.insert(top,1,table.remove(top,i))
                break
              end
            end
          end
        end
      end
    end
    for _,cand in ipairs(top) do
      if not emitted[cand.text] then emitted[cand.text]=true yield(cand) end
    end
    top=nil
  end
  for cand in input:iter() do
    if top then
      top[#top+1]=cand
      if #top==(topics[raw] and 9 or 5) then flush() end
    elseif not emitted[cand.text] then yield(cand) end
  end
  if top then flush() end
end
return M

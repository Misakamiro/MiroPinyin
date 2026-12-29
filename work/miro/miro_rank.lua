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
        local word,code=row:match('^([A-Za-z]+)\t([a-z]+)\t')
        if code and #code>=3 and word:lower()==code then env.acronyms[code]=word end
      end
      terms:close()
    end
  end
  env.words,env.prefix,env.suffix,env.pairs = {},{},{},{}
  local prefix,suffix={},{}
  env.abbrev,env.openers,env.links,env.special,env.terms={},{},{},{},{}
  local file=io.open(rime_api.get_user_data_dir()..'/miro_rank.tsv','r')
  if not file then return end
  for line in file:lines() do
    local text,code,weight=line:match('^([^\t]+)\t([a-z ]+)\t(%d+)')
    if text then
      local key=code:gsub(' ','')
      if #text==6 then env.special[text]=true end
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
      local initial,opening=line:match('^%^([a-z][a-z])\t([^\t]+)$')
      if initial then env.openers[initial]=opening end
      local term,spelling=line:match('^%+([^\t]+)\t([a-z]+)$')
      if term then env.terms[term]=spelling end
      local left,options=line:match('^&([^\t]+)\t([^\t]+)$')
      if left then index(env.links,left:sub(-3),'|'..left..'='..options) end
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
  shishi={['试试']='想 再 去 可以 不妨 先',['事实']='客观 符合 尊重 查明 是 真相 确凿 证明 承认',['实施']='组织 开始 批准 正式 方案 政策 计划 落地 分期',['实时']='在线 监控 直播 同步 查看 帧率 显示 数据 推送 追踪'},
  huifu={['回复']='消息 短信 邮件 评论 私信 留言 咨询 客服 对方 收到 及时 答复 请您',['恢复']='备份 文件 数据 系统 故障 重启 网络 出厂 丢失 崩溃 修复 回收站 健康'},
  chongzhi={['充值']='余额 话费 会员 点卡 金币 付费 付款 账户 充钱 游戏币 首次',['重置']='密码 设置 配置 默认 出厂 忘记 路由器 设备 段位 进度 冷却'},
  doujiang={['豆浆']='早餐 早饭 油条 一杯 喝杯 喝 一碗 豆腐 热的',['都将']='我们 你们 他们 大家 各方 所有 双方'},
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

-- Compare readings only for the current short word. Preserve the preceding
-- commits and the original reading, even when a contextual repair wins.
local function continuation(env,raw,prior,first,seen,ctx)
  if #raw>16 or #raw<2 or prior=='' or ctx:get_property('miro_edit')~='' then return end
  local bin=env.links[prior:sub(-3)]
  if not bin then return end
  local best,quality,tied=nil,0,false
  for n=math.min(4,math.floor(#prior/3)),2,-1 do
    local _,at=bin:find('|'..prior:sub(-3*n)..'=',1,true)
    if at then
      local choices=bin:match('^[^|]+',at+1)
      for stem,last,word in choices:gmatch('([a-z]*)%.([a-z]+):([^;]+)') do
        local key=stem..last
        local score=0
        if key==raw then score=4
        elseif #stem>=2 and #raw>#stem and key:sub(1,#raw)==raw then
          if #raw>=5 and #raw>=#stem+2 and #key-#raw<=2 then score=3
          elseif last:match('[aei]ng$') and key==raw..'g' then score=3
          elseif #raw<=#stem+2 then score=2 end
        elseif #stem>=2 and last:match('[aei]n$') and raw==key..'g' then score=3 end
        if score>0 and (#word>3 or (seen[word] and seen[word].start==0)) then
          if score>quality then best,quality,tied=word,score,false
          elseif score==quality and best~=word then tied=true end
        end
      end
      if quality>0 then break end
    end
  end
  if not best or tied then return end
  if quality<4 then
    local kind=first:get_genuine().type
    -- Rime may have learned a previous expansion of the same abbreviation.
    -- Keep an exact reading, but let a new two-character context disambiguate initials.
    if kind=='user_phrase' and quality~=2 then return end
    if first._end==#raw and (kind=='phrase' or kind=='user_phrase') and lattice.contains(env,raw,first.text)
        and not (quality==3 and #raw>=5 and kind=='phrase') then return end
  end
  return best
end

local function mixed(top,env,raw,prior)
  local letters,spelling,display,strong=lattice.mixed(env,raw,top[1],topics)
  if not letters then
    -- The user can confirm the opening words before typing the rest.
    -- Keep the same choice of homophones on a complete continuation.
    local first=top[1]
    local kind=first:get_genuine().type
    if prior=='' or first._end~=#raw or kind~='sentence' and kind~='user_phrase' then return end
    display=first.preedit or ''
    local a,b=display:match('^([a-z]+) ([a-z]+) ')
    if not b or not topics[a..b] or display:gsub(' ','')~=raw then return end
    letters={first.text:sub(1,3),first.text:sub(4,6),first.text:sub(7)}
    spelling,strong={a,b},true
  end
  local text=table.concat(letters)
  -- A dictionary phrase can support the original boundary even when
  -- an initial also fits the neighbouring syllable.
  if strong and #top[1].text==#text+3 then
    for i=2,#top do
      local cand=top[i]
      if #cand.text>=9 and cand._end<#raw and cand:get_genuine().type=="phrase" then
        if text:sub(1,#cand.text)==cand.text then break end
        if top[1].text:sub(1,#cand.text)==cand.text then strong=false break end
      end
    end
  end
  local alternate
  for i=1,#spelling-1 do
    local pair=spelling[i]..spelling[i+1]
    local current=letters[i]..letters[i+1]
    if topics[pair] and topics[pair][current] then
      local before,after=table.concat(letters,"",1,i-1),table.concat(letters,"",i+2)
      local wanted=preference(pair,prior..before,env,topics[pair]) or preference(pair,after,env,topics[pair])
      for other in pairs(topics[pair]) do
        if other~=current and (not wanted or other==wanted or wanted==current) and
           lattice.learnedReading(pair,other)==pair then
          if alternate then alternate=nil break end
          alternate=before..other..after
          if wanted==other then text,alternate=alternate,text break end
        end
      end
      break
    end
  end
  if text==top[1].text and not alternate then return end
  local function add(word,slot)
    local cand=Candidate('miro_suggestion',0,#raw,word,'')
    cand.preedit=display
    table.insert(top,math.min(slot,#top+1),cand)
  end
  -- Keep both existing typo repairs in the first three positions.
  local repairs=top[2] and top[3] and top[2].type=='miro_suggestion' and top[3].type=='miro_suggestion'
  if text~=top[1].text then
    if repairs and strong then table.insert(top,3,table.remove(top,1)) end
    add(text,strong and 1 or repairs and 4 or 2)
  end
  if alternate and alternate~=top[1].text then add(alternate,repairs and 4 or strong and 2 or 3) end
  return strong
end

local function rank(top,raw,env,head,tail,prior,recent,explicit,repaired)
  local ctx=env.engine.context
  local started=os.clock()
  local seen={}
  for _,cand in ipairs(top) do if cand._end==#raw then seen[cand.text]=cand end end
  local first=top[1]
  if not first or first.start~=0 or first.type=='miro' or first.type=='custom_phrase' then return true end
  local source=first:get_genuine().type
  if source=='custom_phrase' or source=='miro' then return true end
  if repaired and not env.acronyms[raw] and ctx:get_property('miro_edit')=='' then
    -- The same text may only translate a prefix. Consume the whole spelling
    -- without teaching Rime an implicit selection of the misspelling.
    table.insert(top,1,Candidate('miro_practice',0,#raw,recent,''))
    return true
  end
  -- Keep soft preferences ahead of spelling guesses. An explicit choice,
  -- a context rule or a confident exact homophone can still outrank them.
  local learned=source=='user_phrase' or source=='miro_favorite'
  local opening=not learned and prior=='' and env.openers[raw]
  local topic,linked,habit,compound,review,alternative,weight
  if prior~='' and #raw<=16 and not env.acronyms[raw] and ctx:get_property('miro_edit')=='' then
    topic=topics[raw] and preference(raw,prior,env,seen)
    local candidate=seen[recent]
    if explicit and not candidate and #recent==3 and lattice.learnedReading(raw,recent)==raw then
      local chosen=Candidate('miro_context',0,#raw,recent,'')
      chosen.preedit=raw
      table.insert(top,1,chosen)
      return true
    end
    if candidate and candidate.start==0 and candidate.type~='completion' and (not topic or explicit) then
      habit=recent
    end
    if not topic and not habit then
      local confirmed=ctx:get_property('miro_preceding')
      compound,review,alternative,weight=lattice.follow(env,raw,prior,confirmed,seen,first)
      if not compound then linked=continuation(env,raw,prior,first,seen,ctx) end
      if (not compound or compound==first.text) and not linked and not learned then
        linked=lattice.finish(env,raw,prior,confirmed,first)
        if linked then compound,review=nil,nil end
      end
      if not compound and not linked and source=='phrase' then
        compound=lattice.bridge(env,raw,prior,confirmed,seen,first)
      end
    end
  end
  local wanted=opening or (not learned and env.acronyms[raw]) or habit or topic or compound or linked
  -- A low-frequency compound alone need not override a confirmed pair.
  if env.learn and prior~='' and (not wanted or compound and weight and weight<3000) and
     not env.acronyms[raw] and ctx:get_property('miro_edit')=='' then
    local left=ctx:get_property('miro_left')
    if left~='' and prior:sub(-#left)==left then
      local paired=memory.preference(env,raw,left)
      if paired then
        local reading,parts=lattice.learnedReading(raw,paired,true)
        if reading==raw then
          -- Don't teach Rime a global preference just for accepting a pair.
          local localChoice=Candidate('miro_habit',0,#raw,paired,'')
          localChoice.preedit=parts:gsub('%.',' ')
          for i,cand in ipairs(top) do
            if cand.text==paired then table.remove(top,i) break end
          end
          table.insert(top,1,localChoice)
          return false
        end
      end
    end
  end
  local preferred=not wanted and not env.acronyms[raw] and source~='miro_favorite' and memory.preference(env,raw)
  if preferred and ctx:get_property('miro_edit')=='' then
    local existing=seen[preferred]
    if existing and existing.start==0 and existing.type~='completion' then
      for i,cand in ipairs(top) do
        if cand==existing then table.insert(top,1,table.remove(top,i)) break end
      end
      return false
    end
    local spelling=lattice.learnedReading(raw,preferred)
    if spelling then
      local literal=spelling~=raw and first._end==#raw and lattice.contains(env,raw,first.text)
      table.insert(top,literal and 2 or 1,Candidate('miro_habit',0,#raw,preferred,''))
      return false
    end
  end
  if learned and not review and (not wanted or wanted==first.text) then return wanted,alternative end
  if #raw<4 and not wanted then return nil,alternative end
  local repair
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
  if not wanted and not (first._end==#raw and source=='phrase' and exact==first.text) then
    repair=lattice.pair(env,raw,first,prior) or assist.repair(env,raw,first,prior)
  end
  local function promote(text,slot,display)
    local selected=seen[text]
    if (linked or (not selected and not env.acronyms[raw] and not wanted)) and first._end==#raw then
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
  if wanted and (compound or linked or opening or env.acronyms[raw] or seen[wanted] or env.words[wanted] or raw=='haiy' or raw=='queshi' or raw=='huiyuan' or lattice.contains(env,raw,wanted)) then
    promote(wanted,1)
    if review then return false end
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
  if not wanted and not exact and first==top[1] and os.clock()-started<(#raw<=16 and 0.002 or 0.0012) then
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
    elseif not extra and not repair and not short then
      local tailWord=lattice.tail(env,raw,first,seen,started)
      if tailWord then promote(tailWord,3) end
    end
  end
  if raw=='huiyuan' and env.words['灰原'] and top[1].text~='灰原' then promote('灰原',2) end
  if not wanted and not repair and first==top[1] and not env.offered then
    if (source=='phrase' or source=='sentence') and ctx:get_property('miro_edit')=='' then
      local frequent=lattice.dominant(env,raw,first,seen)
      if frequent then promote(frequent,1) end
      -- A dictionary frequency alone must not veto a clear local context.
      return false,alternative
    end
  end
  return wanted or repair or env.offered or top[1]~=first
end

local function comparable(raw,cand,width)
  if #cand.text~=width or cand.start~=0 or cand._end~=#raw then return false end
  local kind=cand:get_genuine().type
  return kind=='phrase' or kind=='user_phrase' or kind=='miro_favorite' or kind=='miro_habit'
end

-- A replacement is a tentative preference. Keep it out of Rime's user
-- dictionary until Miro has seen enough independent confirmations.
local function tentative(cand,raw)
  if cand.start~=0 or cand._end~=#raw or #cand.text>12 then return cand end
  local kind=cand:get_genuine().type
  if kind~='phrase' and kind~='user_phrase' and kind~='sentence' and
     kind~='miro_context' and kind~='miro_habit' and kind~='miro_practice' then return cand end
  local result=Candidate('miro_retry',0,#raw,cand.text,cand.comment)
  result.preedit=cand.preedit
  return result
end

-- A personal entry and its dictionary twin share one slot, including
-- short syllables at the beginning of a sentence that bypass ranking.
local function distinct(input)
  local nextCandidate,state=input:iter()
  local personal
  return function()
    local cand=nextCandidate(state)
    while cand and personal and personal[cand.text] do cand=nextCandidate(state) end
    local kind=cand and cand.type
    if kind=='miro' or kind=='miro_favorite' then
      personal=personal or {}
      personal[cand.text]=true
    end
    return cand
  end
end

-- Keep an incomplete prediction selectable without changing the typed pinyin.
local function offerPrefix(top,raw,hints,protected,state)
  local cue=tonumber(hints:match("^(%d+)|")) or 0
  local best,score,strong,tied,slot=nil,0,false,false,2
  local initial,shared
  for mark,reading,word in hints:gmatch("([!+]?)([a-z.]+):([^|]+)|") do
    local shown=mark==""
    if (shown or #raw>=2) and reading:byte()==raw:byte() then
      local code=reading:gsub("%.","")
      -- Exact spelling beats a prefix, which beats complete initials.
      -- The one-point bonus only breaks ties in favour of a visible hint.
      local match=0
      if code==raw then match=6
      elseif code:sub(1,#raw)==raw then match=4
      elseif #raw>=2 and reading:gsub("([a-z])[a-z]*","%1"):gsub("%.","")==raw then match=2 end
      if match==4 and #raw>=2 and reading:sub(#raw+1,#raw+1)=="." and
         reading:sub(1,#raw)==raw and utf8.offset(word,2)==4 then
        local head=word:sub(1,3)
        if not initial then initial=head
        elseif initial==head then shared=true
        else initial="" end
      end
      if match>0 and shown then match=match+1 end
      if match>score then
        best,score,tied=word,match,false
        local ending=reading:match("[a-z]+$")
        local remaining=#code-#raw
        -- An unshown expansion of a complete spelling must not displace
        -- its first three alternatives, e.g. 他 / 她 / 它 when typing ta.
        local literal=not shown and remaining>0 and (not state or state.valid)
        slot=literal and 4 or 2
        -- Omitting a whole syllable needs a long cue or the leading pair.
        local enough=remaining<#ending and not literal
        if remaining==#ending then enough=mark=="!" or shown and cue>=3 end
        strong=match>=4 and #raw>=3 and enough
      elseif match==score and word~=best then
        tied=true
      end
    end
  end
  if not best or (score<4 and tied) then return end
  local first=top[1]
  if first.text==best then return end
  local kind=first:get_genuine().type
  local promote=strong and not tied and not protected and
      (kind=='phrase' or kind=='sentence' or kind=='completion') and
      best:sub(1,#first.text)~=first.text
  local cand=Candidate("miro_prefix",0,#raw,best,"")
  cand.preedit=first.preedit and first.preedit:gsub(" ","")==raw and first.preedit or raw
  table.insert(top,promote and 1 or math.min(slot,#top+1),cand)
  -- 医院 and 医生 also support selecting just 医. Keep the first three
  -- alternatives and require the complete syllable, never a single initial.
  if shared and initial~="" then
    for _,item in ipairs(top) do if item.text==initial then return end end
    local single=Candidate("miro_prefix",0,#raw,initial,"")
    single.preedit=raw
    table.insert(top,math.min(5,#top+1),single)
  end
end

-- Fill at most the last slot on the first page. Only consume the
-- iterator up to that page, and keep personal or competing entries.
local function recall(top,env,raw,prior,confirmed,nextItem)
  local page=math.min(9,env.engine.schema.page_size or 7)
  if page<4 then return end
  local char,supported=lattice.recall(env,raw,prior,confirmed)
  if not char then return end
  local seen={}
  for i=1,page do
    if not top[i] and nextItem then top[i]=nextItem() end
    local item=top[i]
    if not item or item.text==char or seen[item.text] then return end
    seen[item.text]=true
  end
  local last=top[page]
  local kind=last:get_genuine().type
  if supported[last.text] or (kind~='phrase' and kind~='sentence' and kind~='completion') then return end
  -- A shorter overlap may have its own continuations (那你 + 知 → 你知道).
  local links=env.pairs[last.text]
  if links and links:find('|'..prior:sub(-3)..last.text..'=',1,true) then return end
  local extra=Candidate('miro_recall',0,#raw,char,'')
  extra.preedit=raw
  table.insert(top,page,extra)
end

-- Rime may translate only a final initial. Complete it in place only
-- when the full corrected key ends in that same syllable.
local function completeRepair(top,pos,raw,fix)
  local item=top[pos]
  if #fix.key~=#raw or item.start~=0 or item._end>=#raw or item:get_genuine().type~='phrase' then return end
  local pre=item.preedit or ''
  local prefix=raw:sub(1,item._end)
  if not pre:match(' [a-z]h?$') or pre:gsub(' ','')~=prefix or fix.key:sub(1,item._end)~=prefix then return end
  local _,parts=lattice.learnedReading(fix.key,fix.word,true)
  if parts and parts:gsub('%.',' '):sub(1,#pre)==pre then
    local whole=Candidate('miro_suggestion',0,#raw,fix.word,item.comment)
    whole.preedit=pre..raw:sub(item._end+1)
    top[pos]=whole
  end
end

-- Offer only whole, verified replacements. Don't displace a full
-- translation, a personal entry, or a different supported correction.
local function offerRepairs(top,env,raw,state,initial,protected,recent,nextItem)
  local first=top[1]
  if not first or not state or #raw<4 or #raw>13 then return end
  local kind=first:get_genuine().type
  if kind=='miro' or kind=='custom_phrase' or first.text:find('[a-zA-Z]') then return end
  local fixes=lattice.corrections(env,raw)
  if not fixes then return end
  local fragment,another=lattice.fragment(env,raw,fixes,first)
  if #fixes==0 and not fragment then return end
  local page=math.min(9,env.engine.schema.page_size or 7)
  local seen,heads={},{}
  for i=1,page do
    if not top[i] and nextItem then top[i]=nextItem() end
    local item=top[i]
    if not item then break end
    seen[item.text]=i
    if item._end<#raw and #item.text==3 then heads[item.text]=true end
  end
  -- A spelling candidate may have been added after the first ranking pass.
  local previous=recent and seen[recent]
  if previous and previous>1 and top[previous].type=='miro_suggestion' then
    table.insert(top,1,table.remove(top,previous))
    return
  end
  local best,second,score,runner=nil,nil,-1,-1
  local leader,high,other=nil,-1,-1
  local supported={}
  for _,v in ipairs(fixes) do
    local word=v.word
    supported[word]=true
    if seen[word] and state.broken and not state.valid and not state.open then
      completeRepair(top,seen[word],raw,v)
    end
    if #word<=12 and v.weight>=100 and (#v.key>=#raw or v.cost==0.8) and
       (not state.valid or v.weight>=10000 or word==recent or
        #word>=9 and (word:sub(1,6)==first.text:sub(1,6) or word:sub(-6)==first.text:sub(-6))) then
      local quality=math.log(1+v.weight)*0.56-v.cost
      if heads[word:sub(1,3)] then quality=quality+1.2 end
      if word==recent then quality=quality+20 end
      if quality>high then
        if not leader or leader.word~=word then other=high end
        high,leader=quality,v
      elseif word~=leader.word and quality>other then other=quality end
      if not seen[word] then
        if quality>score then
          if not best or best.word~=word then second,runner=best,score end
          best,score=v,quality
        elseif word~=best.word and quality>runner then second,runner=v,quality end
      end
    end
  end
  if fragment and (seen[fragment] or supported[fragment]) then
    fragment=another
  end
  if fragment and not seen[fragment] and not supported[fragment] then
    local extra={word=fragment,temporary=true}
    if not best then
      best=extra
    elseif not second or second.key~=best.key then second=extra end
  end
  local function offer(fix,slot)
    local cand=Candidate(fix.temporary and 'miro_fragment' or 'miro_suggestion',0,#raw,fix.word,'')
    cand.preedit=raw
    table.insert(top,math.min(slot,#top+1),cand)
  end
  if best and not best.temporary and best.word==recent then offer(best,1) return end
  local function spare(item)
    if not item then return true end
    if supported[item.text] then return false end
    local source=item:get_genuine().type
    return source=='completion' or item._end<#raw and (source=='phrase' or source=='sentence')
  end
  if leader and not recent and first==initial and leader.word~=first.text and
     (not protected or env.offered and env.offered.text==leader.word) and
     state.broken and not state.valid and not state.open and #raw>=5 and
     leader.weight>=20000 and high-other>=0.7 and
     (kind=='sentence' and #first.text>#leader.word or first._end<#raw and
      (kind=='phrase' or kind=='user_phrase' and leader.word:sub(1,#first.text)==first.text)) and
     lattice.learnedReading(leader.key,leader.word,true)==leader.key then
    local pos=seen[leader.word]
    if pos and top[pos].type=='miro_suggestion' then
      if memory.adjust(env,raw,leader.word,first.text,1)==1 then table.insert(top,1,table.remove(top,pos)) end
    elseif not pos and page>=4 and spare(top[page]) then
      offer(leader,memory.adjust(env,raw,leader.word,first.text,1))
      return
    end
  end
  if not best or page<4 or not spare(top[page]) then return end
  if page>=6 and second and spare(top[page-1]) then
    offer(best,page-1)
    offer(second,page)
  else
    offer(best,page)
  end
end

function M.func(input,env)
  local ctx=env.engine.context
  local raw=ctx.input
  env.offered=nil
  -- A number key may have selected just the leading segment. Rime keeps
  -- those letters in ctx.input until the entire composition is committed.
  local segment=not ctx.composition:empty() and ctx.composition:back()
  local offset=segment and segment.start or 0
  if offset>0 then
    if segment._end~=#raw or not raw:match('^[a-z]+$') then
      for cand in input:iter() do yield(cand) end
      return
    end
    raw=raw:sub(offset+1)
  end
  lattice.track(env,raw)
  local locked,word,display=ctx:get_property("miro_locked"):match("^([a-z]+)|([^|]+)|([a-z ]+)$")
  if offset==0 and locked==raw and ctx:get_option("miro_local_context") then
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
  local prior=offset==0 and ctx:get_option('miro_local_context') and ctx:get_property('miro_previous') or ''
  local retry=offset==0 and raw~='' and ctx:get_property('miro_retry')==raw
  local hints=prior~='' and ctx:get_property('miro_prefix') or ''
  if #raw<2 and hints:sub(1,2)=='0|' then hints='' end
  local oneLetter=#raw==1 and prior~='' and raw:match('[aeo]') and memory.preference(env,raw,ctx:get_property('miro_left'))
  if (not retry and not oneLetter and hints=='' and #raw<4 and not env.acronyms[raw] and not env.openers[raw] and (#raw<2 or prior=='')) or not raw:match('^[a-z]+$') or ctx:get_option('traditionalization') or ctx:get_option('ascii_mode') then
    for cand in distinct(input) do yield(cand) end
    return
  end
  local state=env.graph and env.graph[#raw]
  if state and state.open and not state.valid and not state.broken and #raw>16 and not raw:match('[aeiouvng]$') then
    for cand in distinct(input) do yield(cand) end
    return
  end
  local head=env.prefix[raw:sub(1,2)]
  local tail=env.suffix[raw:sub(-2)]
  head=head and head:match('|'..raw:sub(1,4)..'=([^|]+)')
  tail=tail and tail:match('|'..raw:sub(-4)..'=([^|]+)')
  if prior~='' then prior=prior:gsub('^.*[,.!?;\r\n]',''):gsub('^.*。',''):gsub('^.*！',''):gsub('^.*？',''):gsub('^.*；',''):gsub('^.*，',''):gsub('^.*、','') end
  if not retry and not env.acronyms[raw] and not head and not tail and not topics[raw] and raw~="nihao" and prior=="" and not assist.possible(env,raw) and (#raw>10 or not env.abbrev[raw:sub(1,2)]) and (not env.offsets or (#raw>12 and not raw:match("[aeiouvng]$") and not (state and state.broken and #raw<=48))) then
    for cand in distinct(input) do yield(cand) end
    return
  end
  local top,emitted={},{}
  local limit=topics[raw] and 9 or 5
  local recent,explicit,repaired
  if prior~='' and #raw<=16 then
    local history=ctx:get_property('miro_recent')
    if history:sub(1,#prior+1)==prior..'|' then
      local count,word=history:match('|'..raw..':([012r]):([^|]+)|',#prior+1)
      if word then
        recent,explicit,repaired=word,count~='0',count=='r'
        limit=math.max(limit,math.min(9,env.engine.schema.page_size or 7))
      end
    end
  end
  local nextItem=distinct(input)
  local function flush()
    local initial=top[1]
    local protected,alternative
    if offset==0 then
      protected,alternative=rank(top,raw,env,head,tail,prior,recent,explicit,repaired)
    end
    -- Compare two complete homophones, or up to three for a single Han
    -- character. A bad third item must not invalidate a usable pair.
    if not protected and #top>=2 and #prior>=6 and #raw<=16 and
       ctx:get_option("miro_neural") and ctx:get_property("miro_edit")=="" then
      local a,b,c=top[1],top[2],top[3]
      local width=#a.text
      if width<=9 and a.text~=b.text and comparable(raw,a,width) and comparable(raw,b,width) and
         lattice.contains(env,raw,a.text) and lattice.contains(env,raw,b.text) then
        local request=raw.."|"..a.text.."|"..b.text
        local thirdIndex=3
        -- A weak compound may nominate one visible homophone for the
        -- third score. Leave the page untouched until a winner is known.
        if width==3 and alternative and alternative~=a.text and alternative~=b.text and
           c and c.text~=alternative then
          local page=math.min(9,env.engine.schema.page_size or 7)
          if #top<limit then page=math.min(page,#top) end
          for i=4,page do
            if not top[i] then top[i]=nextItem() end
            local candidate=top[i]
            if not candidate then break end
            if candidate.text==alternative and comparable(raw,candidate,width) and
               lattice.contains(env,raw,alternative) then
              c,thirdIndex=candidate,i
              break
            end
          end
        end
        local third=thirdIndex>3 or (width==3 and c and c.text~=a.text and c.text~=b.text and
                    comparable(raw,c,width) and lattice.contains(env,raw,c.text))
        if third then request=request.."|"..c.text end
        ctx:set_property("miro_pool",request)
        local result=ctx:get_property("miro_best")
        local index
        if result~="" then
          if result==request.."|"..b.text then index=2
          elseif third and result==request.."|"..c.text then index=thirdIndex end
        end
        if index then
          -- A model-selected first choice must not immediately become a
          -- persistent Rime user phrase. Keep the actual text and preedit.
          local chosen=table.remove(top,index)
          local suggested=Candidate('miro_context',0,#raw,chosen.text,chosen.comment)
          suggested.preedit=chosen.preedit
          table.insert(top,1,suggested)
        end
      end
    end
    if ctx:get_property('miro_edit')=='' then
      if #prior>=6 and state and state.open and not state.valid and not state.broken then
        lattice.contextTail(env,raw,prior,ctx:get_property('miro_preceding'),top)
      end
      local extra,alternate,strong=lattice.rescue(env,raw,top)
      if extra then
        local original=top[1]
        local function offer(text,slot)
          for i,cand in ipairs(top) do
            if cand.text==text then
              -- The same word can be a translation of only a prefix.
              -- A verified whole-input correction must consume the bad key.
              if cand._end<offset+#raw then
                table.remove(top,i)
                if slot~=1 then slot=i end
                break
              end
              if slot==1 and i>1 then table.insert(top,1,table.remove(top,i)) end
              return
            end
          end
          local suggestion=Candidate('miro_suggestion',offset,offset+#raw,text,'')
          if original and original.preedit and original.preedit:gsub(' ','')==raw then
            suggestion.preedit=original.preedit
          end
          table.insert(top,math.min(slot,#top+1),suggestion)
        end
        local slot=5
        if strong and (not protected or env.offered and env.offered.text==extra) then
          slot=offset>0 and 1 or memory.adjust(env,raw,extra,original.text,1)
        end
        offer(extra,explicit and recent==extra and 1 or slot)
        if alternate then offer(alternate,explicit and recent==alternate and 1 or 6) end
      end
    end
    if top[1] and hints~='' and not retry and not env.acronyms[raw] and ctx:get_property('miro_edit')=='' then
      offerPrefix(top,raw,hints,protected or explicit,state)
    end
    -- Keep verified spelling repairs and manual selections ahead of an
    -- alternative reading of a consonant as an intentional initial.
    if initial and top[1]==initial and offset==0 and #raw>=8 and #raw<=48 and not explicit and
       not retry and not env.acronyms[raw] and ctx:get_property('miro_edit')=='' then
      if mixed(top,env,raw,prior) then ctx:set_property("miro_span","") end
      -- A generated sentence accepted with Space must not become a
      -- permanent expansion of ambiguous initials. Leave real words alone.
      if state and state.longMixed and top[1]==initial and initial._end==#raw and
         #initial.text>12 and initial:get_genuine().type=='sentence' then
        top[1]=Candidate('miro_context',0,#raw,initial.text,initial.comment)
        top[1].preedit=initial.preedit
      end
    end
    if #raw>=2 and #raw<=6 and prior~='' and not retry and not env.acronyms[raw] and
       ctx:get_property('miro_edit')=='' then
      recall(top,env,raw,prior,ctx:get_property('miro_preceding'),#top>=limit and nextItem)
    end
    if env.short and not retry and offset==0 and not env.acronyms[raw] and ctx:get_property('miro_edit')=='' then
      offerRepairs(top,env,raw,state,initial,protected,explicit and recent,#top>=limit and nextItem)
    end
    for _,cand in ipairs(top) do
      if not emitted[cand.text] then emitted[cand.text]=true yield(retry and tentative(cand,raw) or cand) end
    end
    top=nil
  end
  for cand in nextItem do
    if top then
      top[#top+1]=cand
      if #top==limit then flush() end
    elseif not emitted[cand.text] then yield(retry and tentative(cand,raw) or cand) end
  end
  if top then flush() end
end
return M

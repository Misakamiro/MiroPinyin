local M={}
local hints={ ["上下文"]="结合 根据 理解 分析 联系 补充 参考 当前", ["输入法"]="使用 正在用 我在用 安装 更换 切换", ["拼多多"]="我在 想在 打开 来自 去 逛" }
local function insert(map,key,value)
  map[key]=(map[key] or "")..value
end

function M.init(env)
  env.seeds,env.hybrid,env.cued={},{},{}
end

function M.add(env,text,code,key,weight)
  if #key<6 or #key>23 or not code:find(" ") then return end
  local count=select(2,code:gsub(" ",""))+1
  if count~=utf8.len(text) or count<3 then return end
  local record=text..":"..key..":"..weight..";"
  if hints[text] then env.cued[text]=key end
  if hints[text] or weight<=8000 then
    insert(env.seeds,key:sub(-3),record)
    insert(env.seeds,"^"..key:sub(1,3),record)
    if #key<=10 then insert(env.seeds,"#"..key:sub(-2),record) end
  end
  if count<=5 and weight<8104 then
    local chunks={}
    for syllable in code:gmatch("[a-z]+") do chunks[#chunks+1]=syllable end
    for full=1,count do
      local parts={}
      for pos,syllable in ipairs(chunks) do parts[pos]=pos==full and syllable or syllable:sub(1,1) end
      local short=table.concat(parts)
      if #short>=4 then insert(env.hybrid,short:sub(1,2),"|"..short.."="..text..";") end
    end
  end
end

function M.possible(env,raw)
  return env.hybrid[raw:sub(1,2)] or env.seeds[raw:sub(-3)] or (#raw<=11 and env.seeds["#"..raw:sub(-2)]) or (#raw>8 and raw:find("[aeiouvng]$"))
end

local function cost(raw,key)
  if raw==key then return 0 end
  local pos=1
  while pos<=math.min(#raw,#key) and raw:byte(pos)==key:byte(pos) do pos=pos+1 end
  if #raw==#key then
    if raw:sub(pos+2)==key:sub(pos+2) and raw:sub(pos,pos+1)==key:sub(pos,pos+1):reverse() then return 1 end
    return
  end
  local long,short=raw,key
  if #raw<#key then long,short=key,raw end
  if long:sub(pos+1)==short:sub(pos) then
    if long:sub(pos-1,pos)=="ng" then return 1 end
    if pos>1 and long:byte(pos)==long:byte(pos-1) then return 1.2 end
    return 2
  end
  if #key>=9 and key:gsub("ang","en",1)==raw then return 3 end
end

local function related(prior,word)
  if hints[word] then
    for token in hints[word]:gmatch("%S+") do if prior:sub(-#token)==token then return true end end
  end
  return false
end

local function boundary(length,preedit)
  if length==0 then return 0 end
  local consumed,number=0,0
  for syllable in preedit:gmatch("[a-z]+") do
    consumed=consumed+#syllable
    number=number+1
    if consumed>=length then return consumed==length and number or nil end
  end
end

local readings={
  jishi={{"即使","","了也 仍然 也会 也不能"},{"及时","","纠正 解决 处理 恢复 回复 赶到 更新 修复"},{"即时","","通讯 通信 消息"}},
  xin={{"新","学点 买点 试点 看点 找点 来点","东西 知识 技术 内容 功能"}},
  ji={{"季","这一 上一 下一 第一 第二 第三","的节奏 的配乐 的内容 的剧情 的动画 的故事 的结局"}},
  shijian={{"事件","突发 发生 触发 响应",""},{"时间","需要 预约 花费",""},{"实践","付诸 社会",""}},
  yujing={{"语境","结合 语言 根据 上下文",""},{"预警","天气 暴雨 台风 风险",""}}
}
local function evidence(text,options,right)
  if options=="" then return true end
  for cue in options:gmatch("%S+") do
    if right then
      local pos=text:find(cue,1,true)
      if pos and pos<=13 then return true end
    elseif text:sub(-#cue)==cue then return true end
  end
  return false
end
local function disambiguate(raw,preedit,prior,first)
  if first._end~=#raw or preedit:gsub(" ","")~=raw then return end
  local count=select(2,preedit:gsub(" ",""))+1
  if count~=utf8.len(first.text) then return end
  for key,variants in pairs(readings) do
    local start,finish=raw:find(key,1,true)
    if start then
      local left,right=boundary(start-1,preedit),boundary(finish,preedit)
      if left and right then
        local before=first.text:sub(1,utf8.offset(first.text,left+1)-1)
        local after=first.text:sub(utf8.offset(first.text,right+1))
        for _,variant in ipairs(variants) do
          if right-left==utf8.len(variant[1]) and evidence(prior..before,variant[2],false) and evidence(after,variant[3],true) then
            local text=before..variant[1]..after
            if text~=first.text then return {text=text,slot=1} end
            return
          end
        end
      end
    end
  end
end

function M.repair(env,raw,first,prior)
  local kind=first:get_genuine().type
  if kind=="user_phrase" or kind=="custom_phrase" or first.start~=0 then return end
  local short=env.hybrid[raw:sub(1,2)]
  local mixed=short and short:match("|"..raw.."=([^;]+);")
  if mixed and mixed~=first.text then return {text=mixed,slot=2} end
  if #raw<6 or kind~="sentence" and first._end==#raw and kind~="completion" then return end
  if #raw>11 and not raw:find("[aeiouvng]$") then return end
  local best,runner=nil,0
  local start=os.clock()
  local preedit=first.preedit or ""
  local aligned=disambiguate(raw,preedit,prior,first)
  if aligned then return aligned end
  -- A strong local cue can identify one mistyped word even when a swap
  -- damaged its lookup suffix. Check it before the time-limited scan.
  if prior~='' then
    for word,key in pairs(env.cued) do
      if word~=first.text and related(prior,word) then
        local distance=cost(raw,key)
        if distance and distance>0 and distance<=1.2 then
          return {text=word,slot=1,lo=0,hi=#raw,cued=true}
        end
      end
    end
  end
  local inspected=0
  local endpoints={}
  local offsets={[0]=0}
  local bytes=0
  for syllable in preedit:gmatch("[a-z]+") do
    bytes=bytes+#syllable
    offsets[bytes]=(offsets[bytes-#syllable] or 0)+1
    if bytes>=6 and bytes<#raw then endpoints[#endpoints+1]=bytes end
  end
  endpoints[#endpoints+1]=#raw
  for pos=#endpoints,1,-1 do
    local finish=endpoints[pos]
    local bucket=env.seeds[raw:sub(finish-2,finish)] or ""
    if finish==#raw and #raw<=11 then bucket=bucket..(env.seeds["#"..raw:sub(-2)] or "") end
    if finish==#raw and #raw>8 then
      for _,index in ipairs(endpoints) do
        if #raw-index>=6 then bucket=bucket..(env.seeds["^"..raw:sub(index+1,index+3)] or "") end
      end
    end
    if bucket~="" and (finish==#raw or first._end==#raw) then
      for word,key,weight in bucket:gmatch("([^:;]+):([a-z]+):(%d+);") do
        inspected=inspected+1
        if inspected>96 or (inspected%16==0 and os.clock()-start>0.002) then return end
        for delta=-1,1 do
          local begin=finish-#key-delta+1
          if begin>=1 and offsets[begin-1] then
            local distance=cost(raw:sub(begin,finish),key)
            if distance and (begin>1 or finish<#raw or distance==3 or first._end<#raw and distance==1) then
              local count=offsets[begin-1]
              local consumed=offsets[finish]
              if count and (finish==#raw or consumed and first._end==#raw) and first.text:match("^[\128-\255]+$") then
                local offset=utf8.offset(first.text,count+1)
                local suffix=finish==#raw and #first.text+1 or utf8.offset(first.text,consumed+1)
                if offset and suffix and first._end>=begin-1 then
                  local before=first.text:sub(1,offset-1)
                  local after=first.text:sub(suffix)
                  local text=before..word..after
                  local context=related(prior..before,word)
                  local original=first.text:sub(offset,suffix-1)
                  local matches=0
                  for _,cp in utf8.codes(word) do if original:find(utf8.char(cp),1,true) then matches=matches+1 end end
                  if text~=first.text and (context or begin==1 and finish==#raw or matches>=2) then
                    local score=math.log(tonumber(weight)+1)/8+math.min(1.5,#key/10)+3-distance+(context and 2.5 or 0)
                    local strong=context or (distance<=1 and matches>=2 and #key>=8) or (distance==1 and first._end<#raw and begin==1 and finish==#raw)
                    if not best or score>best.score then
                      if best and text~=best.text then runner=best.score end
                      best={text=text,score=score,strong=strong,lo=begin-1,hi=finish}
                    elseif text~=best.text then runner=math.max(runner,score) end
                  end
                end
              end
            end
          end
        end
      end
    end
  end
  if best and best.score>=1.6 then
    best.slot=best.strong and best.score>=3.3 and best.score-runner>=0.6 and 1 or 2
    return best
  end
end
return M

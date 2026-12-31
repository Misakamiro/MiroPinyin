-- Run inside an isolated librime instance with a synthetic iterator.
local function test()
  local visible,inspected={},0
  local function collect(c)
    visible[#visible+1]=c.id
    if #visible==4 then visible.fourth=inspected end
  end
  local root=rime_api.get_user_data_dir()..'/lua/'
  local function readModule(name,stock)
    local env=setmetatable({yield=collect,require=function(n)
      assert(n=='long_word_filter')
      return stock
    end},{__index=_G})
    return assert(loadfile(root..name..'.lua','t',env))()
  end
  local stock=readModule('long_word_filter')
  local active=readModule('miro_long_word',stock)
  local function run(kind,n,long,span,idx,count,raw,display,early)
    local context={input=raw or 'gongzuojihua'}
    local config={get_int=function(_,key)
      if key=='long_word_filter/idx' then return idx end
      if key=='long_word_filter/count' then return count end
    end}
    active.init({name_space='long_word_filter',engine={schema={config=config}}})
    visible,inspected={},0
    local input={iter=function()
      return function()
        if inspected==75 then return end
        inspected=inspected+1
        return {id=inspected,start=0,_end=span or #context.input,
                text=string.rep('字',(inspected==long or inspected==early) and n+1 or n),
                preedit=display or context.input,
                get_genuine=function() return {type=kind} end}
      end
    end}
    active.func(input,{engine={context=context}})
    assert(#visible==75)
    local seen={}
    for i,id in ipairs(visible) do assert(not seen[id]);seen[id]=true end
    return visible
  end
  local late=run('sentence',4,17)
  assert(late.fourth==16,'Expected 16, read '..tostring(late.fourth))
  for i=1,75 do assert(late[i]==i) end
  assert(run('sentence',4,16)[4]==16)
  assert(run('sentence',3,26)[4]==26)
  assert(run('phrase',6,26)[4]==26)
  assert(run('user_phrase',7,26)[4]==26)
  assert(run('sentence',4,26,6)[4]==26)
  assert(run('sentence',4,26,nil,4,3)[4]==26)
  assert(run('sentence',4,26,nil,6,2)[6]==26)
  local simple=run('phrase',1,26,nil,nil,nil,'shi')
  assert(simple.fourth==16,'Unsplit syllable scanned '..simple.fourth)
  for i=1,75 do assert(simple[i]==i) end
  assert(run('user_phrase',2,26,nil,nil,nil,'shuru','shu ru').fourth==16)
  assert(run('phrase',1,26,nil,nil,nil,'w').fourth==16)
  assert(run('phrase',1,26,nil,nil,nil,'shi',nil,8)[5]==26)
  for _,code in ipairs({'xian','tian','tuan','jie','zh','sh','ch'}) do
    assert(run('phrase',1,26,nil,nil,nil,code)[4]==26,code)
  end
  assert(run('phrase',2,26,nil,nil,nil,'dianh','dian h')[4]==26)
  assert(run('phrase',1,26,2,nil,nil,'shi')[4]==26)
  assert(run('phrase',1,26,nil,4,3,'shi')[4]==26)
  assert(run('custom_phrase',1,26,nil,nil,nil,'shi')[4]==26)

  -- Several homophones on the same page share one dictionary block.
  local profile,reads={},0
  local strings=setmetatable({unpack=function(format,body,...)
    if body==profile.short and format=='<I4I4' then reads=reads+1 end
    return string.unpack(format,body,...)
  end},{__index=string})
  local scope=setmetatable({string=strings},{__index=_G})
  local lattice=assert(loadfile(root..'miro_lattice.lua','t',scope))()
  lattice.init(profile)
  lattice.prepare()
  lattice.track(profile,'shi')
  for _,word in ipairs({'是','时','事','市','式','师','实'}) do
    assert(lattice.contains(profile,'shi',word),word)
  end
  assert(not lattice.comparableFrequency(profile,'shi','识','实',4))
  assert(lattice.comparableFrequency(profile,'shi','市','师',4))
  assert(reads==1,'Repeated syllable lookups: '..reads)
  lattice.track(profile,'chi')
  assert(not lattice.contains(profile,'chi','是') and lattice.contains(profile,'chi','吃'))
  assert(reads==2)
  lattice.forget()
  lattice.track(profile,'chi')
  assert(lattice.contains(profile,'chi','吃') and reads==3)
end
return test

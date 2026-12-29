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
  local function run(kind,n,long,span,idx,count)
    local context={input='gongzuojihua'}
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
                text=string.rep('字',inspected==long and n+1 or n),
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
end
return test

-- The stock filter may look through 50 shorter candidates to promote
-- two longer ones. Bound only that preview for a full generated sentence.
local stock=require('long_word_filter')
local M={}

function M.init(env)
  env.name_space='long_word_filter'
  stock.init(env)
end

function M.func(input,env)
  local raw=env.engine.context.input
  if #raw<8 or stock.idx~=4 or stock.count~=2 or not raw:match('^[a-z]+$') then
    return stock.func(input,env)
  end
  local nextItem,state=input:iter()
  local remaining
  local function take()
    if remaining==0 then return end
    local item=nextItem(state)
    if not item then return end
    if remaining==nil then
      remaining=item.start==0 and item._end==#raw and item:get_genuine().type=='sentence' and
                utf8.len(item.text)>=4 and 16 or false
    end
    if remaining then remaining=remaining-1 end
    return item
  end
  stock.func({iter=function() return take end},env)
  -- Later pages must still see every item exactly once.
  if remaining==0 then
    for item in input:iter() do yield(item) end
  end
end
return M

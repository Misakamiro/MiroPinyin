-- The stock filter may look through 50 shorter candidates to promote
-- two longer ones. Limit the initial scan when the spelling is unambiguous.
local stock=require('long_word_filter')
local M={}

function M.init(env)
  env.name_space='long_word_filter'
  stock.init(env)
end

-- Keep the full search for alternate syllable splits (xi an), initial
-- clusters (zh), partial tails (dian h) and custom translations.
local function simple(raw,item,kind)
  if kind~='phrase' and kind~='user_phrase' then return end
  local n=utf8.len(item.text)
  if not n or n>3 or #item.text~=n*3 then return end
  if #raw==1 then return n==1 end
  local display=n==1 and raw or item.preedit or ''
  if n>1 and display:gsub(' ','')~=raw then return end
  local count=0
  for part in display:gmatch('[a-z]+') do
    if not part:match('^[bpmfdtnlgkhjqxrzcsyw]?[aeiouv]n?g?$') and
       not part:match('^[zcs]h[aeiouv]n?g?$') then return end
    count=count+1
  end
  return count==n
end

function M.func(input,env)
  local raw=env.engine.context.input
  if stock.idx~=4 or stock.count~=2 or not raw:match('^[a-z]+$') then
    return stock.func(input,env)
  end
  local nextItem,state=input:iter()
  local remaining,short
  local function take()
    if remaining==0 then return end
    local item=nextItem(state)
    if not item then return end
    if remaining==nil then
      remaining=false
      if item.start==0 and item._end==#raw then
        local kind=item:get_genuine().type
        if #raw<8 and simple(raw,item,kind) then
          remaining,short=16,#item.text
        elseif #raw>=8 and kind=='sentence' and utf8.len(item.text)>=4 then
          remaining=16
        end
      end
    elseif remaining and short and #item.text>short then
      remaining=false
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

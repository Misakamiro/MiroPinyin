-- Bound explicit collection frequency. Lua's own automatic GC stays enabled.
local remaining=0
return function()
  remaining=remaining-1
  if remaining<=0 then
    remaining=48
    collectgarbage("step")
  end
end

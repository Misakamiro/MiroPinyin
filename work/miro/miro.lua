local M = {}
local shortcuts = {
  [";jc"]="请检查当前项目是否存在错误、遗漏和潜在风险。",
  [";yh"]="请在保留现有功能的前提下进行优化。",
  [";cs"]="请完成实际运行测试，并说明验证结果和剩余风险。",
  webview2="WebView2", winui3="WinUI3", directx12="DirectX12"
}
local function refresh(env)
  env.last_refresh=os.time()
  local f=io.open(rime_api.get_user_data_dir().."/miro_words.tsv","r")
  local contents=f and f:read("*a") or ""
  if f then f:close() end
  if env.contents==contents then return end
  env.contents=contents
  env.entries={}
  for line in contents:gmatch("[^\r\n]+") do
    local text,code,rank=line:match("^([^\t]+)\t([a-z]+)\t(%d+)")
    if code then
      local list=env.entries[code] or {}
      table.insert(list,{text,tonumber(rank)})
      env.entries[code]=list
    end
  end
  for _,list in pairs(env.entries) do
    table.sort(list,function(a,b) return a[2]>b[2] end)
  end
end
function M.init(env)
  refresh(env)
  env.pins={}
  local pins=io.open(rime_api.get_user_data_dir().."/miro_import_pins.tsv","r")
  if pins then
    for line in pins:lines() do
      local text,code=line:match("^([^\t]+)\t([a-z]+)$")
      if code then env.pins[code]=text end
    end
    pins:close()
  end
end
function M.func(input,seg,env)
  if seg.start~=0 then return end
  if input=="~" and env.engine.context:get_option("miro_local_context") then
    for word in env.engine.context:get_property("miro_next"):gmatch("%S+") do
      local cand=Candidate("miro_predict",0,1,word,"")
      cand.preedit=" "
      cand.quality=1000
      yield(cand)
    end
    return
  end
  if #input==1 and os.time()~=env.last_refresh then refresh(env) end
  local function emit(text,rank)
    local cand=Candidate(rank==10 and "miro_favorite" or "miro",seg.start,seg._end,text,"")
    cand.quality=rank
    yield(cand)
  end
  if shortcuts[input] then emit(shortcuts[input],100) end
  local list=env.entries[input]
  if env.pins[input] and not (list and list[1][2]>=100) then emit(env.pins[input],80) end
  if list then
    for _,entry in ipairs(list) do emit(entry[1],entry[2]) end
  end
end
return M

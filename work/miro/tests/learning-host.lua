-- Standalone Lua fixture: lua learning-host.lua MODULE_PATH EMPTY_FIXTURE_DIR
-- The host notifier and native file publication are simulated; no real Rime
-- service, input profile, registry or host document is used.
local module,root=assert(arg[1]),assert(arg[2])
local dataset=root.."/miro_choices.stats"
local function put(file,value)
  local f=assert(io.open(file,"wb"));assert(f:write(value));assert(f:close())
end
local function read(file)
  local f=io.open(file,"rb")
  if not f then return nil end
  local data=f:read("*a");f:close();return data
end
local options={miro_host_commit=true,miro_local_context=true}
local props={miro_host_scope="12",miro_host_commit_id="1"}
local ctx={}
function ctx:get_option(key) return options[key] or false end
function ctx:get_property(key) return props[key] or "" end
function ctx:set_property(key,value) props[key]=value end
local notifier={connect=function(self,fn)return {disconnect=function()end}end}
ctx.commit_notifier,ctx.option_update_notifier=notifier,notifier
local env={engine={context=ctx,schema={config={get_bool=function()return true end}}}}
rime_api={get_user_data_dir=function()return root end}
put(dataset,"epoch\n")
local memory=dofile(module)
memory.init(env)
local function commit(id,fn)
  props.miro_host_commit_id=tostring(id)
  return memory.withHostCommit(ctx,fn)
end
local function ack(id)
  props.miro_host_commit_result=tostring(id)
  memory.hostSignal(ctx,"miro_host_ack")
end
for id=1,3 do commit(id,function()assert(memory.remember("ni","你",true))end) end
memory.flush()
assert(read(dataset)=="epoch\n","unacknowledged host edits persisted")
ack(999)
assert(not memory.preference(env,"ni"),"mismatched ACK learned")
ack(1);ack(2);ack(3);ack(3)
assert(memory.preference(env,"ni")=="你","confirmed edits did not learn")
assert(read(dataset):find("ni\t你\t3\t0\t",1,true),"duplicate ACK changed vote count")
commit(4,function() memory.remember("hao","好",true);memory.remember("hao","好",true);memory.remember("hao","好",true) end)
options.miro_local_context=false;memory.hostSignal(ctx,"miro_local_context")
options.miro_local_context=true;ack(4)
assert(not memory.preference(env,"hao"),"focus-loss batch persisted")
local proxy=commit(5,function()return memory.noteSingle("ni","你",true)end)
ack(5)
assert(memory.single(env,"ni").chosen=="你","confirmed character vote missing")
commit(6,function() proxy() end)
assert(memory.single(env,"ni").chosen=="你","unconfirmed replacement undid previous vote")
options.miro_local_context=false;memory.hostSignal(ctx,"miro_local_context")
options.miro_local_context=true;ack(6)
assert(memory.single(env,"ni").chosen=="你","failed replacement undid confirmed vote")
local transient=0
commit(70,function()assert(memory.hostDefer(function() transient=transient+1 end))end)
assert(transient==0)
ack(70);ack(70);assert(transient==1)
commit(7,function()for i=1,3 do memory.remember("hao","好",true) end end)
put(dataset,"cleared\n");ack(7);memory.flush()
assert(read(dataset)=="cleared\n","ACK resurrected old generation")
memory.fini(env)
-- Exercise native-mode pending handoff, including a delayed first publish.
os.remove(dataset);os.remove(dataset..".pending");os.remove(dataset..".writing")
local getenv=os.getenv
os.getenv=function(k) if k=="MIRO_NATIVE_STATS" then return "1" end return getenv(k) end
options.miro_host_commit=false
memory=dofile(module);memory.init(env)
for i=1,3 do memory.remember("ni","你",true) end
local first=assert(read(dataset..".pending"))
assert(not read(dataset) and first:find("ni\t你\t3\t0\t",1,true) and not read(dataset..".writing"))
-- First publication delayed: additional votes must remain in memory rather
-- than resetting the epoch while the active file is still absent.
memory.remember("ni","你",true)
assert(os.rename(dataset..".pending",dataset))
memory.flush()
local latest=assert(read(dataset..".pending"))
assert(latest:match("^[^\r\n]+")==first:match("^[^\r\n]+"))
assert(latest:find("ni\t你\t4\t0\t",1,true),"delayed first publish lost votes")
assert(not read(dataset..".writing"))
-- Multiple commits can be outstanding when the very first batch is
-- published. All same-origin ACKs still belong to our new generation.
os.remove(dataset);os.remove(dataset..".pending")
options.miro_host_commit=true
memory=dofile(module);memory.init(env)
for id=81,83 do
  commit(id,function()for i=1,3 do memory.remember("ni","你",true) end end)
end
ack(81);assert(os.rename(dataset..".pending",dataset))
ack(82);assert(os.remove(dataset));assert(os.rename(dataset..".pending",dataset))
ack(83);local outstanding=assert(read(dataset..".pending"))
assert(outstanding:find("ni\t你\t9\t0\t",1,true),"initial publication dropped outstanding acknowledged votes")
os.getenv=getenv
print("Learning host ACK, deferred undo, generation and atomic pending passed")

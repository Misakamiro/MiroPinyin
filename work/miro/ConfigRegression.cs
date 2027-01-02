using System.IO;
using System.Net;
using System.Net.Http;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Miro;

public sealed partial class Manager {
    static void TestAppPresetOwnership(){
        var style=JsonNode.Parse("""{"app_options/cs2.exe":{"ascii_mode":true},"app_options/code.exe":{"ascii_mode":true},"app_options/wechat.exe":{"ascii_mode":false}}""")!.AsObject();
        const string game="app_options/cs2.exe",dev="app_options/code.exe",chat="app_options/wechat.exe";
        var patch=new JsonObject{[chat]=new JsonObject{["ascii_mode"]=true,["custom"]=true}};
        var enabled=new Options();
        ReconcileAppPresets(patch,style,new Options(),enabled,false,[]);
        if(enabled.ManagedAppPresets?.Count!=2||!patch.ContainsKey(game)||!patch.ContainsKey(dev)||patch[chat]!["custom"]?.GetValue<bool>()!=true)
            throw new Exception("Preset ownership or custom rule preservation failed");
        patch[dev]!["custom"]=true;
        var disabled=new Options{Games=false,Coding=false};
        ReconcileAppPresets(patch,style,enabled,disabled,true,[]);
        if(patch.ContainsKey(game)||!patch.ContainsKey(dev)||!patch.ContainsKey(chat)||disabled.ManagedAppPresets?.Count!=0)
            throw new Exception("Disabling presets did not preserve custom rules");
        var legacy=style.DeepClone().AsObject();
        ReconcileAppPresets(legacy,style,new Options(),disabled,true,new HashSet<string>{chat});
        if(legacy.ContainsKey(game)||legacy.ContainsKey(dev)||!legacy.ContainsKey(chat))
            throw new Exception("Legacy preset removal or explicit app preservation failed");
        // A pre-ownership disabled group can have stale defaults. Do not
        // remove an ambiguous value until the user expressly re-enables it.
        var stale=style.DeepClone().AsObject();
        var oldOff=new Options{Games=false,Coding=false};
        var stillOff=new Options{Games=false,Coding=false};
        ReconcileAppPresets(stale,style,oldOff,stillOff,true,[]);
        if(!stale.ContainsKey(game))throw new Exception("Ambiguous legacy user rule removed");
        var nowOn=new Options();
        ReconcileAppPresets(stale,style,stillOff,nowOn,true,[]);
        ReconcileAppPresets(stale,style,nowOn,new Options{Games=false,Coding=false},true,[]);
        if(stale.Count!=0)throw new Exception("Legacy stale rule survived explicit on-off cycle");
        var nested=new JsonObject{["app_options"]=new JsonObject{["cs2.exe"]=new JsonObject{["ascii_mode"]=false}}};
        ReconcileAppPresets(nested,style,new Options(),enabled,false,[]);
        if(nested.ContainsKey(game)||nested["app_options"]!["cs2.exe"]!["ascii_mode"]?.GetValue<bool>()!=false)
            throw new Exception("Nested user app rule was shadowed");
    }

    sealed class StopModelRequest : HttpMessageHandler {
        internal long? RangeOffset;
        internal int Calls;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,CancellationToken token){
            Calls++;
            RangeOffset=request.Headers.Range?.Ranges.Single().From;
            throw new InvalidOperationException("Fixture stops before fetching any real data");
        }
    }

    internal static void TestConfigRegression(){
        TestAppPresetOwnership();
        var fixture=Directory.CreateTempSubdirectory("Miro-Config-Test-");
        try{
            var manager=new Manager(Path.Combine(fixture.FullName,"installed"));
            Directory.CreateDirectory(manager.Root);
            Directory.CreateDirectory(manager.Home);
            File.WriteAllText(manager.Safe("rime_ice.schema.yaml"),"schema: fixture");
            Put(manager.State,JsonSerializer.Serialize(new Options{Smart=false,Days=7},Json));
            var first=manager.Backup();
            File.Copy(first,Path.Combine(manager.Home,"original.zip"));
            Thread.Sleep(20);
            Put(manager.State,JsonSerializer.Serialize(new Options{Smart=false,Days=0},Json));
            manager.Restore(first);
            if(!manager.Installed||manager.Load().Days!=7)throw new Exception("Restore lost installation or schedule settings");
            Thread.Sleep(20);
            manager.Unmanage();
            if(!manager.Installed||manager.Load().Days!=0||!File.Exists(manager.Safe("rime_ice.schema.yaml")))
                throw new Exception("Reset invalidated independent installation");
            // A snapshot predating the management state must not make an
            // already installed independent profile look like a first install.
            var emptyProfile=new Manager(Path.Combine(fixture.FullName,"pre-management"));
            Directory.CreateDirectory(emptyProfile.Root);
            File.WriteAllText(emptyProfile.Safe("rime_ice.schema.yaml"),"schema: fixture");
            var old=emptyProfile.Backup();
            File.Copy(old,Path.Combine(manager.Backups,"legacy.zip"));
            Thread.Sleep(20);
            manager.Restore(Path.Combine(manager.Backups,"legacy.zip"));
            if(!manager.Installed)throw new Exception("Legacy snapshot lost installation state");
            Directory.CreateDirectory(Path.GetDirectoryName(manager.Schema)!);
            File.WriteAllText(manager.Schema,"grammar:\n  language: wanxiang-lts-zh-hans\n");
            File.WriteAllBytes(manager.Safe(Model),[]);
            if(manager.SmartNow||!manager.ModelConfigured||manager.ModelValidForStatus())
                throw new Exception("An empty model was reported as valid");
            // The installer creates a different disposable staged Manager for
            // every attempt. It must resume from the same persistent cache.
            string cache=manager.ModelCacheHome;
            string partial=Path.Combine(cache,Model+".partial");
            File.WriteAllBytes(partial,[1,2]);
            for(int attempt=0;attempt<2;attempt++){
                var stage=new Manager(Path.Combine(fixture.FullName,"stage-"+attempt)){ModelCacheHome=cache};
                using var stopped=new StopModelRequest();
                using var client=new HttpClient(stopped);
                try{stage.DownloadModel(client).GetAwaiter().GetResult();throw new Exception("Unexpected fake download success");}
                catch(InvalidOperationException e)when(e.Message=="Fixture stops before fetching any real data"){}
                if(stopped.Calls!=1||stopped.RangeOffset!=2||!File.ReadAllBytes(partial).SequenceEqual(new byte[]{1,2}))
                    throw new Exception("Installer did not resume from persistent cache");
            }
            File.AppendAllText("check.log","PASS reset and restore state, preset ownership, corrupt model status and shared installer cache\n");
        }finally{fixture.Delete(true);}
    }
}

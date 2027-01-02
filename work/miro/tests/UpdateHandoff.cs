using System.IO;
using System.Security.Cryptography;
using System.Text.Json;

namespace Miro;

public sealed partial class Manager {
    internal static void VerifyUpdateHandoff(){
        void Check(bool condition,string message){if(!condition)throw new Exception("Update handoff: "+message);}
        Check(TryReadUpdateHandoff(["--apply-release","11","--foreground"],out int parent,out bool background,_=>throw new Exception())&&parent==11&&!background,
            "explicit foreground");
        Check(TryReadUpdateHandoff(["--apply-release","12","--background"],out parent,out background,_=>throw new Exception())&&parent==12&&background,
            "explicit background");
        Check(TryReadUpdateHandoff(["--apply-release","13"],out parent,out background,pid=>pid==13)&&background,"old scheduled handoff");
        Check(TryReadUpdateHandoff(["--apply-release","14"],out parent,out background,out bool ambiguous,_=>false)&&!background&&!ambiguous,"old manual handoff");
        Check(TryReadUpdateHandoff(["--apply-release","14"],out parent,out background,out ambiguous,_=>null)&&!background&&ambiguous,"old parent disappeared: only this mode may infer from stale approval");
        Check(TryReadUpdateHandoff(["--apply-release","14","--foreground"],out parent,out background,out ambiguous,_=>null)&&!background&&!ambiguous,"explicit manual always wins");
        Check(!TryReadUpdateHandoff(["--apply-release","0"],out _,out _,_=>false)&&
            !TryReadUpdateHandoff(["--apply-release","13","--silent"],out _,out _,_=>false),"invalid handoff rejected");
        Check(IsBackgroundCommand("\"C:\\Program Files\\MiroPinyin\\MiroPinyin.exe\" --check-background")&&
            !IsBackgroundCommand("\"C:\\Program Files\\MiroPinyin\\MiroPinyin.exe\" --updates")&&
            !IsBackgroundCommand("MiroPinyin.exe --check-background-extra"),"legacy task flag is exact");
        var now=DateTime.UtcNow;
        Check(!IsStaleLegacyConsent(now.AddSeconds(-20),now)&&IsStaleLegacyConsent(now.AddMinutes(-5),now),
            "old manual consent refresh distinguishes scheduled retry after parent exits");

        int installs=0,defers=0,stops=0;
        string InstallFixture(){installs++;return "done";}
        void Defer()=>defers++;
        void Stop()=>stops++;
        var held=AttemptUpdate(()=>"held TIP",InstallFixture,Defer,Stop);
        Check(held.Disposition==UpdateDisposition.Deferred&&held.Message=="held TIP"&&installs==0&&defers==1&&stops==0,"held client retains approval without installing");
        var completed=AttemptUpdate(()=>null,InstallFixture,Defer,Stop);
        Check(completed.Disposition==UpdateDisposition.Installed&&installs==1&&defers==1&&stops==0,"retry installs after release");
        int scans=0;
        var raced=AttemptUpdate(()=>++scans==1?null:"started composing",()=>throw new IOException("busy"),Defer,Stop);
        Check(raced.Disposition==UpdateDisposition.Deferred&&defers==2&&stops==0,"late blocker retains approval");
        var failed=AttemptUpdate(()=>null,()=>throw new IOException("disk error"),Defer,Stop);
        Check(failed.Disposition==UpdateDisposition.Failed&&failed.Message.Contains("disk error")&&stops==1,"unexpected failure stops scheduled retry");
        var unknown=AttemptUpdate(()=>throw new InvalidDataException("bad protocol"),InstallFixture,Defer,Stop);
        Check(unknown.Disposition==UpdateDisposition.Failed&&installs==1&&stops==2,"unknown target compatibility fails closed");

        Check(AcceptedProtocols("""{"protocol":2}""").SetEquals([2]),"old manifest only accepts its own protocol");
        Check(AcceptedProtocols("""{"protocol":2,"acceptedClientProtocols":[1,2]}""").SetEquals([1,2]),"explicit manifest compatibility");
        var accepted=new HashSet<int>{1,2};
        var target=new Version(1,6,4);
        bool compatible(int protocol,string version)=>CompatibleHeldClient(accepted,protocol,version+"-0123456789ABCDEF",target);
        Check(compatible(1,"1.6.0")&&compatible(1,"1.6.2")&&compatible(2,"1.6.3")&&compatible(2,"1.6.4"),"native proven client build ranges");
        Check(!compatible(1,"1.5.0")&&!compatible(1,"1.6.3")&&!compatible(2,"1.6.2")&&!compatible(2,"1.6.5")&&
            !compatible(0,"1.6.4")&&!compatible(2,"01.6.4")&&!compatible(2,"1.6.1024"),"unknown, mismatched and future client builds block");
        Check(!CompatibleHeldClient([2],1,"1.6.2-0123456789ABCDEF",target),"legacy not accepted unless manifest explicitly opts in");
        foreach(var bad in new[]{
            """{"protocol":2,"acceptedClientProtocols":[1]}""",
            """{"protocol":2,"acceptedClientProtocols":[0,2]}""",
            """{"protocol":2,"acceptedClientProtocols":[2,2]}""",
            """{"protocol":2,"acceptedClientProtocols":["1",2]}""",
            """{"protocol":2,"acceptedClientProtocols":2}""",
            """{"protocol":2,"protocol":1}""",
            """{"protocol":2,"acceptedClientProtocols":[2],"acceptedClientProtocols":[1,2]}"""
        }){
            try{AcceptedProtocols(bad);throw new Exception("Unsafe protocol list accepted");}
            catch(InvalidDataException){}
        }
        var dir=Directory.CreateTempSubdirectory("Miro-Test-handoff-").FullName;
        Check(InstalledClientProtocol(dir)==0,"missing client protocol remains unknown");
        File.WriteAllText(Path.Combine(dir,"runtime.json"),"{broken");
        Check(InstalledClientProtocol(dir)==0,"invalid client protocol remains unknown");

        // A signed target may be the same version as a running preview. Its
        // cached self is reusable only in the already approved activation.
        using var key=ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var manager=new Manager(dir){releaseKey=Convert.ToBase64String(key.ExportSubjectPublicKeyInfo()),installedVersion=VersionText};
        void Seed(string version){
            var path=Path.Combine(manager.Cache,version);
            Directory.CreateDirectory(path);
            var asset=Path.Combine(path,Asset);
            File.WriteAllText(asset,"test");
            byte[] body=JsonSerializer.SerializeToUtf8Bytes(new Manifest(Project,version,Asset,new FileInfo(asset).Length,Hash(asset)));
            File.WriteAllBytes(Path.Combine(path,"release.json"),body);
            File.WriteAllBytes(Path.Combine(path,"release.sig"),key.SignData(body,HashAlgorithmName.SHA256));
        }
        Seed(VersionText);
        if(!Preview)Check(manager.LoadCached(VersionText)==null,"stable same version cannot be installed without approved self");
        manager.ApprovedSelfHandoff=true;
        Check(manager.AwaitingReleaseActivation&&manager.LoadCached(VersionText)!=null,"approved same-version target can retry");
        Check(manager.CachedVersionForStatus()==VersionText,"approved target retains its exact cache without ready marker");
        Put(manager.CachedVersion,"0.0.1");
        Check(manager.CachedVersionForStatus()==VersionText,"ready marker cannot redirect pending target");
        Seed("0.0.1");
        Check(manager.LoadCached("0.0.1")==null,"approved self cannot authorize downgrade");
        File.AppendAllText(Path.Combine(manager.Cache,VersionText,Asset),"!");
        Check(manager.LoadCached(VersionText)==null,"retry still verifies downloaded bytes");
        File.AppendAllText("check.log","PASS foreground/background update handoff, guarded wait and retry, signed self cache, protocol list validation\n");
    }
}

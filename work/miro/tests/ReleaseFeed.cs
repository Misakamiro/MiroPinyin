using System.IO;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text.Json;

namespace Miro;

public sealed partial class Manager {
    // Only the disposable --test manager gets this transport and disposable key.
    sealed class TestRelease(Manifest manifest,byte[] body,byte[] signature):HttpMessageHandler {
        public int Downloads,Checks;
        public bool NoStable,MissingManifest;
        public HttpStatusCode? Failure;
        public byte[]? ManifestOverride;
        public bool Offline;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,CancellationToken token){
            token.ThrowIfCancellationRequested();
            if(Offline)throw new HttpRequestException("offline");
            var url=request.RequestUri!.AbsoluteUri;
            HttpContent file;
            if(url==LatestReleaseUrl+"/download/release.json"){
                Checks++;
                if(Failure is {} status)return Task.FromResult(new HttpResponseMessage(status));
                if(NoStable||MissingManifest)return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
                file=new ByteArrayContent(ManifestOverride??body);
            }else if(url==LatestReleaseUrl){
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK){
                    RequestMessage=new HttpRequestMessage(HttpMethod.Get,NoStable?
                        "https://github.com/"+Project+"/releases":
                        "https://github.com/"+Project+"/releases/tag/v"+manifest.Version)
                });
            }else if(url==DownloadUrl(manifest.Version,"release.sig"))file=new ByteArrayContent(signature);
            else if(url==DownloadUrl(manifest.Version,Asset)){
                Downloads++;
                file=new StreamContent(File.OpenRead(Self));
            }else throw new Exception("Unexpected release request");
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK){Content=file});
        }
    }

    async Task TestReleaseFlow(){
        if(!Testing)throw new InvalidOperationException();
        using var key=ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var file=new Manifest(Project,VersionText,Asset,new FileInfo(Self).Length,BuildHash.Value);
        var body=JsonSerializer.SerializeToUtf8Bytes(file);
        var signature=key.SignData(body,HashAlgorithmName.SHA256);
        if(ReleasePageUrl(file.Version)!=$"https://github.com/{Project}/releases/tag/v{file.Version}")
            throw new Exception("Unexpected release notes destination");
        try{ReleasePageUrl("../unsafe");throw new Exception("Unsafe release notes URL");}
        catch(InvalidDataException){}
        using var source=new TestRelease(file,body,signature);
        using var http=new HttpClient(source);
        var sandbox=new Manager(Directory.CreateTempSubdirectory("Miro-Test-feed-").FullName){
            releaseClient=http, releaseKey=Convert.ToBase64String(key.ExportSubjectPublicKeyInfo()),
            installedVersion="1.5.0"
        };
        var none=CancellationToken.None;
        source.NoStable=true;
        await sandbox.CheckSoftware(none);
        if(sandbox.available!=null)throw new Exception("Prerelease offered");
        source.NoStable=false;
        source.MissingManifest=true;
        try{await sandbox.CheckDaily(()=>true);throw new Exception("Missing release asset accepted as no update");}
        catch(HttpRequestException e)when(e.StatusCode==HttpStatusCode.NotFound){}
        source.MissingManifest=false;
        foreach(var status in new[]{HttpStatusCode.Forbidden,HttpStatusCode.TooManyRequests}){
            source.Failure=status;
            try{await sandbox.CheckDaily(()=>true);throw new Exception("Rate limit accepted as no update");}
            catch(HttpRequestException e)when(e.StatusCode==status){}
            if(sandbox.available!=null||File.Exists(sandbox.LastCheck))throw new Exception("Rate limit suppressed retry");
        }
        source.Failure=null;
        source.Offline=true;
        try{await sandbox.CheckDaily(()=>true);throw new Exception("Offline update accepted");}
        catch(HttpRequestException){}
        if(File.Exists(sandbox.LastCheck))throw new Exception("Offline check suppressed next retry");
        source.Offline=false;
        source.ManifestOverride=JsonSerializer.SerializeToUtf8Bytes(file with{Version="../unsafe"});
        try{await sandbox.CheckSoftware(none);throw new Exception("Unsafe manifest version accepted");}
        catch(InvalidDataException){}
        source.ManifestOverride=null;
        await sandbox.CheckSoftware(none);
        if(sandbox.available?.File!=file||source.Downloads!=0)throw new Exception("Check must not install or download the EXE");
        if(await sandbox.CheckDaily(()=>false)!=null||source.Downloads!=0||File.Exists(sandbox.LastCheck))
            throw new Exception("Busy desktop downloaded or suppressed retry");
        if(await sandbox.CheckDaily(()=>true)!=VersionText||source.Downloads!=1)
            throw new Exception("Silent staging or reminder missing");
        var checks=source.Checks;
        if(await sandbox.CheckDaily(()=>true)!=null||source.Checks!=checks)
            throw new Exception("Duplicate daily release check");
        File.SetLastWriteTimeUtc(sandbox.LastCheck,DateTime.UtcNow.AddHours(-25));
        if(await sandbox.CheckDaily(()=>true)!=null||source.Checks!=checks+1||source.Downloads!=1)
            throw new Exception("Next day repeated transfer or reminder");
        File.AppendAllText("check.log","PASS daily update, offline retry, busy deferral, next-day cache and reminder deduplication\n");
        var cached=Path.Combine(sandbox.Cache,VersionText,Asset);
        if(File.Exists(sandbox.Consent)||File.Exists(sandbox.State)||sandbox.LoadCached(VersionText)?.File!=file)
            throw new Exception("No consent must mean no install");
        await sandbox.StageSoftware(sandbox.available!,none);
        if(source.Downloads!=1)throw new Exception("Duplicate transfer");
        if(ParseVersion(VersionText)>new Version(1,6,0)){
            sandbox.installedVersion="1.6.0";
            await sandbox.CheckSoftware(none);
            if(sandbox.available?.File!=file)throw new Exception("Standalone A to B not offered");
        }
        signature[0]^=1;
        try{await sandbox.CheckSoftware(none);throw new Exception("Bad signature accepted");}
        catch(InvalidDataException){}
        var oldVersion=sandbox.installedVersion;
        sandbox.installedVersion=VersionText;
        try{await sandbox.CheckSoftware(none);throw new Exception("Unsigned same-version result accepted");}
        catch(InvalidDataException){}
        signature[0]^=1;
        await sandbox.CheckSoftware(none);
        if((sandbox.available!=null)!=Preview)throw new Exception("Verified same-version result has wrong upgrade eligibility");
        sandbox.installedVersion=oldVersion;
        File.AppendAllText(cached,"!");
        if(sandbox.LoadCached(VersionText)!=null)throw new Exception("Changed cached file accepted");
        CleanUpdate(Path.GetDirectoryName(cached)!);
        File.AppendAllText("check.log","PASS simulated latest from 1.5.0"+(sandbox.installedVersion=="1.5.0"?"":" and "+sandbox.installedVersion)+" to "+VersionText+
            ": static manifest, absent/missing assets, 403/429, offline, prerelease, verify, stage, postpone, reuse, tamper rejection\n");
    }
}

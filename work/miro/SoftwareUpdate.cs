using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Miro;

public sealed partial class Manager {
    const string Project="Misakamiro/MiroPinyin",Asset="MiroPinyin.exe";
    const long MaxAsset=512L*1024*1024;
    static readonly string[] ManagedScripts=["miro","miro_next","miro_memory","miro_rank","miro_assist","miro_lattice","miro_gc"];
    internal static string VersionText=>typeof(Manager).Assembly.GetName().Version!.ToString(3);
    static readonly bool Preview=typeof(Manager).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
        .Any(x=>x.Key=="ReleaseChannel"&&x.Value=="preview");
    internal static string DisplayVersion=>Preview?VersionText+" 测试版":VersionText;
    static bool CanUpgrade(string version,bool preview){
        int cmp=ParseVersion(version).CompareTo(ParseVersion(VersionText));
        return cmp>0 || (cmp==0&&preview);
    }
    static string? PublicKey=>typeof(Manager).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>().FirstOrDefault(x=>x.Key=="UpdatePublicKey")?.Value;
    record Manifest(string Project,string Version,string Asset,long Size,string Sha256);
    record Release(Manifest File,byte[] Body,byte[] Signature);
    record UpdateProgress(string message,double? percent,bool cancelable,bool busy=true);
    volatile UpdateProgress softwareState=new("正在连接 GitHub",null,true);
    Task<object>? work;
    CancellationTokenSource? cancelSoftware;
    Release? available;
    string? staged;
    internal bool ExitForUpdate { get; private set; }
    internal bool Updating=>work!=null;

    static Version ParseVersion(string value) {
        if(!Regex.IsMatch(value,@"\A[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}\z")||!Version.TryParse(value,out var v)||v.ToString(3)!=value)
            throw new InvalidDataException("正式版版本号无效。");
        return v;
    }
    static Manifest VerifyManifest(byte[] body,byte[] signature,string tag,string? key) {
        if(string.IsNullOrEmpty(key))throw new InvalidDataException("此构建未配置发布公钥，无法验证新版。");
        using var verifier=ECDsa.Create();
        verifier.ImportSubjectPublicKeyInfo(Convert.FromBase64String(key),out _);
        if(verifier.KeySize!=256||!verifier.VerifyData(body,signature,HashAlgorithmName.SHA256))throw new InvalidDataException("发布签名不正确，已停止更新。");
        var m=JsonSerializer.Deserialize<Manifest>(body);
        if(m==null||m.Project!=Project||m.Asset!=Asset||"v"+m.Version!=tag||m.Size is <=0 or > MaxAsset||
           !Regex.IsMatch(m.Sha256??"",@"\A[0-9a-fA-F]{64}\z")||!CanUpgrade(m.Version,Preview))
            throw new InvalidDataException("更新清单不匹配或不是较新版本。");
        return m;
    }
    static string DownloadUrl(string version,string name)=>$"https://github.com/{Project}/releases/download/v{version}/{name}";
    static async Task<HttpResponseMessage> OpenRelease(string url,CancellationToken token) {
        using var req=new HttpRequestMessage(HttpMethod.Get,url);
        req.Headers.UserAgent.ParseAdd("MiroPinyin/"+VersionText);
        return await Net.SendAsync(req,HttpCompletionOption.ResponseHeadersRead,token);
    }
    static async Task<byte[]> SmallFile(string url,int limit,CancellationToken token) {
        using var response=await OpenRelease(url,token);
        response.EnsureSuccessStatusCode();
        await response.Content.LoadIntoBufferAsync(limit,token);
        return await response.Content.ReadAsByteArrayAsync(token);
    }
    async Task<object> CheckSoftware(CancellationToken token) {
        available=null;
        using var response=await OpenRelease($"https://api.github.com/repos/{Project}/releases/latest",token);
        if(response.StatusCode==HttpStatusCode.NotFound)return new {message="暂未找到可用的正式版。"};
        response.EnsureSuccessStatusCode();
        await response.Content.LoadIntoBufferAsync(1024*1024,token);
        using var doc=JsonDocument.Parse(await response.Content.ReadAsByteArrayAsync(token));
        var json=doc.RootElement;
        var tag=json.GetProperty("tag_name").GetString()??"";
        if(json.GetProperty("draft").GetBoolean()||json.GetProperty("prerelease").GetBoolean()||!tag.StartsWith('v'))return new {message="暂未找到可用的正式版。"};
        if(!CanUpgrade(tag[1..],Preview))return new {message="当前已是最新版本。"};
        var body=await SmallFile(DownloadUrl(tag[1..],"release.json"),4096,token);
        var sig=await SmallFile(DownloadUrl(tag[1..],"release.sig"),128,token);
        var manifest=VerifyManifest(body,sig,tag,PublicKey);
        var notes=json.GetProperty("body").GetString()??"";
        notes=notes[..Math.Min(notes.Length,6000)];
        available=new(manifest,body,sig);
        return new {available=true,version=manifest.Version,size=manifest.Size,notes};
    }
    static void VerifyFile(string path,Manifest m) {
        if(new FileInfo(path).Length!=m.Size||!string.Equals(Hash(path),m.Sha256,StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("下载文件校验失败，已保留原程序。");
    }
    async Task<object> StageSoftware(Release release,CancellationToken token) {
        var dir=Directory.CreateTempSubdirectory("Miro-Update-").FullName;
        var m=release.File;
        try {
            string path=Path.Combine(dir,"next.exe");
            using var response=await OpenRelease(DownloadUrl(m.Version,m.Asset),token);
            response.EnsureSuccessStatusCode();
            await using(var src=await response.Content.ReadAsStreamAsync(token))
            await using(var file=new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None,131072,true)) {
                byte[] block=new byte[131072];
                int count;
                while((count=await src.ReadAsync(block,token))>0) {
                    if(file.Position+count>m.Size)throw new InvalidDataException("文件超过发行清单声明的大小。");
                    await file.WriteAsync(block.AsMemory(0,count),token);
                    softwareState=new($"正在下载 {file.Position/1048576d:F1} / {m.Size/1048576d:F1} MiB",100d*file.Position/m.Size,true);
                }
            }
            token.ThrowIfCancellationRequested();
            softwareState=new("正在校验下载内容",null,false);
            VerifyFile(path,m);
            var version=FileVersionInfo.GetVersionInfo(path);
            if($"{version.FileMajorPart}.{version.FileMinorPart}.{version.FileBuildPart}"!=m.Version)throw new InvalidDataException("程序版本与发行清单不一致。");
            File.Copy(Self,Path.Combine(dir,"helper.exe"));
            File.WriteAllBytes(Path.Combine(dir,"release.json"),release.Body);
            File.WriteAllBytes(Path.Combine(dir,"release.sig"),release.Signature);
            staged=dir;
            return new {restart=true};
        }catch{CleanUpdate(dir);throw;}
    }
    static void CleanUpdate(string dir){
        foreach(var name in new[]{"next.exe","helper.exe","release.json","release.sig"})File.Delete(Path.Combine(dir,name));
        Directory.Delete(dir);
    }
    static Process Launch(string file,params string[] args) {
        var info=new ProcessStartInfo(file){UseShellExecute=false,WorkingDirectory=Path.GetDirectoryName(file)!};
        foreach(var arg in args)info.ArgumentList.Add(arg);
        return Process.Start(info)??throw new IOException("无法启动更新程序。");
    }
    internal object Software(string action) {
        if(Testing)throw new InvalidOperationException();
        if(action=="progress"||action=="cancel"){
            if(work==null)throw new InvalidOperationException();
            if(action=="cancel"&&softwareState.cancelable)cancelSoftware?.Cancel();
            if(!work.IsCompleted)return softwareState;
            try{return work.GetAwaiter().GetResult();}
            catch(OperationCanceledException){return new {cancelled=true,message="下载已取消或连接超时。"};}
            finally{work=null;cancelSoftware?.Dispose();cancelSoftware=null;}
        }
        if(work!=null)throw new InvalidOperationException("正在更新软件。");
        if(action=="restart"&&staged!=null&&available!=null){
            using var helper=Launch(Path.Combine(staged,"helper.exe"),"--replace-software",Environment.ProcessId.ToString(),Self,available.File.Version);
            ExitForUpdate=true;
            return new {ok=true};
        }
        if(action!="check"&&(action!="install"||available==null))throw new InvalidOperationException("请先检查更新。");
        cancelSoftware=new(TimeSpan.FromMinutes(action=="check"?1:20));
        softwareState=new("正在连接 GitHub",null,true);
        work=action=="check"?CheckSoftware(cancelSoftware.Token):StageSoftware(available!,cancelSoftware.Token);
        return softwareState;
    }
    static void ReplaceCopies(string source,IEnumerable<string> targets,Manifest manifest,Action verify) {
        var saved=new Stack<(string path,string backup)>();
        try {
            foreach(var target in targets.Distinct(StringComparer.OrdinalIgnoreCase)) {
                var file=new FileInfo(target);
                if(!file.Exists||file.Attributes.HasFlag(FileAttributes.ReparsePoint)||file.IsReadOnly)throw new IOException("无法替换目标程序："+target);
                string temp=target+"."+Guid.NewGuid().ToString("N"),backup=temp+".bak";
                try {
                    File.Copy(source,temp);
                    VerifyFile(temp,manifest);
                    File.Replace(temp,target,backup);
                    saved.Push((target,backup));
                }finally{File.Delete(temp);}
            }
            verify();
        }catch{
            while(saved.TryPop(out var part))File.Replace(part.backup,part.path,null);
            throw;
        }
        foreach(var part in saved)try{File.Delete(part.backup);}catch(IOException){}
    }
    internal static int ReplaceSoftware(string[] args) {
        if(args.Length!=4||Path.GetFileName(Self)!="helper.exe")return 2;
        var dir=Path.GetDirectoryName(Self)!;
        if(!Path.GetFileName(dir).StartsWith("Miro-Update-")||!Path.IsPathFullyQualified(args[2]))return 2;
        var target=args[2];
        if(Hash(target)!=Hash(Self))return 2;
        try {
            using var parent=Process.GetProcessById(int.Parse(args[1]));
            if(!parent.WaitForExit(30000))return 3;
        }catch(ArgumentException){}
        try {
            using var mutex=new Mutex(true,@"Local\MiroPinyin.Manager",out var own);
            if(!own)throw new IOException("设置程序仍在使用。");
            var m=VerifyManifest(File.ReadAllBytes(Path.Combine(dir,"release.json")),File.ReadAllBytes(Path.Combine(dir,"release.sig")),"v"+args[3],PublicKey);
            var file=Path.Combine(dir,"next.exe");
            VerifyFile(file,m);
            var manager=new Manager();
            var targets=new List<string>{target};
            if(File.Exists(manager.Stable)){
                var stable=FileVersionInfo.GetVersionInfo(manager.Stable);
                if(new Version(stable.FileMajorPart,stable.FileMinorPart,stable.FileBuildPart)>ParseVersion(m.Version))throw new IOException("后台程序已是更高版本。");
                targets.Add(manager.Stable);
            }
            ReplaceCopies(file,targets,m,()=>{
                using var verify=Launch(target,"--verify-software",m.Version);
                verify.WaitForExit();
                if(verify.ExitCode!=0)throw new IOException("新版自检或智能配置升级失败。");
            });
        }catch(Exception e){
            System.Windows.MessageBox.Show("更新未完成："+e.Message,"Miro 拼音");
            return 4;
        }finally{
            if(File.Exists(target))Launch(target,"--updated",Environment.ProcessId.ToString(),dir).Dispose();
        }
        return 0;
    }
    internal static void FinishUpdate(string[] args){
        if(args.Length!=3)return;
        var dir=Path.GetFullPath(args[2]);
        if(!string.Equals(Path.GetDirectoryName(dir),Path.TrimEndingDirectorySeparator(Path.GetTempPath()),StringComparison.OrdinalIgnoreCase)||
           !Path.GetFileName(dir).StartsWith("Miro-Update-")||!Directory.Exists(dir)||File.GetAttributes(dir).HasFlag(FileAttributes.ReparsePoint))return;
        try{using var helper=Process.GetProcessById(int.Parse(args[1]));if(!helper.WaitForExit(5000))return;}catch(ArgumentException){}
        try{CleanUpdate(dir);}catch(IOException){}
    }
    internal static int VerifyUpgrade(string[] args) {
        if(args.Length!=2||args[1]!=VersionText||Preview)return 2;
        var manager=new Manager();
        using var zip=Resource();
        if(zip.GetEntry("lua/miro_lattice.lua")==null||typeof(Manager).Assembly.GetManifestResourceInfo("MiroUI.exe")==null)return 3;
        var options=manager.Load();
        if(!manager.Installed||!options.Ice||!options.Smart)return 0;
        manager.Detect();
        if(!manager.Ready||!manager.SmartNow)return 4;
        var backup=manager.Backup(true);
        var files=ManagedScripts.Select(x=>"lua/"+x+".lua").Append("miro_rank.tsv").Append(Lexicon).Append("rime_ice.custom.yaml");
        var added=files.Where(x=>!File.Exists(manager.Safe(x))).ToList();
        try{
            foreach(var key in ManagedScripts){var name="lua/"+key+".lua";Put(manager.Safe(name),Text(zip,name));}
            Put(manager.Safe("miro_rank.tsv"),string.Join("\n",Text(zip,"miro_rank.tsv").Split('\n').Where(s=>s.Contains('\t')&&options.Groups.Contains(s.Split('\t')[0])).Select(s=>s[(s.IndexOf('\t')+1)..])));
            var patch=ReadPatch(manager.Safe("rime_ice.custom.yaml"));
            const string hook="engine/processors/@before 0";
            if(patch[hook]!=null&&patch[hook]!.ToString()!="lua_processor@*miro_next")throw new InvalidDataException("自定义按键处理器冲突。");
            patch[hook]="lua_processor@*miro_next";
            patch["miro/predict"]=options.Predict;
            manager.ConfigureCollection(patch,true);
            Put(manager.Safe("rime_ice.custom.yaml"),Patch(patch));
            manager.BuildLexicon();manager.Deploy();
            if(!manager.SmartNow||!File.ReadAllText(manager.Schema).Contains("lua_filter@*miro_rank"))throw new IOException();
            manager.Note("已更新至 "+VersionText+"，智能配置已升级。");
            return 0;
        }catch{
            foreach(var key in added)File.Delete(manager.Safe(key));
            manager.ExtractSnapshot(backup);manager.Deploy();return 5;
        }
    }
    internal static void TestSoftware(string dir) {
        var requested=Environment.GetEnvironmentVariable("MIRO_UPDATE_PUBLIC_KEY");
        if(!string.IsNullOrEmpty(requested)&&requested!=PublicKey)throw new InvalidDataException("Missing public key in EXE");
        using var signing=ECDsa.Create(ECCurve.NamedCurves.nistP256);
        if(!CanUpgrade(VersionText,true)||CanUpgrade(VersionText,false)||
           CanUpgrade("0.0.1",true)||CanUpgrade("0.0.1",false)||!CanUpgrade("99.1.3",false))
            throw new InvalidDataException("Incorrect preview/stable update ordering");
        var pub=Convert.ToBase64String(signing.ExportSubjectPublicKeyInfo());
        var next=Path.Combine(dir,"next.test");File.WriteAllText(next,"new");
        var manifest=new Manifest(Project,"99.1.3",Asset,3,Hash(next));
        var bytes=JsonSerializer.SerializeToUtf8Bytes(manifest);
        var signature=signing.SignData(bytes,HashAlgorithmName.SHA256);
        VerifyManifest(bytes,signature,"v99.1.3",pub);
        var same=JsonSerializer.SerializeToUtf8Bytes(manifest with {Version=VersionText});
        var sameSignature=signing.SignData(same,HashAlgorithmName.SHA256);
        if(Preview)VerifyManifest(same,sameSignature,"v"+VersionText,pub);
        else{
            try{VerifyManifest(same,sameSignature,"v"+VersionText,pub);throw new Exception("stable reinstall accepted");}
            catch(InvalidDataException){}
        }
        var downgrade=JsonSerializer.SerializeToUtf8Bytes(manifest with {Version="0.1.0"});
        try{
            VerifyManifest(downgrade,signing.SignData(downgrade,HashAlgorithmName.SHA256),"v0.1.0",pub);
            throw new Exception("downgrade accepted");
        }catch(InvalidDataException){}
        signature[0]^=1;
        try{VerifyManifest(bytes,signature,"v99.1.3",pub);throw new Exception("tampered signature accepted");}catch(InvalidDataException){}
        var targets=new[]{"user.test","stable.test"}.Select(p=>Path.Combine(dir,p)).ToArray();
        var server=Hash(next);
        var client=Convert.ToHexString(SHA256.HashData(bytes));
        Put(Path.Combine(dir,WindowReceipt),server+"\n"+client+"\n");
        if(!MatchesInstalledPair(dir,server,client)||MatchesInstalledPair(dir,client,server)||
           MatchesInstalledPair(dir,server,server)||MatchesInstalledPair(dir,client,client))
            throw new Exception("native component pair validation failed");
        File.Delete(Path.Combine(dir,WindowReceipt));
        if(MatchesInstalledPair(dir,server,client))throw new Exception("unknown native build accepted");
        foreach(var path in targets)File.WriteAllText(path,"old");
        using(var locked=new FileStream(targets[1],FileMode.Open,FileAccess.Read,FileShare.None)){
            try{ReplaceCopies(next,targets,manifest,()=>{});throw new Exception("locked file replaced");}
            catch(IOException){}
        }
        if(targets.Any(p=>File.ReadAllText(p)!="old"))throw new Exception("rollback of in-use copy failed");
        try{ReplaceCopies(next,targets,manifest,()=>throw new InvalidDataException());throw new Exception("missing rollback");}catch(InvalidDataException){}
        if(targets.Any(p=>File.ReadAllText(p)!="old"))throw new Exception("software rollback failed");
        ReplaceCopies(next,targets,manifest,()=>{});
        if(targets.Any(p=>File.ReadAllText(p)!="new"))throw new Exception("software update failed");
        File.AppendAllText(next,"!");
        try{VerifyFile(next,manifest);throw new Exception("bad size accepted");}catch(InvalidDataException){}
    }
}

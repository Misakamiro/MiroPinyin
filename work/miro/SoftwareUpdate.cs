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
    const string LatestReleaseUrl="https://github.com/"+Project+"/releases/latest";
    internal static string VersionText=>typeof(Manager).Assembly.GetName().Version!.ToString(3);
    internal static readonly bool Preview=typeof(Manager).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
        .Any(x=>x.Key=="ReleaseChannel"&&x.Value=="preview");
    internal static string DisplayVersion=>Preview?VersionText+" 测试版":VersionText;
    static bool CanUpgrade(string version,bool preview,string? current=null){
        int cmp=ParseVersion(version).CompareTo(ParseVersion(current??VersionText));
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
    HttpClient releaseClient=Net;
    string? releaseKey=PublicKey;
    string installedVersion=VersionText;
    string? staged;
    string Cache=>Path.Combine(Home,"packages");
    string CachedVersion=>Path.Combine(Cache,"ready");
    string LastCheck=>Path.Combine(Home,"checked-release");
    string Consent=>Path.Combine(Home,"activate-later");
    internal bool ShowUpdates;
    internal bool LegacyUpgrade;
    internal string? PendingUpdateMessage;
    bool ApprovedSelfHandoff;
    internal bool AwaitingReleaseActivation=>ApprovedSelfHandoff&&NeedsInstall;
    internal string ActualInstalledVersion {
        get {
            if(Testing)return installedVersion;
            if(File.Exists(Journal)){
                var phase=ReadPhase();
                if(!phase.Committed&&phase.Previous!="")return ParseVersion(phase.Previous.Split('-')[0]).ToString(3);
            }
            return Ready?ParseVersion(Path.GetFileName(Bin).Split('-')[0]).ToString(3):installedVersion;
        }
    }
    internal string InstalledDisplayVersion=>Ready&&Path.GetFileName(Bin)==RuntimeId&&!File.Exists(Journal)?DisplayVersion:
        Ready?ActualInstalledVersion:DisplayVersion;
    internal bool NeedsInstall=>SetupDetached||!Installed||!Enhanced||Path.GetFileName(Bin)!=RuntimeId||File.Exists(Journal);

    internal bool ExitForUpdate { get; private set; }
    internal bool Updating=>work!=null;

    static Version ParseVersion(string value) {
        if(!Regex.IsMatch(value,@"\A[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}\z")||!Version.TryParse(value,out var v)||v.ToString(3)!=value)
            throw new InvalidDataException("正式版版本号无效。");
        return v;
    }
    static Manifest VerifyManifest(byte[] body,byte[] signature,string tag,string? key,bool selfCheck=false,string? current=null,bool allowAnyVersion=false) {
        if(string.IsNullOrEmpty(key))throw new InvalidDataException("此构建未配置发布公钥，无法验证新版。");
        using var verifier=ECDsa.Create();
        verifier.ImportSubjectPublicKeyInfo(Convert.FromBase64String(key),out _);
        if(verifier.KeySize!=256||!verifier.VerifyData(body,signature,HashAlgorithmName.SHA256))throw new InvalidDataException("发布签名不正确，已停止更新。");
        var m=JsonSerializer.Deserialize<Manifest>(body);
        if(m==null||m.Project!=Project||m.Asset!=Asset||m.Version==null||"v"+m.Version!=tag||m.Size is <=0 or > MaxAsset||
           !Regex.IsMatch(m.Sha256??"",@"\A[0-9a-fA-F]{64}\z"))
            throw new InvalidDataException("更新清单不匹配或不是较新版本。");
        ParseVersion(m.Version);
        if(selfCheck?m.Version!=VersionText:!allowAnyVersion&&!CanUpgrade(m.Version,Preview,current))
            throw new InvalidDataException("更新清单不是较新版本。");
        return m;
    }
    static string ReleasePageUrl(string version){
        ParseVersion(version);
        return $"https://github.com/{Project}/releases/tag/v{version}";
    }
    static string DownloadUrl(string version,string name)=>$"https://github.com/{Project}/releases/download/v{version}/{name}";
    async Task<HttpResponseMessage> OpenRelease(string url,CancellationToken token) {
        using var req=new HttpRequestMessage(HttpMethod.Get,url);
        req.Headers.UserAgent.ParseAdd("MiroPinyin/"+VersionText);
        return await releaseClient.SendAsync(req,HttpCompletionOption.ResponseHeadersRead,token);
    }
    static void EnsureReleaseSuccess(HttpResponseMessage response) {
        if(response.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.TooManyRequests){
            var retry=response.Headers.RetryAfter;
            var seconds=retry?.Delta??(retry?.Date is {} date?date-DateTimeOffset.UtcNow:null);
            string wait=seconds is {} duration&&duration.TotalSeconds>0?
                $"请在约 {Math.Ceiling(duration.TotalSeconds)} 秒后重试。":"请稍后重试，或前往官方发布页直接下载。";
            throw new HttpRequestException($"GitHub 暂时拒绝或限制更新请求（HTTP {(int)response.StatusCode}）。"+wait,null,response.StatusCode);
        }
        response.EnsureSuccessStatusCode();
    }
    static async Task<byte[]> ReadSmallResponse(HttpResponseMessage response,int limit,CancellationToken token) {
        EnsureReleaseSuccess(response);
        await response.Content.LoadIntoBufferAsync(limit,token);
        return await response.Content.ReadAsByteArrayAsync(token);
    }
    async Task<byte[]> SmallFile(string url,int limit,CancellationToken token) {
        using var response=await OpenRelease(url,token);
        if(response.StatusCode==HttpStatusCode.NotFound)throw new HttpRequestException("正式版缺少更新签名附件（HTTP 404），请稍后重试。",null,response.StatusCode);
        return await ReadSmallResponse(response,limit,token);
    }
    async Task<object> CheckSoftware(CancellationToken token) {
        available=null;
        staged=null;
        // The public release asset URL avoids the anonymous GitHub REST API
        // quota. GitHub's latest route excludes drafts and prereleases.
        using var response=await OpenRelease(LatestReleaseUrl+"/download/release.json",token);
        if(response.StatusCode==HttpStatusCode.NotFound){
            // A 404 on an asset alone does not establish that there is no
            // release; a published release may be missing its update files.
            using var page=await OpenRelease(LatestReleaseUrl,token);
            EnsureReleaseSuccess(page);
            var final=page.RequestMessage?.RequestUri;
            if(final is {Scheme:"https",Host:"github.com"}&&
               final.AbsolutePath.TrimEnd('/').Equals("/"+Project+"/releases",StringComparison.OrdinalIgnoreCase))
                return new {message="暂未找到可用的正式版。"};
            throw new HttpRequestException("无法找到正式版更新清单（HTTP 404）。请前往官方发布页确认附件是否已发布，稍后重试。",null,HttpStatusCode.NotFound);
        }
        var body=await ReadSmallResponse(response,4096,token);
        var hint=JsonSerializer.Deserialize<Manifest>(body);
        // The unsigned version is only a strictly validated locator for a
        // tag-specific signature; never report an update result until verified.
        if(hint?.Version==null)throw new InvalidDataException("正式版更新清单缺少版本号。");
        ParseVersion(hint.Version);
        var tag="v"+hint.Version;
        var sig=await SmallFile(DownloadUrl(hint.Version,"release.sig"),128,token);
        var manifest=VerifyManifest(body,sig,tag,releaseKey,current:ActualInstalledVersion,allowAnyVersion:true);
        if(!CanUpgrade(manifest.Version,Preview,ActualInstalledVersion))
            return new {message=ParseVersion(manifest.Version)<ParseVersion(ActualInstalledVersion)?"已安装版本高于当前正式版。":"当前已是最新版本。"};
        string notes="详情请见官方发布说明："+ReleasePageUrl(manifest.Version);
        available=new(manifest,body,sig);
        return new {available=true,version=manifest.Version,size=manifest.Size,notes};
    }
    static void VerifyFile(string path,Manifest m) {
        if(new FileInfo(path).Length!=m.Size||!string.Equals(Hash(path),m.Sha256,StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("下载文件校验失败，已保留原程序。");
    }
    async Task<object> StageSoftware(Release release,CancellationToken token) {
        var m=release.File;
        var dest=Path.Combine(Cache,m.Version);
        if(LoadCached(m.Version) is {} valid && valid.File==m){
            Put(CachedVersion,m.Version);
            staged=dest;
            return new {restart=true};
        }
        if(IsTargetCachedSelf(m))throw new InvalidDataException("当前下载包已变化，请关闭设置中心后重新下载安装。");
        Directory.CreateDirectory(Cache);
        var dir=Path.Combine(Cache,Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        try {
            string path=Path.Combine(dir,Asset);
            using var response=await OpenRelease(DownloadUrl(m.Version,m.Asset),token);
            EnsureReleaseSuccess(response);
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
            File.WriteAllBytes(Path.Combine(dir,"release.json"),release.Body);
            File.WriteAllBytes(Path.Combine(dir,"release.sig"),release.Signature);
            if(Directory.Exists(dest))Directory.Move(dest,dest+".invalid-"+Guid.NewGuid().ToString("N"));
            Directory.Move(dir,dest);
            Put(CachedVersion,m.Version);
            staged=dest;
            return new {restart=true};
        }catch{if(Directory.Exists(dir))CleanUpdate(dir);throw;}
    }
    static void CleanUpdate(string dir){
        foreach(var name in new[]{Asset,"next.exe","helper.exe","release.json","release.sig"})File.Delete(Path.Combine(dir,name));
        Directory.Delete(dir);
    }
    // New launchers supply an explicit intent. Released older managers only
    // sent the parent PID; detect their scheduled command while still alive.
    // If it cannot be identified, prefer a visible, non-modal handoff.
    internal static bool TryReadUpdateHandoff(string[] args,out int parentId,out bool background,Func<int,bool?>? legacyMode=null)=>
        TryReadUpdateHandoff(args,out parentId,out background,out _,legacyMode);
    internal static bool TryReadUpdateHandoff(string[] args,out int parentId,out bool background,out bool legacyAmbiguous,Func<int,bool?>? legacyMode=null){
        parentId=0;background=false;legacyAmbiguous=false;
        if(args.Length is <2 or >3||args[0]!="--apply-release"||!int.TryParse(args[1],out parentId)||parentId<=0)return false;
        if(args.Length==3){
            if(args[2] is not ("--foreground" or "--background"))return false;
            background=args[2]=="--background";
        }else{
            bool? legacy=(legacyMode??LegacyBackgroundParent)(parentId);
            background=legacy==true;
            legacyAmbiguous=legacy==null;
        }
        return true;
    }
    // Released manual updaters replace activate-later immediately before
    // starting the child; their scheduled retries only read it. If the old
    // parent has already exited before WMI can identify it, the unchanged
    // older approval provides a second conservative background hint.
    internal bool LegacyConsentLooksBackground(){
        try{return File.Exists(Consent)&&File.ReadAllText(Consent)==VersionText&&
            IsStaleLegacyConsent(File.GetLastWriteTimeUtc(Consent),DateTime.UtcNow);}
        catch(Exception e)when(e is IOException or UnauthorizedAccessException){return false;}
    }
    static bool IsStaleLegacyConsent(DateTime modified,DateTime now)=>now-modified>TimeSpan.FromMinutes(2);
    static bool IsBackgroundCommand(string? command)=>
        Regex.IsMatch(command??"",@"(?:^|\s)""?--check-background""?(?=\s|$)");
    static bool? LegacyBackgroundParent(int parentId){
        try{
            using var parent=Process.GetProcessById(parentId);
            var expected=parent.MainModule?.FileName;
            if(expected==null||!Path.GetFileName(expected).Equals(Asset,StringComparison.OrdinalIgnoreCase))return null;
            // WMI is queried for this one known updater process only. Do not
            // retain or expose its command line; merely match its task flag.
            return Task.Run<bool?>(()=>{
                var type=Type.GetTypeFromProgID("WbemScripting.SWbemLocator");
                if(type==null)return null;
                dynamic locator=Activator.CreateInstance(type)!;
                dynamic service=locator.ConnectServer(".", @"root\cimv2");
                dynamic rows=service.ExecQuery("SELECT ExecutablePath, CommandLine FROM Win32_Process WHERE ProcessId="+parentId);
                foreach(dynamic row in rows){
                    string? image=row.ExecutablePath as string;
                    if(!string.Equals(image,expected,StringComparison.OrdinalIgnoreCase))return null;
                    string? command=row.CommandLine as string;
                    return command==null?null:IsBackgroundCommand(command);
                }
                return null;
            }).WaitAsync(TimeSpan.FromSeconds(2)).GetAwaiter().GetResult();
        }catch{
            // This is merely a compatibility hint for old launch arguments;
            // failure to classify never blocks the verified handoff itself.
            return null;
        }
    }
    static Process Launch(string file,params string[] args) {
        var info=new ProcessStartInfo(file){UseShellExecute=false,WorkingDirectory=Path.GetDirectoryName(file)!};
        foreach(var arg in args)info.ArgumentList.Add(arg);
        return Process.Start(info)??throw new IOException("无法启动更新程序。");
    }
    internal object Software(string action) {
        if(Testing)throw new InvalidOperationException();
        if(SetupDetached)throw new InvalidOperationException("Miro 拼音已停用，请先重新安装。");
        if(action=="progress"||action=="cancel"){
            if(work==null)throw new InvalidOperationException();
            if(action=="cancel"&&softwareState.cancelable)cancelSoftware?.Cancel();
            if(!work.IsCompleted)return softwareState;
            try{return work.GetAwaiter().GetResult();}
            catch(OperationCanceledException){return new {cancelled=true,message="下载已取消或连接超时。"};}
            finally{work=null;cancelSoftware?.Dispose();cancelSoftware=null;}
        }
        if(work!=null)throw new InvalidOperationException("正在更新软件。");
        if(action=="notes"){
            if(available==null)throw new InvalidOperationException("请先检查更新。");
            Open(ReleasePageUrl(available.File.Version));
            return new {ok=true};
        }
        if(action=="restart"&&staged!=null&&available!=null){
            if(staged!=Path.Combine(Cache,available.File.Version)||LoadCached(available.File.Version)?.File!=available.File)
                throw new InvalidDataException("下载文件已变化，请重新检查更新。");
            Put(Consent,available.File.Version);
            // Only the target package knows its accepted client protocols.
            // If this is the already-running target, we can explain a block
            // here; otherwise the signed target performs its own guard.
            string? blocked=Composing()? "请先完成或取消正在输入的拼音，再重试安装。" :
                IsTargetCachedSelf(available.File)?UpdateBlocker(Bin):null;
            if(blocked!=null){
                PendingUpdateMessage=blocked;
                return new {deferred=true,version=available.File.Version,installedVersion=ActualInstalledVersion,reason=blocked};
            }
            LaunchCached(available.File,background:false);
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
    internal static bool FinishUpdate(string[] args){
        if(args.Length!=3||Preview||!int.TryParse(args[1],out var pid))return false;
        var dir=Path.GetFullPath(args[2]);
        if(!string.Equals(Path.GetDirectoryName(dir),Path.TrimEndingDirectorySeparator(Path.GetTempPath()),StringComparison.OrdinalIgnoreCase)||
           !Path.GetFileName(dir).StartsWith("Miro-Update-")||!Directory.Exists(dir)||File.GetAttributes(dir).HasFlag(FileAttributes.ReparsePoint))return false;
        try{using var helper=Process.GetProcessById(pid);if(!helper.WaitForExit(30000))return false;}catch(ArgumentException){}
        var file=VerifyManifest(File.ReadAllBytes(Path.Combine(dir,"release.json")),
            File.ReadAllBytes(Path.Combine(dir,"release.sig")),"v"+VersionText,PublicKey,true);
        VerifyFile(Self,file);
        try{CleanUpdate(dir);}catch(IOException){}
        return true;
    }
    // v1.5.0 invokes this while holding Local\MiroPinyin.Manager. This is a
    // package self-check, not permission to edit the old Rime installation.
    internal static int VerifyUpgrade(string[] args) {
        if(args.Length!=2||args[1]!=VersionText||Preview||string.IsNullOrEmpty(PublicKey))return 2;
        var tmp=Directory.CreateTempSubdirectory("Miro-Test-verify-");
        try{
            ExtractRuntime(tmp.FullName);
            using var zip=Resource();
            if(zip.GetEntry("lua/miro_lattice.lua")==null||typeof(Manager).Assembly.GetManifestResourceInfo("MiroUI.exe")==null)return 3;
            // The old helper discards its .bak files on success. Preserve only
            // the known, published 1.5.0 binary, never an arbitrary neighbour.
            string saved=Path.Combine(LegacyHome,"recovery","1.5.0",Asset);
            if(!File.Exists(saved)){
                foreach(var f in Directory.EnumerateFiles(Path.GetDirectoryName(Self)!,Path.GetFileName(Self)+".*.bak")){
                    if(new FileInfo(f).Length!=117712376||Hash(f)!="7D54CF9C5950B7B021E4C97C8DF909E81B5DA86510E993DB1D8752146E54FDAB")continue;
                    Directory.CreateDirectory(Path.GetDirectoryName(saved)!);
                    File.Copy(f,saved);break;
                }
            }
            return 0;
        }finally{tmp.Delete(true);}
    }

    Release? LoadCached(string version){
        try{
            ParseVersion(version);
            var dir=Path.Combine(Cache,version);
            if(!Directory.Exists(dir)||File.GetAttributes(dir).HasFlag(FileAttributes.ReparsePoint))return null;
            byte[] body=File.ReadAllBytes(Path.Combine(dir,"release.json")),sig=File.ReadAllBytes(Path.Combine(dir,"release.sig"));
            // A stable target may replace an installed preview with the
            // same numeric version. Only this already-approved signed self
            // handoff may reuse that cache without treating it as a downgrade.
            bool sameApproved=AwaitingReleaseActivation&&version==VersionText&&version==ActualInstalledVersion;
            var m=VerifyManifest(body,sig,"v"+version,releaseKey,current:ActualInstalledVersion,allowAnyVersion:sameApproved);
            VerifyFile(Path.Combine(dir,Asset),m);
            return new(m,body,sig);
        }catch(Exception e)when(e is IOException or InvalidDataException or UnauthorizedAccessException or JsonException or CryptographicException or FormatException){
            return null;
        }
    }
    string? CachedVersionForStatus()=>AwaitingReleaseActivation?VersionText:
        File.Exists(CachedVersion)?File.ReadAllText(CachedVersion):null;
    internal object? CachedUpdate(){
        if(Testing||SetupDetached||CachedVersionForStatus() is not {} version)return null;
        var found=LoadCached(version);
        if(found==null)return null;
        available=found;
        bool approved=File.Exists(Consent)&&File.ReadAllText(Consent)==found.File.Version;
        bool pending=approved||PendingUpdateMessage!=null;
        return new {available=true,downloaded=true,approved,pending,version=found.File.Version,installedVersion=ActualInstalledVersion,
            size=found.File.Size,notes="已下载并校验，确认安装后自动保留设置。",
            reason=PendingUpdateMessage??(approved?"等待输入结束或需要关闭的应用正常退出后重试。无需重新下载。":null)};
    }
    bool IsTargetCachedSelf(Manifest m)=>VersionText==m.Version&&Self.Equals(Path.Combine(Cache,m.Version,Asset),StringComparison.OrdinalIgnoreCase);
    void LaunchCached(Manifest m,bool background){
        var file=Path.Combine(Cache,m.Version,Asset);
        using var held=File.Open(file,FileMode.Open,FileAccess.Read,FileShare.Read);
        VerifyFile(file,m);
        using var process=Launch(file,"--apply-release",Environment.ProcessId.ToString(),background?"--background":"--foreground");
    }
    static bool IdleForDownload(){
        var input=new LastInput{Size=8};
        return SHQueryUserNotificationState(out int state)==0&&state==5&&GetLastInputInfo(ref input)
            &&unchecked((uint)Environment.TickCount-input.Tick)>=60000&&!Composing();
    }
    internal async Task<string?> BackgroundCheck(){
        if(Testing||SetupDetached||!Installed||!Ready||string.IsNullOrEmpty(PublicKey)||!IdleForDownload()||File.Exists(Journal))return null;
        if(File.Exists(Consent)&&!IncompatibleClients(Bin)&&LoadCached(File.ReadAllText(Consent)) is {} approved){
            LaunchCached(approved.File,background:true);
            return null;
        }
        return await CheckDaily(IdleForDownload);
    }
    async Task<string?> CheckDaily(Func<bool> canDownload){
        if(File.Exists(LastCheck)&&File.GetLastWriteTimeUtc(LastCheck).AddDays(1)>DateTime.UtcNow)return null;
        using var timeout=new CancellationTokenSource(TimeSpan.FromMinutes(1));
        await CheckSoftware(timeout.Token);
        if(available!=null){
            if(!canDownload())return null;
            using var download=new CancellationTokenSource(TimeSpan.FromMinutes(20));
            await StageSoftware(available,download.Token);
        }
        Put(LastCheck,DateTime.UtcNow.ToString("O"));
        if(available==null)return null;
        string notified=Path.Combine(Home,"notified-release");
        if(File.Exists(notified)&&File.ReadAllText(notified)==available.File.Version)return null;
        Put(notified,available.File.Version);
        return available.File.Version;
    }
    internal static void NotifyReady(string version){
        using var icon=new System.Windows.Forms.NotifyIcon{
            Icon=System.Drawing.Icon.ExtractAssociatedIcon(Self),
            Text="Miro 拼音",Visible=true
        };
        using var timeout=new System.Windows.Forms.Timer{Interval=15000};
        icon.BalloonTipClicked+=(_,_)=>{Launch(Self,"--updates").Dispose();System.Windows.Forms.Application.ExitThread();};
        timeout.Tick+=(_,_)=>System.Windows.Forms.Application.ExitThread();
        timeout.Start();
        icon.ShowBalloonTip(10000,"Miro 拼音 "+version,"新版已下载并校验，点击查看并确认安装。",System.Windows.Forms.ToolTipIcon.Info);
        System.Windows.Forms.Application.Run();
    }
    internal bool ApprovedPackage(){
        if(Preview||SetupDetached||!File.Exists(Consent)||File.ReadAllText(Consent)!=VersionText)return false;
        var dir=Path.Combine(Cache,VersionText);
        if(!Self.Equals(Path.Combine(dir,Asset),StringComparison.OrdinalIgnoreCase))return false;
        var m=VerifyManifest(File.ReadAllBytes(Path.Combine(dir,"release.json")),File.ReadAllBytes(Path.Combine(dir,"release.sig")),"v"+VersionText,PublicKey,true);
        VerifyFile(Self,m);
        ApprovedSelfHandoff=true;
        return true;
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

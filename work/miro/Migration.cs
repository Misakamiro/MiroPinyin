using System.Diagnostics;
using System.IO;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace Miro;

public sealed partial class Manager {
    static string LegacyData=>Registry.GetValue(@"HKEY_CURRENT_USER\Software\Rime\Weasel","RimeUserDir",null) as string
        ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),"Rime");
    internal bool HasPendingActivation=>File.Exists(Journal);
    string Journal=>Path.Combine(Home,"activation.json");
    string ParentDir=>Path.GetDirectoryName(Root)!;
    string Staging(string id)=>Path.Combine(ParentDir,"Miro-Test-"+Guid.ParseExact(id,"N").ToString("N"));
    record Activation(string Id,string Target,string Previous,bool HadData,bool HadOptions,bool Committed=false,Legacy? LegacyBefore=null);
    void Record(Activation phase)=>Put(Journal,JsonSerializer.Serialize(phase));
    Activation ReadPhase()=>JsonSerializer.Deserialize<Activation>(File.ReadAllText(Journal))!;
    string PendingHint(){
        if(Testing)return "";
        if(File.Exists(Journal))return "上次切换尚未完成，请恢复后继续。";
        if(File.Exists(Consent))return "更新已准备好，等待输入结束或旧应用退出后切换。";
        if(Installed&&Ready&&Path.GetFileName(Bin)!=RuntimeId)
            return "更新会保留现有设置、词库和学习记录。"+(LegacyRetryNeeded()?"更新后将重试停用旧小狼毫及旧词库任务，可能需要再次确认管理员权限。":"");
        var hint=Installed?OldClientHint():"";
        if(CanRestoreLegacy&&ReadLegacy() is {Pending:true,Restoring:false})
            return hint+"旧输入法未完全停用。可在「更新」中修复更新任务，或在「备份与帮助」中恢复小狼毫。";
        return hint;
    }

    // Keep LevelDB completely out of preflight, including its changing file
    // list. The engine can compact tables and rotate its WAL while we build.
    static Dictionary<string,(long Size,long Modified)> Inventory(string source,bool learning=false){
        var entries=new Dictionary<string,(long,long)>(StringComparer.OrdinalIgnoreCase);
        if(!Directory.Exists(source))return entries;
        if(!Path.IsPathFullyQualified(source)||File.GetAttributes(source).HasFlag(FileAttributes.ReparsePoint))
            throw new IOException("无法确认旧输入法数据目录。");
        void Visit(DirectoryInfo dir,bool top){
            foreach(var f in dir.GetFileSystemInfos()){
                if(top){
                    bool learned=f is DirectoryInfo
                        ? f.Name.EndsWith(".userdb",StringComparison.OrdinalIgnoreCase)
                        : f.Name.ToLowerInvariant() is "miro_choices.stats" or "miro_words.tsv" or "user.yaml";
                    if(learned!=learning)continue;
                }
                if(f is DirectoryInfo sub){
                    if(top&&(f.Name is "build" or "sync" or "log" or "logs" or "backup"))continue;
                    if(top&&f.Name is not ("cn_dicts" or "en_dicts" or "opencc" or "lua" or "custom" or "dicts")&&
                       !f.Name.EndsWith(".userdb",StringComparison.OrdinalIgnoreCase))continue;
                    if(f.Attributes.HasFlag(FileAttributes.ReparsePoint))throw new IOException("用户词库含目录链接，已保留原目录。");
                    Visit(sub,false);continue;
                }
                var file=(FileInfo)f;
                if(file.Name is "LOCK" or "LOG" or "LOG.old" or "miro_choices.stats.lock" or "installation.yaml" or Lexicon)continue;
                if(top && !file.Name.Equals("miro_choices.stats",StringComparison.OrdinalIgnoreCase) && file.Name!=Model &&
                   file.Extension.ToLowerInvariant() is not (".yaml" or ".txt" or ".tsv" or ".lua" or ".json" or ".db" or ".gram"))continue;
                if(file.Attributes.HasFlag(FileAttributes.ReparsePoint))throw new IOException("用户文件包含链接，已中止迁移。");
                var name=Path.GetRelativePath(source,file.FullName);
                entries.Add(name,(file.Length,file.LastWriteTimeUtc.Ticks));
            }
        }
        if(learning&&File.Exists(Path.Combine(source,"miro_choices.stats.pending")))throw new IOException("正在保存学习记录，请稍后重试。");
        Visit(new DirectoryInfo(source),true);
        return entries;
    }
    static bool SameFiles(Dictionary<string,(long,long)> before,Dictionary<string,(long,long)> after)=>
        before.Count==after.Count&&before.All(x=>after.TryGetValue(x.Key,out var item)&&item==x.Value);
    static void CopyInput(string source,string destination,IEnumerable<string> names,FileShare share=FileShare.ReadWrite|FileShare.Delete){
        Directory.CreateDirectory(destination);
        foreach(var name in names){
            var target=Path.Combine(destination,name);
            Directory.CreateDirectory(Path.GetDirectoryName(target)!);
            using var input=new FileStream(Path.Combine(source,name),FileMode.Open,FileAccess.Read,share);
            using var output=new FileStream(target,FileMode.CreateNew,FileAccess.Write,FileShare.None);
            input.CopyTo(output);
        }
    }

    async Task<Manager> PrepareInput(string stage,string source,string optionsFile,Options initial,
                                     Dictionary<string,(long,long)> snapshot){
        var next=new Manager(stage){Progress=Progress,Cancel=Cancel};
        Directory.CreateDirectory(next.Home);
        CopyInput(source,next.Root,snapshot.Keys);
        if(File.Exists(optionsFile))File.Copy(optionsFile,next.State);
        Options opt=next.Installed?next.Load():initial;
        if(next.Installed&&opt.Import&&!File.Exists(next.Safe("cn_dicts/miro_microsoft.dict.yaml")))
            throw new InvalidDataException("原来的微软迁移词表缺失，已保留原配置。");
        if(!opt.Ice&&!File.Exists(next.Safe("default.custom.yaml")))
            throw new InvalidDataException("首次安装需要可用的输入方案，请启用雾凇拼音。");
        var docs=next.Documents();
        await next.Apply(opt,docs,docs.DeepClone().AsObject());
        if(snapshot.ContainsKey(Catalog)&&Hash(Path.Combine(source,Catalog))!=Hash(next.Safe(Catalog)))
            throw new IOException("迁移前后个人词库不一致，已保留原配置。");
        return next;
    }

    static Dictionary<string,(long,long)> CopyLearning(string source,Manager next,bool legacy){
        if(!next.Testing||Path.GetFullPath(source).Equals(next.Root,StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("学习数据只能复制到独立暂存目录。");
        var closed=Inventory(source,learning:true);
        // /deploy writes a new last_build_time into the disposable user.yaml.
        // Keep the original schema selection and options when migrating.
        if(closed.ContainsKey("user.yaml")&&File.Exists(next.Safe("user.yaml")))File.Delete(next.Safe("user.yaml"));
        try{
            CopyInput(source,next.Root,closed.Keys,FileShare.Read);
        }catch(IOException ex)when((ex.HResult&0xffff) is 32 or 33){
            throw new IOException(legacy?"小狼毫仍在使用旧词频库。请退出小狼毫后重试，无需删除文件。":
                "词频库尚未释放，已暂停更新。请稍后重试，无需删除文件。",ex);
        }
        if(!SameFiles(closed,Inventory(source,learning:true)))
            throw new IOException("复制期间学习记录发生变化，已暂停更新。");
        foreach(var file in new[]{"miro_choices.stats","miro_words.tsv"}){
            if(closed.ContainsKey(file)&&Hash(Path.Combine(source,file))!=Hash(next.Safe(file)))
                throw new IOException("迁移前后学习记录不一致，已保留原数据。");
        }
        return closed;
    }

    static void CheckStagedInput(Manager next){
        CompileIsolated(next.Bin,next.Root);
        var opt=next.Load();
        if(!File.Exists(next.Safe("build/default.yaml"))||!File.Exists(next.Safe("build/weasel.yaml"))||
           opt.Ice&&(!File.Exists(next.Schema)||next.SmartNow!=opt.Smart||
           File.ReadAllText(next.Schema).Contains("lua_filter@*miro_rank")!=opt.Smart))
            throw new InvalidDataException("未能编译匹配的输入方案。");
        if(!opt.Ice)return;
        // Use a disposable user directory even for a real installation.
        var probe=Directory.CreateTempSubdirectory("Miro-Test-probe-");
        try{
            var data=Path.Combine(probe.FullName,"data");
            CopyInput(next.Root,data,Inventory(next.Root).Keys);
            CopyInput(next.Root,data,Directory.EnumerateFiles(next.Safe("build"),"*",SearchOption.AllDirectories)
                .Select(path=>Path.GetRelativePath(next.Root,path)));
            if(File.Exists(next.Safe(Lexicon)))File.Copy(next.Safe(Lexicon),Path.Combine(data,Lexicon));
            CompileIsolated(next.Bin,data,"/probe");
        }finally{probe.Delete(true);}
    }

    void SwapInput(Activation phase){
        string stage=Staging(phase.Id);
        Directory.CreateDirectory(Home);
        if(phase.HadData)Directory.Move(Root,Path.Combine(stage,"prior"));
        Directory.Move(Path.Combine(stage,"data"),Root);
        if(phase.HadOptions)File.Copy(State,Path.Combine(stage,"prior.json"));
        Put(State,File.ReadAllText(Path.Combine(stage,"MiroPinyin","options.json")));
    }
    void RestoreInput(Activation phase){
        var stage=Staging(phase.Id);
        var prior=Path.Combine(stage,"prior");
        if(Directory.Exists(prior)||!phase.HadData&&!Directory.Exists(Path.Combine(stage,"data"))){
            if(Directory.Exists(Root))Directory.Move(Root,Path.Combine(stage,"unconfirmed"));
            if(Directory.Exists(prior))Directory.Move(prior,Root);
        }
        var state=Path.Combine(stage,"prior.json");
        if(File.Exists(state))Put(State,File.ReadAllText(state));
        else if(!phase.HadOptions)File.Delete(State);
    }

    void CompleteActivation(Activation phase){
        if(phase.LegacyBefore!=null&&!File.Exists(LegacyFile))
            Put(LegacyFile,JsonSerializer.Serialize(phase.LegacyBefore));
        File.Delete(Consent);
        File.Delete(Journal);
    }
    internal void RecoverActivation(){
        if(!File.Exists(Journal))return;
        var phase=ReadPhase();
        if(phase.Committed){
            if(!Testing){Detect();if(Ready)StartCore(Bin);}
            CompleteActivation(phase);
            if(!Testing&&Ready){
                try{RetrySchedule();}catch(Exception e){Note("启动或更新任务待修复。"+e.Message);}
            }
            return;
        }
        if(!Testing){
            if(phase.LegacyBefore!=null)ResumeLegacy(phase.LegacyBefore);
            EnsureIdle();
            Detect();
            if(Bin!=""&&Path.GetFileName(Bin)==phase.Target){
                StopCore(Bin);
                if(phase.Target!=phase.Previous){
                    if(phase.Target!=RuntimeId)throw new IOException("请使用上次安装的程序恢复组件。");
                    if(phase.Previous==""&&Ready)Exec(Deployer,"/disable-miro");
                    Elevate("--revert-runtime");
                }
            }else if(Bin!=""&&Path.GetFileName(Bin)!=phase.Previous)
                throw new IOException("安装版本已变化，已保留恢复数据。");
        }
        RestoreInput(phase);
        if(!Testing){
            Detect();
            if(phase.Previous!=""&&Ready&&phase.HadOptions)StartCore(Bin);
        }
        File.Delete(Journal);
    }

    internal bool RedirectToInstalled(Mutex mutex){
        if(!Ready||!File.Exists(Stable)||Self.Equals(Stable,StringComparison.OrdinalIgnoreCase))return false;
        var active=ParseVersion(Path.GetFileName(Bin).Split('-')[0]);
        if(active<ParseVersion(VersionText)||(active==ParseVersion(VersionText)&&Path.GetFileName(Bin)!=RuntimeId))return false;
        // Drop the caller's mutex before opening the installed manager.
        mutex.ReleaseMutex();
        using var child=Launch(Stable,ShowUpdates?["--updates"]:[]);
        return true;
    }
    internal bool TryAcceptUpdate(){
        if(Composing()||IncompatibleClients(Bin)){
            if(!LegacyUpgrade)Put(Consent,VersionText);
            return false;
        }
        try{
            Install(new Options{Smart=false}).GetAwaiter().GetResult();
            return true;
        }catch(Exception e){
            File.Delete(Consent);
            System.Windows.MessageBox.Show("更新未完成，已保留恢复数据。\n"+e.Message,"Miro 拼音");
            return true;
        }
    }

    internal async Task<string> Install(Options initial){
        if(Testing)throw new InvalidOperationException("测试环境不能更改系统注册。");
        RecoverActivation();
        EnsureIdle();
        Detect();
        var first=!Installed;
        if(!first&&!Directory.Exists(Root))throw new IOException("独立版用户目录缺失，请先恢复原数据。");
        var source=first?LegacyData:Root;
        var optionsFile=first?Path.Combine(LegacyHome,"options.json"):State;
        if(first&&Directory.Exists(Root)&&Directory.EnumerateFileSystemEntries(Root).Any())
            throw new IOException("独立目录中已有未识别的数据，已保留原文件。");
        if(first&&File.Exists(optionsFile)&&!Directory.Exists(source))throw new IOException("未找到原用户数据目录。");
        if(!Path.IsPathFullyQualified(source)||first&&(Path.GetFullPath(source).StartsWith(ParentDir+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase)||
           Path.TrimEndingDirectorySeparator(Path.GetFullPath(source)).Equals(ParentDir,StringComparison.OrdinalIgnoreCase)))
            throw new IOException("原用户目录与目标目录冲突。");
        if(IncompatibleClients(Bin))throw new IOException("请在使用旧输入组件的应用自然退出后重试。");
        if(Ready&&ParseVersion(Path.GetFileName(Bin).Split('-')[0])>ParseVersion(VersionText))
            throw new IOException("已安装的版本较新，请打开已安装的 Miro 拼音。");

        var phase=new Activation(Guid.NewGuid().ToString("N"),RuntimeId,Path.GetFileName(Bin),Directory.Exists(Root),Installed);
        var stage=Staging(phase.Id);
        Directory.CreateDirectory(stage);
        Progress("准备独立输入法","校验引擎、个人词库与配置",null,false);
        try{
            var before=Inventory(source);
            var next=await PrepareInput(stage,source,optionsFile,initial,before);
            ExtractRuntime(next.Bin);
            Progress("验证输入方案","正在检查词典、候选和上屏",null,false);
            CheckStagedInput(next);
            EnsureIdle();
            if(!SameFiles(before,Inventory(source)))throw new IOException("准备期间词库有更新，请在输入结束后重试。");
            Directory.CreateDirectory(Home);
            Record(phase);
            string priorBin=Bin;
            if(phase.Previous!=RuntimeId){
                Progress("注册 Miro 拼音","请查看 Windows 权限提示",null,false);
                Elevate("--register-runtime");
            }
            Detect();
            if(!Enhanced||Path.GetFileName(Bin)!=RuntimeId)
                throw new IOException("Windows 未能启用独立输入法。");
            // The TSF reconnect path checks this same mutex before it can
            // relaunch MiroServer. Hold it until the new server is ready.
            using var switching=new Mutex(false,@"Local\MiroPinyin.ExclusiveDeploy",out bool exclusive);
            if(!exclusive)throw new IOException("输入法正在部署，稍后重试。");
            EnsureIdle();
            Progress("切换输入组件","正在保存最近的学习记录。",null,false);
            // The original TSF checks this mutex before relaunching Weasel.
            // Persist the running state before /q, including on power loss.
            bool legacyExclusive=true;
            using var gate=first?new Mutex(false,@"Local\WeaselDeployerExclusiveMutex",out legacyExclusive):null;
            if(!legacyExclusive)throw new IOException("小狼毫正在部署，请稍后重试。");
            if(first&&CaptureLegacy() is {} old){
                phase=phase with {LegacyBefore=old};
                Record(phase);
                PauseLegacy(old);
            }
            if(priorBin!="")StopCore(priorBin);
            CopyLearning(source,next,legacy:first);
            if(!SameFiles(before,Inventory(source)))
                throw new IOException("迁移期间源词库发生变化，请稍后重试。");
            SwapInput(phase);
            StartCore(Bin);
            if(Exec(Deployer,"/enable-miro")!=0)throw new IOException("未能在 Windows 输入法列表中启用 Miro 拼音。");
            Record(phase with {Committed=true});
            CompleteActivation(phase);
        }catch{
            RecoverActivation();
            throw;
        }finally{
            // Only remove the disposable staging files we created. A prior or
            // unconfirmed data directory is a recovery copy, never scratch.
            if(!File.Exists(Journal)){
                foreach(var leaf in new[]{"runtime","MiroPinyin","data"}){
                    var scratch=Path.Combine(stage,leaf);
                    if(Directory.Exists(scratch))try{Directory.Delete(scratch,true);}catch(IOException){}catch(UnauthorizedAccessException){}
                }
            }
        }
        string message=first?"Miro 拼音已安装并启用。使用 Win + 空格切换到 Miro 拼音。":"Miro 拼音已更新，已保留原有设置、词库和学习记录。";
        try{
            string original=Path.Combine(Home,"original.zip");
            if(!File.Exists(original))File.Copy(Backup(true),original);
        }catch(Exception e){message+="\n首次配置备份未完成。"+e.Message;}
        try{RetrySchedule();}catch(Exception e){message+="\n启动或更新任务待修复。"+e.Message;}
        message+=RetryLegacy(first);
        Note(message);
        return message;
    }
}

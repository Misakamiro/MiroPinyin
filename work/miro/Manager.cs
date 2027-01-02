using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Net.Http;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using System.Runtime.InteropServices;

namespace Miro;

public class Options {
    public bool Ice {get;set;} = true;
    public bool Smart {get;set;} = true;
    public bool Predict {get;set;} = true;
    public bool Remember {get;set;} = true;
    public bool Skin {get;set;} = true;
    public bool Mixed {get;set;} = true;
    public bool Games {get;set;} = true;
    public bool Coding {get;set;} = true;
    public bool Emoji {get;set;}
    public bool Right {get;set;} = true;
    public bool Import {get;set;}
    public int Font {get;set;}=11;
    public int Count {get;set;}=7;
    public int Gap {get;set;}=39;
    public int Radius {get;set;}=8;
    public int Theme {get;set;}
    public int Days {get;set;}=7;
    public string Apps {get;set;}="";
    public List<string> Groups {get;set;}=Manager.Groups.Keys.ToList();
    public List<UserDictionary> Dictionaries {get;set;}=[];
    // Null identifies a pre-ownership-tracking configuration.
    public List<string>? ManagedAppPresets {get;set;}
}

public sealed partial class Manager {
    public static readonly Dictionary<string,string[]> Groups=new(){
        ["ai"]=["AI 与大模型","模型量化、智能体、向量检索、上下文与推理术语。"],
        ["dev"]=["程序开发","线程调度、依赖注入、调试、测试与软件工程。"],
        ["hardware"]=["电脑硬件","处理器、内存时序、电压、超频与散热。"],
        ["performance"]=["游戏性能","帧率、渲染延迟、着色器和显卡技术。"],
        ["windows"]=["Windows 系统","系统服务、驱动、显示缩放和窗口管理。"],
        ["anime"]=["二次元","动漫人物、番剧、声优及相关社区用语。"],
        ["game"]=["游戏","热门游戏、角色、抽卡和玩家常用术语。"],
        ["internet"]=["网络用语","弹幕、二创、网络热词与社区表达。"],
        ["general"]=["综合词组","日常对话、常见搭配与科学技术词汇。"]
    };
    public const string Model="wanxiang-lts-zh-hans.gram";
    const string ModelHash="F524299E34277883F36068EC2CD036BAC91D16656C39F66279C91408AA0A742B";
    const string LegacyModelHash="8FAF066988A00FDD31E0D80F231E0B8DB8EA78F3412B3214C700FD3EBB53AF0E";
    const string ModelUrl="https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/"+Model;
    static bool ValidModel(string file)=>File.Exists(file)&&(new FileInfo(file).Length switch {
        383997996=>Hash(file)==ModelHash,
        383924268=>Hash(file)==LegacyModelHash,
        _=>false
    });
    const string LegacyTask="MiroPinyin-Dictionaries";
    public static string Self=>Environment.ProcessPath!;
    static readonly HttpClient Net=new(){Timeout=TimeSpan.FromMinutes(20)};
    static readonly string[] Public=["cn_dicts/base.dict.yaml","cn_dicts/ext.dict.yaml","cn_dicts/tencent.dict.yaml","en_dicts/en.dict.yaml","en_dicts/en_ext.dict.yaml"];
    static readonly JsonSerializerOptions Json=new(){WriteIndented=true};
    public string Root, Home, Bin="";
    internal string ModelCacheHome {get;set;}
    public Action<string> Status=delegate{};
    public bool Offline=>Assembly.GetExecutingAssembly().GetManifestResourceNames().Contains("offline.zip");
    public bool Installed=>File.Exists(State);
    public string State=>Path.Combine(Home,"options.json");
    public string Backups=>Path.Combine(Home,"备份");
    public string Words=>Path.Combine(Root,"miro_words.tsv");
    public void ClearMiroChoices(){
        RemoveChoices(Revision(ReadChoices()),null,null);
        if(!Testing&&Ready)Deploy();
    }
    public string Log=>Path.Combine(Home,"updates.log");
    public string Deployer=>Path.Combine(Bin,"MiroDeployer.exe");
    public string Core=>Path.Combine(Bin,"MiroServer.exe");
    public bool Ready=>Bin.Length>0 && File.Exists(Deployer) && File.Exists(Core);
    public bool Testing;
    public Manager(string? sandbox=null){
        Testing=sandbox!=null;
        Root=Path.Combine(sandbox??Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),"MiroPinyin"),"data");
        Home=sandbox!=null?Path.Combine(sandbox,"MiroPinyin"):Path.Combine(LegacyHome,"Independent");
        ModelCacheHome=Home;
        Detect();
    }
    public void Detect(){
        Bin=Testing?Path.Combine(Path.GetDirectoryName(Root)!,"runtime"):ActiveDirectory();
    }
    public Options Load()=>Installed?JsonSerializer.Deserialize<Options>(File.ReadAllText(State))!:new();
    static ZipArchive Resource(string name="pack.zip")=>new(Assembly.GetExecutingAssembly().GetManifestResourceStream(name)!,ZipArchiveMode.Read);
    static string Text(ZipArchive z,string key){using var f=new StreamReader(z.GetEntry(key)!.Open());return f.ReadToEnd();}
    static string Hash(string path){using var f=File.OpenRead(path);return Convert.ToHexString(SHA256.HashData(f));}
    internal static bool BusyFile(Exception ex)=>
        (ex is IOException or UnauthorizedAccessException)&&(ex.HResult&0xffff) is 5 or 32 or 33;
    static void ReplaceStaged(string tmp,string dest){
        // A reader may briefly hold the existing file without delete sharing.
        for(int delay=20;;delay*=2){
            try{File.Move(tmp,dest,true);return;}
            catch(Exception ex)when(delay<=160&&BusyFile(ex)){Thread.Sleep(delay);}
        }
    }
    static void Put(string dest,string value){
        Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
        if(dest.EndsWith(".custom.yaml",StringComparison.OrdinalIgnoreCase)&&File.Exists(dest)){
            try{
                if(new FileInfo(dest).Length==Encoding.UTF8.GetByteCount(value)&&
                   File.ReadAllBytes(dest).AsSpan().SequenceEqual(Encoding.UTF8.GetBytes(value)))return;
            }catch(Exception ex)when(BusyFile(ex)){ /* Fall through to the bounded replacement. */ }
        }
        var tmp=dest+"."+Guid.NewGuid().ToString("N")+".tmp";
        try{
            File.WriteAllText(tmp,value,new UTF8Encoding(false));
            ReplaceStaged(tmp,dest);
        }finally{File.Delete(tmp);}
    }
    public static void Open(string link)=>Process.Start(new ProcessStartInfo(link){UseShellExecute=true});
    static int Exec(string path,params string[] args){
        var info=new ProcessStartInfo(path){UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=Path.GetDirectoryName(path)!};
        info.Environment.Remove("MIRO_STAGE_DATA");
        foreach(var a in args)info.ArgumentList.Add(a);
        using var p=Process.Start(info)!;
        if(!p.WaitForExit(180000)){
            if(!p.HasExited)p.Kill();
            p.WaitForExit();
            throw new TimeoutException("Miro 部署超过 3 分钟，请检查输入法状态后重试。");
        }
        return p.ExitCode;
    }
    public void Deploy(){
        if(Testing)return;
        EnsureIdle();
        if(!Ready || Exec(Deployer,"/deploy")!=0)throw new Exception("Miro 部署失败。");
        if(!File.Exists(Path.Combine(Root,"build","default.yaml")))throw new Exception("未生成有效配置。");
    }
    public void Note(string text){
        Directory.CreateDirectory(Home);
        File.AppendAllText(Log,$"{DateTime.Now:yyyy-MM-dd HH:mm:ss}  {text}\n");Status(text);
    }
    // A new snapshot explicitly marks absent favorites. Old archives have no
    // such evidence, so an omitted file in those archives remains ambiguous.
    const string WordsAbsentMarker="_miro_words_absent.v1";
    public string Backup(bool auto=false)=>BackupCore(auto,wordsLocked:false);
    string BackupLocked(bool auto=false)=>BackupCore(auto,wordsLocked:true);
    string BackupCore(bool auto,bool wordsLocked){
        Directory.CreateDirectory(Backups);
        var path=Path.Combine(Backups,(auto?"自动":"手动")+DateTime.Now.ToString("yyyyMMdd-HHmmss-fff")+".zip");
        var partial=path+"."+Guid.NewGuid().ToString("N")+".tmp";
        try{WriteBackup(partial,wordsLocked);File.Move(partial,path);}finally{File.Delete(partial);}
        if(auto)foreach(var old in Directory.GetFiles(Backups,"自动*.zip").OrderDescending().Skip(5))File.Delete(old);
        return path;
    }
    void WriteBackup(string path,bool wordsLocked){
        using(var z=ZipFile.Open(path,ZipArchiveMode.Create)){
            foreach(var part in new[]{"","cn_dicts","en_dicts","lua","opencc"}){
                var dir=Path.Combine(Root,part);
                if(!Directory.Exists(dir))continue;
                foreach(var f in Directory.EnumerateFiles(dir,"*",new EnumerationOptions{RecurseSubdirectories=part!="",AttributesToSkip=FileAttributes.ReparsePoint})){
                    var rel=Path.GetRelativePath(Root,f).Replace('\\','/');
                    if(part=="" && rel!=Lexicon && (!Regex.IsMatch(rel,@"\.(yaml|txt|tsv|lua)$")||rel is "installation.yaml" or "user.yaml"))continue;
                    if(string.Equals(f,Words,StringComparison.OrdinalIgnoreCase))continue;
                    Cancel.ThrowIfCancellationRequested();
                    z.CreateEntryFromFile(f,rel,CompressionLevel.Fastest);
                }
            }
            if(Installed)z.CreateEntryFromFile(State,"_state.json");
            // Snapshot just the favorites under the native/settings lock.
            // Do not hold this lock while compressing the large dictionaries,
            // or create a lock file in an otherwise empty pre-install profile.
            using var wordsGate=!wordsLocked&&Directory.Exists(Root)&&
                (Installed||Directory.EnumerateFileSystemEntries(Root).Any())?AcquireWords(Words):null;
            Cancel.ThrowIfCancellationRequested();
            FileAttributes? attributes;
            try{attributes=File.GetAttributes(Words);}
            catch(Exception e)when(e is FileNotFoundException or DirectoryNotFoundException){attributes=null;}
            // Missing is different from skipped or an invalid reparse point.
            // Only record absence when the OS confirms it.
            if(attributes==null)z.CreateEntry(WordsAbsentMarker);
            else if(!attributes.Value.HasFlag(FileAttributes.ReparsePoint)&&!attributes.Value.HasFlag(FileAttributes.Directory))
                z.CreateEntryFromFile(Words,Path.GetFileName(Words),CompressionLevel.Fastest);
        }
        using(var z=ZipFile.OpenRead(path))foreach(var e in z.Entries){Cancel.ThrowIfCancellationRequested();using var f=e.Open();f.CopyTo(Stream.Null);}
    }
    string Safe(string rel){
        var path=Path.GetFullPath(Path.Combine(Root,rel));
        if(!path.StartsWith(Path.TrimEndingDirectorySeparator(Root)+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase)||rel.Contains(':'))throw new Exception("备份路径异常");
        return path;
    }
    static bool IsWordsAbsentMarker(string name)=>string.Equals(name,WordsAbsentMarker,StringComparison.OrdinalIgnoreCase);
    string SnapshotTarget(string name)=>string.Equals(name,"_state.json",StringComparison.OrdinalIgnoreCase)?State:Safe(name);

    static void ExtractStaged(ZipArchiveEntry entry,string path){
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temporary=path+"."+Guid.NewGuid().ToString("N")+".tmp";
        try{entry.ExtractToFile(temporary,false);ReplaceStaged(temporary,path);}
        finally{File.Delete(temporary);}
    }

    // A restore transaction uses its already-verified pre-restore backup as
    // undo data. Restore only files actually changed by this operation, and
    // remove only files we created. In particular, never erase every file
    // missing from an old (possibly intentionally incomplete) archive.
    sealed class SnapshotUndo : IDisposable {
        readonly Manager manager;
        readonly ZipArchive before;
        readonly Dictionary<string,ZipArchiveEntry> previous=new(StringComparer.OrdinalIgnoreCase);
        readonly HashSet<string> recorded=new(StringComparer.OrdinalIgnoreCase);
        readonly List<string> changed=[];
        readonly List<string> addedDirectories=[];
        internal bool HasChanges=>changed.Count>0||addedDirectories.Count>0;

        internal SnapshotUndo(Manager manager,string backup){
            this.manager=manager;
            before=ZipFile.OpenRead(backup);
            try{
                foreach(var entry in before.Entries){
                    if(IsWordsAbsentMarker(entry.FullName))continue;
                    if(!previous.TryAdd(manager.SnapshotTarget(entry.FullName),entry))
                        throw new InvalidDataException("备份包含重复文件。");
                }
            }catch{before.Dispose();throw;}
        }
        void CheckPath(string path){
            // Do not follow directory links out of the managed data area or
            // replace a reparse point. A directory with a file's name is a
            // conflict, not an object to remove during rollback.
            var root=string.Equals(path,manager.State,StringComparison.OrdinalIgnoreCase)?manager.Home:manager.Root;
            for(string? current=path;current!=null;current=Path.GetDirectoryName(current)){
                try{
                    var attributes=File.GetAttributes(current);
                    if(attributes.HasFlag(FileAttributes.ReparsePoint)||
                       string.Equals(current,path,StringComparison.OrdinalIgnoreCase)&&attributes.HasFlag(FileAttributes.Directory))
                        throw new IOException("恢复路径存在目录或链接冲突，已保留原文件。");
                }catch(Exception e)when(e is FileNotFoundException or DirectoryNotFoundException){}
                if(string.Equals(current,root,StringComparison.OrdinalIgnoreCase))break;
            }
        }
        void Prepare(string path){
            CheckPath(path);
            if(recorded.Contains(path))return;
            // Existing files must have a copy in the verified backup. This
            // avoids overwriting unknown files that the backup format excludes.
            if(File.Exists(path)!=previous.ContainsKey(path))
                throw new IOException("恢复前文件状态已变化或无法备份，已保留原文件。");
        }
        void Record(string path){
            if(recorded.Add(path))changed.Add(path);
        }
        void PrepareDirectory(string path){
            var missing=new Stack<string>();
            for(var dir=Path.GetDirectoryName(path);dir!=null&&!Directory.Exists(dir);dir=Path.GetDirectoryName(dir))
                missing.Push(dir);
            while(missing.TryPop(out var dir)){
                Directory.CreateDirectory(dir);
                addedDirectories.Add(dir);
            }
        }
        internal void Write(ZipArchiveEntry entry,string path){
            Prepare(path);
            PrepareDirectory(path);
            ExtractStaged(entry,path);
            Record(path);
        }
        internal void WriteText(string path,string text){
            Prepare(path);
            PrepareDirectory(path);
            Put(path,text);
            Record(path);
        }
        internal void Delete(string path){
            Prepare(path);
            if(!File.Exists(path))return;
            File.Delete(path);
            Record(path);
        }
        internal void Rollback(){
            var errors=new List<Exception>();
            foreach(var path in changed.AsEnumerable().Reverse()){
                try{
                    CheckPath(path);
                    if(previous.TryGetValue(path,out var original))ExtractStaged(original,path);
                    else if(File.Exists(path))File.Delete(path);
                }catch(Exception e){errors.Add(e);}
            }
            foreach(var dir in addedDirectories.AsEnumerable().Reverse()){
                try{
                    if(Directory.Exists(dir)&&!File.GetAttributes(dir).HasFlag(FileAttributes.ReparsePoint)&&
                       !Directory.EnumerateFileSystemEntries(dir).Any())Directory.Delete(dir);
                }catch(Exception e){errors.Add(e);}
            }
            if(errors.Count>0)throw new AggregateException("恢复前备份仍然保留，未能完整撤销本次更改。",errors);
        }
        public void Dispose()=>before.Dispose();
    }

    void ExtractSnapshot(string path,bool restoreWords=true,SnapshotUndo? undo=null){
        using var z=ZipFile.OpenRead(path);
        var markers=z.Entries.Where(e=>IsWordsAbsentMarker(e.FullName)).ToArray();
        if(markers.Length>1||markers.Any(e=>e.Length!=0))
            throw new InvalidDataException("备份的短语记录无效。");
        bool wordsAbsent=markers.Length==1;
        var entries=z.Entries.Where(e=>!IsWordsAbsentMarker(e.FullName)).Select(e=>(Entry:e,Path:SnapshotTarget(e.FullName))).ToArray();
        var targets=entries.Select(e=>e.Path).ToHashSet(StringComparer.OrdinalIgnoreCase);
        if(targets.Count!=entries.Length||wordsAbsent&&targets.Contains(Words))
            throw new InvalidDataException("备份包含重复或矛盾的记录。");
        bool hadImports=Installed&&Load().Dictionaries.Count>0;
        void Delete(string file){
            if(undo!=null)undo.Delete(file);
            else File.Delete(file);
        }
        foreach(var (entry,file) in entries){
            if(string.Equals(file,Words,StringComparison.OrdinalIgnoreCase)&&!restoreWords)continue;
            if(undo!=null)undo.Write(entry,file);
            else ExtractStaged(entry,file);
        }
        if(restoreWords&&wordsAbsent)Delete(Words);
        if(hadImports&&!targets.Contains(Safe(Catalog))){
            foreach(var key in new[]{Catalog,PinsFile,Table+".dict.yaml"})
                if(!targets.Contains(Safe(key)))Delete(Safe(key));
            if(!targets.Contains(State))Delete(State);
        }
    }
    void UndoRestore(SnapshotUndo undo,string backup,Exception original){
        try{undo.Rollback();if(undo.HasChanges)Deploy();}
        catch(Exception error){
            throw new IOException("恢复失败且未能完整撤销。恢复前的备份已保留："+backup,new AggregateException(original,error));
        }
    }
    string ReconcileDictionarySchedule(string message){
        if(Testing)return message;
        try{var options=Load();Schedule(Installed&&options.Ice?options.Days:0);}
        catch(Exception e){message+="\n更新任务未配置："+e.Message;}
        return message;
    }
    // A legacy/pre-install snapshot can lack options.json. Keep the independent
    // installation recognized, without reusing metadata for missing components.
    void EnsureRestoredState(bool snapshotHasState,Options previous,SnapshotUndo undo){
        if(snapshotHasState&&File.Exists(State))return;
        var options=ReadCurrent();
        options.Ice=File.Exists(Safe("rime_ice.schema.yaml"));
        options.Smart=options.Ice&&SmartNow;
        options.Import=options.Ice&&options.Import&&File.Exists(Safe("cn_dicts/miro_microsoft.dict.yaml"));
        options.Dictionaries=[];
        options.ManagedAppPresets=null;
        options.Days=previous.Days;
        undo.WriteText(State,JsonSerializer.Serialize(options,Json));
    }
    bool SnapshotHasState(string path){
        using var archive=ZipFile.OpenRead(path);
        return archive.Entries.Any(e=>string.Equals(e.FullName,"_state.json",StringComparison.OrdinalIgnoreCase));
    }
    public string Restore(string path){
        if(!Directory.GetFiles(Backups,"*.zip").Contains(path))throw new Exception("请选择本机备份");
        var previous=Load();
        bool wasInstalled=Installed,snapshotHasState=SnapshotHasState(path);
        using var wordsGate=AcquireWords(Words);
        string prev=BackupLocked();
        using var undo=new SnapshotUndo(this,prev);
        try{
            ExtractSnapshot(path,undo:undo);
            Deploy();
            if(wasInstalled)EnsureRestoredState(snapshotHasState,previous,undo);
            if(Installed&&Load()==null)throw new InvalidDataException("备份设置无效。");
        }catch(Exception error){UndoRestore(undo,prev,error);throw;}
        var message=ReconcileDictionarySchedule("已恢复配置，学习记录未覆盖。");
        Note(message);return message;
    }
    public string Unmanage(){
        var original=Path.Combine(Home,"original.zip");
        if(!File.Exists(original))throw new Exception("未找到首次应用前的备份。");
        var previous=Load();
        bool snapshotHasState=SnapshotHasState(original);
        using var wordsGate=AcquireWords(Words);
        string prev=BackupLocked();
        using var undo=new SnapshotUndo(this,prev);
        try{
            ExtractSnapshot(original,undo:undo);
            using(var archive=ZipFile.OpenRead(original))
                foreach(string name in new[]{"weasel.custom.yaml","default.custom.yaml","rime_ice.custom.yaml"})
                    if(archive.GetEntry(name)==null&&File.Exists(Safe(name)))undo.Delete(Safe(name));
            Deploy();
            EnsureRestoredState(snapshotHasState,previous,undo);
            var options=Load();options.Days=0;
            undo.WriteText(State,JsonSerializer.Serialize(options,Json));
        }catch(Exception error){UndoRestore(undo,prev,error);throw;}
        var message=ReconcileDictionarySchedule("已恢复初始配置并关闭公共词库自动更新；保留已安装的输入法。");
        Note(message);return message;
    }
    async Task<bool> Fetch(string url,string target,HttpClient? client=null){
        Directory.CreateDirectory(Path.GetDirectoryName(target)!);
        var label=Path.GetFileName(target)==Model+".partial"?"万象模型":Path.GetFileName(target);
        for(int i=0;;i++){
            try{
                Cancel.ThrowIfCancellationRequested();
                using var req=new HttpRequestMessage(HttpMethod.Get,url);
                long length=File.Exists(target)?new FileInfo(target).Length:0;
                if(length>0)req.Headers.Range=new(length,null);
                Progress("正在连接下载服务器",$"{label} · 第 {i+1}/3 次尝试，连续 30 秒无响应将停止本次请求。",null,true);
                using var timeout=CancellationTokenSource.CreateLinkedTokenSource(Cancel);
                timeout.CancelAfter(TimeSpan.FromSeconds(30));
                using var resp=await (client??Net).SendAsync(req,HttpCompletionOption.ResponseHeadersRead,timeout.Token);
                bool resume=resp.StatusCode==System.Net.HttpStatusCode.PartialContent;
                var range=resp.Content.Headers.ContentRange;
                if(resp.StatusCode==System.Net.HttpStatusCode.RequestedRangeNotSatisfiable||
                    (resume&&(range?.Unit!="bytes"||range.From!=length||!range.Length.HasValue||range.To!=range.Length-1))){
                    File.Delete(target);
                    throw new IOException("服务器返回的续传位置不一致");
                }
                resp.EnsureSuccessStatusCode();
                await using var f=new FileStream(target,resume?FileMode.Append:FileMode.Create);
                long start=f.Length,total=resume?range!.Length!.Value:resp.Content.Headers.ContentLength.GetValueOrDefault();
                var watch=Stopwatch.StartNew();
                Progress("正在下载 "+label,$"已接收 {start/1048576d:F1} MiB",total>0?100d*start/total:null,true);
                await using var input=await resp.Content.ReadAsStreamAsync(timeout.Token);
                byte[] chunk=new byte[131072];int count;long last=0;
                while((count=await input.ReadAsync(chunk,timeout.Token))>0){
                    timeout.CancelAfter(TimeSpan.FromSeconds(30));
                    await f.WriteAsync(chunk.AsMemory(0,count),timeout.Token);
                    if(watch.ElapsedMilliseconds-last<150)continue;
                    last=watch.ElapsedMilliseconds;
                    var rate=(f.Length-start)/1048576d/watch.Elapsed.TotalSeconds;
                    Progress("正在下载 "+label,total>0?$"{f.Length/1048576d:F1} / {total/1048576d:F1} MiB · {rate:F1} MiB/s · {100d*f.Length/total:F0}%":$"{f.Length/1048576d:F1} MiB · {rate:F1} MiB/s",total>0?100d*f.Length/total:null,true);
                }
                if(total>0&&f.Length!=total)throw new IOException("下载不完整");
                return resume&&start>0;
            }catch(Exception ex)when(!Cancel.IsCancellationRequested&&ex is HttpRequestException or IOException or OperationCanceledException){
                var reason=ex is OperationCanceledException?"连续 30 秒未收到数据":ex.Message;
                if(i>=2)throw new IOException($"{label}下载失败：{reason}。请检查网络后重试。",ex);
                Progress("正在重试下载",reason+"，即将重新连接。",null,true);
                await Task.Delay(1200*(i+1),Cancel);
            }
        }
    }
    async Task<string> DownloadModel(HttpClient? client=null){
        var file=Path.Combine(ModelCacheHome,Model+".partial");
        if(ValidModel(file))return file;
        for(int attempt=0;;attempt++){
            bool resumed=await Fetch(ModelUrl,file,client);
            Progress("校验万象模型","正在检查下载文件是否完整。",null,true);
            if(ValidModel(file))return file;
            File.Delete(file);
            // A saved prefix may belong to an earlier revision of the same LTS asset.
            if(!resumed||attempt!=0)
                throw new InvalidDataException("万象模型校验失败，已保留原配置。请检查软件更新，或使用与本版匹配的模型。");
            Progress("重新下载万象模型","续传文件校验失败，正在从头下载。",null,true);
        }
    }
    internal void CleanupModelCache(){
        // Only consume a shared cache after the real profile is activated.
        // A failed stage must retain the partial or fully verified download.
        var cached=Path.Combine(ModelCacheHome,Model+".partial");
        try{
            if(ValidModel(cached)&&ValidModel(Safe(Model)))File.Delete(cached);
        }catch(Exception e)when(e is IOException or UnauthorizedAccessException){}
    }
    public async Task PrepareBase(string stage){
        using var pack=Resource();
        var manifest=JsonSerializer.Deserialize<Dictionary<string,string>>(Text(pack,"original.json"))!;
        if(Offline){
            using var z=Resource("offline.zip");
            foreach(var kv in manifest){
                var f=Path.Combine(stage,kv.Key);Directory.CreateDirectory(Path.GetDirectoryName(f)!);
                z.GetEntry(kv.Key)!.ExtractToFile(f,true);
            }
        }else{
            Status("正在下载雾凇拼音…");
            var archive=Path.Combine(stage,"ice.zip");
            const string commit="a324536f15d62f0f46315c4ee93f58d01d294342";
            await Fetch("https://codeload.github.com/iDvel/rime-ice/zip/"+commit,archive);
            using var z=ZipFile.OpenRead(archive);
            foreach(var kv in manifest){
                var f=Path.Combine(stage,kv.Key);Directory.CreateDirectory(Path.GetDirectoryName(f)!);
                z.GetEntry("rime-ice-"+commit+"/"+kv.Key)?.ExtractToFile(f,true);
            }
        }
        foreach(var kv in manifest){
            var f=Path.Combine(stage,kv.Key);
            if(!File.Exists(f)||!Hash(f).Equals(kv.Value,StringComparison.OrdinalIgnoreCase))throw new Exception("上游文件与当前发行版不一致，请使用离线版。");
        }
    }
    static bool IsDevelopmentPreset(string key)=>Regex.IsMatch(key,@"/(code|devenv|wt|pwsh|powershell|windowsterminal|cmd|notepad|wechat|weixin|qq|codex|chatgpt)\.");
    static bool PresetEnabled(Options options,string key)=>IsDevelopmentPreset(key)?options.Coding:options.Games;
    static void ReconcileAppPresets(JsonObject ui,JsonObject style,Options previous,Options next,bool hasPrevious,HashSet<string> explicitApps){
        var before=previous.ManagedAppPresets?.ToHashSet(StringComparer.Ordinal)??new HashSet<string>(StringComparer.Ordinal);
        var owned=new List<string>();
        foreach(var kv in style.Where(k=>k.Key.StartsWith("app_options/",StringComparison.Ordinal))){
            string key=kv.Key;
            var current=ui[key];
            // Earlier releases did not track ownership. Exact existing values
            // in an enabled group are the only ones we can infer. For a
            // group already disabled, an explicit off-to-on transition
            // claims exact defaults so the next off removes stale presets.
            bool exact=JsonNode.DeepEquals(current,kv.Value);
            bool legacyOwned=hasPrevious&&previous.ManagedAppPresets==null&&PresetEnabled(previous,key)&&exact;
            bool claimed=hasPrevious&&!PresetEnabled(previous,key)&&PresetEnabled(next,key)&&exact;
            bool wasOwned=before.Contains(key)||legacyOwned||claimed;
            // Explicit application choices and nested user rules take priority.
            if(explicitApps.Contains(key))continue;
            bool nestedUserRule=ui["app_options"] is JsonObject nested&&nested.ContainsKey(key["app_options/".Length..]);
            if(!PresetEnabled(next,key)||nestedUserRule){
                if(wasOwned&&JsonNode.DeepEquals(current,kv.Value))ui.Remove(key);
                continue;
            }
            if(!ui.ContainsKey(key)){
                ui[key]=kv.Value?.DeepClone();owned.Add(key);
            }else if(wasOwned&&JsonNode.DeepEquals(current,kv.Value))owned.Add(key);
        }
        next.ManagedAppPresets=owned;
    }
    public async Task Apply(Options o,JsonObject? original=null,JsonObject? draft=null){
        Detect();
        if(!Testing)EnsureIdle();
        Progress("检查输入法","确认安装位置和所需文件",null,true);
        Cancel.ThrowIfCancellationRequested();
        if(!Testing&&!Ready)throw new Exception("请先安装 Miro 拼音。");
        Directory.CreateDirectory(Root);Directory.CreateDirectory(Home);
        var tmp=Directory.CreateTempSubdirectory("Miro-");
        try{
            using var z=Resource();
            var files=new Dictionary<string,string>();
            string Read(string key)=>File.Exists(Safe(key))?File.ReadAllText(Safe(key)):Text(z,"dict.yaml");
            bool fresh=!File.Exists(Safe("rime_ice.schema.yaml"));
            if(o.Ice && fresh){
                Progress("准备词库","正在校验内置文件",null,true);
                await PrepareBase(tmp.FullName);
                foreach(var f in Directory.GetFiles(tmp.FullName,"*",SearchOption.AllDirectories)){
                    var key=Path.GetRelativePath(tmp.FullName,f).Replace('\\','/');
                    if(key is "ice.zip" or "LICENSE"||File.Exists(Safe(key)))continue;
                    files[key]=f;
                }
            }
            var edits=new Dictionary<string,string>();
            if(o.Ice){
                if(!fresh&&!File.Exists(Safe("rime_ice.dict.yaml")))throw new Exception("已有雾凇缺少主词典，请先修复。");
                var dict=Read("rime_ice.dict.yaml");
                if(!dict.Contains("import_tables:"))throw new Exception("不兼容的雾凇词典。");
                dict=Regex.Replace(dict,@"(?m)^[ \t]*- cn_dicts/miro_[a-z]+[ \t]*\r?\n","");
                var names=new List<string>();
                PrepareDictionaries(o,edits,names);
                foreach(var group in o.Groups.Where(Groups.ContainsKey).Distinct()){
                    var name="cn_dicts/miro_"+group;
                    var existing=Regex.IsMatch(dict,@"(?m)^\s*-\s+cn_dicts/personal_"+group+@"(?:\s|$)");
                    var entry=(existing?"delta/":"")+name+".dict.yaml";
                    if(z.GetEntry(entry)==null)continue;
                    edits[name+".dict.yaml"]=Text(z,entry);names.Add(name);
                }
                if(o.Import){
                    if(File.Exists(Safe("cn_dicts/miro_microsoft.dict.yaml")))names.Add("cn_dicts/miro_microsoft");
                    else{edits["cn_dicts/miro_microsoft.dict.yaml"]=Import(z);names.Add("cn_dicts/miro_microsoft");}
                }
                var end=Regex.Match(dict,@"(?m)^\.\.\.\s*$");
                if(!end.Success)throw new Exception("词典格式不兼容");
                edits["rime_ice.dict.yaml"]=dict.Insert(end.Index,string.Concat(names.Select(s=>"  - "+s+"\n")));
                var cfg=ReadPatch(Safe("rime_ice.custom.yaml"));
                cfg["translator/enable_correction"]=false;cfg["translator/enable_user_dict"]??=true;
                var filters=cfg["engine/filters/+"]?.DeepClone().AsArray()??new JsonArray();
                const string ranker="lua_filter@*miro_rank";
                const string hook="engine/processors/@before 0";
                const string predictor="lua_processor@*miro_next";
                if(cfg[hook]?.ToString()==predictor)cfg.Remove(hook);
                cfg["miro/remember"]=o.Smart&&o.Remember;
                cfg["miro/predict"]=o.Smart&&o.Predict;
                // Wrap only the bundled filter in its original schema. Leave
                // customized scripts and user-defined filter orders alone.
                bool stockPreview=false;
                if(o.Smart&&filters.All(x=>x?.ToString()==ranker)){
                    var manifest=JsonSerializer.Deserialize<Dictionary<string,string>>(Text(z,"original.json"))!;
                    bool Original(string name){
                        var file=files.GetValueOrDefault(name)??Safe(name);
                        return File.Exists(file)&&Hash(file).Equals(manifest[name],StringComparison.OrdinalIgnoreCase);
                    }
                    stockPreview=Original("rime_ice.schema.yaml")&&Original("lua/long_word_filter.lua");
                }
                ConfigureTranslators(cfg,o.Smart,files.GetValueOrDefault("rime_ice.schema.yaml"),stockPreview);
                if(o.Smart){
                    cfg["miro/neural"]??=true;
                    if(cfg.ContainsKey(hook))throw new InvalidDataException("现有按键处理器占用了智能输入位置。请保留原配置，改用轻量模式，或在配置编辑器中调整处理顺序。");
                    cfg[hook]=predictor;
                    edits["lua/miro_next.lua"]=Text(z,"lua/miro_next.lua");
                }
                foreach(var filter in filters.Where(x=>x?.ToString()==ranker).ToArray())filters.Remove(filter);
                if(o.Smart){
                    edits["lua/miro_rank.lua"]=Text(z,"lua/miro_rank.lua");
                    edits["lua/miro_assist.lua"]=Text(z,"lua/miro_assist.lua");
                    edits["lua/miro_lattice.lua"]=Text(z,"lua/miro_lattice.lua");
                    edits["lua/miro_gc.lua"]=Text(z,"lua/miro_gc.lua");
                    if(cfg.Any(x=>x.Value?.ToString()==WordPreview))
                        edits["lua/miro_long_word.lua"]=Text(z,"lua/miro_long_word.lua");
                    edits["lua/miro_memory.lua"]=Text(z,"lua/miro_memory.lua");
                    edits["miro_rank.tsv"]=string.Join("\n",Text(z,"miro_rank.tsv").Split('\n').Where(row=>row.Contains('\t')&&o.Groups.Contains(row.Split('\t')[0])).Select(row=>row[(row.IndexOf('\t')+1)..]));
                    filters.Add(ranker);
                }
                if(filters.Count>0)cfg["engine/filters/+"]=filters;else cfg.Remove("engine/filters/+");
                cfg["switches/@2/reset"]=0;cfg["switches/@3/reset"]=o.Emoji?1:0;
                if(o.Smart){
                    if(!ValidModel(Safe(Model))){
                        Progress("准备万象模型","首次启用需要下载约 366 MiB，支持断点续传。",null,true);
                        files[Model]=await DownloadModel();
                    }
                    cfg["grammar"]=JsonNode.Parse("""{"language":"wanxiang-lts-zh-hans","collocation_max_length":6,"collocation_min_length":3,"collocation_penalty":-12,"non_collocation_penalty":-6,"weak_collocation_penalty":-100,"rear_penalty":-18}""");
                    cfg["translator/contextual_suggestions"]=true;cfg["translator/max_homophones"]=7;
                }else foreach(var k in new[]{"grammar","translator/contextual_suggestions","translator/max_homophones"})cfg.Remove(k);
                var list=cfg["engine/translators/+"]?.DeepClone().AsArray()??new JsonArray();
                foreach(var entry in list.Where(x=>x?.ToString() is PersonalTranslator or "table_translator@miro_terms").ToArray())list.Remove(entry);
                edits["lua/miro.lua"]=Text(z,"lua/miro.lua");
                cfg["miro/mixed"]=o.Mixed;
                if(cfg[PersonalPosition]?.ToString()!=PersonalTranslator)list.Add(PersonalTranslator);
                cfg["recognizer/patterns/miro"]=o.Smart&&o.Predict?"^(~|;[a-z]*|webview2|winui3|directx12?)$":"^(;[a-z]*|webview2|winui3|directx12?)$";
                if(o.Mixed){
                    edits["miro_terms.txt"]=Text(z,"miro_terms.txt");
                    list.Add("table_translator@miro_terms");
                    cfg["miro_terms"]=JsonNode.Parse("""{"dictionary":"","user_dict":"miro_terms","db_class":"stabledb","enable_sentence":false,"enable_completion":false,"initial_quality":2.5}""");
                }
                cfg["engine/translators/+"]=list;
                edits["rime_ice.custom.yaml"]=Patch(cfg);
                var def=ReadPatch(Safe("default.custom.yaml"));
                var schemas=def["schema_list"]?.DeepClone().AsArray()??new JsonArray();
                if(!schemas.Any(x=>x is JsonObject map && map["schema"]?.ToString()=="rime_ice" || x?.ToString()=="rime_ice"))schemas.Insert(0,new JsonObject{["schema"]="rime_ice"});
                def["schema_list"]=schemas;def["menu/page_size"]=o.Count;
                if(original==null||def["ascii_composer/switch_key/Shift_R"]==null)def["ascii_composer/switch_key/Shift_R"]=o.Right?"commit_code":"noop";
                edits["default.custom.yaml"]=Patch(def);
            }
            if(o.Skin||o.Games||o.Coding||o.Apps.Length>0||File.Exists(Safe("weasel.custom.yaml"))){
                var ui=ReadPatch(Safe("weasel.custom.yaml"));
                var priorUi=ui.DeepClone();
                var style=JsonNode.Parse(Text(z,"skin.json"))!["patch"]!.AsObject();
                var explicitApps=o.Apps.Split('\n',StringSplitOptions.TrimEntries|StringSplitOptions.RemoveEmptyEntries)
                    .Select(line=>"app_options/"+line.Split('=')[0].ToLowerInvariant()).ToHashSet(StringComparer.Ordinal);
                ReconcileAppPresets(ui,style,Load(),o,Installed,explicitApps);
                foreach(var kv in style){
                    if(kv.Key.StartsWith("app_options/",StringComparison.Ordinal))continue;
                    if(o.Skin){
                        if((kv.Key=="style/layout"||kv.Key.StartsWith("preset_color_schemes/")) && ui[kv.Key] is JsonObject layout){
                            foreach(var pair in kv.Value!.AsObject())layout[pair.Key]??=pair.Value?.DeepClone();
                        }else if(original!=null&&ui.ContainsKey(kv.Key)){
                            continue;
                        }else ui[kv.Key]=kv.Value?.DeepClone();
                    }
                }
                if(o.Skin){
                    ui["style/color_scheme"]=o.Theme==2?"win_dark":"win_light";
                    ui["style/color_scheme_dark"]=o.Theme==1?"win_light":"win_dark";
                    ui["style/font_point"]=o.Font;ui["style/layout"]!["candidate_spacing"]=o.Gap;
                    ui["style/layout"]!["corner_radius"]=o.Radius;
                    ui["style/mark_text"]??="";
                }
                foreach(var line in o.Apps.Split('\n',StringSplitOptions.TrimEntries|StringSplitOptions.RemoveEmptyEntries)){
                    var pair=line.Split('=');
                    if(pair.Length!=2||!Regex.IsMatch(pair[0],@"^[\w .-]+\.exe$")||pair[1] is not ("中" or "英" or "跟随"))throw new Exception("应用格式示例：code.exe=英");
                    var key="app_options/"+pair[0].ToLowerInvariant();
                    if(pair[1]=="跟随"){
                        if(ui[key] is JsonObject rule){
                            rule.Remove("ascii_mode");
                            if(rule.Count==0)ui.Remove(key);
                        }else ui.Remove(key);
                    }else{
                        if(ui[key] is JsonObject rule)rule["ascii_mode"]=pair[1]=="英";
                        else ui[key]=new JsonObject{["ascii_mode"]=pair[1]=="英"};
                    }
                }
                if(!JsonNode.DeepEquals(priorUi,ui)||o.Skin||o.Apps.Length>0)edits["weasel.custom.yaml"]=Patch(ui);
            }else o.ManagedAppPresets=[];
            if(!o.Ice&&!JsonNode.DeepEquals(JsonSerializer.SerializeToNode(o.Dictionaries),JsonSerializer.SerializeToNode(Load().Dictionaries)))
                throw new InvalidDataException("请先开启雾凇拼音，再应用个人词库。");
            if(original!=null&&draft!=null)MergeEditor(edits,original,draft);
            Progress("备份原来的设置","备份完成后才会修改文件",null,true);
            var before=Backup(true);
            if(original!=null&&!JsonNode.DeepEquals(original,Documents()))throw new InvalidDataException("配置已变化，请重新载入。");
            Cancel.ThrowIfCancellationRequested();
            if(!Testing)EnsureIdle();
            Progress("保存设置和词库","请保持窗口打开",null,false);
            if(!File.Exists(Path.Combine(Home,"original.zip")))File.Copy(before,Path.Combine(Home,"original.zip"));
            var added=files.Keys.Concat(edits.Keys).Concat(o.Smart&&o.Ice?[Lexicon]:Array.Empty<string>()).Distinct().Where(f=>!File.Exists(Safe(f))).ToArray();
            string? previousModel=null;
            try{
                foreach(var kv in files){
                    var f=Safe(kv.Key);Directory.CreateDirectory(Path.GetDirectoryName(f)!);
                    if(kv.Key==Model){
                        var staged=f+"."+Guid.NewGuid().ToString("N")+".tmp";
                        try{
                            File.Copy(kv.Value,staged);
                            if(!ValidModel(staged))throw new InvalidDataException("万象模型写入校验失败。");
                            if(File.Exists(f)){
                                var saved=staged+".previous";
                                File.Replace(staged,f,saved);
                                previousModel=saved;
                            }else File.Move(staged,f);
                        }finally{File.Delete(staged);}
                    }else File.Copy(kv.Value,f,true);
                }
                foreach(var kv in edits)Put(Safe(kv.Key),kv.Value);
                if(o.Ice&&o.Smart){
                    Progress("更新智能索引","整理本机已启用的拼音词库",null,false);
                    BuildLexicon();
                }
                Progress("重新加载输入法","正在编译词典，大词库需要多等一会儿。",null,false);
                Deploy();
                Progress("检查设置是否生效","读取刚生成的输入方案",null,false);
                if(!Testing&&o.Ice&&!File.ReadAllText(Safe("build/rime_ice.schema.yaml")).Contains("lua_translator@*miro"))throw new Exception("新方案未加载。");
                if(!Testing&&o.Ice&&SmartNow!=o.Smart)throw new Exception("智能模式与所选设置不一致。");
                if(!Testing&&o.Ice&&File.ReadAllText(Schema).Contains("lua_filter@*miro_rank")!=o.Smart)throw new Exception("智能排序模块未正确加载。");
                Put(State,JsonSerializer.Serialize(o,Json));
                pendingDictionaries.Clear();
            }catch{
                Progress("恢复原来的设置","新配置没有通过检查，正在恢复之前的文件。",null,false);
                if(previousModel!=null)File.Move(previousModel,Safe(Model),true);
                foreach(var key in added)File.Delete(Safe(key));
                ExtractSnapshot(before,restoreWords:false);Deploy();throw;
            }
            if(previousModel!=null){
                try{File.Delete(previousModel);}catch(IOException){}catch(UnauthorizedAccessException){}
            }
            if(string.Equals(ModelCacheHome,Home,StringComparison.OrdinalIgnoreCase)&&files.TryGetValue(Model,out var downloaded)){
                try{File.Delete(downloaded);}catch(IOException){}catch(UnauthorizedAccessException){}
            }
            Note("已应用所选组件。");
        }finally{tmp.Delete(true);}
    }
    static string Import(ZipArchive z){
        var py=Text(z,"pinyin.txt").Split(' ');
        var f=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),@"Microsoft\InputMethod\Chs\ChsPinyinUDL.dat");
        var b=File.ReadAllBytes(f);
        if(b.Length<9216||BitConverter.ToUInt32(b)!=0x8188aa55)throw new Exception("不支持此微软拼音词库。");
        int n=BitConverter.ToInt32(b,12);
        if(n<1||n>(b.Length-9216)/60)throw new Exception("词库记录不完整。");
        var lines=new HashSet<string>();
        for(int i=0;i<n;i++){
            int pos=9216+60*i,k=b[pos+10];if(k<1||k>12)continue;
            var word=Encoding.Unicode.GetString(b,pos+12,k*2);
            if(!Regex.IsMatch(word,@"^[一-鿿]+$"))continue;
            var idx=Enumerable.Range(0,k).Select(j=>BitConverter.ToUInt16(b,pos+12+2*k+2*j)).ToArray();
            if(idx.All(j=>j<py.Length))lines.Add(word+"\t"+string.Join(" ",idx.Select(j=>py[j]))+"\t100");
        }
        if(lines.Count==0)throw new Exception("没有可转换的词汇。");
        return "---\nname: miro_microsoft\nversion: '1'\nsort: by_weight\n...\n"+string.Join('\n',lines)+"\n";
    }
    public async Task Update(){
        if(!Installed||!Load().Ice)throw new Exception("请先应用雾凇组件。");
        var stage=Directory.CreateTempSubdirectory("Miro-update-");
        try{
            var changes=new List<string>();
            foreach(var key in Public){
                string orig=Safe(key),next=Path.Combine(stage.FullName,key);
                if(!File.Exists(orig))continue;
                Progress("正在检查公共词库",key,null,true);
                await Fetch("https://raw.githubusercontent.com/iDvel/rime-ice/main/"+key,next);
                if(Hash(next)==Hash(orig))continue;
                var s=File.ReadAllText(next,new UTF8Encoding(false,true));
                if(!Regex.IsMatch(s,@"(?m)^name:\s*"+Regex.Escape(Path.GetFileName(key).Split('.')[0])+@"\s*$")||!s.Contains("\n...")||s.Contains('\0')||s.Contains("import_tables:")||s.Count(c=>c=='\n')<File.ReadLines(orig).Count()*.9)throw new Exception("词表校验失败："+key);
                changes.Add(key);
            }
            if(changes.Count>0||(Load().Smart&&!File.Exists(Safe(Lexicon)))){
                Cancel.ThrowIfCancellationRequested();
                if(!Testing)EnsureIdle();
                Progress("备份并更新词库","正在重新加载输入法",null,false);
                var snapshot=Backup(true);
                bool hadIndex=File.Exists(Safe(Lexicon));
                try{
                    foreach(var k in changes)File.Copy(Path.Combine(stage.FullName,k),Safe(k),true);
                    if(Load().Smart)BuildLexicon();
                    Deploy();
                }catch{if(!hadIndex)File.Delete(Safe(Lexicon));ExtractSnapshot(snapshot,restoreWords:false);Deploy();throw;}
            }
            Put(Path.Combine(Home,"last"),DateTime.UtcNow.ToString("O"));
            Note(changes.Count==0?"公共词表已是最新。":$"已更新 {changes.Count} 份公共词表。");
        }finally{stage.Delete(true);}
    }
    public string Stable=>Path.Combine(Bin,"MiroPinyin.exe");
    [DllImport("shell32.dll")]static extern int SHQueryUserNotificationState(out int state);
    [DllImport("user32.dll")]static extern bool GetLastInputInfo(ref LastInput input);
    [StructLayout(LayoutKind.Sequential)]struct LastInput{public uint Size,Tick;}
    public async Task Auto(){
        if(!Installed)return;
        var opt=Load();var last=Path.Combine(Home,"last");
        if(opt.Days==0||!opt.Ice||File.GetLastWriteTimeUtc(last).AddDays(opt.Days)>DateTime.UtcNow)return;
        var inp=new LastInput{Size=8};
        SHQueryUserNotificationState(out int state);
        if(state is 2 or 3 or 4||!GetLastInputInfo(ref inp)||unchecked((uint)Environment.TickCount-inp.Tick)<60000||Process.GetProcessesByName("MiroDeployer").Length!=0){Note("已推迟：电脑正在使用，稍后自动重试。");return;}
        await Update();
    }
    public void Export(string dest,IEnumerable<string> groups){
        using var z=Resource();
        using var output=new ZipArchive(File.Create(dest),ZipArchiveMode.Create);
        foreach(var name in groups.Where(Groups.ContainsKey).Select(k=>"cn_dicts/miro_"+k+".dict.yaml").Append("miro_terms.txt")){
            using var f=z.GetEntry(name)!.Open();using var g=output.CreateEntry(name).Open();f.CopyTo(g);
        }
    }
}

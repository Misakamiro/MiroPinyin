using System.Diagnostics;
using System.IO;
using System.Security.Principal;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Xml.Linq;
namespace Miro;

public sealed partial class Manager {
    public CancellationToken Cancel=CancellationToken.None;
    public Action<string,string,double?,bool> Progress=delegate{};
    string Schema=>Safe("build/rime_ice.schema.yaml");
    bool ModelConfigured=>File.Exists(Schema)&&Regex.IsMatch(File.ReadAllText(Schema),@"(?m)^\s*language: ['""]?wanxiang-lts-zh-hans\b");
    // Status may be queried several times for one view. Cache only the UI
    // result, bounded by file identity metadata and a short refresh interval.
    // Download, staging and installation still verify the actual full digest.
    (string Path,long Size,long Modified,long Created,bool Valid,long Checked)? modelStatus;
    bool ModelValidForStatus(){
        try{
            var path=Safe(Model);
            var info=new FileInfo(path);
            if(!info.Exists){modelStatus=null;return false;}
            var now=Environment.TickCount64;
            var size=info.Length;var modified=info.LastWriteTimeUtc.Ticks;var created=info.CreationTimeUtc.Ticks;
            if(modelStatus is {} old&&old.Path==path&&old.Size==size&&old.Modified==modified&&old.Created==created&&now-old.Checked<30000)
                return old.Valid;
            bool valid=ValidModel(path);
            info.Refresh();
            if(!info.Exists||info.Length!=size||info.LastWriteTimeUtc.Ticks!=modified||info.CreationTimeUtc.Ticks!=created){modelStatus=null;return false;}
            modelStatus=(path,size,modified,created,valid,now);
            return valid;
        }catch(Exception e)when(e is IOException or UnauthorizedAccessException){modelStatus=null;return false;}
    }
    public bool SmartNow=>ModelConfigured&&ModelValidForStatus();
    public bool Enhanced=>Ready && File.Exists(Path.Combine(Bin,"x64","MiroTSF.dll")) && File.Exists(Path.Combine(Bin,"x86","MiroTSF.dll"));
    public string RestartHint()=>PendingHint();
    public string WindowState()=>Enhanced?"独立增强候选框（32 / 64 位应用）":"组件不完整，请重新安装 Miro 拼音";
    public string SmartStatus(){
        if(ModelConfigured&&!ModelValidForStatus())return "智能模式模型缺失、损坏或无法读取：请应用设置重新校验。";
        if(!SmartNow)return "轻量模式或其他方案：使用原有输入功能。";
        if(!File.Exists(Safe(Lexicon)))return "智能模式：应用设置后生成新版智能索引。";
        if(!Enhanced)return "智能模式：兼容排序。请修复 Miro 组件。";
        return "智能模式：本地纠错和点按改字。"+(Regex.IsMatch(File.ReadAllText(Schema),@"(?m)^\s+neural:\s+true\s*$")?
            "已请求水杉本地重排，超时或不可用时沿用原候选。":"水杉本地重排已关闭。");
    }
    public string Current(){
        if(!Ready)return "尚未安装 Miro 拼音";
        var running=Running(Core);
        var dict=Safe("rime_ice.dict.yaml");
        var count=File.Exists(dict)?Regex.Matches(File.ReadAllText(dict),@"(?m)^\s*- cn_dicts/(?:personal|miro)_\w+").Count:0;
        var schema=Safe("build/default.yaml");
        var ice=File.Exists(schema)&&File.ReadAllText(schema).Contains("schema: rime_ice");
        return $"{(running?"运行正常":"未运行")}   ·   {(ice?(SmartNow?"雾凇智能模式":ModelConfigured?"雾凇智能模式待修复":"雾凇轻量模式"):"其他输入方案")}   ·   {WindowState()}   ·   {count} 组扩展词表";
    }
    public Options ReadCurrent(){
        var o=Load();
        if(!Ready||!File.Exists(Schema))return o;
        // Keep the requested smart-mode setting enabled when the model needs repair.
        o.Smart=ModelConfigured;
        var dictionary=Safe("rime_ice.dict.yaml");
        if(File.Exists(dictionary)&&File.Exists(Safe("cn_dicts/miro_microsoft.dict.yaml"))&&Regex.IsMatch(File.ReadAllText(dictionary),@"(?m)^\s*-\s+cn_dicts/miro_microsoft\s*$"))o.Import=true;
        string Read(string name)=>File.Exists(Safe("build/"+name+".yaml"))?File.ReadAllText(Safe("build/"+name+".yaml")):"";
        var ui=Read("weasel");var def=Read("default");
        int Number(string s,string key,int fallback){
            var m=Regex.Match(s,@"(?m)^\s*"+key+@":\s*(\d+)");
            return m.Success?int.Parse(m.Groups[1].Value):fallback;
        }
        o.Font=Number(ui,"font_point",o.Font);o.Gap=Number(ui,"candidate_spacing",o.Gap);
        o.Count=Number(def,"page_size",o.Count);o.Radius=Number(ui,"corner_radius",o.Radius);
        o.Right=!def.Contains("Shift_R: noop");
        o.Theme=ui.Contains("color_scheme: win_dark")?2:ui.Contains("color_scheme_dark: win_light")?1:0;
        return o;
    }
    static string OwnerId=>WindowsIdentity.GetCurrent().User!.Value;
    static string TaskName=>"MiroPinyin-Dictionaries-"+OwnerId;
    static string SoftwareTask=>"MiroPinyin-Software-"+OwnerId;
    static XDocument? TaskConfig(string? name=null)=>Task.Run(()=>ReadTaskConfig(name??TaskName)).WaitAsync(TimeSpan.FromSeconds(8)).GetAwaiter().GetResult();
    static object? RegisteredTask(string name){
        var type=Type.GetTypeFromProgID("Schedule.Service")!;
        dynamic service=Activator.CreateInstance(type)!;
        service.Connect();
        dynamic folder=service.GetFolder("\\");
        try{return folder.GetTask(name);}
        catch(Exception e) when(e.HResult==unchecked((int)0x80070002)){return null;}
    }
    static XDocument? ReadTaskConfig(string name)=>RegisteredTask(name) is {} task
        ?XDocument.Parse((string)((dynamic)task).Xml):null;
    static bool OwnedTask(XDocument x,string exe,string args){
        var ns=x.Root!.Name.Namespace;
        var actions=x.Root.Elements(ns+"Actions").Elements().ToArray();
        if(actions.Length!=1||actions[0].Name!=ns+"Exec")return false;
        var principals=x.Root.Element(ns+"Principals");
        var ids=principals?.Descendants(ns+"UserId").ToArray();
        if(ids?.Length!=1||principals!.Elements(ns+"Principal").Skip(1).Any())return false;
        using var user=WindowsIdentity.GetCurrent();
        var who=ids[0].Value.Trim();
        return actions[0].Element(ns+"Arguments")?.Value.Trim()==args&&
            string.Equals(actions[0].Element(ns+"Command")?.Value.Trim().Trim('"'),exe,StringComparison.OrdinalIgnoreCase)&&
            (who==OwnerId||who.Equals(user.Name,StringComparison.OrdinalIgnoreCase)||who.Equals(Environment.UserName,StringComparison.OrdinalIgnoreCase))&&
            !principals.Descendants(ns+"RunLevel").Any(n=>n.Value=="HighestAvailable");
    }
    bool Matches(XDocument? x,string args="--update"){
        if(x==null||!OwnedTask(x,Stable,args)||!File.Exists(Stable))return false;
        var ns=x.Root!.Name.Namespace;
        return x.Descendants(ns+"Interval").Any(n=>n.Value is "PT2H" or "PT120M")&&
               !x.Descendants(ns+"Enabled").Any(n=>n.Value=="false");
    }
    public string ScheduleStatus(){
        try{
            var cfg=TaskConfig();
            var days=Installed?Load().Days:0;
            var last=Path.Combine(Home,"last");
            var time=File.Exists(last)?File.GetLastWriteTime(last).ToString("MM-dd HH:mm"):"暂无成功记录";
            return (days==0&&cfg==null?"自动更新已关闭":days!=0&&Matches(cfg)?$"每 {days} 天自动检查":"更新任务需要修复")+"   ·   上次检查："+time;
        }catch{return "暂时无法查询词库任务，可在「更新」中重试。";}
    }
    static void RunTask(params string[] args){
        var si=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"schtasks.exe")){UseShellExecute=false,CreateNoWindow=true,RedirectStandardError=true};
        foreach(var a in args)si.ArgumentList.Add(a);
        using var p=Process.Start(si)!;
        var stderr=p.StandardError.ReadToEndAsync();
        if(!p.WaitForExit(15000)){
            if(!p.HasExited)p.Kill();
            throw new TimeoutException("任务计划程序未响应，请稍后单独修复更新任务。");
        }
        var err=stderr.GetAwaiter().GetResult().Trim();
        if(p.ExitCode!=0)throw new Exception($"Windows 任务计划程序返回 {p.ExitCode}：{err}");
    }

    void ScheduleTask(string name,string argument,bool enabled){
        if(Testing)return;
        var cfg=TaskConfig(name);
        if(cfg!=null){
            if(enabled&&Matches(cfg,argument))return;
            var cmd=cfg.Descendants().FirstOrDefault(x=>x.Name.LocalName=="Command")?.Value.Trim('"')??"";
            if(!OwnedTask(cfg,cmd,argument)||!Path.GetFileName(cmd).Equals(Asset,StringComparison.OrdinalIgnoreCase)||
               !Path.GetFullPath(cmd).StartsWith(ProgramRoot+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase))
                throw new IOException("同名计划任务不属于 Miro，已保留原任务。");
        }
        if(!enabled){
            if(cfg!=null)RunTask("/Delete","/TN",name,"/F");
            return;
        }
        if(!Ready||!File.Exists(Stable))throw new IOException("找不到已安装的程序。");
        RunTask("/Create","/TN",name,"/SC","HOURLY","/MO","2","/TR","\""+Stable+"\" "+argument,"/IT","/F");
        if(!Matches(TaskConfig(name),argument))throw new IOException("任务安装后核对失败。");
    }
    public void Schedule(int days)=>ScheduleTask(TaskName,"--update",days>0);
    void ConfigureStartup(){
        using var startup=Microsoft.Win32.Registry.CurrentUser.CreateSubKey(StartupKey);
        startup.SetValue("MiroPinyin","\""+Core+"\"");
    }
    public void RetrySchedule(){
        if(Testing)return;
        ConfigureStartup();
        ScheduleTask(SoftwareTask,"--check-background",true);
        var o=Load();Schedule(o.Ice?o.Days:0);
    }
}

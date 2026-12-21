using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Xml.Linq;
namespace Miro;

public sealed partial class Manager {
    public CancellationToken Cancel=CancellationToken.None;
    public Action<string,string,double?,bool> Progress=delegate{};
    string Schema=>Safe("build/rime_ice.schema.yaml");
    public bool SmartNow=>File.Exists(Schema)&&File.Exists(Safe(Model))&&Regex.IsMatch(File.ReadAllText(Schema),@"(?m)^\s*language: ['""]?wanxiang-lts-zh-hans\b");
    const string PriorServer="EF35C76B5E43C89BCD67BE46C130636E722969978CAD63DB2927BE98F3AF5610";
    const string Server12="39CF1B52FEA48A5AB19AD078115221E7BFB3F0F2BBA62BE07CE32E4D8AA583B0";
    const string Client12="062F13CE0C1548E3B889B71224D6FAA722499717B164FB3ABCFEF1B9F1432C88";
    public const string RestartText="新版候选窗已安装。请保存正在进行的工作并重启电脑，重启后即可使用新版候选窗。";
    string RebootFile=>Path.Combine(Home,"restart-required.txt");
    static long BootTime=>DateTimeOffset.UtcNow.ToUnixTimeSeconds()-Environment.TickCount64/1000;
    internal static bool RestartVerified(long before,long now,bool valid)=>valid&&now>before+3;
    public string RestartHint(){
        if(!File.Exists(RebootFile))return "";
        if(!long.TryParse(File.ReadAllText(RebootFile),out var previous)||BootTime<=previous+3)return "需要重启电脑："+RestartText;
        if(!RestartVerified(previous,BootTime,Enhanced&&Process.GetProcessesByName("WeaselServer").Any(p=>p.Responding)))return "重启后未能确认新版候选窗正在运行，请检查小狼毫和候选框组件。";
        File.Delete(RebootFile);return "";
    }
    const string Server13="1ACAC352A161B0F17C1810501644D78A863663E112ACC79AA5B62C548E3B715A";
    const string Client13="660BF965D505E100CB3AE596D14CC633558D643DA8C6867362B141C665078A87";
    const string ServerRc5="2C49DB6F82F8B57565BD17EE9D90D511AA28843A5DFDF585AD5A00173D0BE0BB";
    const string ClientRc5="1A7297668C93A23D912C5D51C9E1EBD3A7C1625EBF41FC0217CFCA71555D63A6";
    const string WindowReceipt="miro-window.sha256";
    static bool MatchesInstalledPair(string dir,string server,string client){
        if((server==Server12&&client==Client12)||(server==Server13&&client==Client13)||
           (server==ServerRc5&&client==ClientRc5))return true;
        var path=Path.Combine(dir,WindowReceipt);
        try{
            var file=new FileInfo(path);
            return file.Exists&&!file.Attributes.HasFlag(FileAttributes.ReparsePoint)&&file.Length==130&&
                File.ReadAllText(path)==server+"\n"+client+"\n";
        }catch(IOException){return false;}
        catch(UnauthorizedAccessException){return false;}
    }
    public bool OlderEnhanced=>Ready&&File.Exists(Client)&&!Enhanced&&MatchesInstalledPair(Bin,Hash(Core),Hash(Client));
    const string OriginalServer="FEF5AF4516092A1CA26E4E307D118583AD3FF5DF547A35FB66CB490FF99EF35B";
    const string OriginalClient="D1986BDAE7A4807012B9DA84CF8CF1459F1B19474BC52A989FC689BC6219F370";
    static string Client=>Path.Combine(Environment.SystemDirectory,"weasel.dll");
    static string EmbeddedHash(string name){
        using var z=Resource();
        using var stream=z.GetEntry("native/"+name)!.Open();
        return Convert.ToHexString(SHA256.HashData(stream));
    }
    public bool Enhanced=>Ready && File.Exists(Client) &&
        Hash(Core)==EmbeddedHash("WeaselServer.exe") && Hash(Client)==EmbeddedHash("weaselx64.dll");
    public string SmartStatus(){
        if(!SmartNow)return "轻量模式或其他方案：使用原有输入功能。";
        if(!File.Exists(Safe(Lexicon)))return "智能模式：应用设置后生成新版智能索引。";
        if(!Enhanced)return "智能模式：兼容排序。安装新版增强候选窗后可点拼音改字。";
        if(File.Exists(RebootFile))return "智能模式：增强候选窗等待重启。";
        return "智能模式：本地纠错和点按改字。"+(Regex.IsMatch(File.ReadAllText(Schema),@"(?m)^\s+neural:\s+true\s*$")?
            "已请求模型重排，超时或不可用时沿用原候选。":"额外模型默认关闭。");
    }
    public string WindowState(){
        if(!Ready||!File.Exists(Client))return "未找到完整的小狼毫组件";
        if(Enhanced)return "增强候选框已安装（64 位）";
        if(OlderEnhanced)return "增强候选框有新版，请更新后重启电脑";
        if(Hash(Client)==OriginalClient && Hash(Core)==OriginalServer)return "原版候选框";
        if(Hash(Client)==OriginalClient)return "仅服务已更新，应用内仍是原版";
        return "候选框组件版本不一致";
    }
    public string Current(){
        if(!Ready)return "还没找到小狼毫";
        var running=Process.GetProcessesByName("WeaselServer").Any(x=>x.Responding);
        var dict=Safe("rime_ice.dict.yaml");
        var count=File.Exists(dict)?Regex.Matches(File.ReadAllText(dict),@"(?m)^\s*- cn_dicts/(?:personal|miro)_\w+").Count:0;
        var schema=Safe("build/default.yaml");
        var ice=File.Exists(schema)&&File.ReadAllText(schema).Contains("schema: rime_ice");
        return $"{(running?"运行正常":"未运行")}   ·   {(ice?(SmartNow?"雾凇智能模式":"雾凇轻量模式"):"其他输入方案")}   ·   {WindowState()}   ·   {count} 组扩展词表";
    }
    public Options ReadCurrent(){
        var o=Load();
        if(!Ready||!File.Exists(Schema))return o;
        o.Smart=SmartNow;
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
    static XDocument? TaskConfig()=>Task.Run(ReadTaskConfig).WaitAsync(TimeSpan.FromSeconds(8)).GetAwaiter().GetResult();
    static XDocument? ReadTaskConfig(){
        var type=Type.GetTypeFromProgID("Schedule.Service")!;
        dynamic service=Activator.CreateInstance(type)!;
        service.Connect();
        dynamic folder=service.GetFolder("\\");
        try{return XDocument.Parse((string)folder.GetTask(TaskName).Xml);}
        catch(Exception e) when(e.HResult==unchecked((int)0x80070002)){return null;}
    }
    bool Matches(XDocument? x){
        if(x==null)return false;
        var ns=x.Root!.Name.Namespace;
        string Get(string name)=>x.Descendants(ns+name).FirstOrDefault()?.Value.Trim()??"";
        using var user=WindowsIdentity.GetCurrent();
        var who=Get("UserId");
        return Get("Command").Trim('"').Equals(Stable,StringComparison.OrdinalIgnoreCase)&&Get("Arguments")=="--update"
            &&(who==user.User?.Value||who.Equals(user.Name,StringComparison.OrdinalIgnoreCase)||who.Equals(Environment.UserName,StringComparison.OrdinalIgnoreCase))
            &&Get("Interval") is "PT2H" or "PT120M" && !x.Descendants(ns+"Enabled").Any(n=>n.Value=="false")
            &&Get("RunLevel")!="HighestAvailable"&&File.Exists(Stable);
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
    public void Schedule(int days){
        if(Testing)return;
        try{
            Directory.CreateDirectory(Home);
            var cfg=TaskConfig();
            void Run(params string[] args){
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
            if(days==0){
                if(cfg!=null)Run("/Delete","/TN",TaskName,"/F");
                if(TaskConfig()!=null)throw new Exception("任务仍存在。");
                Note("已关闭自动更新。");return;
            }
            if(!Self.Equals(Stable,StringComparison.OrdinalIgnoreCase)&&(!File.Exists(Stable)||Hash(Self)!=Hash(Stable))){
                if(File.Exists(Stable)){
                    var v=FileVersionInfo.GetVersionInfo(Stable);
                    if(new Version(v.FileMajorPart,v.FileMinorPart,v.FileBuildPart)>new Version(VersionText))
                        throw new InvalidOperationException("后台程序版本较新，请从新版 Miro 管理词库任务。");
                }
                string temp=Stable+".pending";
                File.Copy(Self,temp,true);
                if(Hash(temp)!=Hash(Self))throw new IOException("更新程序复制校验失败。");
                File.Move(temp,Stable,true);
            }
            if(!Matches(cfg))Run("/Create","/TN",TaskName,"/SC","HOURLY","/MO","2","/TR","\""+Stable+"\" --update","/IT","/F");
            if(!Matches(TaskConfig()))throw new Exception("任务已提交，但路径、用户或检查周期不匹配。");
            Note($"已核实更新任务，每 {days} 天检查一次。");
        }catch(Exception e){
            Note($"更新任务失败 0x{e.HResult:X8}：{e.Message}");throw;
        }
    }
    public void RetrySchedule(){
        var o=Load();Schedule(o.Ice?o.Days:0);
    }
}

using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Xml.Linq;
using Microsoft.Win32;

namespace Miro;

public sealed partial class Manager {
    const string StartupKey=@"Software\Microsoft\Windows\CurrentVersion\Run";
    const string WeaselUpdates=@"Software\Rime\Weasel\Updates";
    const string CheckUpdates="CheckForUpdates";
    string LegacyFile=>Path.Combine(Home,"weasel-before.json");
    string LegacyRestored=>Path.Combine(Home,"weasel-restored");
    record Legacy(int Profiles,string Server,bool WasRunning,string? Auto,bool Numeric,bool Task,bool Shared=false,
                  bool Pending=false,bool Restoring=false,string? ServerHash=null);
    internal bool CanRestoreLegacy=>!Testing&&File.Exists(LegacyFile);
    static bool KnownWeasel(string path){
        if(!Path.IsPathFullyQualified(path)||!File.Exists(path)||
           !Path.GetFileName(path).Equals("WeaselServer.exe",StringComparison.OrdinalIgnoreCase))return false;
        var dir=new DirectoryInfo(Path.GetDirectoryName(path)!);
        return dir.Name.StartsWith("weasel-",StringComparison.OrdinalIgnoreCase)&&!dir.Attributes.HasFlag(FileAttributes.ReparsePoint)&&
            new[]{Environment.SpecialFolder.ProgramFiles,Environment.SpecialFolder.ProgramFilesX86}.Any(p=>
                string.Equals(dir.Parent?.FullName,Path.Combine(Environment.GetFolderPath(p),"Rime"),StringComparison.OrdinalIgnoreCase));
    }
    static string SharedServer(){
        using var key=Registry.LocalMachine.OpenSubKey(StartupKey);
        var server=(key?.GetValue("WeaselServer") as string??"").Trim('"');
        return KnownWeasel(server)?server:"";
    }
    internal bool SharedOffer=>CanRestoreLegacy&&SharedServer()!=""&&!ReadLegacy().Shared;
    Legacy ReadLegacy()=>JsonSerializer.Deserialize<Legacy>(File.ReadAllText(LegacyFile))!;

    static bool? LegacyTaskState(XDocument? task){
        if(task==null||!OwnedTask(task,Path.Combine(LegacyHome,Asset),"--update"))return null;
        var ns=task.Root!.Name.Namespace;
        return (bool?)task.Root.Element(ns+"Settings")?.Element(ns+"Enabled")??true;
    }
    static void ChangeLegacyTask(bool enabled){
        dynamic task=RegisteredTask(LegacyTask)??throw new IOException("旧版词库任务已移除。");
        var current=LegacyTaskState(XDocument.Parse((string)task.Xml))??
            throw new IOException("旧版词库任务归属已变化，已保留当前状态。");
        if(current==enabled)return;
        task.Enabled=enabled;
        if(LegacyTaskState(ReadTaskConfig(LegacyTask))!=enabled)
            throw new IOException("旧版词库任务状态未生效。");
    }
    static void WithTaskPermission(Action change,Action request){
        try{change();}
        catch(Exception e)when(e.HResult==unchecked((int)0x80070005)){request();}
    }
    static void SetLegacyTask(bool enabled){
        WithTaskPermission(()=>ChangeLegacyTask(enabled),()=>{
            Elevate((enabled?"--restore-legacy-task ":"--disable-legacy-task ")+OwnerId);
            if(LegacyTaskState(TaskConfig(LegacyTask))!=enabled)
                throw new IOException("无法确认旧版词库任务状态。");
        });
    }
    internal static int ElevatedLegacyTask(string[] args){
        // The helper takes no task name, command or path. Recheck both the
        // current account and the fixed v1.5 task under the elevated token.
        if(args.Length!=2||args[1]!=OwnerId)return 2;
        try{ChangeLegacyTask(args[0]=="--restore-legacy-task");return 0;}
        catch{return 3;}
    }
    static string LegacyServer(){
        var server=SharedServer();
        if(server==""){
            foreach(var proc in Process.GetProcessesByName("WeaselServer")){
                using(proc)try{
                    var file=proc.MainModule?.FileName??"";
                    if(KnownWeasel(file)&&Running(file)){server=file;break;}
                }catch(System.ComponentModel.Win32Exception){}
            }
        }
        return server;
    }
    bool LegacyRetryNeeded(){
        if(File.Exists(LegacyFile))return ReadLegacy() is {Pending:true,Restoring:false};
        if(File.Exists(LegacyRestored)||!File.Exists(Log))return false;
        // Early 1.6 previews deleted their snapshot after rolling back a
        // denied task change. Only retry that known failure on upgrade.
        var last=File.ReadLines(Log).LastOrDefault(s=>s.StartsWith("旧输入法未完全停用。",StringComparison.Ordinal)||
                                                   s.StartsWith("已保留旧程序和数据",StringComparison.Ordinal));
        return last?.StartsWith("旧输入法未完全停用。Windows 任务计划程序返回",StringComparison.Ordinal)==true;
    }
    int CurrentWeaselProfiles(){
        int mask=Exec(Deployer,"/weasel-profiles");
        if(mask is <0 or >31)throw new IOException("无法确认小狼毫的原始启用状态。");
        return mask;
    }
    Legacy? CaptureLegacy(){
        int mask=CurrentWeaselProfiles();
        var server=LegacyServer();
        bool task=LegacyTaskState(TaskConfig(LegacyTask))==true;
        if(mask==0&&server==""&&!task)return null;
        using var prefs=Registry.CurrentUser.OpenSubKey(WeaselUpdates);
        object? old=prefs?.GetValue(CheckUpdates);
        return new Legacy(mask,server,Running(server),old?.ToString(),old is int,task,
            Pending:true,ServerHash:server==""?null:Hash(server));
    }
    static void CheckLegacyServer(Legacy state){
        if(state.Server!=""&&(!KnownWeasel(state.Server)||
           state.ServerHash!=null&&Hash(state.Server)!=state.ServerHash||
           SharedServer() is {Length:>0} current&&!current.Equals(state.Server,StringComparison.OrdinalIgnoreCase)))
            throw new IOException("原小狼毫已更换，已保留恢复记录。");
    }
    [DllImport("user32.dll",CharSet=CharSet.Unicode)]
    static extern IntPtr FindWindowEx(IntPtr parent,IntPtr after,string cls,string? title);
    [DllImport("user32.dll")]static extern bool IsWindowVisible(IntPtr window);
    static bool LegacyIdle(){
        if(Composing())return false;
        var input=new LastInput{Size=8};
        if(!GetLastInputInfo(ref input)||unchecked((uint)Environment.TickCount-input.Tick)<1200)return false;
        // Stock Weasel has no Miro composition signal. A stationary user
        // can still be choosing a candidate after the keyboard goes idle.
        IntPtr panel=IntPtr.Zero;
        while((panel=FindWindowEx(IntPtr.Zero,panel,"WeaselPanel",null))!=IntPtr.Zero)
            if(IsWindowVisible(panel))return false;
        return true;
    }
    static void PauseLegacy(Legacy state){
        if(!state.WasRunning||!Running(state.Server))return;
        CheckLegacyServer(state);
        var wait=Stopwatch.StartNew();
        while(!LegacyIdle()){
            if(wait.Elapsed>=TimeSpan.FromSeconds(10))
                throw new IOException("正在输入，请先结束当前拼音后重试。");
            Thread.Sleep(150);
        }
        if(Exec(state.Server,"/q")!=0||!SpinWait.SpinUntil(()=>!Running(state.Server),TimeSpan.FromSeconds(5)))
            throw new IOException("旧版服务仍在使用中。");
    }
    static void ResumeLegacy(Legacy state){
        if(!state.WasRunning||Running(state.Server))return;
        CheckLegacyServer(state);
        using var server=Process.Start(new ProcessStartInfo(state.Server){
            UseShellExecute=false,WorkingDirectory=Path.GetDirectoryName(state.Server)!});
        if(!SpinWait.SpinUntil(()=>Running(state.Server),TimeSpan.FromSeconds(5)))
            throw new IOException("小狼毫未能恢复运行，已保留恢复记录。");
    }
    internal string RetryLegacy(bool first=false){
        if(Testing)return "";
        try{
            if(!first&&!LegacyRetryNeeded())return "";
            if(!Ready||!Installed||!Running(Core)||Exec(Deployer,"/ready")!=0)
                throw new IOException("请先确认 Miro 拼音服务可用。");
            var state=CanRestoreLegacy?ReadLegacy():CaptureLegacy();
            if(state==null||!state.Pending||state.Restoring)return "";
            CheckLegacyServer(state);
            Put(LegacyFile,JsonSerializer.Serialize(state));
            using var gate=new Mutex(false,@"Local\WeaselDeployerExclusiveMutex",out bool exclusive);
            if(!exclusive)throw new IOException("小狼毫正在部署，请稍后重试。");
            PauseLegacy(state);
            int disable=state.Profiles&CurrentWeaselProfiles();
            if(disable!=0&&Exec(Deployer,"/disable-weasel",disable.ToString())!=0)
                throw new IOException("未能停用小狼毫入口。");
            if(state.Profiles!=0||state.Server!=""){
                using var settings=Registry.CurrentUser.CreateSubKey(WeaselUpdates);
                if(state.Numeric)settings.SetValue(CheckUpdates,0);else settings.SetValue(CheckUpdates,"0");
            }
            if(state.Task)SetLegacyTask(false);
            Put(LegacyFile,JsonSerializer.Serialize(state with {Pending=false}));
            return "\n已保留旧程序和数据，可在「备份与帮助」恢复。"+(SharedOffer?"全机启动项尚未变更。":"");
        }catch(Exception e){
            return "\n旧输入法未完全停用。"+e.Message+" 可在「更新」中修复更新任务。";
        }
    }

    // A machine-wide Run entry is a separate, explicit opt-in. Keep its
    // original value in HKLM, never use an executable path supplied by a user.
    internal static int SharedStartup(bool restore){
        using var run=Registry.LocalMachine.OpenSubKey(StartupKey,true);
        using var machine=Registry.LocalMachine.CreateSubKey(RuntimeKey);
        if(run==null)return 1;
        const string saved="PreviousWeaselStartup";
        var pending=machine.GetValue(saved) as string;
        var current=run.GetValue("WeaselServer") as string;
        if(restore){
            if(current!=null||pending==null||!KnownWeasel(pending.Trim('"')))return 2;
            run.SetValue("WeaselServer",pending);
            machine.DeleteValue(saved);
        }else{
            if(pending!=null||current==null||!KnownWeasel(current.Trim('"')))return 3;
            machine.SetValue(saved,current);
            run.DeleteValue("WeaselServer");
        }
        return 0;
    }
    internal void SuspendShared(){
        if(!SharedOffer)throw new IOException("共用启动项已更改。");
        var old=ReadLegacy();
        if(!SharedServer().Equals(old.Server,StringComparison.OrdinalIgnoreCase))throw new IOException("小狼毫已变更。");
        Elevate("--disable-shared");
        Put(LegacyFile,JsonSerializer.Serialize(old with {Shared=true}));
    }
    internal void RestoreLegacy(){
        if(!CanRestoreLegacy)return;
        var state=ReadLegacy() with {Restoring=true};
        CheckLegacyServer(state);
        Put(LegacyFile,JsonSerializer.Serialize(state));
        if(state.Shared){
            Elevate("--restore-shared");
            state=state with {Shared=false};
            Put(LegacyFile,JsonSerializer.Serialize(state));
        }
        int enable=state.Profiles&~CurrentWeaselProfiles();
        if(state.Profiles is <0 or >31||enable!=0&&Exec(Deployer,"/restore-weasel",enable.ToString())!=0)
            throw new IOException("无法重新启用原有的小狼毫入口，恢复信息已保留。");
        if(state.Profiles!=0||state.Server!=""){
            using var settings=Registry.CurrentUser.CreateSubKey(WeaselUpdates);
            if(state.Auto==null)settings.DeleteValue(CheckUpdates,false);
            else if(state.Numeric)settings.SetValue(CheckUpdates,int.Parse(state.Auto));
            else settings.SetValue(CheckUpdates,state.Auto);
        }
        if(state.Task)SetLegacyTask(true);
        ResumeLegacy(state);
        Put(LegacyRestored,"1");
        File.Delete(LegacyFile);
    }
}

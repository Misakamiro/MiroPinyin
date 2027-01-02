using System.Diagnostics;
using System.IO;
using Microsoft.Win32;

namespace Miro;

public sealed partial class Manager {
    // The Setup wrapper is per-user. The runtime remains versioned in
    // Program Files and can be shared by other Windows accounts or loaded TIPs.
    const string SetupAppId="{79E8A74E-037B-4C28-B82E-06D8605D5D31}";
    const string SetupRegistry=@"Software\Microsoft\Windows\CurrentVersion\Uninstall\"+SetupAppId+"_is1";
    static string SetupFolder=>Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Programs","MiroPinyin");
    string SetupDetachedFile=>Path.Combine(Home,"setup-detached");
    internal bool SetupDetached=>File.Exists(SetupDetachedFile);
    void MarkSetupDetached()=>Put(SetupDetachedFile,"1");
    void ClearSetupDetached()=>File.Delete(SetupDetachedFile);

    static bool OwnedSetupStartup(string? value,string programRoot){
        if(string.IsNullOrWhiteSpace(value))return false;
        // ConfigureStartup always writes a quoted absolute executable path and
        // no arguments. Never remove a same-named user/custom startup command.
        if(value.Length<2||value[0]!='"'||value[^1]!='"')return false;
        var path=value[1..^1];
        try{
            if(!Path.IsPathFullyQualified(path)||!Path.GetFileName(path).Equals("MiroServer.exe",StringComparison.OrdinalIgnoreCase))
                return false;
            var dir=Path.GetDirectoryName(Path.GetFullPath(path));
            return dir!=null&&
                string.Equals(Path.GetDirectoryName(dir),Path.TrimEndingDirectorySeparator(Path.GetFullPath(programRoot)),StringComparison.OrdinalIgnoreCase)&&
                System.Text.RegularExpressions.Regex.IsMatch(Path.GetFileName(dir),@"\A\d+\.\d+\.\d+-[A-F0-9]{16}\z");
        }catch(Exception e)when(e is ArgumentException or NotSupportedException or IOException){return false;}
    }
    void VerifySetupTasks(){
        foreach(var (name,argument) in new[]{(TaskName,"--update"),(SoftwareTask,"--check-background")}){
            var config=TaskConfig(name);
            if(config==null)continue;
            var command=config.Descendants().FirstOrDefault(x=>x.Name.LocalName=="Command")?.Value.Trim().Trim('"')??"";
            if(!OwnedTask(config,command,argument)||!Path.IsPathFullyQualified(command)||
               !Path.GetFileName(command).Equals(Asset,StringComparison.OrdinalIgnoreCase)||
               !Path.GetFullPath(command).StartsWith(ProgramRoot+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase))
                throw new IOException("发现不属于 Miro 的同名计划任务，已保留。");
        }
    }
    void VerifySetupStartup(){
        using var startup=Registry.CurrentUser.OpenSubKey(StartupKey);
        var old=startup?.GetValue("MiroPinyin");
        if(old!=null&&!OwnedSetupStartup(old as string,ProgramRoot))
            throw new IOException("Miro 拼音的启动项已被其他程序更改，已保留。");
    }
    void RemoveSetupStartup(){
        using var startup=Registry.CurrentUser.OpenSubKey(StartupKey,true);
        var old=startup?.GetValue("MiroPinyin");
        if(old==null)return;
        if(!OwnedSetupStartup(old as string,ProgramRoot))
            throw new IOException("Miro 拼音的启动项已变化，已保留。");
        startup!.DeleteValue("MiroPinyin",false);
    }
    int CurrentMiroProfile(){
        // Native helper returns 0/1 on a successful read; all other exit
        // codes are failures, not a claim that the profile is disabled.
        var profile=Exec(Deployer,"/miro-profiles");
        if(profile is <0 or >1)throw new IOException("无法确认当前账户的 Miro 输入法状态。");
        return profile;
    }
    void DisableSetupProfile(){
        if(CurrentMiroProfile()!=0){
            if(Exec(Deployer,"/disable-miro")!=0||CurrentMiroProfile()!=0)
                throw new IOException("无法移除当前账户的 Miro 输入法。请先切换到其他输入法并重试。");
        }
    }
    void StopSetupServices(){
        if(!Directory.Exists(ProgramRoot))return;
        foreach(var dir in Directory.EnumerateDirectories(ProgramRoot)){
            if(File.GetAttributes(dir).HasFlag(FileAttributes.ReparsePoint)||
               !System.Text.RegularExpressions.Regex.IsMatch(Path.GetFileName(dir),@"\A\d+\.\d+\.\d+-[A-F0-9]{16}\z"))continue;
            // StopCore only touches the matching executable in this session.
            StopCore(dir);
        }
    }
    internal void RefreshSetupRegistration(){
        if(Testing||!Ready)return;
        using var hive=RegistryKey.OpenBaseKey(RegistryHive.CurrentUser,RegistryView.Registry64);
        using var key=hive.OpenSubKey(SetupRegistry,true);
        if(key==null)return; // portable installation has no Setup ARP entry
        var location=key.GetValue("InstallLocation") as string;
        if(location==null||!string.Equals(Path.TrimEndingDirectorySeparator(location),
             Path.TrimEndingDirectorySeparator(SetupFolder),StringComparison.OrdinalIgnoreCase))return;
        var active=ParseVersion(Path.GetFileName(Bin).Split('-')[0]);
        key.SetValue("DisplayVersion",active.ToString(3));
    }

    void DetachSetup(){
        if(Testing)throw new InvalidOperationException("测试环境不能卸载系统输入法。");
        RecoverActivation();
        EnsureIdle();
        Detect();
        if(!Ready||!Enhanced)throw new IOException("输入组件不完整，请先使用安装包修复后再卸载。");
        var registration=ReadRegistration();
        var active=registration.X64.Active;
        if(active==""||registration.Registering!=null||!RegistrationMatches(registration,active))
            throw new IOException("系统输入组件注册不一致，请先使用安装包修复。");
        VerifySetupTasks();
        VerifySetupStartup();
        using var switching=new Mutex(false,@"Local\MiroPinyin.ExclusiveDeploy",out var exclusive);
        if(!exclusive)throw new IOException("输入法正在部署，请稍后重试。");
        EnsureIdle();
        // Restore only the original account's captured Weasel settings first.
        // An incomplete restore leaves the current Miro installation usable.
        if(CanRestoreLegacy)RestoreLegacy();
        EnsureIdle();

        // The marker blocks ordinary server/autoupdate starts even if an older
        // host still has our TIP DLL mapped. It also makes failed detach
        // retryable rather than pretending the profile is completely active.
        MarkSetupDetached();
        File.Delete(Consent);
        DisableSetupProfile();
        ScheduleTask(TaskName,"--update",false);
        ScheduleTask(SoftwareTask,"--check-background",false);
        RemoveSetupStartup();
        StopSetupServices();
        // Deliberately retain options, dictionaries, learned data and all
        // shared runtime versions. Inno owns only its per-user wrapper files.
        Note("已卸载当前账户的 Miro 拼音，个人数据和共享输入组件已保留。");
    }

    internal static bool AcquireManagerMutex(Mutex mutex,bool created,bool waitForSetup){
        if(created)return true;
        try{return mutex.WaitOne(waitForSetup?TimeSpan.FromSeconds(15):TimeSpan.Zero);}
        catch(AbandonedMutexException){return true;} // ownership acquired; RecoverActivation checks state
    }

    internal int RunSetupCommand(string[] args,Mutex mutex){
        if(args.Length==0)return 2;
        var action=args[0];
        bool quiet=args.Skip(1).Contains("--quiet",StringComparer.Ordinal);
        var options=args.Skip(1).Where(x=>x!="--quiet").ToArray();
        if(action=="--setup-install"){
            if(options.Length>1||options.Any(x=>x is not ("--smart" or "--light")))return 2;
        }else if(action is "--setup-uninstall" or "--setup-refresh" or "--setup-open"){
            if(options.Length!=0)return 2;
        }else return 2;
        try{
            if(Testing)throw new InvalidOperationException("测试环境不能更改系统输入法。");
            RecoverActivation();
            Detect();
            if(action=="--setup-refresh"){
                RefreshSetupRegistration();
                return 0;
            }
            if(Ready&&File.Exists(Stable)&&!Self.Equals(Stable,StringComparison.OrdinalIgnoreCase)){
                var active=ParseVersion(Path.GetFileName(Bin).Split('-')[0]);
                var current=ParseVersion(VersionText);
                // The fixed Setup launcher may be older than the active signed
                // manager after online updates. Always use the active newer
                // engine for open/uninstall, not obsolete setup code.
                bool forward=active>current||active==current&&(action is "--setup-open" or "--setup-uninstall");
                if(forward){
                    mutex.ReleaseMutex();
                    using var child=Launch(Stable,action=="--setup-open"?[]:args);
                    if(action=="--setup-open")return 0;
                    child.WaitForExit();
                    return child.ExitCode;
                }
            }
            if(action=="--setup-open")return Desktop.Run(this);
            if(action=="--setup-uninstall"){
                DetachSetup();
                return 0;
            }
            bool? smart=options.Length==0?null:options[0]=="--smart";
            // A same-build Setup repair must not trust Active and file presence
            // alone: either COM view or the machine registration journal can
            // still be inconsistent after an interrupted external operation.
            var registration=ReadRegistration();
            if(!NeedsInstall&&registration.Registering==null&&RegistrationMatches(registration,RuntimeId)){
                EnsureIdle();
                StartCore(Bin);
                if(CurrentMiroProfile()==0&&Exec(Deployer,"/enable-miro")!=0)
                    throw new IOException("无法重新启用 Miro 输入法。");
                RetrySchedule();
                RefreshSetupRegistration();
                return 0;
            }
            Install(new Options{Smart=smart??false},smart).GetAwaiter().GetResult();
            RefreshSetupRegistration();
            return 0;
        }catch(Exception ex){
            try{Note("安装或卸载未完成："+ex.Message);}catch(IOException){}catch(UnauthorizedAccessException){}
            if(!quiet)System.Windows.MessageBox.Show(ex.Message,"Miro 拼音 Setup",System.Windows.MessageBoxButton.OK,System.Windows.MessageBoxImage.Warning);
            return 1;
        }
    }

    internal static void TestSetupContracts(){
        // Reproduce the wrapper -> installed manager handoff: the wrapper
        // releases ownership but retains its handle while waiting for the
        // child. The named object remains present, so createdNew is false.
        string mutexName=@"Local\Miro-Test-manager-"+Guid.NewGuid().ToString("N");
        using(var wrapper=new Mutex(true,mutexName,out bool created)){
            if(!created)throw new InvalidDataException("Setup mutex test collision.");
            bool blocked=Task.Run(()=>{
                using var contender=new Mutex(true,mutexName,out bool made);
                bool acquired=AcquireManagerMutex(contender,made,false);
                if(acquired)contender.ReleaseMutex();
                return !acquired;
            }).GetAwaiter().GetResult();
            if(!blocked)throw new InvalidDataException("Manager mutex admitted a concurrent owner.");
            wrapper.ReleaseMutex();
            using var child=new Mutex(true,mutexName,out bool childCreated);
            if(childCreated||!AcquireManagerMutex(child,childCreated,true))
                throw new InvalidDataException("Forwarded manager did not acquire released existing mutex.");
            child.ReleaseMutex();
        }
        const string root=@"C:\Program Files\MiroPinyin";
        string Quote(string value)=>"\""+value+"\"";
        if(!OwnedSetupStartup(Quote(root+@"\1.6.4-AAAAAAAAAAAAAAAA\MiroServer.exe"),root)||
           OwnedSetupStartup(Quote(root+@"\other\MiroServer.exe"),root)||
           OwnedSetupStartup(Quote(root+@"\1.6.4-AAAAAAAAAAAAAAAA\MiroServer.exe")+" --other",root)||
           OwnedSetupStartup(Quote(root+@"-evil\1.6.4-AAAAAAAAAAAAAAAA\MiroServer.exe"),root))
            throw new InvalidDataException("Setup startup ownership failed.");
        var folder=Directory.CreateTempSubdirectory("Miro-Setup-Test-");
        try{
            var fixture=new Manager(folder.FullName);
            Directory.CreateDirectory(fixture.Root);
            Put(fixture.State,System.Text.Json.JsonSerializer.Serialize(new Options{Smart=false},Json));
            File.WriteAllText(fixture.Words,"fixture\tfixture\t10\n");
            fixture.MarkSetupDetached();
            if(!fixture.SetupDetached||!fixture.Installed||!File.Exists(fixture.Words))
                throw new InvalidDataException("Detaching lost preserved configuration.");
            fixture.ClearSetupDetached();
            if(fixture.SetupDetached||!fixture.Installed||!File.Exists(fixture.Words))
                throw new InvalidDataException("Reattaching lost preserved configuration.");
        }finally{folder.Delete(true);}
    }
}

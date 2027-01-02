using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace Miro;

public sealed partial class Manager {
    const string RuntimeKey=@"Software\MiroPinyin\Runtime";
    const string MiroClass="{3C5F0341-A49A-49E9-9BFD-91D58C89C2EC}";
    static string ProgramRoot=>Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),"MiroPinyin");
    static string LegacyHome=>Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"MiroPinyin");
    static readonly Lazy<string> BuildHash=new(()=>Hash(Self));
    static string RuntimeId=>VersionText+"-"+BuildHash.Value[..16];
    static string DirectoryFor(string id){
        if(!Regex.IsMatch(id,@"\A\d+\.\d+\.\d+-[A-F0-9]{16}\z"))throw new InvalidDataException("无效的组件版本。");
        return Path.Combine(ProgramRoot,id);
    }
    static string ActiveDirectory(){
        using var hive=RegistryKey.OpenBaseKey(RegistryHive.LocalMachine,RegistryView.Registry64);
        using var key=hive.OpenSubKey(RuntimeKey);
        return key?.GetValue("Active") is string id && id!=""?DirectoryFor(id):"";
    }

    static Dictionary<string,string> RuntimeFiles(string json){
        using var doc=JsonDocument.Parse(json);
        var map=doc.RootElement.GetProperty("files").Deserialize<Dictionary<string,string>>()!;
        foreach(var required in new[]{"MiroServer.exe","MiroDeployer.exe","x64/MiroTSF.dll","x86/MiroTSF.dll","rime.dll","data/weasel.yaml","data/default.yaml"})
            if(!map.ContainsKey(required))throw new InvalidDataException("组件缺失 "+required);
        return map;
    }
    static void VerifyRuntime(string dir,string json){
        foreach(var (name,expected) in RuntimeFiles(json)){
            var file=Path.Combine(dir,name);
            if(!File.Exists(file)||!Hash(file).Equals(expected,StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("组件校验失败 "+name);
        }
    }

    internal static void ExtractRuntime(string dir){
        using var pack=Resource();
        string json=Text(pack,"runtime.json");
        Directory.CreateDirectory(dir);
        foreach(var name in RuntimeFiles(json).Keys){
            var dest=Path.GetFullPath(Path.Combine(dir,name));
            if(!dest.StartsWith(Path.GetFullPath(dir)+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("组件路径异常。");
            Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
            pack.GetEntry("native/"+name)!.ExtractToFile(dest,false);
        }
        VerifyRuntime(dir,json);
        Put(Path.Combine(dir,"runtime.json"),json);
    }

    // Only the elevated copy writes Program Files and machine COM registration.
    // Recovery reads both registry views; Active alone can lag behind COM during
    // an interrupted registration or pointer update.
    const string ClassKey=@"Software\Classes\CLSID\"+MiroClass+@"\InprocServer32";
    sealed record RegistrationView(string Active,string Root,string Dll);
    sealed record RegistrationState(RegistrationView X86,RegistrationView X64,string Previous,string? Registering);
    enum RegistrationRecovery { None, Rollback, Conflict }
    static RegistrationState ReadRegistration(){
        RegistrationView View(RegistryView view){
            using var hive=RegistryKey.OpenBaseKey(RegistryHive.LocalMachine,view);
            using var key=hive.OpenSubKey(RuntimeKey);
            using var cls=hive.OpenSubKey(ClassKey);
            return new(key?.GetValue("Active") as string??"",key?.GetValue("WeaselRoot") as string??"",
                cls?.GetValue("") as string??"");
        }
        using var machine=RegistryKey.OpenBaseKey(RegistryHive.LocalMachine,RegistryView.Registry64);
        using var journal=machine.OpenSubKey(RuntimeKey);
        return new(View(RegistryView.Registry32),View(RegistryView.Registry64),
            journal?.GetValue("Previous") as string??"",journal?.GetValue("Registering") as string);
    }
    static bool EqualRegistration(string? actual,string? expected)=>
        string.Equals(actual,expected,StringComparison.OrdinalIgnoreCase);
    static string RegistrationRoot(string id)=>id==""?"":DirectoryFor(id);
    static string RegistrationDll(string id,string arch)=>id==""?"":Path.Combine(DirectoryFor(id),arch,"MiroTSF.dll");
    static bool RegistrationMatches(RegistrationState state,string id){
        bool Match(RegistrationView view,string arch)=>
            EqualRegistration(view.Active,id)&&EqualRegistration(view.Root,RegistrationRoot(id))&&
            EqualRegistration(view.Dll,RegistrationDll(id,arch));
        return Match(state.X86,"x86")&&Match(state.X64,"x64");
    }
    static RegistrationRecovery AssessRegistration(RegistrationState state,string target,string previous){
        // The caller's expected ids never select arbitrary files. They must agree
        // with the machine-owned journal and observed component paths before we
        // allow any privileged rollback.
        _=DirectoryFor(target);
        if(previous!="")_=DirectoryFor(previous);
        if(state.Registering==null&&RegistrationMatches(state,previous))return RegistrationRecovery.None;
        if(!EqualRegistration(state.Previous,previous)||
           state.Registering!=null&&!EqualRegistration(state.Registering,target))
            return RegistrationRecovery.Conflict;
        bool Either(string actual,string a,string b)=>EqualRegistration(actual,a)||EqualRegistration(actual,b);
        bool Related(RegistrationView view,string arch)=>
            Either(view.Active,target,previous)&&
            Either(view.Root,RegistrationRoot(target),RegistrationRoot(previous))&&
            (view.Dll==""||Either(view.Dll,RegistrationDll(target,arch),RegistrationDll(previous,arch)));
        if(!Related(state.X86,"x86")||!Related(state.X64,"x64"))return RegistrationRecovery.Conflict;
        // Without a Registering marker, require evidence that this target was
        // involved (the marker is normally cleared only after full registration).
        if(state.Registering==null&&target!=previous&&
           !new[]{state.X86.Active,state.X64.Active}.Any(x=>EqualRegistration(x,target))&&
           !new[]{state.X86.Root,state.X64.Root}.Any(x=>EqualRegistration(x,RegistrationRoot(target)))&&
           !EqualRegistration(state.X86.Dll,RegistrationDll(target,"x86"))&&
           !EqualRegistration(state.X64.Dll,RegistrationDll(target,"x64")))
            return RegistrationRecovery.Conflict;
        return RegistrationRecovery.Rollback;
    }
    static void RegisterComponents(string dir,bool remove){
        foreach(var arch in new[]{"x86","x64"}){
            var tool=Path.Combine(Environment.GetFolderPath(arch=="x86"?
                Environment.SpecialFolder.SystemX86:Environment.SpecialFolder.System),"regsvr32.exe");
            var dll=Path.Combine(dir,arch,"MiroTSF.dll");
            using var hive=RegistryKey.OpenBaseKey(RegistryHive.LocalMachine,arch=="x86"?RegistryView.Registry32:RegistryView.Registry64);
            using(var existing=hive.OpenSubKey(ClassKey)){
                if(remove&&!EqualRegistration(existing?.GetValue("") as string,dll))continue;
            }
            if(Exec(tool,remove?["/s","/u",dll]:["/s",dll])!=0)
                throw new IOException("Windows 输入组件注册失败 "+arch);
            using var check=hive.OpenSubKey(ClassKey);
            var actual=check?.GetValue("") as string;
            if(remove?actual!=null:!EqualRegistration(actual,dll))
                throw new IOException("Windows 输入组件注册状态未生效 "+arch);
        }
    }
    static void PointTo(string id){
        foreach(var view in new[]{RegistryView.Registry32,RegistryView.Registry64}){
            using var hive=RegistryKey.OpenBaseKey(RegistryHive.LocalMachine,view);
            using var key=hive.CreateSubKey(RuntimeKey);
            if(id==""){
                key.DeleteValue("Active",false);
                key.DeleteValue("WeaselRoot",false);
            }else{
                key.SetValue("WeaselRoot",DirectoryFor(id));
                key.SetValue("Active",id);
            }
        }
    }
    static void RestoreRegistration(string previous,string attempted){
        if(previous=="")RegisterComponents(DirectoryFor(attempted),true);
        else RegisterComponents(DirectoryFor(previous),false);
        PointTo(previous);
        if(!RegistrationMatches(ReadRegistration(),previous))
            throw new IOException("两种位数的输入组件恢复状态不一致。");
    }
    internal static int RegisterRuntime(bool rollback,string[] args){
        if(!Environment.Is64BitProcess||!new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator))return 2;
        using var gate=new Mutex(true,@"Global\MiroPinyin.Register",out var own);
        if(!own)return 3;
        try{
            using var hive=RegistryKey.OpenBaseKey(RegistryHive.LocalMachine,RegistryView.Registry64);
            using var key=hive.CreateSubKey(RuntimeKey);
            if(rollback){
                if(args.Length!=3)return 4;
                string target=args[1],previous=args[2]=="-"?"":args[2];
                var decision=AssessRegistration(ReadRegistration(),target,previous);
                if(decision==RegistrationRecovery.Conflict)return 4;
                if(decision==RegistrationRecovery.Rollback){
                    RestoreRegistration(previous,target);
                    key.DeleteValue("Registering",false);
                    key.Flush();
                }
                return 0;
            }
            if(args.Length!=1)return 4;
            var state=ReadRegistration();
            string old=state.X64.Active;
            if(state.Registering is string interrupted){
                old=state.Previous;
                if(AssessRegistration(state,interrupted,old)!=RegistrationRecovery.Rollback)return 4;
                RestoreRegistration(old,interrupted);
                key.DeleteValue("Registering");
                key.Flush();
            }
            if(old!=""&&ParseVersion(old.Split('-')[0])>ParseVersion(VersionText))return 5;
            string dest=DirectoryFor(RuntimeId);
            Directory.CreateDirectory(ProgramRoot);
            if(File.GetAttributes(ProgramRoot).HasFlag(FileAttributes.ReparsePoint))return 6;
            if(!Directory.Exists(dest)){
                string stage=dest+"."+Guid.NewGuid().ToString("N");
                ExtractRuntime(stage);
                File.Copy(Self,Path.Combine(stage,Asset));
                Directory.Move(stage,dest);
            }
            if(File.GetAttributes(dest).HasFlag(FileAttributes.ReparsePoint)||Hash(Path.Combine(dest,Asset))!=BuildHash.Value)return 7;
            using(var pack=Resource())VerifyRuntime(dest,Text(pack,"runtime.json"));
            key.SetValue("Previous",old);
            key.SetValue("Registering",RuntimeId);
            key.Flush();
            try{
                RegisterComponents(dest,false);
                PointTo(RuntimeId);
                if(!RegistrationMatches(ReadRegistration(),RuntimeId))
                    throw new IOException("两种位数的输入组件注册结果不一致。");
            }catch{
                RestoreRegistration(old,RuntimeId);
                key.DeleteValue("Registering");
                key.Flush();
                throw;
            }
            key.DeleteValue("Registering");
            key.Flush();
            return 0;
        }catch(Exception e){
            System.Windows.MessageBox.Show(e.Message,"Miro 拼音");
            return 8;
        }
    }
    // Pure state fixtures: no registry writes or input services are involved.
    internal static void VerifyRegistrationRecovery(){
        const string a="1.6.1-AAAAAAAAAAAAAAAA",b="1.6.2-BBBBBBBBBBBBBBBB",c="1.6.3-CCCCCCCCCCCCCCCC";
        RegistrationView View(string pointer,string component,string arch)=>
            new(pointer,RegistrationRoot(pointer),RegistrationDll(component,arch));
        RegistrationState State(string pointer32,string dll32,string pointer64,string dll64,string previous,string? marker)=>
            new(View(pointer32,dll32,"x86"),View(pointer64,dll64,"x64"),previous,marker);
        void Expect(RegistrationState state,string target,string previous,RegistrationRecovery expected){
            if(AssessRegistration(state,target,previous)!=expected)
                throw new InvalidDataException("Registration recovery regression: "+expected);
        }
        Expect(State(a,a,a,a,"",null),b,a,RegistrationRecovery.None);
        Expect(State(a,b,a,a,a,b),b,a,RegistrationRecovery.Rollback); // x86 only
        Expect(State(b,b,a,b,a,b),b,a,RegistrationRecovery.Rollback); // partial pointer write
        var pointerMid=State(a,b,a,b,a,b);
        Expect(pointerMid with {X86=pointerMid.X86 with {Root=RegistrationRoot(b)}},b,a,RegistrationRecovery.Rollback); // root written before pointer
        Expect(State(a,b,a,a,a,null),b,a,RegistrationRecovery.Rollback); // observed split paths even without marker
        Expect(State(b,b,b,b,a,null),b,a,RegistrationRecovery.Rollback); // user commit not recorded
        Expect(State("",b,"","","",b),b,"",RegistrationRecovery.Rollback); // interrupted first install
        Expect(State(a,a,a,a,a,b),b,a,RegistrationRecovery.Rollback); // marker remains after rollback
        Expect(State(a,c,a,a,a,b),b,a,RegistrationRecovery.Conflict); // unrelated COM
        Expect(State(c,c,c,c,b,null),b,a,RegistrationRecovery.Conflict); // later installation
        Expect(State(a,a,a,a,a,c),b,a,RegistrationRecovery.Conflict); // other transaction
        Expect(State(a,b,a,a,c,b),b,a,RegistrationRecovery.Conflict); // wrong previous
        Expect(State(a,a,a,a,a,null),a,a,RegistrationRecovery.None);
        Expect(State(a,"",a,a,a,a),a,a,RegistrationRecovery.Rollback); // interrupted same-build repair
    }
    static void Elevate(string action){
        using var child=Process.Start(new ProcessStartInfo(Self,action){UseShellExecute=true,Verb="runas"})!;
        child.WaitForExit();
        if(child.ExitCode!=0)throw new InvalidOperationException("系统组件操作未完成，错误码 "+child.ExitCode);
    }

    static bool TryClientVersion(string id,out Version version){
        version=new Version(0,0,0);
        if(!Regex.IsMatch(id,@"\A[0-9]+\.[0-9]+\.[0-9]+-[A-F0-9]{16}\z"))return false;
        try{version=ParseVersion(id.Split('-')[0]);}
        catch(InvalidDataException){return false;}
        return version.Major<=4095&&version.Minor<=1023&&version.Build<=1023;
    }
    static bool HasClients(string id){
        if(ClientMarker(id))return true;
        if(!TryClientVersion(id,out var v))return false;
        int build=(v.Major<<20)|(v.Minor<<10)|v.Build;
        // Original previews only identified their numeric version.
        return ClientMarker(unchecked((uint)build).ToString());
    }
    static bool ClientMarker(string id){
        try{
            if(!EventWaitHandle.TryOpenExisting(@"Local\MiroPinyin.Client."+id,out var mark))return false;
            mark.Dispose();
            return true;
        }catch(UnauthorizedAccessException){return true;}
    }
    static int Protocol(string json){
        using var doc=JsonDocument.Parse(json);
        return doc.RootElement.ValueKind==JsonValueKind.Object&&doc.RootElement.EnumerateObject().Count(p=>p.NameEquals("protocol"))==1&&
            doc.RootElement.TryGetProperty("protocol",out var number)&&
            number.ValueKind==JsonValueKind.Number&&number.TryGetInt32(out int protocol)&&protocol>0?protocol:0;
    }
    static HashSet<int> AcceptedProtocols(string json){
        int own=Protocol(json);
        if(own==0)throw new InvalidDataException("更新包的输入组件协议清单无效。");
        using var doc=JsonDocument.Parse(json);
        if(!doc.RootElement.TryGetProperty("acceptedClientProtocols",out var accepted))return [own];
        if(doc.RootElement.EnumerateObject().Count(p=>p.NameEquals("acceptedClientProtocols"))!=1||accepted.ValueKind!=JsonValueKind.Array)throw new InvalidDataException("更新包的兼容协议清单无效。");
        var result=new HashSet<int>();
        foreach(var entry in accepted.EnumerateArray())
            if(entry.ValueKind!=JsonValueKind.Number||!entry.TryGetInt32(out int n)||n<=0||!result.Add(n)||result.Count>16)
                throw new InvalidDataException("更新包的兼容协议清单无效。");
        if(!result.Contains(own))throw new InvalidDataException("更新包必须支持自身的输入组件协议。");
        return result;
    }
    static int InstalledClientProtocol(string directory){
        try{
            var info=Path.Combine(directory,"runtime.json");
            return File.Exists(info)?Protocol(File.ReadAllText(info)):0;
        }catch(Exception e)when(e is IOException or UnauthorizedAccessException or JsonException){return 0;}
    }
    static bool CompatibleHeldClient(HashSet<int> accepted,int protocol,string id,Version target){
        if(!accepted.Contains(protocol)||!TryClientVersion(id,out var version)||version>target)return false;
        // This exactly matches the native StartSession version bounds. A
        // manifest may opt into a proven protocol, not an arbitrary build.
        return protocol switch {
            1=>version>=new Version(1,6,0)&&version<=new Version(1,6,2),
            2=>version>=new Version(1,6,3),
            _=>false
        };
    }
    static List<string> IncompatibleClientDirectories(string active){
        if(active=="")return [];
        using var pack=Resource();
        // The new server's manifest, not the current installed client's
        // protocol, declares what may stay loaded during this activation.
        var accepted=AcceptedProtocols(Text(pack,"runtime.json"));
        var blocked=new List<string>();
        foreach(var item in Directory.EnumerateDirectories(ProgramRoot)){
            var id=Path.GetFileName(item);
            if(!Regex.IsMatch(id,@"\A\d+\.\d+\.\d+-[A-F0-9]{16}\z")||!HasClients(id))continue;
            if(!CompatibleHeldClient(accepted,InstalledClientProtocol(item),id,ParseVersion(VersionText)))blocked.Add(item);
        }
        return blocked;
    }
    static bool IncompatibleClients(string active)=>IncompatibleClientDirectories(active).Count!=0;
    static string? UpdateBlocker(string active){
        if(Composing())return "请先完成或取消正在输入的拼音，再重试安装。旧版本仍可正常输入。";
        var blocked=IncompatibleClientDirectories(active);
        if(blocked.Count==0)return null;
        var files=blocked.SelectMany(dir=>new[]{"x86","x64"}.Select(arch=>Path.Combine(dir,arch,"MiroTSF.dll")))
            .Where(File.Exists).ToArray();
        var names=ClientNames(files);
        var applications=names.Length==0?"仍使用旧输入组件的应用":string.Join("、",names);
        return $"请先保存工作，并正常关闭{applications}后重试。无需重启 Windows，程序不会强制关闭这些应用。";
    }

    static bool Running(string path){
        if(!Path.IsPathFullyQualified(path))return false;
        using var current=Process.GetCurrentProcess();
        foreach(var p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(path))){
            using(p)try{
                if(p.SessionId==current.SessionId&&
                   path.Equals(p.MainModule?.FileName,StringComparison.OrdinalIgnoreCase))return true;
            }catch(Exception e)when(e is System.ComponentModel.Win32Exception or InvalidOperationException){}
        }
        return false;
    }
    // Ask Restart Manager only about our older TIP files. No window titles,
    // command lines, shutdown requests or persistent process list.
    [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]
    struct ClientInfo {
        public int Pid;
        public System.Runtime.InteropServices.ComTypes.FILETIME Start;
        [MarshalAs(UnmanagedType.ByValTStr,SizeConst=256)]public string App;
        [MarshalAs(UnmanagedType.ByValTStr,SizeConst=64)]public string Service;
        public uint Type,Status,Session,Restartable;
    }
    [DllImport("rstrtmgr.dll",CharSet=CharSet.Unicode)]
    static extern int RmStartSession(out uint handle,uint flags,System.Text.StringBuilder key);
    [DllImport("rstrtmgr.dll",CharSet=CharSet.Unicode)]
    static extern int RmRegisterResources(uint handle,uint count,string[] files,uint apps,IntPtr processes,uint services,IntPtr names);
    [DllImport("rstrtmgr.dll")]
    static extern int RmGetList(uint handle,out uint needed,ref uint count,[Out] ClientInfo[] info,out uint reason);
    [DllImport("rstrtmgr.dll")]static extern int RmEndSession(uint handle);
    static string[] ClientNames(string[] files){
        if(files.Length==0||RmStartSession(out uint handle,0,new System.Text.StringBuilder(33))!=0)return [];
        try{
            if(RmRegisterResources(handle,(uint)files.Length,files,0,IntPtr.Zero,0,IntPtr.Zero)!=0)return [];
            uint count=64;
            var info=new ClientInfo[count];
            int result=RmGetList(handle,out var needed,ref count,info,out _);
            if(result==234&&needed<=1024){
                count=needed;
                info=new ClientInfo[count];
                result=RmGetList(handle,out _,ref count,info,out _);
            }
            if(result!=0)return [];
            using var self=Process.GetCurrentProcess();
            var apps=new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
            for(int i=0;i<count;i++){
                var client=info[i];
                if(client.Session!=self.SessionId||client.Pid==self.Id)continue;
                try{
                    using var host=Process.GetProcessById(client.Pid);
                    long start=((long)client.Start.dwHighDateTime<<32)|(uint)client.Start.dwLowDateTime;
                    if(host.StartTime.ToFileTimeUtc()==start)apps.Add(host.ProcessName);
                }catch(Exception e)when(e is ArgumentException or InvalidOperationException or System.ComponentModel.Win32Exception){}
            }
            return apps.ToArray();
        }finally{RmEndSession(handle);}
    }
    string OldClientHint(){
        if(Testing||!Directory.Exists(ProgramRoot))return "";
        var files=new List<string>();
        foreach(var previous in Directory.EnumerateDirectories(ProgramRoot)){
            var id=Path.GetFileName(previous);
            if(!Regex.IsMatch(id,@"\A\d+\.\d+\.\d+-[A-F0-9]{16}\z")||previous.Equals(Bin,StringComparison.OrdinalIgnoreCase))continue;
            if(!HasClients(id))continue;
            foreach(var arch in new[]{"x86","x64"}){
                var path=Path.Combine(previous,arch,"MiroTSF.dll");
                if(File.Exists(path))files.Add(path);
            }
        }
        if(files.Count==0)return "";
        var names=ClientNames(files.ToArray());
        var apps=names.Length==0?"部分已打开的应用":string.Join("、",names);
        return $"新版本已安装。{apps} 仍加载旧组件，下次打开这些应用时生效。";
    }
    static bool Composing(){
        try{
            if(!EventWaitHandle.TryOpenExisting(@"Local\MiroPinyin.Composing",out var active))return false;
            active.Dispose();return true;
        }catch(UnauthorizedAccessException){return true;}
    }
    static void EnsureIdle(){
        if(Composing())throw new InvalidOperationException("正在输入，请确认或取消当前拼音后再试。");
    }
    static void StopCore(string dir){
        var server=Path.Combine(dir,"MiroServer.exe");
        if(!Running(server))return;
        EnsureIdle();
        if(Exec(server,"/q")!=0||!SpinWait.SpinUntil(()=>!Running(server),TimeSpan.FromSeconds(6)))
            throw new IOException("输入服务忙，请结束当前输入后重试。");
    }
    static void StartCore(string dir){
        var server=Path.Combine(dir,"MiroServer.exe");
        if(!Running(server)){
            var start=new ProcessStartInfo(server){WorkingDirectory=dir,UseShellExecute=false};
            start.Environment.Remove("MIRO_STAGE_DATA");
            using var process=Process.Start(start);
        }
        var timeout=Stopwatch.StartNew();
        do{
            Thread.Sleep(250);
            if(Running(server)&&Exec(Path.Combine(dir,"MiroDeployer.exe"),"/ready")==0)return;
        }while(timeout.Elapsed<TimeSpan.FromSeconds(20));
        throw new IOException("新版输入服务没有建立可用的输入会话。");
    }
    static void CompileIsolated(string bin,string data,string mode="/deploy"){
        var info=new ProcessStartInfo(Path.Combine(bin,"MiroDeployer.exe")){
            UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=bin};
        info.ArgumentList.Add(mode);
        info.Environment["MIRO_STAGE_DATA"]=Path.GetFullPath(data);
        using var process=Process.Start(info)!;
        if(!process.WaitForExit(180000)){process.Kill();throw new TimeoutException("隔离部署超时。");}
        if(process.ExitCode!=0)throw new IOException($"隔离部署检查 {mode} 失败，错误码 {process.ExitCode}。");
    }
}

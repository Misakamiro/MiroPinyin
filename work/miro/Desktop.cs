using System.IO;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace Miro;

internal static class Desktop {
    internal static void CleanupUi(DirectoryInfo folder){
        var program=Path.Combine(folder.FullName,"MiroUI.exe");
        for(int delay=20;;delay*=2){
            try{File.Delete(program);folder.Delete();return;}
            catch(Exception e)when(e is IOException or UnauthorizedAccessException){
                // A busy temporary file must not block the signed updater.
                if(delay>160||!Manager.BusyFile(e))return;
                Thread.Sleep(delay);
            }
        }
    }

    internal static int Run(Manager manager){
        var folder=Directory.CreateTempSubdirectory("MiroUI-");
        var program=Path.Combine(folder.FullName,"MiroUI.exe");
        bool canClean=true;
        try{
            using(var source=typeof(Desktop).Assembly.GetManifestResourceStream("MiroUI.exe")!)
            using(var output=new FileStream(program,FileMode.CreateNew,FileAccess.Write))source.CopyTo(output);
            var encoding=new UTF8Encoding(false,true);
            var start=new System.Diagnostics.ProcessStartInfo(program,manager.Testing?"--check":"--manager"){
                UseShellExecute=false,RedirectStandardInput=true,RedirectStandardOutput=true,
                StandardInputEncoding=encoding,StandardOutputEncoding=encoding,WorkingDirectory=folder.FullName
            };
            using var child=System.Diagnostics.Process.Start(start)!;
            child.StandardInput.AutoFlush=true;
            while(child.StandardOutput.ReadLine() is string line){
                string response;
                try{
                    var input=JsonNode.Parse(line)!.AsObject();
                    var action=input["action"]!.GetValue<string>();
                    if(manager.Testing && action is not ("status" or "learning" or "apply" or "job-progress" or "job-cancel"))throw new InvalidOperationException();
                    response=JsonSerializer.Serialize(Process(manager,action,input["data"]!.AsObject()));
                }catch(Exception ex){response=JsonSerializer.Serialize(new{error=ex.Message});}
                child.StandardInput.WriteLine(response);
                if(manager.ExitForUpdate){
                    child.StandardInput.Close();
                    try{
                        child.CloseMainWindow();
                        if(!child.WaitForExit(4000)){
                            child.Kill();
                            canClean=child.WaitForExit(2000);
                        }
                    }catch(InvalidOperationException)when(child.HasExited){}
                    return 0;
                }
            }
            child.WaitForExit();return child.ExitCode;
        }finally{
            manager.FinishJob();
            if(canClean)CleanupUi(folder);
        }
    }

    static string? SaveAs(string name,string filter){
        string? result=null;Exception? problem=null;
        var thread=new Thread(()=>{
            try{var dialog=new SaveFileDialog{FileName=name,Filter=filter,OverwritePrompt=true};if(dialog.ShowDialog()==true)result=dialog.FileName;}
            catch(Exception ex){problem=ex;}
        });
        thread.SetApartmentState(ApartmentState.STA);thread.Start();thread.Join();
        if(problem!=null)throw problem;
        return result;
    }

    static object Process(Manager manager,string action,JsonObject data){
        if(action is "job-progress" or "job-cancel")return manager.PollJob(action=="job-cancel");
        if(manager.JobActive)throw new InvalidOperationException("请等待当前操作完成。");
        if(action.StartsWith("software-",StringComparison.Ordinal))return manager.Software(action[9..]);
        if(manager.Updating)throw new InvalidOperationException("正在更新软件，请稍后再试。");
        if(action=="dictionary-open"){
            var dialog=new OpenFileDialog{Title="导入个人词库",CheckFileExists=true,
                Filter="词库文件|*.txt;*.csv;*.tsv;*.xlsx;*.xls;*.yaml;*.yml;*.scel|文本和表格|*.txt;*.csv;*.tsv;*.xlsx;*.xls|Rime 词库|*.yaml;*.yml|搜狗细胞词库|*.scel"};
            if(dialog.ShowDialog()!=true)return new{cancelled=true};
            var path=dialog.FileName;
            return manager.StartJob(()=>manager.PreviewDictionary(path),true);
        }
        if(action=="dictionary-search")return manager.SearchDictionary(data["id"]!.GetValue<string>(),
            data["query"]!.GetValue<string>(),data["offset"]!.GetValue<int>());
        if(action=="dictionary-discard"){
            manager.DiscardDictionary(data["id"]!.GetValue<string>());
            return new{};
        }
        if(action is "install" or "restore-legacy" or "disable-shared" or "apply" or "update" or "reload" or "backup" or "restore" or "reset" or "repair" or "forget-one" or "forget-all" or "forget")
            return manager.StartJob(()=>Execute(manager,action,data),action is "apply" or "update");
        return Execute(manager,action,data);
    }

    static object Execute(Manager manager,string action,JsonObject data){
        string Words()=>File.Exists(manager.Words)?File.ReadAllText(manager.Words):"";
        var message="操作已完成。";
        switch(action){
            case "status":
                manager.Detect();
                var options=manager.Testing?manager.Load():manager.ReadCurrent();
                if(!manager.Installed)options.Smart=manager.LegacySmartDefault()??File.Exists(Path.Combine(manager.Root,Manager.Model));
                return new {ready=manager.Testing||!manager.NeedsInstall,current=manager.Current(),enhanced=manager.Enhanced,version=manager.InstalledDisplayVersion,targetVersion=Manager.DisplayVersion,awaitingRelease=manager.AwaitingReleaseActivation,
                    upgrading=!manager.Testing&&manager.Installed&&manager.Ready&&manager.NeedsInstall,
                    canRestore=manager.CanRestoreLegacy,shared=manager.SharedOffer,updates=manager.ShowUpdates,cached=manager.CachedUpdate(),
                    legacy=manager.LegacyUpgrade,options,documents=manager.Documents(),
                    hint=manager.RestartHint(),schedule=manager.ScheduleStatus(),words=Words(),
                    smartStatus=manager.SmartStatus(),
                    log=File.Exists(manager.Log)?string.Join("\n",File.ReadLines(manager.Log).TakeLast(10).Reverse()):"",
                    backups=Directory.Exists(manager.Backups)?Directory.GetFiles(manager.Backups,"*.zip").Select(Path.GetFileName).OrderDescending().ToArray():Array.Empty<string>()};
            case "install":
                if(manager.AwaitingReleaseActivation)throw new InvalidOperationException("请通过更新页重试已签名的安装包。");
                message=manager.Install(data["settings"]!.Deserialize<Options>()!,data["smartOverride"]?.GetValue<bool>()).GetAwaiter().GetResult();
                manager.LegacyUpgrade=false;
                break;
            case "restore-legacy":
                manager.RestoreLegacy();
                message="已恢复之前的小狼毫入口和原设置，保留 Miro 中的新数据。";
                break;
            case "disable-shared":
                manager.SuspendShared();
                message="已停用小狼毫的全机启动项，可在此恢复。";
                break;
            case "apply":
                var settings=data["settings"]!.AsObject();
                var original=data["documents"]!.AsObject();
                var draft=settings["Documents"]!.AsObject();
                var config=settings.Deserialize<Options>()!;
                if(config.Count is <1 or >9||config.Days is <0 or >365||config.Theme is <0 or >2)throw new InvalidDataException("请检查候选数量、主题或更新周期。");
                manager.Apply(config,original,draft).GetAwaiter().GetResult();
                message="设置已应用。";
                if(manager.Testing)break;
                manager.Progress("核对词库更新任务","输入设置已生效，正在检查更新周期。",null,false);
                try{manager.RetrySchedule();}catch(Exception error){message+="\n更新任务未配置："+error.Message;}
                break;
            case "learning":return manager.Learning();
            case "forget-one":
            case "forget-all":
                var selection=data["name"]!.AsObject();
                message=manager.ForgetChoices(selection["version"]!.GetValue<string>(),
                    action=="forget-one"?selection["code"]!.GetValue<string>():null,
                    action=="forget-one"?selection["text"]!.GetValue<string>():null,
                    action=="forget-one"?selection["left"]?.GetValue<string>():null);
                break;
            case "forget":manager.ClearMiroChoices();message="已清除 Miro 纠错偏好，保留 Rime 学习词库和个人短语。";break;
            case "words":
                var lines=data["words"]!.GetValue<string>().Split('\n',StringSplitOptions.TrimEntries|StringSplitOptions.RemoveEmptyEntries);
                if(lines.Any(line=>!Regex.IsMatch(line,@"^[^\t]+\t[a-z]+\t(10|100)$")))throw new InvalidDataException("请使用 Tab 分隔短语、拼音和权重。");
                manager.SaveWords(data["original"]!.GetValue<string>(),lines);break;
            case "export":
                var path=SaveAs("Miro-词库.zip","ZIP|*.zip");
                if(path!=null)manager.Export(path,data["settings"]!.Deserialize<Options>()!.Groups);else message="已取消导出。";break;
            case "backup":manager.Progress("创建备份","正在压缩并校验当前设置。",null,false);manager.Backup();break;
            case "restore":manager.Progress("恢复配置","先备份当前设置，再恢复所选备份。",null,false);message=manager.Restore(Path.Combine(manager.Backups,Path.GetFileName(data["name"]!.GetValue<string>())));break;
            case "reset":manager.Progress("恢复初始配置","正在备份当前配置。",null,false);message=manager.Unmanage();break;
            case "reload":manager.Progress("重新加载输入法","正在编译词典。",null,false);manager.Deploy();break;
            case "folder":Manager.Open(manager.Root);break;
            case "update":manager.Update().GetAwaiter().GetResult();break;
            case "repair":manager.Progress("修复更新任务","正在核对程序和词库更新任务。",null,false);manager.RetrySchedule();message+=manager.RetryLegacy();break;
            default:throw new InvalidOperationException("未知操作。");
        }
        return new{message};
    }

    internal static void Verify(Manager test){
        test.VerifyResume();
        test.VerifyLearning();
        File.AppendAllText("check.log","learning records: parse, exact forget, stale request, clear OK\n");
        using(var ready=new ManualResetEventSlim()){
            test.StartJob(()=>{
                test.Progress("下载测试","等待取消",25,true);
                ready.Set();
                test.Cancel.WaitHandle.WaitOne(3000);
                test.Cancel.ThrowIfCancellationRequested();
                throw new Exception("Cancellation was not delivered");
            },true);
            if(!ready.Wait(3000)||JsonSerializer.SerializeToNode(test.PollJob(false))!["percent"]!.GetValue<double>()!=25)
                throw new Exception("Download progress missing");
            test.PollJob(true);
            test.FinishJob();
            if(test.JobActive||test.Cancel.CanBeCanceled)throw new Exception("Job state leaked");
        }
        File.AppendAllText("check.log","installer\n");
        Manager.ExtractRuntime(test.Bin);
        test.TestStandalone();
        File.AppendAllText("check.log","ui bridge\n");
        if(Run(test)!=0)throw new Exception("Rust settings exchange failed");
        File.AppendAllText("check.log","reload\n");
        if(test.Documents()["weasel"]!["patch"]!["style/layout"]!["candidate_spacing"]!.ToString()!="21")throw new Exception("Settings persistence failed");
    }
}

using System.IO;
using System.Text.Json;
using System.Xml.Linq;

namespace Miro;

public sealed partial class Manager {
    static void TestUiCleanup(){
        var folder=Directory.CreateTempSubdirectory("Miro-Test-ui-");
        var program=Path.Combine(folder.FullName,"MiroUI.exe");
        File.WriteAllText(program,"test");
        // A persistent denial must neither interrupt the updater nor force deletion.
        File.SetAttributes(program,FileAttributes.ReadOnly);
        try{
            Desktop.CleanupUi(folder);
            if(File.ReadAllText(program)!="test")throw new Exception("Changed a protected UI file");
        }finally{File.SetAttributes(program,FileAttributes.Normal);}
        using var held=File.OpenRead(program);
        var release=new Thread(()=>{Thread.Sleep(60);held.Dispose();});
        release.Start();
        try{Desktop.CleanupUi(folder);}finally{release.Join();}
        if(Directory.Exists(folder.FullName))throw new Exception("Temporary UI remains after short lock");
    }

    static void TestConfigReplacement(){
        var m=new Manager(Directory.CreateTempSubdirectory("Miro-Test-config-").FullName);
        var path=m.Safe("default.custom.yaml");
        Put(path,"before");
        using(var held=File.OpenRead(path)){
            Put(path,"before");
            try{Put(path,"blocked");throw new Exception("Locked file overwritten");}
            catch(Exception ex)when(ex is IOException or UnauthorizedAccessException){}
            if(File.ReadAllText(path)!="before"||Directory.EnumerateFiles(m.Root,"*.tmp").Any())
                throw new Exception("Failed replacement leaked a temporary file or changed the original");
        }
        using var temporary=File.OpenRead(path);
        var release=new Thread(()=>{Thread.Sleep(80);temporary.Dispose();});
        release.Start();
        try{Put(path,"after");}finally{release.Join();}
        if(File.ReadAllText(path)!="after")throw new Exception("Short lock did not recover");
    }

    static void TestUnmarkedWords(){
        var m=new Manager(Directory.CreateTempSubdirectory("Miro-Test-spellings-").FullName);
        var names="  - cn_dicts/8105\n  - cn_dicts/base\n";
        Put(m.Safe("rime_ice.dict.yaml"),names+"  - cn_dicts/tencent\n");
        Put(m.Safe("cn_dicts/8105.dict.yaml"),"银\tyin\t20\n河\the\t33\n列\tlie\t65\n车\tche\t50\n行\txing\t40\n行\thang\t30\n旅\tlv\t6\n");
        Put(m.Safe("cn_dicts/base.dict.yaml"),"旅行\tlv xing\t30000\n银行\tyin hang\t1500\n交通安全\tjiao tong an quan\t71065\n交通安排\tjiao tong an pai\t200\n");
        Put(m.Safe("cn_dicts/tencent.dict.yaml"),"---\ncolumns:\n  - text\n  - weight\n...\n银河列车\t100\n银行列车\t100\n旅行列车\t100\n河行列车\t100\n银行星球\t100\n");
        m.BuildLexicon();
        var index=File.ReadAllText(m.Safe(Lexicon));
        foreach(var spelling in new[]{"yinhelieche:银河列车","yinhanglieche:银行列车","lvxinglieche:旅行列车"})
            if(!index.Contains(spelling))throw new Exception("Missing inferred reading "+spelling);
        if(index.Contains("河行列车")||index.Contains("银行星球")||index.Contains("yinxinglieche"))
            throw new Exception("Ambiguous or missing reading guessed");
        Put(m.Safe("rime_ice.dict.yaml"),names);
        m.BuildLexicon();
        var plain=File.ReadAllText(m.Safe(Lexicon));
        if(plain.Contains("银河列车"))throw new Exception("Stale supplementary terms");
        if(!index.Contains("SLEX1\n")||!plain.Contains("SLEX1\n"))throw new Exception("Short spelling table missing");
        Put(m.Safe("cn_dicts/personal_sample.dict.yaml"),"星河\txing he\t800\n星河银行\txing he yin hang\t90000\n");
        Put(m.Safe("rime_ice.dict.yaml"),names+"  - cn_dicts/personal_sample\n");
        m.BuildLexicon();
        var mixed=File.ReadAllText(m.Safe(Lexicon));
        if(!mixed.Contains("xinghe:星河:800:\n")||!mixed.Contains("yinhang:银行:1500\n"))
            throw new Exception("Mixed up public and imported words");
        if(!mixed.Contains("jiaotonganquan:交通安全:71065\n")||mixed.Contains("jiaotonganpai:交通安排:200\n")||
           mixed.Contains("xingheyinhang:星河银行:90000\n"))
            throw new Exception("Expected only frequent public compounds beyond twelve letters");
    }
    static void TestLegacyTasks(){
        var exe=Path.Combine(LegacyHome,Asset);
        var xml=XDocument.Parse($"<Task xmlns='urn:test'><Principals><Principal><UserId>{OwnerId}</UserId></Principal></Principals><Settings><Enabled>true</Enabled></Settings><Triggers><TimeTrigger><Enabled>false</Enabled></TimeTrigger></Triggers><Actions><Exec><Command/><Arguments>--update</Arguments></Exec></Actions></Task>");
        XNamespace ns="urn:test";
        xml.Descendants(ns+"Command").Single().Value=exe;
        if(LegacyTaskState(xml)!=true)throw new Exception("Trigger mistaken for task");
        xml.Descendants(ns+"Settings").Single().Element(ns+"Enabled")!.Value="false";
        if(LegacyTaskState(xml)!=false)throw new Exception("Disabled task not preserved");
        xml.Descendants(ns+"UserId").Single().Value="S-1-5-18";
        if(LegacyTaskState(xml)!=null)throw new Exception("Foreign task accepted");
        xml.Descendants(ns+"UserId").Single().Value=OwnerId;
        xml.Descendants(ns+"Command").Single().Value=exe+".old";
        if(LegacyTaskState(xml)!=null)throw new Exception("Replaced task accepted");
        int prompts=0;
        WithTaskPermission(()=>{},()=>prompts++);
        WithTaskPermission(()=>throw new UnauthorizedAccessException(),()=>prompts++);
        try{WithTaskPermission(()=>throw new IOException(),()=>prompts++);throw new Exception("Unexpected fallback");}
        catch(IOException){}
        if(prompts!=1)throw new Exception("Wrong permission escalation count");
        var m=new Manager(Directory.CreateTempSubdirectory("Miro-Test-legacy-").FullName);
        Put(m.Log,"旧输入法未完全停用。Windows 任务计划程序返回 1：错误: 拒绝访问。\n");
        if(!m.LegacyRetryNeeded())throw new Exception("Early preview retry missing");
        var pending=new Legacy(1,"",false,"1",true,true,Pending:true);
        Put(m.LegacyFile,JsonSerializer.Serialize(pending));
        try{WithTaskPermission(()=>throw new UnauthorizedAccessException(),()=>throw new OperationCanceledException());}
        catch(OperationCanceledException){}
        if(!m.LegacyRetryNeeded()||m.ReadLegacy()!=pending)throw new Exception("Consent cancelled but recovery lost");
        foreach(var state in new[]{pending with {Pending=false},pending with {Restoring=true}}){
            Put(m.LegacyFile,JsonSerializer.Serialize(state));
            if(m.LegacyRetryNeeded())throw new Exception("Unwanted legacy retry");
        }
        Put(m.LegacyRestored,"1");
        File.Delete(m.LegacyFile);
        if(m.LegacyRetryNeeded())throw new Exception("Explicit legacy restore ignored");
    }
    internal void TestStandalone(){
        if(!Testing||!Enhanced||!Path.GetFileName(Path.GetDirectoryName(Root)!).StartsWith("Miro-Test-"))
            throw new InvalidOperationException("Expected a standalone test bundle");
        TestReleaseFlow().GetAwaiter().GetResult();
        TestLearningReconciliation();
        TestRestoreRegression();
        VerifyLexiconDeduplication();
        TestLegacyTasks();
        TestUnmarkedWords();
        TestConfigReplacement();
        TestUiCleanup();
        File.AppendAllText("check.log","PASS temporary UI cleanup after short lock and persistent access denial\n");
        File.AppendAllText("check.log","PASS unmarked terms, word readings, unresolved polyphones, disabled source\n");
        File.AppendAllText("check.log","PASS legacy task ownership, permission fallback, cancel, retry and restore intent\n");
        using var pack=Resource();
        var manifest=Text(pack,"runtime.json");
        var sample=Path.Combine(Bin,"x86","MiroTSF.dll");
        var before=File.ReadAllBytes(sample);
        try{
            File.AppendAllText(sample,"!");
            try{VerifyRuntime(Bin,manifest);throw new Exception("Changed client accepted");}
            catch(InvalidDataException){}
        }finally{File.WriteAllBytes(sample,before);}
        VerifyRuntime(Bin,manifest);
        foreach(var id in new[]{"..",@"..\Windows","1.0.0-0000000000000000\\a"}){
            try{DirectoryFor(id);throw new Exception("Invalid runtime id accepted");}catch(InvalidDataException){}
        }
        var task=XDocument.Parse($"<Task><Principals><UserId>{OwnerId}</UserId></Principals><Actions><Exec><Command>test.exe</Command><Arguments>--update</Arguments></Exec></Actions></Task>");
        if(!OwnedTask(task,"test.exe","--update")||OwnedTask(task,"other.exe","--update")||
           OwnedTask(task,"test.exe","--check-background"))throw new Exception("Wrong update task owner");
        task.Root!.Element("Actions")!.Add(new XElement("Exec"));
        if(OwnedTask(task,"test.exe","--update"))throw new Exception("Multi-action task accepted");

        var folder=Directory.CreateTempSubdirectory("Miro-Test-upgrade-").FullName;
        var original=new Manager(folder);
        Directory.CreateDirectory(original.Home);
        Directory.CreateDirectory(original.Root);
        Put(original.Words,"灰原\thuiyuan\t100\n");
        Put(original.Safe("miro_choices.stats"),"first\nhaiy\t还有\t3\t1\t1760000000\n");
        original.Apply(new Options{Smart=false}).GetAwaiter().GetResult();
        CompileIsolated(Bin,original.Root);
        CompileIsolated(Bin,original.Root,"/probe");
        if(!File.Exists(original.Safe("rime_ice.userdb/CURRENT")))throw new Exception("Missing engine-created user dictionary");
        Put(original.Safe("build/obsolete"),"exclude");
        Put(original.State,JsonSerializer.Serialize(new Options{Smart=false,Count=7}));
        var phase=new Activation(Guid.NewGuid().ToString("N"),"new","old",true,true);
        var stage=original.Staging(phase.Id);
        var openLog=Directory.EnumerateFiles(original.Safe("rime_ice.userdb"),"*.log").First();
        Manager copy;
        using(var writer=new FileStream(openLog,FileMode.Open,FileAccess.ReadWrite,FileShare.None)){
            var snapshot=Inventory(original.Root);
            if(snapshot.ContainsKey(@"build\obsolete"))throw new Exception("Migrated stale compiled files");
            copy=original.PrepareInput(stage,original.Root,original.State,new(),snapshot).GetAwaiter().GetResult();
            if(Directory.Exists(copy.Safe("rime_ice.userdb")))throw new Exception("Staged a live user dictionary");
            copy.Bin=Bin;
            CheckStagedInput(copy);
            // The active server may still learn a word and flush its choices
            // while the new configuration is compiling.
            File.AppendAllText(original.Words,"临时\tlinshi\t10\n");
            Put(original.Safe("miro_choices.stats"),"first\nhaiy\t还有\t4\t1\t1760000000\n");
            if(!SameFiles(snapshot,Inventory(original.Root)))throw new Exception("Live learning invalidated preflight");
            var locked=new Manager(Path.Combine(folder,"locked"));
            try{CopyLearning(original.Root,locked,legacy:false);throw new Exception("Locked database accepted");}
            catch(IOException e)when(e.InnerException is IOException && e.Message.Contains("词频库")){}
            if(original.HasPendingActivation)throw new Exception("Switched while the dictionary was busy");
        }
        var closed=CopyLearning(original.Root,copy,legacy:false);
        if(!closed.ContainsKey(Path.GetRelativePath(original.Root,openLog))||
           closed.Keys.Any(f=>Hash(original.Safe(f))!=Hash(copy.Safe(f))))
            throw new Exception("Final dictionary or history not preserved");
        CompileIsolated(Bin,copy.Root,"/probe");
        File.AppendAllText("check.log","PASS locked WAL during preflight, late learning, locked-copy rejection, closed database copy, reopen and commit\n");
        var stable=Inventory(original.Root);
        Put(original.Safe("test.custom.yaml"),"patch: {}");
        if(SameFiles(stable,Inventory(original.Root)))throw new Exception("Concurrent configuration edit not detected");
        original.Record(phase);
        original.SwapInput(phase);
        if(!File.ReadAllText(original.Words).Contains("临时"))throw new Exception("Lost late learning after swap");
        Put(original.Words,"new entry");
        original.RecoverActivation();
        original.RecoverActivation();
        if(!File.ReadAllText(original.Words).StartsWith("灰原")||File.ReadAllText(Path.Combine(stage,"unconfirmed","miro_words.tsv"))!="new entry")
            throw new Exception("Interrupted migration lost a revision");
        var fresh=new Manager(Directory.CreateTempSubdirectory("Miro-Test-first-").FullName);
        var initial=phase with {HadData=false,HadOptions=false};
        var root=fresh.Staging(initial.Id);
        Put(Path.Combine(root,"data","sample.txt"),"candidate");
        Put(Path.Combine(root,"MiroPinyin","options.json"),"{}");
        fresh.Record(initial);
        fresh.SwapInput(initial);
        fresh.RecoverActivation();
        if(Directory.Exists(fresh.Root)||fresh.Installed)throw new Exception("First install rollback failed");
        var old=new Legacy(1,"",false,"0",true,true,Pending:true);
        var pending=initial with {Id=Guid.NewGuid().ToString("N"),LegacyBefore=old};
        fresh.Record(pending);
        if(fresh.ReadPhase().LegacyBefore!=old)throw new Exception("Lost original Weasel state");
        fresh.RecoverActivation();
        if(File.Exists(fresh.LegacyFile))throw new Exception("Uncommitted migration marked complete");
        fresh.Record(pending with {Committed=true});
        Put(fresh.Consent,"test");
        fresh.RecoverActivation();
        fresh.RecoverActivation();
        if(!fresh.LegacyRetryNeeded()||fresh.ReadLegacy()!=old||fresh.HasPendingActivation||File.Exists(fresh.Consent))
            throw new Exception("Committed migration lost retry state");
        File.AppendAllText("check.log","PASS legacy state on interrupted migration and committed activation recovery\n");
        File.AppendAllText("check.log","runtime x86/x64 hashes, task ownership, migration and interruption recovery OK\n");
    }
}

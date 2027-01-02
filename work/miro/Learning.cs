using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;

namespace Miro;

public sealed partial class Manager {
    internal record Choice(string code,string text,int accepted,int rejected,long updated,string? left=null);
    internal record LearningView(string version,string status,Choice[] rows,int skipped,bool hasData);
    const string ChoiceFile="miro_choices.stats";
    static readonly Regex ChoicePattern=new(@"\A([a-z]{1,24})\t([\u4e00-\u9fff]{1,5})\t([0-9]{1,3})\t([0-9]{1,3})\t([0-9]{1,12})(?:\t([\u4e00-\u9fff]{1,4}))?\z");

    static Choice? ParseChoice(string line){
        var m=ChoicePattern.Match(line);
        if(!m.Success)return null;
        if(m.Groups[6].Success?m.Groups[2].Length>4:m.Groups[1].Length is <2 or >20)return null;
        return new(m.Groups[1].Value,m.Groups[2].Value,int.Parse(m.Groups[3].Value),int.Parse(m.Groups[4].Value),long.Parse(m.Groups[5].Value),m.Groups[6].Success?m.Groups[6].Value:null);
    }
    string ReadChoices(){
        var path=Safe(ChoiceFile);
        if(!File.Exists(path))return "";
        if(new FileInfo(path).Length>131072)throw new InvalidDataException("学习记录文件异常，请检查后重试。");
        return File.ReadAllText(path,new UTF8Encoding(false,true));
    }
    static string Revision(string data)=>Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(data)));
    internal LearningView Learning(){
        var data=ReadChoices();
        var now=DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        var list=new Dictionary<(string,string,string?),Choice>();
        int skipped=0;
        using var reader=new StringReader(data);
        reader.ReadLine(); // The first line is the writer generation, not a choice.
        while(reader.ReadLine() is string line){
            if(line.Length==0)continue;
            var item=ParseChoice(line);
            if(item==null||item.updated>now||now-item.updated>=15552000){skipped++;continue;}
            list[(item.code,item.text,item.left)]=item;
        }
        string status="未启用";
        if(SmartNow&&Regex.IsMatch(File.ReadAllText(Schema),@"(?m)^\s+remember:\s+true\s*$"))
            status=!Enhanced?"等待增强组件":"学习已开启";
        return new(Revision(data),status,list.Values.OrderByDescending(x=>x.updated).Take(512).ToArray(),skipped,list.Count+skipped>0);
    }
    // The native host takes the same exclusive handle only while publishing
    // a pending generation. Never hold it across a deployment.
    FileStream ChoicesLock()=>ChoicesLockAt(Safe(ChoiceFile));
    static FileStream ChoicesLockAt(string choices){
        try{return new FileStream(choices+".lock",FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.None);}
        catch(IOException ex){throw new InvalidOperationException("正在保存学习记录，请稍后刷新再操作。",ex);}
    }
    // Deny concurrent writers while inspecting or moving a completed file.
    // Delete sharing allows an atomic rename while this same handle is held.
    static FileStream OpenChoiceSnapshot(string path){
        if(File.GetAttributes(path).HasFlag(FileAttributes.ReparsePoint))
            throw new IOException("学习记录包含链接，已保留原文件。");
        return new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read|FileShare.Delete);
    }
    static string? ChoiceSnapshot(FileStream file){
        if(file.Length>131072)return null;
        using var reader=new StreamReader(file,new UTF8Encoding(false,true),true,4096,true);
        try{return reader.ReadToEnd();}
        catch(DecoderFallbackException){return null;}
    }
    static string? ChoiceGeneration(string? data){
        if(data==null)return null;
        using var reader=new StringReader(data);
        var first=reader.ReadLine();
        return first is {Length:>0 and <=128}&&!first.Contains('\t')?first:null;
    }
    static bool CompleteChoices(string? data){
        if(ChoiceGeneration(data)==null||!data!.EndsWith('\n'))return false;
        using var reader=new StringReader(data);
        reader.ReadLine();
        int rows=0;
        var seen=new HashSet<(string,string,string?)>();
        while(reader.ReadLine() is string line){
            var row=ParseChoice(line);
            if(row==null||++rows>512||!seen.Add((row.code,row.text,row.left)))return false;
        }
        return true;
    }
    static bool IsChoiceRecoveryName(string name)=>Regex.IsMatch(name,@"\Amiro_choices\.stats\.recovery-[a-fA-F0-9]{32}\z");
    static void QuarantineChoices(string path,string pending)=>
        File.Move(pending,path+".recovery-"+Guid.NewGuid().ToString("N"),false);
    // Called only after the input services have stopped. A matching complete
    // batch is the newest committed generation; stale generations were
    // invalidated by a settings operation and must never be republished.
    static void ReconcileChoicesForMigration(string directory){
        var path=Path.Combine(directory,ChoiceFile);
        var pending=path+".pending";
        var previous=path+".previous";
        if(!File.Exists(pending)&&!File.Exists(previous))return;
        using var held=ChoicesLockAt(path);
        if(!File.Exists(path)&&File.Exists(previous)){
            using var oldFile=OpenChoiceSnapshot(previous);
            var old=ChoiceSnapshot(oldFile);
            if(ChoiceGeneration(old)!=null)ReplaceStaged(previous,path);
            else QuarantineChoices(path,previous);
        }
        if(!File.Exists(pending))return;
        using var newFile=OpenChoiceSnapshot(pending);
        var batch=ChoiceSnapshot(newFile);
        var generation=ChoiceGeneration(batch);
        // Never replace an existing unreadable/unknown generation.
        string? currentGeneration=null;
        bool hasCurrent=File.Exists(path);
        if(hasCurrent){
            using var current=OpenChoiceSnapshot(path);
            currentGeneration=ChoiceGeneration(ChoiceSnapshot(current));
        }
        if(hasCurrent&&generation!=null&&currentGeneration!=null&&generation!=currentGeneration){
            File.Delete(pending);return;
        }
        if(!CompleteChoices(batch)||(hasCurrent&&currentGeneration==null)){
            // Keep the original bytes for recovery but don't repeatedly abort
            // migration on an incomplete or damaged batch.
            QuarantineChoices(path,pending);return;
        }
        ReplaceStaged(pending,path);
    }
    void RemoveChoices(string version,string? code,string? text,string? left=null){
        using var held=ChoicesLock();
        var data=ReadChoices();
        if(version!=Revision(data))throw new InvalidOperationException("记录有更新，请刷新后再操作。");
        var path=Safe(ChoiceFile);
        var pending=path+".pending";
        using var pendingFile=File.Exists(pending)?OpenChoiceSnapshot(pending):null;
        if(code!=null&&pendingFile!=null){
            var batch=ChoiceSnapshot(pendingFile);
            var generation=ChoiceGeneration(data);
            var incoming=ChoiceGeneration(batch);
            if(generation!=null&&generation==incoming)
                throw new InvalidOperationException("正在保存新的选择，请稍后刷新再操作。");
            if(generation!=null&&incoming!=null&&generation!=incoming)File.Delete(pending);
            else QuarantineChoices(path,pending);
        }
        var output=new StringBuilder(Guid.NewGuid().ToString("N")).Append('\n');
        if(code!=null){
            bool matched=false;
            using var input=new StringReader(data);
            input.ReadLine();
            while(input.ReadLine() is string line){
                var choice=ParseChoice(line);
                if(choice!=null&&choice.code==code&&choice.text==text&&choice.left==left){matched=true;continue;}
                output.Append(line).Append('\n');
            }
            if(!matched)throw new InvalidOperationException("没有找到这条记录，请刷新。");
        }
        if(ReadChoices()!=data)throw new InvalidOperationException("记录有更新，请刷新后再操作。");
        Progress("更新学习记录","正在重新加载输入法。",null,false);
        Put(path,output.ToString());
        File.Delete(path+".previous");
        if(code==null){
            // A writer may have started a fresh batch since the initial
            // check; the new generation invalidates it even if still open.
            try{File.Delete(pending);}catch(IOException){}
            foreach(var file in Directory.EnumerateFiles(Root,ChoiceFile+".recovery-*"))
                if(IsChoiceRecoveryName(Path.GetFileName(file))&&!File.GetAttributes(file).HasFlag(FileAttributes.ReparsePoint))File.Delete(file);
        }
    }
    internal string ForgetChoices(string version,string? code,string? text,string? left=null){
        RemoveChoices(version,code,text,left);
        var msg=code==null?"已清除 Miro 学习记录。":"已忘记这条记录。";
        try{
            if(!Testing&&Ready)Deploy();
        }catch(Exception ex){return msg+"重新加载未完成，请重新部署输入法。"+ex.Message;}
        return msg;
    }

    internal void VerifyLearning(){
        if(!Testing)throw new InvalidOperationException();
        var path=Safe(ChoiceFile);
        var now=DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        Put(path,$"seed\r\nhaiy\t还有\t3\t1\t{now}\r\nhaiy\t还要\t0\t2\t{now-1}\r\nhaiyou\t还有\t4\t0\t{now-2}\r\ninvalid\r\nabc\t过期\t1\t0\t1\r\n");
        var before=Learning();
        if(before.rows.Length!=3||before.skipped!=2||before.rows[0].accepted!=3||before.rows[1].rejected!=2)throw new Exception("Learning parse failed");
        using(ChoicesLock()){
            try{ForgetChoices(before.version,"haiy","还有");throw new Exception("Active writer ignored");}catch(InvalidOperationException){}
        }
        Put(path+".pending",ReadChoices()+$"wo\t我\t1\t0\t{now}\n");
        try{ForgetChoices(before.version,"haiy","还有");throw new Exception("Pending choices discarded");}catch(InvalidOperationException){}
        if(!File.Exists(path+".pending")||Learning().version!=before.version)throw new Exception("Concurrent save changed");
        File.Delete(path+".pending");
        ForgetChoices(before.version,"haiy","还有");
        var after=Learning();
        if(after.rows.Length!=2||after.rows[0].text!="还要"||after.rows[1].code!="haiyou"||after.skipped!=2)throw new Exception("Forget was not exact");
        try{ForgetChoices(before.version,null,null);throw new Exception("Stale request accepted");}catch(InvalidOperationException){}
        if(Learning().version!=after.version)throw new Exception("Stale request changed choices");
        ForgetChoices(after.version,null,null);
        if(Learning().hasData||File.ReadAllLines(path).Length!=1)throw new Exception("Forget all failed");

        Put(path,$"pairs\njingli\t经理\t3\t0\t{now}\njingli\t经理\t3\t0\t{now}\t开发\njingli\t经理\t4\t0\t{now}\t产品\njingli\t经理\t4\t0\t{now}\t超出四个字\nji\t辑\t3\t0\t{now}\t专\t额外\n");
        var pairs=Learning();
        if(pairs.rows.Length!=3||pairs.skipped!=2)throw new Exception("Pair keys collided");
        ForgetChoices(pairs.version,"jingli","经理","开发");
        var remaining=Learning();
        if(remaining.rows.Length!=2||!remaining.rows.Any(x=>x.left=="产品")||!remaining.rows.Any(x=>x.left==null))throw new Exception("Wrong pair removed");
        ForgetChoices(remaining.version,"jingli","经理");
        remaining=Learning();
        if(remaining.rows.Single().left!="产品")throw new Exception("Removed a matching pair with the base word");
        ForgetChoices(remaining.version,null,null);
        if(Learning().hasData||File.ReadAllLines(path).Length!=1)throw new Exception("Pairs survived clearing");
    }
}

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
    FileStream ChoicesLock(){
        try{return new FileStream(Safe(ChoiceFile+".lock"),FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.None);}
        catch(IOException ex){throw new InvalidOperationException("正在保存学习记录，请稍后刷新再操作。",ex);}
    }
    void RemoveChoices(string version,string? code,string? text,string? left=null){
        using var held=ChoicesLock();
        var data=ReadChoices();
        if(version!=Revision(data))throw new InvalidOperationException("记录有更新，请刷新后再操作。");
        var pending=Safe(ChoiceFile+".pending");
        if(code!=null&&File.Exists(pending)){
            using var current=new StringReader(data);
            var generation=current.ReadLine();
            if(generation!=null&&File.ReadLines(pending).FirstOrDefault()==generation)
                throw new InvalidOperationException("正在保存新的选择，请稍后刷新再操作。");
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
        Put(Safe(ChoiceFile),output.ToString());
        File.Delete(Safe(ChoiceFile+".previous"));
        if(code==null)File.Delete(pending);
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

using System.IO;
using System.Net;
using System.Net.Http;

namespace Miro;

public sealed partial class Manager {
    record JobStatus(string stage,string message,double? percent,bool cancelable,bool busy=true);
    readonly object jobGate=new();
    Task<object>? job;
    CancellationTokenSource? jobCancel;
    JobStatus? jobStatus;
    internal bool JobActive=>job!=null;

    internal object StartJob(Func<object> action,bool cancelable){
        if(JobActive||Updating)throw new InvalidOperationException("正在处理其他操作。");
        jobCancel=new CancellationTokenSource();
        Cancel=jobCancel.Token;
        jobStatus=new("正在准备","正在检查当前设置。",null,cancelable);
        Progress=(stage,detail,percent,canStop)=>{
            lock(jobGate){
                // Claim the write phase and close the cancellation window atomically.
                if(jobStatus!.cancelable)Cancel.ThrowIfCancellationRequested();
                jobStatus=new(stage,detail,percent,jobStatus.cancelable&&canStop);
            }
        };
        job=Task.Run(action);
        return PollJob(false);
    }

    internal object PollJob(bool cancel){
        var active=job??throw new InvalidOperationException("操作已结束。");
        lock(jobGate){
            if(cancel&&jobStatus!.cancelable&&!active.IsCompleted)jobCancel!.Cancel();
            if(!active.IsCompleted)return jobStatus!;
        }
        try{return active.GetAwaiter().GetResult();}
        catch(OperationCanceledException)when(Cancel.IsCancellationRequested){
            return new {cancelled=true,message="已停止操作，保留原有配置。"};
        }finally{
            job=null;
            jobStatus=null;
            jobCancel!.Dispose();
            jobCancel=null;
            Cancel=default;
            Progress=delegate{};
        }
    }

    internal void FinishJob(){
        if(job==null)return;
        try{
            PollJob(true);
            if(job!=null){
                try{job.Wait();}catch(AggregateException){}
                PollJob(false);
            }
        }catch(Exception ex){System.Diagnostics.Debug.WriteLine(ex.GetType().Name);}
    }

    sealed class PartialDownload : HttpMessageHandler {
        internal int Requests;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,CancellationToken token){
            Requests++;
            var start=request.Headers.Range?.Ranges.Single().From;
            if(start!=(Requests==2?(long?)null:2L))throw new Exception("Incorrect resume offset");
            var response=new HttpResponseMessage(Requests==2?HttpStatusCode.OK:HttpStatusCode.PartialContent){
                Content=new ByteArrayContent(Requests==3?[3,4]:[1,2,3,4])
            };
            if(Requests==1)response.Content.Headers.ContentRange=new(0,3,4);
            if(Requests==3)response.Content.Headers.ContentRange=new(2,3,4);
            return Task.FromResult(response);
        }
    }
    sealed class InvalidModelDownload : HttpMessageHandler {
        internal int Requests;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,CancellationToken token){
            bool resume=++Requests==1;
            if(request.RequestUri?.AbsoluteUri!=ModelUrl||request.Headers.Range?.Ranges.Single().From!=(resume?2L:null))
                throw new Exception("Wrong model URL or stale range");
            var response=new HttpResponseMessage(resume?HttpStatusCode.PartialContent:HttpStatusCode.OK){
                Content=new ByteArrayContent(resume?[3,4]:[1,2,3,4])
            };
            if(resume)response.Content.Headers.ContentRange=new(2,3,4);
            return Task.FromResult(response);
        }
    }
    internal void VerifyResume(){
        if(!Testing)throw new InvalidOperationException();
        var file=Path.Combine(Home,"download.test");
        File.WriteAllBytes(file,[1,2]);
        using var handler=new PartialDownload();
        using var client=new HttpClient(handler);
        Fetch("https://example.invalid/model",file,client).GetAwaiter().GetResult();
        if(handler.Requests!=2||!File.ReadAllBytes(file).SequenceEqual(new byte[]{1,2,3,4}))throw new Exception("Resume validation failed");
        File.WriteAllBytes(file,[1,2]);
        Fetch("https://example.invalid/model",file,client).GetAwaiter().GetResult();
        if(handler.Requests!=3||!File.ReadAllBytes(file).SequenceEqual(new byte[]{1,2,3,4}))throw new Exception("Valid resume failed");
        File.Delete(file);

        var partial=Path.Combine(Home,Model+".partial");
        File.WriteAllBytes(partial,[1,2]);
        using var invalid=new InvalidModelDownload();
        using var http=new HttpClient(invalid);
        try{DownloadModel(http).GetAwaiter().GetResult();throw new Exception("Corrupt model accepted");}
        catch(InvalidDataException e)when(e.Message.Contains("万象模型校验失败")){}
        if(invalid.Requests!=2||File.Exists(partial))throw new Exception("Stale model was not retried cleanly");
        File.AppendAllText("check.log","PASS Wanxiang stale resume, clean retry and corrupt download rejection\n");
    }
}

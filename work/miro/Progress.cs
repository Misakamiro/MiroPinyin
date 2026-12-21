using System.Diagnostics;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
namespace Miro;
partial class MainWindow {
    bool? wantNative;
    string saved="";
    string Signature()=>JsonSerializer.Serialize(o)+wantNative;
    async Task RunOperation(string kind){
        using var cancel=new CancellationTokenSource();
        m.Cancel=cancel.Token;
        var stage=Txt("正在准备…",19,true);
        var detail=Txt("正在检查当前设置",13);detail.Foreground=muted;
        var bar=new ProgressBar{Height=8,Margin=new Thickness(0,16,0,12),IsIndeterminate=true,Foreground=accent};
        var elapsed=Txt("已用时 0 秒",12);elapsed.Foreground=muted;
        var stop=new Button{Content="取消",Padding=new Thickness(20,7,20,7),HorizontalAlignment=HorizontalAlignment.Right,MinWidth=90,Margin=new Thickness(0,14,0,0),IsEnabled=kind is "apply" or "update"};
        var panel=new StackPanel{Margin=new Thickness(26)};
        foreach(var e in new UIElement[]{stage,detail,bar,elapsed,stop})panel.Children.Add(e);
        var dialog=new Window{Owner=this,Title="Miro 拼音",Width=475,SizeToContent=SizeToContent.Height,WindowStartupLocation=WindowStartupLocation.CenterOwner,ResizeMode=ResizeMode.NoResize,Content=panel,Background=surface,ShowInTaskbar=false,FontFamily=FontFamily,FontSize=14};
        bool done=false,retry=false,commit=false,reboot=false;
        dialog.Closing+=(_,e)=>e.Cancel=!done;
        stop.Click+=(_,_)=>{if(done)dialog.Close();else{cancel.Cancel();stop.IsEnabled=false;detail.Text="正在取消，保留原设置…";}};
        var watch=Stopwatch.StartNew();
        var timer=new DispatcherTimer{Interval=TimeSpan.FromSeconds(1)};
        timer.Tick+=(_,_)=>elapsed.Text=$"已用时 {(int)watch.Elapsed.TotalSeconds} 秒";
        m.Progress=(name,info,percent,canStop)=>Dispatcher.Invoke(()=>{
            stage.Text=name;detail.Text=info;
            bar.IsIndeterminate=!percent.HasValue;
            if(percent.HasValue){bar.Value=percent.Value;detail.Text+=$"  ·  {percent:F0}%";}
            stop.IsEnabled=canStop&&!cancel.IsCancellationRequested;
        });
        dialog.ContentRendered+=async(_,_)=>{
            if(done||timer.IsEnabled)return;
            timer.Start();
            var parts=new List<string>();
            try{
                if(kind=="apply"){
                    await Task.Run(()=>m.Apply(o));
                    commit=true;parts.Add("输入法设置已保存并重新加载。");
                    if(wantNative is bool native&&native!=m.Enhanced){
                        m.Progress("切换候选框","请查看 Windows 权限提示。",null,false);
                        try{await Task.Run(()=>m.SwitchNative(!native));wantNative=null;reboot=native;parts.Insert(0,native?Manager.RestartText:"已恢复原版候选框，请重新打开需要打字的应用。");}
                        catch(Exception e){parts.Add("选字框未切换："+e.Message);}
                    }else wantNative=null;
                    saved=JsonSerializer.Serialize(o);
                }
                if(kind is "apply" or "repair"){
                    m.Progress("核对自动更新","检查任务路径和更新周期。",null,false);
                    try{await Task.Run(m.RetrySchedule);parts.Add(m.ScheduleStatus());}
                    catch(Exception e){retry=true;parts.Add("自动更新未能配置："+e.Message+"\n不影响打字。可单独重试。");}
                }else if(kind=="update"){
                    await Task.Run(m.Update);parts.Add(m.ScheduleStatus());
                }else{
                    m.Progress("重新加载输入法","正在编译词典…",null,false);await Task.Run(m.Deploy);
                }
                parts.Add(m.Current());
                stage.Text=retry||wantNative!=null&&kind=="apply"?(commit?"已应用，部分功能需处理":"自动更新未修复"):"操作成功";
                bar.IsIndeterminate=false;bar.Value=100;
                Page();
            }catch(OperationCanceledException)when(cancel.IsCancellationRequested){
                stage.Text="已取消";parts.Add("保留原来的输入法设置。");
            }catch(Exception ex){
                stage.Text=commit?"配置已保存，后续检查未完成":"操作未完成";
                parts.Add(ex.Message);
                try{m.Note("操作异常："+ex.Message);}catch{}
            }finally{
                done=true;timer.Stop();m.Cancel=default;m.Progress=delegate{};
                if(reboot)stage.Text="需要重启电脑";
                detail.Text=string.Join("\n\n",parts);status.Text=stage.Text;
                bar.Visibility=Visibility.Collapsed;stop.Content="知道了";stop.IsEnabled=true;
                elapsed.Text=$"用时 {watch.Elapsed.TotalSeconds:F1} 秒";
                if(retry){
                    var again=new Button{Content="只重试自动更新",Padding=new Thickness(12,8,12,8)};
                    again.Click+=(_,_)=>{retry=true;dialog.Close();};
                    retry=false;panel.Children.Insert(4,again);
                }
            }
        };
        dialog.ShowDialog();
        if(retry)await RunOperation("repair");
    }
}

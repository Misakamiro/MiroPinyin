using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Text.RegularExpressions;
using Microsoft.Win32;
using System.Diagnostics;
namespace Miro;

partial class MainWindow:Window {
    static SolidColorBrush Ink(string c)=>new((Color)ColorConverter.ConvertFromString(c));
    readonly Manager m;
    Options o;
    readonly StackPanel body=new();
    readonly ListBox nav=new(){BorderThickness=new Thickness(0),Background=Brushes.Transparent};
    readonly TextBlock status=new(){TextWrapping=TextWrapping.Wrap,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(8)};
    readonly ScrollViewer scroll=new(){VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled};
    readonly Button apply;
    readonly Brush accent=Ink("#0967C4"),muted,line,surface;
    bool busy;
    static readonly string[] Pages=["安装与概览","词库管理","候选窗口","输入与应用","个人短语","自动更新","备份与修复","帮助与关于"];
    static readonly string[] Icons=["\uE80F","\uE8F1","\uE7F4","\uE765","\uE735","\uE895","\uE777","\uE946"];
    public MainWindow(Manager manager){
        m=manager;o=m.ReadCurrent();
        if(m.Offline&&!m.Installed&&!File.Exists(Path.Combine(m.Root,Manager.Model)))o.Smart=false;
        bool dark=(Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize","AppsUseLightTheme",1) as int?)==0;
        muted=Ink(dark?"#B9C2CF":"#526276");line=Ink(dark?"#41464E":"#DDE4EB");surface=Ink(dark?"#26292E":"#FFFFFF");
        Background=Ink(dark?"#1D2024":"#F5F7FA");Foreground=Ink(dark?"#F5F7F9":"#192636");
        FontFamily=new("Microsoft YaHei UI");FontSize=14;
        Title="Miro 拼音 "+typeof(MainWindow).Assembly.GetName().Version!.ToString(2);
        UseLayoutRounding=true;SnapsToDevicePixels=true;
        Width=Math.Min(1030,SystemParameters.WorkArea.Width);Height=Math.Min(755,SystemParameters.WorkArea.Height);
        MinWidth=720;MinHeight=500;WindowStartupLocation=WindowStartupLocation.CenterScreen;
        var root=new Grid();Content=root;
        root.ColumnDefinitions.Add(new(){Width=new GridLength(198)});root.ColumnDefinitions.Add(new());
        var sidebar=new DockPanel{Margin=new Thickness(12,24,12,14)};
        root.Children.Add(sidebar);
        var brand=new StackPanel{Orientation=Orientation.Horizontal,Margin=new Thickness(9,0,0,27)};
        brand.Children.Add(new Border{Background=accent,CornerRadius=new CornerRadius(8),Width=36,Height=36,Child=new TextBlock{Text="M",FontFamily=new("Segoe UI"),FontWeight=FontWeights.Bold,FontSize=23,Foreground=Brushes.White,HorizontalAlignment=HorizontalAlignment.Center}});
        brand.Children.Add(Txt("Miro 拼音",19,true,9));DockPanel.SetDock(brand,Dock.Top);sidebar.Children.Add(brand);
        var badge=Txt(typeof(MainWindow).Assembly.GetName().Version!.ToString(2)+"  /  Windows x64",12,false,10);badge.Foreground=muted;DockPanel.SetDock(badge,Dock.Bottom);sidebar.Children.Add(badge);
        sidebar.Children.Add(nav);
        for(int i=0;i<Pages.Length;i++){
            var row=new StackPanel{Orientation=Orientation.Horizontal,Margin=new Thickness(9,9,8,9)};
            row.Children.Add(new TextBlock{Text=Icons[i],FontFamily=new("Segoe MDL2 Assets"),FontSize=17,VerticalAlignment=VerticalAlignment.Center,Width=32,Foreground=dark?Ink("#8ACDFF"):accent});
            row.Children.Add(Txt(Pages[i]));
            nav.Items.Add(new ListBoxItem{Content=row,Padding=new Thickness(3),HorizontalContentAlignment=HorizontalAlignment.Stretch,Margin=new Thickness(0,1,0,1)});
        }
        var main=new DockPanel{Background=surface,LastChildFill=true};Grid.SetColumn(main,1);root.Children.Add(main);
        var footer=new DockPanel{Margin=new Thickness(20,10,20,10)};
        apply=Btn("应用所选配置",()=>RunOperation("apply"),true);
        DockPanel.SetDock(apply,Dock.Right);footer.Children.Add(apply);status.Foreground=muted;status.FontSize=12;footer.Children.Add(status);
        var bottom=new Border{Child=footer,BorderBrush=line,BorderThickness=new Thickness(0,1,0,0)};DockPanel.SetDock(bottom,Dock.Bottom);main.Children.Add(bottom);
        body.Margin=new Thickness(30,26,30,24);scroll.Content=body;main.Children.Add(scroll);
        m.Status=t=>Dispatcher.InvokeAsync(()=>status.Text=t);
        status.Text=m.Ready?"小狼毫已检测到  ·  "+Path.GetFileName(m.Bin):"尚未安装 Miro 拼音。";
        nav.SelectionChanged+=(_,_)=>Page();nav.SelectedIndex=0;
        saved=Signature();
        Closing+=(_,e)=>e.Cancel=busy || (saved!=Signature()&&!Ask("还有设置没应用。放弃这些修改并关闭吗？"));
    }
    TextBlock Txt(string s,double size=14,bool bold=false,int pad=0)=>new(){Text=s,TextWrapping=TextWrapping.Wrap,FontSize=size,FontWeight=bold?FontWeights.SemiBold:FontWeights.Normal,Foreground=Foreground,Margin=new Thickness(pad,4,pad,4),VerticalAlignment=VerticalAlignment.Center};
    void Info(string s){var t=Txt(s,13);t.Foreground=muted;t.LineHeight=22;body.Children.Add(t);}
    void H(string s){var t=Txt(s,17,true);t.Margin=new Thickness(0,22,0,6);body.Children.Add(t);}
    Button Btn(string title,Func<Task> work,bool primary=false){
        var b=new Button{Content=new TextBlock{Text=title,TextWrapping=TextWrapping.Wrap,TextAlignment=TextAlignment.Center,LineHeight=21},Padding=new Thickness(15,8,15,8),MinHeight=40,MinWidth=86,MaxWidth=360,Margin=new Thickness(0,6,8,6),BorderThickness=new Thickness(1),BorderBrush=primary?accent:line,Foreground=primary?Brushes.White:Foreground,Background=primary?accent:surface,HorizontalAlignment=HorizontalAlignment.Left};
        System.Windows.Automation.AutomationProperties.SetName(b,title);
        var template=new ControlTemplate(typeof(Button));
        var border=new FrameworkElementFactory(typeof(Border));border.SetValue(Border.CornerRadiusProperty,new CornerRadius(5));
        border.SetValue(Border.BackgroundProperty,new TemplateBindingExtension(Control.BackgroundProperty));
        border.SetValue(Border.BorderBrushProperty,new TemplateBindingExtension(Control.BorderBrushProperty));
        border.SetValue(Border.BorderThicknessProperty,new TemplateBindingExtension(Control.BorderThicknessProperty));
        border.SetValue(Border.PaddingProperty,new TemplateBindingExtension(Control.PaddingProperty));
        var cp=new FrameworkElementFactory(typeof(ContentPresenter));
        cp.SetValue(HorizontalAlignmentProperty,HorizontalAlignment.Center);cp.SetValue(VerticalAlignmentProperty,VerticalAlignment.Center);
        border.AppendChild(cp);template.VisualTree=border;
        var trigger=new Trigger{Property=IsMouseOverProperty,Value=true};trigger.Setters.Add(new Setter(OpacityProperty,.76));template.Triggers.Add(trigger);
        foreach(var item in new[]{(ButtonBase.IsPressedProperty,true,.62),(IsEnabledProperty,false,.5)}){
            var t=new Trigger{Property=item.Item1,Value=item.Item2};t.Setters.Add(new Setter(OpacityProperty,item.Item3));template.Triggers.Add(t);}
        var focus=new Trigger{Property=IsKeyboardFocusedProperty,Value=true};focus.Setters.Add(new Setter(Control.BorderBrushProperty,Ink("#3299EC")));template.Triggers.Add(focus);
        b.Template=template;
        b.Click+=async(_,_)=>{
            if(busy)return;
            busy=true;nav.IsEnabled=body.IsEnabled=apply.IsEnabled=false;status.Text="处理中，请稍候…";
            try{await work();if(status.Text=="处理中，请稍候…")status.Text="操作完成。";}catch(Exception e){status.Text="操作未完成";MessageBox.Show(this,e.Message,"Miro 拼音",MessageBoxButton.OK,MessageBoxImage.Warning);}
            finally{busy=false;nav.IsEnabled=body.IsEnabled=apply.IsEnabled=true;}
        };
        return b;
    }
    void Actions(params Button[] buttons){var p=new WrapPanel();foreach(var b in buttons)p.Children.Add(b);body.Children.Add(p);}
    Button Job(string t,Action work)=>Btn(t,()=>Task.Run(work));
    void Toggle(string title,string desc,bool initial,Action<bool> on){
        var row=new DockPanel{Margin=new Thickness(0,10,0,10)};
        var box=new CheckBox{IsChecked=initial,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(18,0,8,0),ToolTip=title};
        System.Windows.Automation.AutomationProperties.SetName(box,title);
        box.Click+=(_,_)=>on(box.IsChecked==true);DockPanel.SetDock(box,Dock.Right);row.Children.Add(box);
        var p=new StackPanel();p.Children.Add(Txt(title,14,true));var d=Txt(desc,13);d.Foreground=muted;p.Children.Add(d);row.Children.Add(p);
        body.Children.Add(new Border{Child=row,BorderBrush=line,BorderThickness=new Thickness(0,0,0,1)});
    }
    void Choice(string label,string[] options,int selected,Action<int> changed){
        var panel=new DockPanel{Margin=new Thickness(0,8,0,8)};
        var box=new ComboBox{ItemsSource=options,SelectedIndex=selected,MinWidth=158,Padding=new Thickness(9,6,9,6)};
        box.SelectionChanged+=(_,_)=>changed(box.SelectedIndex);
        DockPanel.SetDock(box,Dock.Right);panel.Children.Add(box);panel.Children.Add(Txt(label));body.Children.Add(panel);
    }
    void Range(string label,int val,int min,int max,Action<int> update){
        var panel=new DockPanel{Margin=new Thickness(0,8,0,8)};
        var text=Txt(label+"  "+val);var bar=new Slider{Value=val,Minimum=min,Maximum=max,TickFrequency=1,IsSnapToTickEnabled=true,Width=215,VerticalAlignment=VerticalAlignment.Center};
        bar.ValueChanged+=(_,_)=>{text.Text=label+"  "+(int)bar.Value;update((int)bar.Value);};
        DockPanel.SetDock(bar,Dock.Right);panel.Children.Add(bar);panel.Children.Add(text);body.Children.Add(panel);
    }
    bool Ask(string s)=>MessageBox.Show(this,s,"Miro 拼音",MessageBoxButton.YesNo,MessageBoxImage.Question)==MessageBoxResult.Yes;
    void Page(){
        int i=nav.SelectedIndex;if(i<0)return;body.Children.Clear();scroll.ScrollToTop();
        body.Children.Add(Txt(i==0&&m.Installed?"维护中心":Pages[i],26,true));
        var hint=m.RestartHint();
        if(hint.Length>0)body.Children.Add(Txt(hint,16,true));
        switch(i){
        case 0:
            if(m.Ready){H(m.Current());Info(m.ScheduleStatus());}
            Info(m.Ready?"已检测到 "+Path.GetFileName(m.Bin)+"。选择需要的组件，应用前会自动备份。":"请从设置中心安装 Miro 拼音。");
            H("快速选择");
            Actions(Btn("推荐安装",()=>{o=new();Page();return Task.CompletedTask;},true),
                Btn("轻量安装",()=>{o=new(){Smart=false};Page();return Task.CompletedTask;}),
                Btn("仅候选窗",()=>{o=new(){Ice=false,Smart=false,Games=false,Coding=false,Days=0};Page();return Task.CompletedTask;}),
                Btn("选择词库",()=>{nav.SelectedIndex=1;return Task.CompletedTask;}));
            Toggle("中文拼音和词库","可以打完整拼音，也能用 nh 打出「你好」。不勾选时跳过拼音和词库设置。",o.Ice,v=>o.Ice=v);
            Toggle("智能模式","优先匹配打完的拼音，再参考语境和选词习惯。新版增强候选框还能参考同一输入框刚打出的文字。首次下载约 366 MiB，关闭后使用轻量模式。",o.Smart,v=>o.Smart=v);
            Toggle("微软风格外观","只改变选字框的颜色、字体和间距。支持翻页和收藏。",o.Skin,v=>o.Skin=v);
            Toggle("迁移本机微软拼音词汇","只读取本机个人词库；保留微软原文件，不上传输入记录。",o.Import,v=>o.Import=v);
            Toggle("词库自动更新","默认每周检查雾凇公共词表，空闲时下载并部署。",o.Days>0,v=>o.Days=v?7:0);
            Info("内置基础词库及专业词组。拼音转换、纠错和候选排序均在本机完成。");
            break;
        case 1:
            Info("选择需要的专业词库。导出只含内置词表和通用混输词汇，排除本机个人记录。");
            Actions(Btn("全部选择",()=>{o.Groups=Manager.Groups.Keys.ToList();Page();return Task.CompletedTask;}),Btn("全部取消",()=>{o.Groups.Clear();Page();return Task.CompletedTask;}),Btn("导出词库",()=>{var d=new SaveFileDialog{FileName="Miro-词库.zip",Filter="ZIP|*.zip"};if(d.ShowDialog()==true)m.Export(d.FileName,o.Groups);return Task.CompletedTask;}));
            foreach(var kv in Manager.Groups)Toggle(kv.Value[0],kv.Value[1],o.Groups.Contains(kv.Key),v=>{o.Groups.Remove(kv.Key);if(v)o.Groups.Add(kv.Key);});
            break;
        case 2:
            Info("增强候选框预览 · 拼音 ni");
            var preview=new Border{Margin=new Thickness(0,20,0,16),Padding=new Thickness(2,3,2,3),BorderThickness=new Thickness(1),BorderBrush=line,HorizontalAlignment=HorizontalAlignment.Left};
            body.Children.Add(new Viewbox{Child=preview,StretchDirection=StretchDirection.DownOnly,HorizontalAlignment=HorizontalAlignment.Left});
            void Draw(){
                bool dark=o.Theme==2||o.Theme==0&&((SolidColorBrush)Background).Color.R<128;
                preview.Background=Ink(dark?"#2C2C2C":"#F9F9F9");preview.CornerRadius=new(o.Radius);
                var row=new StackPanel{Orientation=Orientation.Horizontal};preview.Child=row;
                string[] choices=["你","尼","拟","妮","泥","倪","逆","妳","霓"];
                for(int j=0;j<o.Count;j++){
                    var cell=new Grid{MinWidth=Math.Max(46,o.Gap+27),MinHeight=Math.Max(27,o.Font*1.6+7)};
                    if(j==0){
                        cell.Children.Add(new Border{Background=Ink(dark?"#3C3C3C":"#EFEFEF"),CornerRadius=new(4),Margin=new Thickness(0,0,3,0)});
                        cell.Children.Add(new Border{Width=3,Height=16,Margin=new Thickness(2,0,0,0),HorizontalAlignment=HorizontalAlignment.Left,CornerRadius=new(2),Background=Ink(dark?"#60CDFF":"#0067C0")});
                    }
                    var text=new TextBlock{Text=$"{j+1}  {choices[j]}",FontSize=o.Font*4.0/3.0,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(13,0,10,0),Foreground=Ink(dark?"#F5F5F5":"#191919")};
                    cell.Children.Add(text);row.Children.Add(cell);
                }
                var bar=new Canvas{Width=110,Height=27,VerticalAlignment=VerticalAlignment.Center};
                var ink=Ink(dark?"#F5F5F5":"#191919");
                void Icon(string data,bool filled=false,double opacity=1){
                    bar.Children.Add(new System.Windows.Shapes.Path{Data=Geometry.Parse(data),Fill=filled?ink:null,Stroke=filled?null:ink,StrokeThickness=1,Opacity=opacity,StrokeLineJoin=PenLineJoin.Round});
                }
                Icon("M0.5,0V27 M53.5,0V27 M82.5,0V27",false,.09);
                Icon("M17,9.5 L11,13.5 17,17.5Z",true,.36);
                Icon("M36,9.5 L42,13.5 36,17.5Z",true);
                Icon("M73.5,14V19Q73.5,20 72,20H62Q61,20 61,19V9Q61,8 62,8H65");
                Icon("M71,8 C68,4 64,8 67,11 L71,15 75,11 C78,8 74,4 71,8Z",true);
                Icon("M91,11 L97,17 103,11");row.Children.Add(bar);
            }
            Draw();
            Toggle("应用微软风格主题","选中后，点击下方按钮保存外观设置。",o.Skin,v=>o.Skin=v);
            Choice("主题",["跟随系统","浅色","深色"],o.Theme,v=>{o.Theme=v;Draw();});
            Range("候选数量",o.Count,5,9,v=>{o.Count=v;Draw();});
            Range("字号",o.Font,9,20,v=>{o.Font=v;Draw();});
            Range("候选间距",o.Gap,14,46,v=>{o.Gap=v;Draw();});
            Range("外框圆角",o.Radius,0,16,v=>{o.Radius=v;Draw();});
            H(m.WindowState());
            Info("增强候选框随 Miro 一起安装和更新。");
            break;
        case 3:
            Toggle("中英文混输增强","输入 cpudiaodu、githubcangku 等编码，直接得到中英组合词。",o.Mixed,v=>o.Mixed=v);
            Toggle("表情候选","关闭时，普通拼音候选不会被自动表情打断。",o.Emoji,v=>o.Emoji=v);
            Toggle("右 Shift 切换","取消勾选后仅保留左 Shift 切换，减少误触。",o.Right,v=>o.Right=v);
            Toggle("游戏英文预设","进入游戏默认英文，聊天时手动切换中文。CS2 和无畏契约使用新版增强候选框时，选字框跟随光标，定位失败时放到画面左下方。",o.Games,v=>o.Games=v);
            Toggle("开发与聊天预设","终端和编辑器默认英文，微信、QQ、记事本等默认中文。",o.Coding,v=>o.Coding=v);
            H("自定义应用");Info("每行填写一个应用，例如 code.exe=英、notepad.exe=中。使用 =跟随 可取消单个默认值。");
            var apps=new TextBox{Text=o.Apps,AcceptsReturn=true,Height=110,Padding=new Thickness(10),VerticalScrollBarVisibility=ScrollBarVisibility.Auto};apps.TextChanged+=(_,_)=>o.Apps=apps.Text;body.Children.Add(apps);
            break;
        case 4:
            Info("本机收藏和置顶，使用雾凇组件时生效。每行：短语、拼音编码、权重，使用 Tab 分隔。普通收藏填 10，置顶填 100。");
            var oldWords=File.Exists(m.Words)?File.ReadAllText(m.Words):"";
            var words=new TextBox{Text=oldWords,AcceptsTab=true,AcceptsReturn=true,Height=260,Padding=new Thickness(12),VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Auto};
            body.Children.Add(words);
            Actions(Btn("保存个人词条",()=>{
                var lines=words.Text.Split('\n',StringSplitOptions.TrimEntries|StringSplitOptions.RemoveEmptyEntries);
                if(lines.Any(l=>!Regex.IsMatch(l,@"^[^\t]+\t[a-z]+\t(10|100)$")))throw new Exception("格式不正确，请检查分隔符和权重。");
                m.SaveWords(oldWords,lines.Distinct());Page();return Task.CompletedTask;},true));
            H("内置快捷输入");Info(";jc  检查项目     ;yh  优化需求     ;cs  测试要求\nrq  日期     sj  时间     xq  星期     R12345  金额大写\ncC256*144  数学计算");
            break;
        case 5:
            H(m.ScheduleStatus());
            Info("仅更新公共中英文词表。个人短语、学习记录、语言模型和程序版本保持不变。");
            int[] periods=[0,1,7,30];
            Choice("检查周期",["关闭","每天","每周","每 30 天"],Array.IndexOf(periods,o.Days),n=>o.Days=periods[n]);
            Info("应用后由当前用户的 Windows 计划任务触发。全屏或正在操作时推迟，更新前保留备份。电脑需能访问 GitHub。");
            Actions(Btn("立即检查并更新",()=>RunOperation("update"),true),Btn("修复自动更新",()=>RunOperation("repair")));
            H("最近记录");Info(File.Exists(m.Log)?string.Join("\n",File.ReadLines(m.Log).TakeLast(10).Reverse()):"暂时没有记录。");
            break;
        case 6:
            Info("配置备份包含词表、设置和收藏，学习数据库与大模型保留在本机。自动备份最多保留五份。");
            Info("如果新词没有出现，先试试重新加载。恢复备份会把词表和设置换回保存时的版本。");
            Actions(Btn("创建备份",async()=>{await Task.Run(()=>m.Backup());Page();}),Btn("重新加载输入法",()=>RunOperation("reload")),Btn("打开用户目录",()=>{Manager.Open(m.Root);return Task.CompletedTask;}));
            if(Directory.Exists(m.Backups))foreach(var f in Directory.GetFiles(m.Backups,"*.zip").OrderDescending()){
                Actions(Btn("恢复 "+Path.GetFileNameWithoutExtension(f),async()=>{if(Ask("恢复这份配置？当前状态将先备份。")){await Task.Run(()=>m.Restore(f));o=m.Load();Page();}}));
            }
            H("恢复初始配置");Info("恢复初始配置并关闭公共词库自动更新，保留已安装输入法及个人学习记录。");
            Actions(Btn("恢复初始配置",async()=>{if(Ask("确定恢复初始配置并关闭公共词库自动更新？")){await Task.Run(m.Unmanage);o=m.Load();Page();}}));
            break;
        case 7:
            Info(Title+" · Windows x64\n已内置基础词库。首次下载语言模型需要联网。");
            H("首次使用");Info("先安装 Miro 拼音，再选择推荐或轻量方案并应用。按 Win + 空格切换至 Miro 拼音，按 F4 选择雾凇拼音。");
            H("开源组件");Info("小狼毫 0.18.0、雾凇拼音及 Rose 拼音索引：GPL-3.0。Miro 管理程序与修改源码随源码包分发。万象语言模型按需从原项目下载。");
            Actions(Btn("小狼毫",()=>{Manager.Open("https://github.com/rime/weasel");return Task.CompletedTask;}),Btn("雾凇",()=>{Manager.Open("https://github.com/iDvel/rime-ice");return Task.CompletedTask;}),Btn("万象模型",()=>{Manager.Open("https://github.com/amzxyz/RIME-LMDG");return Task.CompletedTask;}));
            break;
        }
    }
    public void Render(string dir){
        var view=(FrameworkElement)Content;
        Content=null;
        foreach(int n in Enumerable.Range(0,8)){
            nav.SelectedIndex=n;view.Measure(new Size(1030,755));view.Arrange(new Rect(0,0,1030,755));view.UpdateLayout();
            var bmp=new RenderTargetBitmap(1030,755,96,96,PixelFormats.Pbgra32);
            bmp.Render(view);var png=new PngBitmapEncoder();png.Frames.Add(BitmapFrame.Create(bmp));using var stream=File.Create(Path.Combine(dir,$"page{n}.png"));png.Save(stream);
        }
    }
}

static class Program {
    [STAThread] public static int Main(string[] args){
        var arg=args.FirstOrDefault();
        bool backgroundHandoff=false,legacyAmbiguous=false;
        Manager? handoffManager=null;
        try{
            if(arg=="--register-runtime"||arg=="--revert-runtime")return Manager.RegisterRuntime(arg=="--revert-runtime",args);
            if(arg=="--disable-shared"||arg=="--restore-shared")return Manager.SharedStartup(arg=="--restore-shared");
            if(arg is "--disable-legacy-task" or "--restore-legacy-task")return Manager.ElevatedLegacyTask(args);
            if(arg=="--verify-software")return Manager.VerifyUpgrade(args);
            bool legacy=arg=="--updated",approved=arg=="--apply-release";
            if(legacy){legacy=Manager.FinishUpdate(args);arg=null;}
            if(approved){
                if(!Manager.TryReadUpdateHandoff(args,out var parentId,out backgroundHandoff,out legacyAmbiguous))return 2;
                try{
                    using var parent=Process.GetProcessById(parentId);
                    if(!parent.WaitForExit(30000)){
                        if(!backgroundHandoff)MessageBox.Show("旧设置中心尚未退出。更新包已保留，请关闭设置中心后重试。","Miro 拼音");
                        return 3;
                    }
                }
                catch(ArgumentException){}
            }
            if(arg=="--test"){
                var dir=Directory.CreateTempSubdirectory("Miro-Test-").FullName;
                var test=new Manager(dir);var opt=new Options{Smart=false};
                Manager.TestSoftware(dir);
                Manager.VerifyUpdateHandoff();
                Manager.TestSetupContracts();
                Manager.VerifyRegistrationRecovery();
                Manager.VerifyMigrationOptions();
                Manager.VerifyUnmanagedRecovery();
                Manager.TestConfigRegression();
                test.TestWordsPersistence();
                test.Apply(opt).GetAwaiter().GetResult();
                var snap=test.Backup();opt.Groups.Clear();test.Apply(opt).GetAwaiter().GetResult();
                test.Restore(snap);
                if(!File.ReadAllText(Path.Combine(test.Root,"rime_ice.dict.yaml")).Contains("miro_ai"))throw new Exception("restore failed");
                var def=Path.Combine(test.Root,"default.custom.yaml");
                var sample="# Weasel\ncustomization:\n  generator: Weasel::SwitcherSettings\npatch:\n  schema_list:\n    - {schema: luna_pinyin_simp}\n  \"switcher/hotkeys\": [F4, Control+grave]\n  \"user/flag\": true\n  \"user/string\": '001'\n";
                File.WriteAllText(def,sample,new System.Text.UTF8Encoding(true));
                File.WriteAllText(Path.Combine(test.Root,"weasel.custom.yaml"),"patch:\n  style/color_scheme: aqua\n  app_options/demo.exe: {ascii_mode: true}\n");
                File.WriteAllText(Path.Combine(test.Root,"rime_ice.custom.yaml"),"patch:\n  translator/initial_quality: 1.2\n");
                test.Apply(opt).GetAwaiter().GetResult();
                test.Apply(opt).GetAwaiter().GetResult();
                var p=Manager.ReadPatch(def);
                if(p["schema_list"]!.AsArray().Count!=2||p["schema_list"]![0]!["schema"]!.ToString()!="rime_ice"||
                    p["schema_list"]![1]!["schema"]!.ToString()!="luna_pinyin_simp"||p["switcher/hotkeys"]!.AsArray().Count!=2||
                    !p["user/flag"]!.GetValue<bool>()||p["user/string"]!.ToString()!="001"||p.Root["customization"]==null||
                    Manager.ReadPatch(Path.Combine(test.Root,"weasel.custom.yaml"))["app_options/demo.exe"]==null)throw new Exception("YAML merge failed");
                var merged=File.ReadAllText(def);
                foreach(var bad in new[]{"patch: [bad","patch: {a: 1, a: 2}","patch: 42"}){
                    File.WriteAllText(def,bad);
                    try{test.Apply(opt).GetAwaiter().GetResult();throw new Exception("invalid config accepted");}
                    catch(InvalidDataException){if(File.ReadAllText(def)!=bad)throw new Exception("invalid config overwritten");}
                }
                File.WriteAllText(def,merged);
                foreach(var other in new[]{"# empty\n","---\npatch:\n...\n","patch: {schema_list: [{schema: luna_pinyin}]}"}){
                    var fixture=Path.Combine(dir,"fixture.yaml");File.WriteAllText(fixture,other);Manager.ReadPatch(fixture);
                }
                var model=Environment.GetEnvironmentVariable("MIRO_TEST_MODEL");
                Manager.TestEditor(test);
                Desktop.Verify(test);
                Manager.VerifyDictionaryImport();
                var memory=Path.Combine(test.Root,"miro_choices.stats");
                File.WriteAllText(memory,"fixture\nabc\t测试\t1\t0\t1\n");
                var beforeClear=test.Backup();
                test.ClearMiroChoices();
                if(File.ReadAllLines(memory).Length!=1||File.ReadAllText(memory).Contains("测试"))throw new Exception("Miro preferences remained");
                using(var backup=System.IO.Compression.ZipFile.OpenRead(beforeClear))if(backup.GetEntry("miro_choices.stats")!=null)throw new Exception("Preferences included in backup");
                if(!string.IsNullOrEmpty(model)){
                    File.Copy(model,Path.Combine(test.Home,Manager.Model+".partial"));
                    opt.Smart=true;opt.Groups=Manager.Groups.Keys.ToList();
                    test.Apply(opt).GetAwaiter().GetResult();
                    test.Apply(opt).GetAwaiter().GetResult();
                    if(File.Exists(Path.Combine(test.Home,Manager.Model+".partial")))throw new Exception("Model cache was not consumed");
                    var smartPatch=Manager.ReadPatch(Path.Combine(test.Root,"rime_ice.custom.yaml"));
                    if(smartPatch["miro/neural"]?.GetValue<bool>()!=true)throw new Exception("Missing smart model request");
                    const string patterns="translator/disable_user_dict_for_patterns/+";
                    var guard=smartPatch[patterns]?.AsArray().Single()?.ToString()??throw new Exception("Missing mixed spelling rule");
                    if(!Regex.IsMatch("zhaozhemchongzhixiaqu",guard)||Regex.IsMatch("zhaozhemechongzhixiaqu",guard)||
                       Regex.IsMatch("shanghaigs",guard)||Regex.IsMatch("shurufa",guard)||Regex.IsMatch("zhongguorenshou",guard))
                        throw new Exception("Unexpected mixed spelling scope");
                    if(smartPatch["engine/filters/+"]!.AsArray().Count(x=>x?.ToString()=="lua_filter@*miro_rank")!=1)throw new Exception("duplicate ranker");
                    if(smartPatch["engine/translators/@before 1"]?.ToString()!="lua_translator@*miro"||
                       smartPatch["engine/translators/+"]!.AsArray().Any(x=>x?.ToString()=="lua_translator@*miro")||
                       !smartPatch.Any(x=>x.Value?.ToString()=="lua_translator@*miro_gc"))throw new Exception("personal translator order");
                    var preview=smartPatch.Single(x=>x.Value?.ToString()==Manager.WordPreview).Key;
                    var customized=smartPatch.DeepClone().AsObject();
                    customized[preview]="lua_filter@*custom_order";
                    test.ConfigureTranslators(customized,true,stockPreview:true);
                    if(customized[preview]?.ToString()!="lua_filter@*custom_order")throw new Exception("Custom filter replaced");
                    customized=smartPatch.DeepClone().AsObject();
                    customized["long_word_filter/count"]=3;
                    test.ConfigureTranslators(customized,true,stockPreview:true);
                    if(customized.ContainsKey(preview))throw new Exception("Custom long-word settings replaced");
                    smartPatch[patterns]!.AsArray().Add("^custom$");
                    test.ConfigureTranslators(smartPatch,false);
                    if(smartPatch[patterns]?.AsArray().Single()?.ToString()!="^custom$")throw new Exception("User rule removed");
                    var localFilter=Path.Combine(test.Root,"lua","long_word_filter.lua");
                    var originalFilter=File.ReadAllBytes(localFilter);
                    File.AppendAllText(localFilter,"\n-- custom filter\n");
                    test.Apply(opt).GetAwaiter().GetResult();
                    if(Manager.ReadPatch(Path.Combine(test.Root,"rime_ice.custom.yaml")).ContainsKey(preview)||
                       !File.ReadAllText(localFilter).EndsWith("-- custom filter\n"))throw new Exception("Local filter changed");
                    File.WriteAllBytes(localFilter,originalFilter);
                    opt.Smart=false;test.Apply(opt).GetAwaiter().GetResult();
                    var light=File.ReadAllText(Path.Combine(test.Root,"rime_ice.custom.yaml"));
                    if(light.Contains("miro_rank")||light.Contains("miro_next")||light.Contains(Manager.WordPreview)||light.Contains(patterns))throw new Exception("light mode");
                    opt.Smart=true;test.Apply(opt).GetAwaiter().GetResult();
                }
                File.WriteAllText(Path.Combine(Environment.CurrentDirectory,"sandbox.txt"),dir);
                return 0;
            }
            using var mutex=new Mutex(true,@"Local\MiroPinyin.Manager",out var created);
            bool setupCommand=arg is "--setup-install" or "--setup-uninstall" or "--setup-open" or "--setup-refresh";
            // createdNew is not the same as ownership. A forwarding launcher
            // can release its mutex while keeping a handle open until the
            // active manager exits; the forwarded child must acquire it.
            bool own=Manager.AcquireManagerMutex(mutex,created,setupCommand&&arg!="--setup-open");
            if(!own){
                if(approved&&!backgroundHandoff)MessageBox.Show("另一个设置中心正在运行，更新包已保留。请关闭设置中心后重试。","Miro 拼音");
                // Installer and uninstaller must never report success if the engine did not run.
                if(arg=="--setup-open")MessageBox.Show("Miro 拼音设置中心正在运行，请切换到已有窗口，或稍后再打开。","Miro 拼音");
                return setupCommand&&arg!="--setup-open"||approved&&!backgroundHandoff?4:0;
            }
            var m=new Manager();
            if(setupCommand)return m.RunSetupCommand(args,mutex);
            if(approved)handoffManager=m;
            if(arg is "--update" or "--check-background"){
                if(m.SetupDetached||m.HasPendingActivation||!m.Ready||!Manager.Self.Equals(m.Stable,StringComparison.OrdinalIgnoreCase))return 0;
                try{
                    if(arg=="--update")m.Auto().GetAwaiter().GetResult();
                    else if(m.BackgroundCheck().GetAwaiter().GetResult() is string version){
                        mutex.ReleaseMutex();
                        Manager.NotifyReady(version);
                    }
                    return 0;
                }catch(Exception ex){m.Note("后台检查失败。"+ex.Message);return 1;}
            }
            if(approved){
                if(m.SetupDetached||!m.ApprovedPackage())return 2;
                if(legacyAmbiguous&&m.LegacyConsentLooksBackground())backgroundHandoff=true;
                var attempted=m.TryAcceptUpdate();
                if(backgroundHandoff){
                    // The earlier foreground consent is retained for a wait;
                    // scheduled retries must not repeatedly open a window.
                    if(attempted.Disposition!=Manager.UpdateDisposition.Installed)m.Note(attempted.Message);
                    return attempted.Disposition==Manager.UpdateDisposition.Failed?1:0;
                }
                m.ShowUpdates=true;
                if(attempted.Disposition!=Manager.UpdateDisposition.Installed){
                    m.Note(attempted.Message);
                    // This is the verified target manager, not the old one.
                    // Keep its update page visible while the old runtime is
                    // still active; retry will validate the cached package.
                    return Desktop.Run(m);
                }
                arg=null;
            }
            if(arg=="--updates"){m.ShowUpdates=true;arg=null;}
            if(arg==null){
                m.LegacyUpgrade=legacy;
                if(m.HasPendingActivation)m.RecoverActivation();
                if(m.RedirectToInstalled(mutex))return 0;
                if(legacy&&!Manager.Preview&&m.NeedsInstall&&!m.SetupDetached){
                    var attempted=m.TryAcceptUpdate();
                    if(attempted.Disposition!=Manager.UpdateDisposition.Installed)m.ShowUpdates=true;
                }
                return Desktop.Run(m);
            }
            if(arg!="--render")return 2;
            var app=new Application();
            var window=new MainWindow(m);
            if(arg=="--render"){window.Render(Environment.CurrentDirectory);return 0;}
            return app.Run(window);
        }catch(Exception e){
            if(backgroundHandoff){
                try{handoffManager?.Note("后台更新未完成，已保留原版本。"+e.Message);}catch(IOException){}catch(UnauthorizedAccessException){}
            }else if(arg==null||arg=="--apply-release")MessageBox.Show(e.Message,"Miro 拼音");
            else if(arg is "--test" or "--render" or "--schedule")File.WriteAllText("failure.txt",e.ToString());
            return 1;
        }
    }
}

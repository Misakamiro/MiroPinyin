param([Parameter(Mandatory)][string]$Destination,[Parameter(Mandatory)][ValidateSet('fresh','upgrade','online')][string]$Mode)
# This test intentionally writes real COM/ARP/scheduled-task state only inside a
# fresh GitHub-hosted Windows guest. Never run on a person's machine.
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -ne 'Windows' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
   $env:GITHUB_REPOSITORY -cne 'Misakamiro/MiroPinyin' -or $env:MIRO_SETUP_ACCEPTANCE -cne '1' -or
   $env:GITHUB_EVENT_NAME -notin @('push','pull_request','workflow_dispatch')){throw 'Disposable GitHub Windows runner required'}
if(!(New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Runner needs Administrator'}
$home15="$env:LOCALAPPDATA\MiroPinyin"; $home16="$home15\Independent"; $data="$env:APPDATA\MiroPinyin\data"; $legacyData="$env:APPDATA\Rime"; $key='HKLM:\Software\MiroPinyin\Runtime'
$wrapper="$env:LOCALAPPDATA\Programs\MiroPinyin"; $shortcut="$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Miro 拼音.lnk"
$arp='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{79E8A74E-037B-4C28-B82E-06D8605D5D31}_is1'
foreach($path in @($home15,$data,$legacyData,$key,'HKCU:\Software\Rime\Weasel',"$env:ProgramFiles\MiroPinyin",$wrapper,$shortcut,$arp)){if(Test-Path -LiteralPath $path){throw "Existing installation; refusing to proceed: $path"}}
$lab=(New-Item -ItemType Directory -Path "$env:RUNNER_TEMP/miro-setup-acceptance-$Mode").FullName
trap {
    Write-Host $_.ScriptStackTrace
    if(Test-Path "$home16/updates.log"){Write-Host 'Recent synthetic guest engine log:';Get-Content "$home16/updates.log" -Tail 12}
    foreach($log in Get-ChildItem -LiteralPath $lab -Filter 'setup*.log' -File -ErrorAction SilentlyContinue){Write-Host "Setup log: $($log.Name)";Get-Content -LiteralPath $log.FullName -Tail 80}
    break
}
Add-Type -TypeDefinition @"
using System;
using System.Text;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
public static class SetupGuestPath {
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
    public static extern uint GetLongPathName(string shortPath,StringBuilder output,uint capacity);
    [DllImport("shell32.dll",CharSet=CharSet.Unicode)]
    private static extern bool SHGetPathFromIDListW(IntPtr idList,StringBuilder output);
    [ComImport,Guid("000214F9-0000-0000-C000-000000000046"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IShellLinkW {
        [PreserveSig] int GetPath([Out,MarshalAs(UnmanagedType.LPWStr)] StringBuilder file,int count,IntPtr findData,uint flags);
        [PreserveSig] int GetIDList(out IntPtr idList);
        [PreserveSig] int SetIDList(IntPtr idList);
        [PreserveSig] int GetDescription([Out,MarshalAs(UnmanagedType.LPWStr)] StringBuilder text,int count);
        [PreserveSig] int SetDescription([MarshalAs(UnmanagedType.LPWStr)] string text);
        [PreserveSig] int GetWorkingDirectory([Out,MarshalAs(UnmanagedType.LPWStr)] StringBuilder directory,int count);
        [PreserveSig] int SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string directory);
        [PreserveSig] int GetArguments([Out,MarshalAs(UnmanagedType.LPWStr)] StringBuilder args,int count);
    }
    // Native IShellLinkW reads both Unicode and PIDL-backed paths. WScript's
    // shortcut automation on a non-interactive runner can return an empty path.
    public static string[] ReadShortcut(string file) {
        object obj=Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("00021401-0000-0000-C000-000000000046")));
        try {
            ((IPersistFile)obj).Load(file,0);
            var link=(IShellLinkW)obj;
            var target=new StringBuilder(32768); var args=new StringBuilder(32768);
            link.GetPath(target,target.Capacity,IntPtr.Zero,4);
            if(target.Length==0)link.GetPath(target,target.Capacity,IntPtr.Zero,0);
            if(target.Length==0&&link.GetIDList(out IntPtr id)>=0&&id!=IntPtr.Zero){
                try { SHGetPathFromIDListW(id,target); } finally { Marshal.FreeCoTaskMem(id); }
            }
            Marshal.ThrowExceptionForHR(link.GetArguments(args,args.Capacity));
            return new[]{target.ToString(),args.ToString()};
        } finally {Marshal.FinalReleaseComObject(obj);}
    }
}
"@
function Canonical-ExistingPath([string]$path){
    if([string]::IsNullOrWhiteSpace($path)){throw 'Missing shortcut target'}
    $absolute=[IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($path))
    $buf=[Text.StringBuilder]::new(32768)
    $n=[SetupGuestPath]::GetLongPathName($absolute,$buf,[uint32]$buf.Capacity)
    if($n -eq 0 -or $n -ge $buf.Capacity){throw "Cannot resolve actual shortcut target $absolute"}
    return $buf.ToString()
}
$destination=(Resolve-Path -LiteralPath $Destination).Path
$core=Join-Path $destination 'MiroPinyin.exe'; $setup=Join-Path $destination 'MiroPinyin-Setup.exe'
$version=([version](Get-Item -LiteralPath $core).VersionInfo.FileVersion).ToString(3)
$sha=(Get-FileHash -LiteralPath $core).Hash
$setupSha=(Get-FileHash -LiteralPath $setup).Hash
$sums=Get-Content -LiteralPath (Join-Path $destination 'SHA256SUMS.txt') -Raw
if(!$sums.Contains($sha.ToLowerInvariant()) -or !$sums.Contains($setupSha.ToLowerInvariant())){throw 'Artifact checksum mismatch'}
function Invoke-Checked([string]$file,[string[]]$arguments,[string]$cwd,[int]$seconds=300){
    $p=Start-Process -FilePath $file -ArgumentList $arguments -WorkingDirectory $cwd -WindowStyle Hidden -PassThru
    if(!$p.WaitForExit($seconds*1000) -or $p.ExitCode -ne 0){throw "Process failed or requested restart ($($p.ExitCode)): $file"}
}
function Check-Active([string]$v,[string]$hash,[int]$protocol){
    $id="$v-"+$hash.Substring(0,16); $bin="$env:ProgramFiles\MiroPinyin\$id"
    if((Get-ItemProperty $key).Active -cne $id -or (Get-FileHash "$bin/MiroPinyin.exe").Hash -cne $hash){throw 'Active version mismatch'}
    if((Get-Content "$bin/runtime.json" -Raw|ConvertFrom-Json).protocol -ne $protocol){throw 'Protocol mismatch'}
    foreach($arch in 'x86','x64'){
        $view=if($arch -eq 'x86'){'Registry32'}else{'Registry64'}
        $hive=[Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine',$view); $tip=$hive.OpenSubKey('Software\Classes\CLSID\{3C5F0341-A49A-49E9-9BFD-91D58C89C2EC}\InprocServer32')
        try{if(!$tip -or $tip.GetValue('') -ne "$bin\$arch\MiroTSF.dll"){throw "Missing $arch COM registration"}}finally{if($tip){$tip.Dispose()};$hive.Dispose()}
    }
    if(!(Get-Process MiroServer -ErrorAction SilentlyContinue|Where-Object Path -eq "$bin\MiroServer.exe")){throw 'Service is not active'}
    Write-Host "PASS actual registration both bitnesses, server active, protocol $protocol, $v"
    return $bin
}
function Check-SetupUI {
    $info=Get-ItemProperty -LiteralPath $arp
    if($info.DisplayVersion -ne $version -or !(Test-Path -LiteralPath "$wrapper/MiroPinyin.exe") -or !(Test-Path -LiteralPath $shortcut)){throw 'ARP, launcher or Start menu missing'}
    $lnk=[SetupGuestPath]::ReadShortcut($shortcut)
    Write-Host "Native Start menu path: '$($lnk[0])'; arguments '$($lnk[1])'"
    $actual=Canonical-ExistingPath $lnk[0]
    $expected=Canonical-ExistingPath "$wrapper\MiroPinyin.exe"
    if(![string]::Equals($actual,$expected,[StringComparison]::OrdinalIgnoreCase) -or $lnk[1].Trim() -cne '--setup-open' -or (Get-FileHash -LiteralPath $actual).Hash -cne $sha){throw 'Shortcut does not use the exact managed launcher'}
    if(Test-Path -LiteralPath "$home16/setup-detached"){throw 'Installed profile remains detached'}
    if(Test-Path -LiteralPath "$home16/activation.json"){throw 'Activation journal remains'}
    Write-Host 'PASS standard Setup ARP and Start Menu entries'
}
function Setup-Light {
    $log=Join-Path $lab ('setup-'+[Guid]::NewGuid().ToString('N')+'.log')
    Invoke-Checked $setup @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/TASKS=""',('/LOG="'+$log+'"')) $lab 420
    Check-SetupUI
}
function Check-Preserved([string]$words,[string]$choices){
    if((Get-FileHash "$data/miro_words.tsv").Hash -ne $words -or (Get-FileHash "$data/miro_choices.stats").Hash -ne $choices){throw 'Synthetic personal data changed'}
}
function Seed-ExistingData([string]$target){
    [IO.File]::WriteAllText("$target/miro_words.tsv","飞蓝星站"+[char]9+"feilanxingzhan"+[char]9+"87"+[char]10)
    [IO.File]::WriteAllText("$target/miro_choices.stats","drill"+[char]10+"shuru"+[char]9+"输入"+[char]9+"4"+[char]9+"1"+[char]9+[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()+[char]10)
}
function Hold-RealClient([string]$arch,[string]$bin){
    $vs=& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if(!$vs){throw 'Compiler missing'}
    $platform=if($arch -eq 'x86'){'32'}else{'64'}
    $env:MIRO_TEST_VC=Join-Path $vs "VC/Auxiliary/Build/vcvars$platform.bat"
    $env:MIRO_CLIENT_SOURCE=Join-Path $PSScriptRoot 'hold.cpp';$env:MIRO_CLIENT_OUT="$lab/hold-$arch.exe";$env:MIRO_CLIENT_OBJ="$lab/hold-$arch.obj"
    & $env:ComSpec /d /c 'call "%MIRO_TEST_VC%" >nul && cl /nologo /EHsc /MT /W3 /Fe:"%MIRO_CLIENT_OUT%" /Fo:"%MIRO_CLIENT_OBJ%" "%MIRO_CLIENT_SOURCE%" ole32.lib uuid.lib' | Out-Host
    if($LASTEXITCODE){throw "Could not build $arch holder"}
    $dll="$bin\$arch\MiroTSF.dll";$ready="$lab/$arch-ready.txt";$done="$lab/$arch-done.txt"
    $proc=Start-Process -FilePath "$lab/hold-$arch.exe" -ArgumentList @('"'+$dll+'"','"'+$ready+'"','"'+$done+'"') -WindowStyle Hidden -PassThru
    $until=(Get-Date).AddSeconds(15)
    while(!(Test-Path -LiteralPath $ready) -and !$proc.HasExited -and (Get-Date) -lt $until){Start-Sleep -Milliseconds 100}
    if(!(Test-Path -LiteralPath $ready) -or $proc.HasExited){throw "Old $arch TIP not loaded"}
    $mark=$null;$id=Split-Path $bin -Leaf
    if(![Threading.EventWaitHandle]::TryOpenExisting("Local\MiroPinyin.Client.$id",[ref]$mark)){throw 'Real TIP marker missing'}
    $mark.Dispose(); Write-Host (Get-Content $ready -Raw).Trim()
    return @{Process=$proc; Done=$done; Id=$id}
}
if($Mode -in @('upgrade','online')){
    $official=(New-Item -ItemType Directory -Path "$lab/official").FullName
    $old="$official/MiroPinyin.exe"
    # 1.6.0 has a known old-manager UI exit bug independent of the new server.
    # Test direct Setup from 1.6.0, and genuine signed online handoff from the
    # 1.6.2 release (same legacy protocol 1, fixed manager shutdown).
    if($Mode -eq 'online'){$oldVersion='1.6.2';$oldHash='107CC35CD5C3AD672A8876E06A87214BBC0404DFB7F8FFBC6243E22C249BD6F1'}
    else{$oldVersion='1.6.0';$oldHash='335F879EEBD8D96C3365934D3E164ECC35C4059DDD79D1761F469A1F85DE91C4'}
    Invoke-WebRequest "https://github.com/Misakamiro/MiroPinyin/releases/download/v$oldVersion/MiroPinyin.exe" -OutFile $old -MaximumRetryCount 2 -RetryIntervalSec 3
    if((Get-FileHash -LiteralPath $old).Hash -cne $oldHash){throw 'Old public installer digest mismatch'}
    Invoke-Checked $old @('--test') $official 240
    $fixture=(Get-Content "$official/sandbox.txt" -Raw).Trim()
    if((Split-Path $fixture -Leaf) -notlike 'Miro-Test-*'){throw 'Unsafe fixture'}
    Copy-Item -LiteralPath "$fixture/data" -Destination $legacyData -Recurse
    $null=New-Item -ItemType Directory -Path $home15
    $options=Get-Content "$fixture/MiroPinyin/options.json" -Raw|ConvertFrom-Json
    $options.Smart=$false; $options.Import=$false; $options.Ice=$true; $options.Days=0; $options.Count=7
    $options|ConvertTo-Json -Depth 30|Set-Content "$home15/options.json" -Encoding utf8
    Seed-ExistingData $legacyData
    $listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0); $listener.Start(); $port=$listener.LocalEndpoint.Port; $listener.Stop()
    $settings=@{WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS="--remote-debugging-port=$port --remote-debugging-address=127.0.0.1"; WEBVIEW2_USER_DATA_FOLDER="$lab\WebView"}
    $client=Start-Process -FilePath $old -WorkingDirectory $official -PassThru -WindowStyle Hidden -Environment $settings
    $until=(Get-Date).AddSeconds(45)
    do{$uiProcess=Get-CimInstance Win32_Process -Filter "ParentProcessId=$($client.Id) AND Name='MiroUI.exe'"; if($uiProcess){break}; Start-Sleep -Milliseconds 250}while((Get-Date) -lt $until)
    if(!$uiProcess -or @($uiProcess).Count -ne 1){throw 'Expected one old settings child'}
    $ui=Get-Process -Id $uiProcess.ProcessId;$null=$ui.Handle
    node "$PSScriptRoot/old-install.cjs" $port $oldVersion
    if($LASTEXITCODE){throw 'Old install UI failed'}
    $ui.Refresh();if(!$ui.HasExited){[void]$ui.CloseMainWindow()}
    if(!$client.WaitForExit(15000) -or $client.ExitCode -ne 0 -or !$ui.WaitForExit(3000) -or $ui.ExitCode -ne 0){throw 'Old manager did not close normally'}
    $previous=Check-Active $oldVersion $oldHash 1
    $words=(Get-FileHash "$data/miro_words.tsv").Hash;$choices=(Get-FileHash "$data/miro_choices.stats").Hash
    $holders=@()
    try{
        $holders+=Hold-RealClient 'x86' $previous;$holders+=Hold-RealClient 'x64' $previous
        if($Mode -eq 'online'){
            # Actual published signed feed: old 1.6.0 knows nothing of the
            # new launch flags or installer. The old TIP objects must survive.
            $release=gh api "repos/$env:GITHUB_REPOSITORY/releases/latest"|ConvertFrom-Json
            if($LASTEXITCODE -or $release.prerelease -or $release.draft -or !$release.immutable -or $release.tag_name -ne "v$version" -or @($release.assets|Where-Object {$_.name -eq 'MiroPinyin.exe' -and $_.digest -eq "sha256:$sha"}).Count -ne 1){throw 'Unexpected latest signed release'}
            $listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0);$listener.Start();$port=$listener.LocalEndpoint.Port;$listener.Stop()
            $settings=@{WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS="--remote-debugging-port=$port --remote-debugging-address=127.0.0.1"; WEBVIEW2_USER_DATA_FOLDER="$lab\OnlineWebView"}
            $manager=Start-Process -FilePath "$previous/MiroPinyin.exe" -WorkingDirectory $previous -PassThru -WindowStyle Hidden -Environment $settings
            $limit=(Get-Date).AddSeconds(45)
            do{$u=Get-CimInstance Win32_Process -Filter "ParentProcessId=$($manager.Id) AND Name='MiroUI.exe'";if($u){break};Start-Sleep -Milliseconds 250}while((Get-Date) -lt $limit)
            if(!$u -or @($u).Count -ne 1){throw 'Expected old settings process'}
            $oldUi=Get-Process -Id $u.ProcessId;$null=$oldUi.Handle
            node "$PSScriptRoot/online.cjs" $port $oldVersion 'online' $version
            if($LASTEXITCODE){throw 'Old signed update UI failed'}
            $managerExited=$manager.WaitForExit(30000);$oldUiExited=$oldUi.WaitForExit(3000)
            if(!$managerExited -or !$oldUiExited -or $manager.ExitCode -ne 0 -or $oldUi.ExitCode -ne 0){
                $manager.Refresh();$oldUi.Refresh()
                Write-Host "Old manager exited=$managerExited; window='$($manager.MainWindowTitle)'; old UI exited=$oldUiExited"
                if($managerExited){Write-Host "Old manager exit=$($manager.ExitCode)"};if($oldUiExited){Write-Host "Old UI exit=$($oldUi.ExitCode)"}
                throw 'Old UI/manager did not exit cleanly'
            }
            $id="$version-"+$sha.Substring(0,16);$limit=(Get-Date).AddMinutes(4)
            do{Start-Sleep -Seconds 2;$ok=(Get-ItemProperty $key).Active -eq $id -and !(Test-Path "$home16/activation.json") -and !(Test-Path "$home16/activate-later");if($ok){break}}while((Get-Date) -lt $limit)
            if(!$ok){throw 'Old signed online upgrade did not activate'}
            if((Get-FileHash -LiteralPath "$home16/packages/$version/MiroPinyin.exe").Hash -ne $sha){throw 'Signed cached payload mismatch'}
        }else{Setup-Light}
        $next=Check-Active $version $sha 2
        foreach($holder in $holders){if($holder.Process.HasExited){throw 'Upgrade closed a real old client'}}
        Check-Preserved $words $choices
        if($Mode -eq 'online'){
            Write-Host 'PASS genuine signed higher-version installation with held old TIPs and unchanged synthetic user data'
            node "$PSScriptRoot/online.cjs" $port $version 'latest' $version
            if($LASTEXITCODE){throw 'New visible manager or static signed update check failed'}
            Write-Host 'PASS actual old-to-higher signed online update and visible new UI with real old clients still alive'
        }else{Write-Host 'PASS real old x86/x64 TIP factories remained alive during Setup upgrade; no reboot, no forced closure'}
    }catch{
        Write-Host "Upgrade acceptance failed before holder cleanup: $($_.Exception.Message)"
        throw
    }finally{
        foreach($holder in $holders){
            if($holder -isnot [hashtable] -or !$holder.Done -or !$holder.Process){throw 'Unexpected holder result type'}
            Set-Content -LiteralPath $holder.Done -Value 'release'
            if(!$holder.Process.WaitForExit(20000) -or $holder.Process.ExitCode -ne 0){throw 'Old TIP holder failed normal exit'}
        }
    }
    if($Mode -eq 'online'){return}
}else{
    Setup-Light
    $next=Check-Active $version $sha 2
    Seed-ExistingData $data
    $words=(Get-FileHash "$data/miro_words.tsv").Hash;$choices=(Get-FileHash "$data/miro_choices.stats").Hash
}
# Standard per-user uninstaller: preserve synthetic user data and shared files,
# remove this user's entry/shortcut and disable auto-resume.
$info=Get-ItemProperty -LiteralPath $arp
if($info.UninstallString -notmatch '^"([^\"]+\.exe)"(?:\s|$)'){throw 'Unexpected uninstaller command'}
$uninstaller=[IO.Path]::GetFullPath($Matches[1]);if(!$uninstaller.StartsWith($wrapper+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Uninstaller outside Setup wrapper'}
$uninstallLog=Join-Path $lab ('setup-uninstall-'+[Guid]::NewGuid().ToString('N')+'.log')
$managerProcesses=Get-CimInstance Win32_Process -Filter "Name='MiroPinyin.exe'" -ErrorAction SilentlyContinue
foreach($managerProcess in $managerProcesses){Write-Host "Manager present before uninstall: PID $($managerProcess.ProcessId), background=$($managerProcess.CommandLine -match '--check-background|--update')"}
Invoke-Checked $uninstaller @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART',('/LOG="'+$uninstallLog+'"')) $lab 300
if(Test-Path -LiteralPath $arp){throw 'ARP entry survived uninstall'}
if(Test-Path -LiteralPath $shortcut){throw 'Start menu entry survived uninstall'}
if(!(Test-Path -LiteralPath "$home16/setup-detached")){throw 'Uninstall did not detach user profile'}
if(Get-Process MiroServer -ErrorAction SilentlyContinue|Where-Object Path -eq "$next\MiroServer.exe"){throw 'Detached current-user service still running'}
$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
foreach($task in "MiroPinyin-Software-$sid","MiroPinyin-Dictionaries-$sid"){
    $scheduled=Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue
    if($scheduled -and $scheduled.State -ne 'Disabled'){throw 'Owned task still enabled after uninstall'}
}
Check-Preserved $words $choices
Write-Host 'PASS standard uninstall detached this user and retained synthetic user data'
Setup-Light
$next=Check-Active $version $sha 2
Check-Preserved $words $choices
Write-Host 'PASS Setup reinstallation restored existing profile without losing synthetic data or requiring reboot'

# This integration test modifies only a fresh GitHub-hosted Windows runner.
param([switch]$Direct,[switch]$Preview)
$ErrorActionPreference='Stop'
if($Direct -and $Preview){throw 'Choose one upgrade path'}
trap { Write-Output $_.ScriptStackTrace; break }
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -ne 'Windows' -or
   $env:GITHUB_EVENT_NAME -ne 'push' -or $env:GITHUB_REPOSITORY -ne 'Misakamiro/MiroPinyin' -or
   $env:GITHUB_REF -cne 'refs/heads/test/windows-v150-to-v160-public' -or
   $env:RUNNER_ENVIRONMENT -ne 'github-hosted'){throw 'Disposable GitHub Windows runner required'}
if(!(New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'An elevated hosted runner is required'}
$fixtures=$PSScriptRoot
$home15="$env:LOCALAPPDATA\MiroPinyin"
$home16="$home15\Independent"
$data="$env:APPDATA\MiroPinyin\data"
$legacyData="$env:APPDATA\Rime"
$key='HKLM:\Software\MiroPinyin\Runtime'
foreach($path in @($home15,$data,$legacyData,$key,'HKCU:\Software\Rime\Weasel',"$env:ProgramFiles\MiroPinyin")){
    if(Test-Path -LiteralPath $path){throw 'Existing installation on runner, refusing to change it'}
}
$lab=(New-Item -ItemType Directory -Path "$env:RUNNER_TEMP/miro-upgrade").FullName
$official="$lab/published"
$null=New-Item -ItemType Directory -Path $official
function Invoke-CheckedProgram([string]$file,[string]$argument,[string]$cwd,[int]$seconds=120){
    $p=Start-Process -FilePath $file -ArgumentList $argument -WorkingDirectory $cwd -WindowStyle Hidden -PassThru
    if(!$p.WaitForExit($seconds*1000)){throw "$argument timed out"}
    if($p.ExitCode -ne 0){
        if(Test-Path "$cwd/failure.txt"){Get-Content "$cwd/failure.txt" -Tail 10}
        throw "$argument failed with $($p.ExitCode)"
    }
}

# Use the original public package for its self-test and its generated data.
$exe="$official/MiroPinyin.exe"
Invoke-WebRequest "https://github.com/Misakamiro/MiroPinyin/releases/download/v1.5.0/MiroPinyin.exe" -OutFile $exe -MaximumRetryCount 2 -RetryIntervalSec 4
if((Get-FileHash $exe).Hash -ne '7D54CF9C5950B7B021E4C97C8DF909E81B5DA86510E993DB1D8752146E54FDAB'){throw 'Published EXE hash mismatch'}
Invoke-CheckedProgram $exe '--test' $official 240
$fixture=(Get-Content "$official/sandbox.txt" -Raw).Trim()
if((Split-Path $fixture -Leaf) -notlike 'Miro-Test-*'){throw 'Unsafe test directory'}
Write-Output 'PASS original release v1.5.0 SHA-256 and isolated tests'

$target='335F879EEBD8D96C3365934D3E164ECC35C4059DDD79D1761F469A1F85DE91C4'
$oldHash=(Get-FileHash -LiteralPath $exe).Hash
$id='1.6.0-'+$target.Substring(0,16)
$bin="$env:ProgramFiles\MiroPinyin\$id"
$latest=Invoke-RestMethod 'https://api.github.com/repos/Misakamiro/MiroPinyin/releases/latest'
$public=@($latest.assets|Where-Object name -eq 'MiroPinyin.exe')
if($latest.draft -or $latest.prerelease -or !$latest.immutable -or $latest.tag_name -cne 'v1.6.0' -or
   $public.Count -ne 1 -or $public[0].digest -ne "sha256:$target"){throw 'Unexpected production release'}
Write-Output "PASS immutable v1.6.0 release $id"

# Populate a legacy profile using only data from the official isolated test.
Copy-Item -LiteralPath "$fixture/data" -Destination $legacyData -Recurse
$null=New-Item -ItemType Directory -Path $home15
$options=Get-Content "$fixture/MiroPinyin/options.json" -Raw|ConvertFrom-Json
$options.Smart=$false
$options.Import=$false
$options.Ice=$true
$options.Days=7
$options.Count=7
$options|ConvertTo-Json -Depth 30 |Set-Content "$home15/options.json" -Encoding utf8
[IO.File]::WriteAllText("$legacyData/miro_words.tsv","飞蓝星站"+[char]9+"feilanxingzhan"+[char]9+"87"+[char]10)
[IO.File]::WriteAllText("$legacyData/miro_choices.stats","drill"+[char]10+"shuru"+[char]9+"输入"+[char]9+"4"+[char]9+"1"+[char]9+[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()+[char]10)
$learned=@{}
foreach($file in 'miro_words.tsv','miro_choices.stats'){ $learned[$file]=(Get-FileHash "$legacyData/$file").Hash }
$legacyCopy=Join-Path $home15 'MiroPinyin.exe'
$taskName='MiroPinyin-Dictionaries'
$scheduler=New-Object -ComObject Schedule.Service
$scheduler.Connect()
$folder=$scheduler.GetFolder('\')
if(@($folder.GetTasks(1)|Where-Object Name -eq $taskName).Count){throw 'Unexpected old task'}
# Let the actual GitHub release install its own background copy and task.
Invoke-CheckedProgram $exe '--schedule' $official
if((Get-FileHash $legacyCopy).Hash -ne (Get-FileHash $exe).Hash){throw 'Legacy scheduled EXE mismatch'}
$before=$folder.GetTask($taskName)
Write-Output "Original task: Enabled=$($before.Enabled) State=$($before.State)"
if(!$before.Enabled -or $before.Definition.Actions.Count -ne 1 -or
   $before.Definition.Actions.Item(1).Path.Trim('"') -ne $legacyCopy -or
   $before.Definition.Actions.Item(1).Arguments -ne '--update'){throw 'Expected real v1.5.0 dictionary task'}

# The app gets a dedicated WebView2 profile and a loopback port only on this disposable runner.
$running=[IO.Path]::GetFullPath($exe)
if($Preview){
    $running=(Resolve-Path "$fixtures/../../../../dist/MiroPinyin.exe").Path
    $previewHash=(Get-FileHash $running).Hash
    if($previewHash -eq $target -or (Get-Item $running).VersionInfo.FileVersion -ne '1.6.0.0'){throw 'Not the branch build'}
    Write-Output "Branch build 1.6.0-$($previewHash.Substring(0,16))"
}
if($Direct){
    $download=New-Item -ItemType Directory -Path "$lab/independent"
    $running=Join-Path $download.FullName 'MiroPinyin.exe'
    Invoke-WebRequest 'https://github.com/Misakamiro/MiroPinyin/releases/download/v1.6.0/MiroPinyin.exe' -OutFile $running -MaximumRetryCount 2 -RetryIntervalSec 4
    if((Get-FileHash -LiteralPath $running).Hash -cne $target){throw 'Independent installer hash mismatch'}
    Invoke-CheckedProgram $running '--verify-software 1.6.0' $download.FullName
    Write-Output 'PASS separate public download v1.6.0 and package self-check'
}
$listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
$listener.Start()
$port=$listener.LocalEndpoint.Port
$listener.Stop()
$webSettings=@{WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS="--remote-debugging-port=$port --remote-debugging-address=127.0.0.1"; WEBVIEW2_USER_DATA_FOLDER="$lab\WebView"}
$client=Start-Process -FilePath $running -WorkingDirectory (Split-Path $running -Parent) -PassThru -WindowStyle Hidden -Environment $webSettings
Write-Output "Original manager PID $($client.Id) direct=$Direct preview=$Preview"
node "$fixtures/upgrade.cjs" $port $Direct.IsPresent $Preview.IsPresent
if($LASTEXITCODE){throw 'Published client UI failed'}

function Show-DrillFailure {
    # Report only dialogs of this test, never enumerate unrelated windows.
    $apps=Get-Process MiroPinyin,MiroServer,helper,MiroDeployer,MiroUI -ErrorAction SilentlyContinue
    Write-Output "Manager exited=$($client.HasExited) code=$($client.ExitCode) primary=$((Get-Item $running).VersionInfo.FileVersion) background=$((Get-Item $legacyCopy).VersionInfo.FileVersion)"
    $apps|Select-Object ProcessName,Id,StartTime,MainWindowTitle,Responding|Format-Table
    foreach($dir in (Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Directory -Filter 'Miro-Update-*')){
        Get-ChildItem -LiteralPath $dir.FullName -File|Select-Object Name,Length|Format-Table
    }
    Write-Output "Activation record present: $(Test-Path "$home16/activation.json"); registered: $(Test-Path $key)"
    try{
        Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
        foreach($app in $apps){
            if($app.Id -ne $client.Id -and $app.Path -ne $running -and $app.ProcessName -ne 'helper'){continue}
            $byId=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::ProcessIdProperty,[int]$app.Id)
            $windows=[System.Windows.Automation.AutomationElement]::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children,$byId)
            $filter=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::ControlTypeProperty,[System.Windows.Automation.ControlType]::Text)
            foreach($window in $windows){
                Write-Output "Manager window: $($window.Current.Name)"
                $window.FindAll([System.Windows.Automation.TreeScope]::Descendants,$filter)|Select-Object -First 5|ForEach-Object {$_.Current.Name}
            }
        }
    }catch{Write-Output "Diagnostics unavailable: $($_.Exception.Message)"}
}
function Read-MiroManagerNotice {
    # A debugger disconnect does not establish that the manager exited. Check
    # for a one-button notice belonging to the tested process only.
    $client.Refresh()
    if($client.HasExited){return $false}
    $hwnd=$client.MainWindowHandle
    if($hwnd -eq [IntPtr]::Zero){return $false}
    try{$win=[System.Windows.Automation.AutomationElement]::FromHandle($hwnd)}
    catch [System.Windows.Automation.ElementNotAvailableException]{return $false}
    Write-Host "Manager window: $($win.Current.Name) class=$($win.Current.ClassName) pid=$($win.Current.ProcessId)"
    if(!$win -or $win.Current.ProcessId -ne $client.Id -or $win.Current.Name -ne 'Miro 拼音' -or $win.Current.ClassName -ne '#32770'){return $false}
    $all=$win.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)
    $text=@($all|Where-Object {$_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Text}|ForEach-Object {$_.Current.Name}) -join ' '
    Write-Host "Old manager notice: $text"
    $prefix="Access to the path '$([IO.Path]::GetTempPath())MiroUI-"
    if(!$text.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -or !$text.EndsWith("\MiroUI.exe' is denied.")){return $false}
    $buttons=@($all|Where-Object {$_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button -and $_.Current.Name -eq 'OK'})
    Write-Host "Matching OK controls: $($buttons.Count)"
    if($buttons.Count -eq 1 -and $buttons[0].Current.ProcessId -eq $client.Id){
        $buttons[0].GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
    }elseif($buttons.Count -eq 0){
        $win.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern).Close()
    }else{return $false}
    Write-Host 'Acknowledged the original manager notice on the disposable runner'
    return $true
}
if(!$Direct){
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
    $notice=$false
    for($i=0;$i -lt 24 -and !$client.WaitForExit(500);$i++){
        if($i -eq 4){Show-DrillFailure}
        if(Read-MiroManagerNotice){$notice=$true;break}
    }
    if(!$client.WaitForExit(15000)){
        Show-DrillFailure
        throw 'Original manager process did not exit'
    }
    Write-Output "Original manager exit code=$($client.ExitCode) notice=$notice"
    if($client.ExitCode -ne 0 -and !$notice){throw 'Unexpected legacy exit without a message'}
}
$limit=(Get-Date).AddMinutes(4)
do{
    Start-Sleep -Seconds 2
    $done=(Test-Path "$home16/updates.log") -and (Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).Active -eq $id
    if($done -and !(Test-Path "$home16/activation.json") -and (Test-Path "$home16/weasel-before.json")){break}
}while((Get-Date) -lt $limit)
if(!$done){Show-DrillFailure}
if($Preview){
    if((Get-FileHash $running).Hash -ne $previewHash -or (Get-FileHash $legacyCopy).Hash -ne $oldHash){throw 'Unexpected change to original programs'}
    if((Get-FileHash "$home16/packages/1.6.0/MiroPinyin.exe").Hash -ne $target){throw 'Wrong staged release'}
    if(Test-Path "$home16/activate-later"){throw 'Install approval still pending'}
    Write-Output 'PASS signed release downloaded through same-version preview update'
}elseif($Direct){
    if((Get-FileHash $running).Hash -ne $target -or (Get-FileHash $legacyCopy).Hash -ne $oldHash -or (Get-FileHash $exe).Hash -ne $oldHash){throw 'The manual route changed a legacy executable'}
    Write-Output 'PASS manual installation preserved both 1.5.0 programs'
}else{
    if((Get-FileHash $running).Hash -ne $target -or (Get-FileHash $legacyCopy).Hash -ne $target){throw 'Helper did not replace both copies'}
    Write-Output 'PASS helper replaced primary and scheduled program with the verified executable'
}
if(!$done){throw 'Migration did not complete'}
Get-Content "$home16/updates.log" -Tail 6
if((Get-ItemProperty $key).Active -ne $id -or (Test-Path "$home16/activation.json") -or (Get-FileHash "$bin/MiroPinyin.exe").Hash -ne $target){throw 'Activation did not commit'}
foreach($arch in 'x86','x64'){
    $view=if($arch -eq 'x86'){'Registry32'}else{'Registry64'}
    $hive=[Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine',$view)
    $tip=$hive.OpenSubKey('Software\Classes\CLSID\{3C5F0341-A49A-49E9-9BFD-91D58C89C2EC}\InprocServer32')
    if(!$tip -or $tip.GetValue('') -ne "$bin\$arch\MiroTSF.dll"){throw "Missing $arch registration"}
    $tip.Dispose();$hive.Dispose()
}
if(!(Get-Process MiroServer -ErrorAction SilentlyContinue |Where-Object Path -eq "$bin\MiroServer.exe")){throw 'Service not active'}
Invoke-CheckedProgram "$bin/MiroDeployer.exe" '/ready' $bin
Write-Output 'PASS x86/x64 COM registration, active version and service session'
$migrated=Get-Content "$home16/options.json" -Raw|ConvertFrom-Json
if(!$migrated.Ice -or $migrated.Count -ne 7 -or $migrated.Smart -or $migrated.Days -ne 7){throw 'Options changed'}
foreach($file in $learned.Keys){
    if((Get-FileHash "$data/$file").Hash -ne $learned[$file] -or (Get-FileHash "$legacyData/$file").Hash -ne $learned[$file]){throw "Changed $file"}
}
$backup=Get-Content "$home16/weasel-before.json" -Raw|ConvertFrom-Json
$until=(Get-Date).AddSeconds(15)
do{
    $after=$folder.GetTask($taskName)
    if(!$after.Enabled -and $after.State -eq 1){break}
    Start-Sleep -Milliseconds 500
}while((Get-Date) -lt $until)
Write-Output "After upgrade: Enabled=$($after.Enabled) State=$($after.State) WasEnabled=$($backup.Task) Pending=$($backup.Pending)"
if($after.Enabled -or $after.State -ne 1 -or !$backup.Task -or $backup.Pending -or $backup.Restoring){
    throw 'Old task disable or recovery state is incomplete'
}
$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
foreach($entry in @(@("MiroPinyin-Software-$sid",'--check-background'),@("MiroPinyin-Dictionaries-$sid",'--update'))){
    $task=$folder.GetTask($entry[0])
    $actions=$task.Definition.Actions
    Write-Output "New job $($entry[1]): Enabled=$($task.Enabled) State=$($task.State)"
    if(!$task.Enabled -or $task.State -eq 1 -or $actions.Count -ne 1 -or $actions.Item(1).Path.Trim('"') -ne "$bin\MiroPinyin.exe" -or $actions.Item(1).Arguments -ne $entry[1]){throw 'New task not bound to installed program'}
}
Write-Output 'PASS migrated settings, preserved old and new phrases and choices, old task disabled, new tasks verified'
Invoke-CheckedProgram "$bin/MiroServer.exe" '/q' $bin
$service=Get-Process MiroServer -ErrorAction SilentlyContinue
if($service -and !$service.WaitForExit(15000)){throw 'Server still active'}
$probe=[IO.Directory]::CreateTempSubdirectory('Miro-Test-upgraded-').FullName
Copy-Item -LiteralPath $data -Destination "$probe/data" -Recurse
$env:MIRO_STAGE_DATA="$probe\data"
try{Invoke-CheckedProgram "$bin/MiroDeployer.exe" '/probe' $bin}finally{$env:MIRO_STAGE_DATA=$null}
Write-Output 'PASS real installed runtime reopened the migrated data and committed nihao'

if($Preview){
    Write-Output "PASS public stable 1.6.0 installed from 1.6.0 preview; manager notice=$notice"
}elseif($Direct){
    Write-Output 'PASS public stable 1.5.0 to 1.6.0 migration using the standalone download'
}else{
    if((Get-FileHash -LiteralPath "$home15/recovery/1.5.0/MiroPinyin.exe").Hash -cne $oldHash){throw 'Original recovery copy missing'}
    Write-Output 'PASS original 1.5.0 recovery binary retained'
    Write-Output "PASS public stable 1.5.0 to 1.6.0 online upgrade; legacy notice=$notice"
}

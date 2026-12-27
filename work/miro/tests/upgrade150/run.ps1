# This integration test modifies only a fresh GitHub-hosted Windows runner.
$ErrorActionPreference='Stop'
trap { Write-Output $_.ScriptStackTrace; break }
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -ne 'Windows' -or
   $env:GITHUB_EVENT_NAME -ne 'push' -or $env:GITHUB_REPOSITORY -ne 'Misakamiro/MiroPinyin' -or
   $env:GITHUB_REF -cne 'refs/heads/test/windows-v150-to-independent-20261227' -or
   $env:RUNNER_ENVIRONMENT -ne 'github-hosted'){throw 'Disposable GitHub Windows runner required'}
if(!(New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'An elevated hosted runner is required'}
$fixtures=$PSScriptRoot
$root=(Resolve-Path "$fixtures/../../../..").Path
$home15="$env:LOCALAPPDATA\MiroPinyin"
$home16="$home15\Independent"
$data="$env:APPDATA\MiroPinyin\data"
$legacyData="$env:APPDATA\Rime"
$key='HKLM:\Software\MiroPinyin\Runtime'
foreach($path in @($home15,$data,$legacyData,$key,'HKCU:\Software\Rime\Weasel',"$env:ProgramFiles\MiroPinyin")){
    if(Test-Path -LiteralPath $path){throw 'Existing installation on runner, refusing to change it'}
}
$lab=(New-Item -ItemType Directory -Path "$env:RUNNER_TEMP/miro-upgrade").FullName
$old="$lab/source150"
$official="$lab/published"
$feed="$lab/feed"
$null=New-Item -ItemType Directory -Path $official,$feed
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
git clone --depth 1 --branch v1.5.0 --quiet https://github.com/Misakamiro/MiroPinyin.git $old
if($LASTEXITCODE -or (git -C $old rev-parse HEAD) -ne '0778bfd38e12920716353c6061441b1fe78cc175'){throw 'Expected original v1.5.0 source'}
$updater=(Get-FileHash "$old/work/miro/SoftwareUpdate.cs").Hash
# Both children use a fresh test key. Never use the production signing key.
$signer=[Security.Cryptography.ECDsa]::Create([Security.Cryptography.ECCurve+NamedCurves]::nistP256)
$env:MIRO_UPDATE_PUBLIC_KEY=[Convert]::ToBase64String($signer.ExportSubjectPublicKeyInfo())
$source=Join-Path $old 'work/miro'
$proj=Join-Path $source 'MiroPinyin.csproj'
[xml]$xml=Get-Content -LiteralPath $proj -Raw
# The test entry point exercises the updater only. The official --test already
# generated the old configuration. It does not need a second copy of the UI.
foreach($item in @($xml.SelectNodes('//EmbeddedResource'))){[void]$item.ParentNode.RemoveChild($item)}
$xml.Save($proj)
$manager=Join-Path $source 'Manager.cs'
$text=Get-Content -LiteralPath $manager -Raw -Encoding utf8
if(!$text.Contains('readonly HttpClient Net=new()')){throw 'v1.5.0 transport declaration changed'}
Set-Content -LiteralPath $manager -Value $text.Replace('readonly HttpClient Net=new()','readonly HttpClient Net=new(new RehearsalTransport())') -Encoding utf8
Copy-Item -LiteralPath "$fixtures/Rehearsal.cs.in" -Destination "$source/Rehearsal.cs"
dotnet publish $proj -c Release -r win-x64 --self-contained true -p:MiroStable=true -p:StartupObject=Miro.Rehearsal -o "$lab/client" -v:q
if($LASTEXITCODE){throw 'Old updater compilation failed'}
if((Get-FileHash "$old/work/miro/SoftwareUpdate.cs").Hash -ne $updater){throw 'Legacy update code changed'}
dotnet publish "$root/work/miro/MiroPinyin.csproj" --no-restore -c Release -r win-x64 --self-contained true -p:MiroStable=true -o $feed -v:q
if($LASTEXITCODE){throw 'Independent test compilation failed'}
try{
    $env:MIRO_UPDATE_SIGNING_KEY=[Convert]::ToBase64String($signer.ExportPkcs8PrivateKey())
    & "$root/work/miro/ci/sign.ps1" -Tag 'v1.6.0' -Directory $feed
}finally{
    $env:MIRO_UPDATE_SIGNING_KEY=$null
    $signer.Dispose()
}
$target=(Get-FileHash "$feed/MiroPinyin.exe").Hash
$id='1.6.0-'+$target.Substring(0,16)
$bin="$env:ProgramFiles\MiroPinyin\$id"
Set-Content "$feed/latest.json" -Value '{"tag_name":"v1.6.0","draft":false,"prerelease":false,"body":"Ephemeral test release"}' -Encoding utf8
Write-Output "PASS unchanged v1.5.0 updater and temporary signed 1.6.0 build $id"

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
$running="$lab/client/MiroPinyin.exe"
if((Get-Item $running).VersionInfo.FileVersion -ne '1.5.0.0'){throw 'Wrong initial manager'}
Write-Output 'PASS old primary, published background copy, legacy task, settings, words and learning state prepared'
try{
    python -B -X utf8 "$fixtures/feed.py" $feed $running
    if($LASTEXITCODE){throw 'Old update request failed'}
}finally{
    if(Test-Path "$env:RUNNER_TEMP/old-client.log"){Get-Content "$env:RUNNER_TEMP/old-client.log"}
}
function Show-DrillFailure {
    # Report only dialogs of this simulation, never enumerate unrelated windows.
    $apps=Get-Process MiroPinyin,MiroServer,helper,MiroDeployer -ErrorAction SilentlyContinue
    $apps|Select-Object ProcessName,Id,MainWindowTitle|Format-Table
    Write-Output "Activation record present: $(Test-Path "$home16/activation.json"); registered: $(Test-Path $key)"
    try{
        Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
        foreach($app in $apps){
            if(!$app.MainWindowHandle -or ($app.Path -ne $running -and $app.ProcessName -ne 'helper')){continue}
            $window=[System.Windows.Automation.AutomationElement]::FromHandle($app.MainWindowHandle)
            $filter=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::ControlTypeProperty,[System.Windows.Automation.ControlType]::Text)
            $window.FindAll([System.Windows.Automation.TreeScope]::Descendants,$filter)|Select-Object -First 5|ForEach-Object {$_.Current.Name}
        }
    }catch{Write-Output 'Diagnostics unavailable'}
}
$limit=(Get-Date).AddMinutes(4)
do{
    Start-Sleep -Seconds 2
    $done=Test-Path "$home16/updates.log"
    if($done){break}
}while((Get-Date) -lt $limit)
if(!$done){Show-DrillFailure}
if((Get-FileHash $running).Hash -ne $target -or (Get-FileHash $legacyCopy).Hash -ne $target){throw 'Helper did not replace both copies'}
Write-Output 'PASS helper replaced primary and scheduled program with the verified executable'
if(!$done){throw 'No automatic migration after --updated'}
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
Write-Output 'PASS --verify-software, --updated, x86/x64 COM registration, active version and service session'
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
Write-Output 'PASS isolated Windows upgrade rehearsal. No public 1.6.0 release was created.'

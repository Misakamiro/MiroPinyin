# This integration test modifies only a fresh GitHub-hosted Windows runner.
$ErrorActionPreference='Stop'
trap { Write-Output $_.ScriptStackTrace; break }
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -ne 'Windows' -or
   $env:GITHUB_EVENT_NAME -ne 'push' -or $env:GITHUB_REPOSITORY -ne 'Misakamiro/MiroPinyin' -or
   $env:GITHUB_REF -cne 'refs/heads/test/windows-wanxiang-162' -or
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
$lab=(New-Item -ItemType Directory -Path "$env:RUNNER_TEMP/miro-wanxiang").FullName
$here=$lab
$program=(Resolve-Path "$fixtures/../../../../dist/MiroPinyin.exe").Path
$version=(Get-Item $program).VersionInfo.FileVersion
if($version -ne '1.6.2.0'){throw 'Unexpected manager version'}
$listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
$listener.Start()
$port=$listener.LocalEndpoint.Port
$listener.Stop()
$webSettings=@{WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS="--remote-debugging-port=$port --remote-debugging-address=127.0.0.1"; WEBVIEW2_USER_DATA_FOLDER="$here\WebView"}
$client=Start-Process -FilePath $program -WorkingDirectory $here -PassThru -WindowStyle Hidden -Environment $webSettings
$until=(Get-Date).AddSeconds(35)
do{
    $uiProcess=Get-CimInstance Win32_Process -Filter "ParentProcessId=$($client.Id) AND Name='MiroUI.exe'"
    if($uiProcess){break}
    Start-Sleep -Milliseconds 250
}while((Get-Date) -lt $until)
if(!$uiProcess -or @($uiProcess).Count -ne 1){throw 'Expected one settings child'}
$ui=Get-Process -Id $uiProcess.ProcessId
$null=$ui.Handle
$uiFile=Get-Item -LiteralPath $ui.Path
if($uiFile.Directory.Parent.FullName -ne [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath()) -or
   $uiFile.Directory.Name -notlike 'MiroUI-*' -or $uiFile.Name -ne 'MiroUI.exe'){throw 'Unexpected UI folder'}
node "$fixtures/model.cjs" $port '1.6.2 测试版'
if($LASTEXITCODE){throw 'Smart mode flow failed'}
$ui.Refresh()
if(!$ui.HasExited){[void]$ui.CloseMainWindow()}
if(!$client.WaitForExit(15000) -or $client.ExitCode -ne 0){throw 'Manager exit failed'}
$model=Join-Path $data 'wanxiang-lts-zh-hans.gram'
$target='F524299E34277883F36068EC2CD036BAC91D16656C39F66279C91408AA0A742B'
if((Get-Item $model).Length -ne 383997996 -or (Get-FileHash $model).Hash -cne $target){throw 'Model contents do not match GitHub LTS'}
if(Test-Path "$home16/wanxiang-lts-zh-hans.gram.partial"){throw 'Completed partial file left behind'}
$schema=Get-Content "$data/build/rime_ice.schema.yaml" -Raw -Encoding utf8
if(!$schema.Contains("wanxiang-lts-zh-hans") -or !$schema.Contains('lua_filter@*miro_rank')){throw 'No smart schema'}
if(!(Get-Content "$home16/options.json" -Raw -Encoding utf8|ConvertFrom-Json).Smart){throw 'Smart mode not saved'}
$id=(Get-ItemProperty $key).Active
$bin="$env:ProgramFiles\MiroPinyin\$id"
if((Get-FileHash "$bin/MiroPinyin.exe").Hash -ne (Get-FileHash $program).Hash){throw 'Wrong active manager'}
Write-Output "PASS live model 383997996 bytes, SHA-256 $target, installed $id"
function Invoke-CheckedProgram([string]$file,[string]$arg,[string]$cwd){
    $p=Start-Process -FilePath $file -ArgumentList $arg -WorkingDirectory $cwd -WindowStyle Hidden -PassThru
    if(!$p.WaitForExit(120000) -or $p.ExitCode -ne 0){throw "Engine test failed: $arg"}
}
Invoke-CheckedProgram "$bin/MiroDeployer.exe" '/ready' $bin
Invoke-CheckedProgram "$bin/MiroServer.exe" '/q' $bin
$service=Get-Process MiroServer -ErrorAction SilentlyContinue
if($service -and !$service.WaitForExit(15000)){throw 'Server still active'}
$probe=[IO.Directory]::CreateTempSubdirectory('Miro-Test-model-').FullName
Copy-Item -LiteralPath $data -Destination "$probe/data" -Recurse
$env:MIRO_STAGE_DATA="$probe\data"
try{Invoke-CheckedProgram "$bin/MiroDeployer.exe" '/probe' $bin}finally{$env:MIRO_STAGE_DATA=$null}
Write-Output 'PASS active smart schema, verified public model, actual nihao commit'

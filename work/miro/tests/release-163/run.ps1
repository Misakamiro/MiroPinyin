# Disposable hosted runner only. Never run on a person's Windows profile.
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -ne 'Windows' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
   $env:GITHUB_EVENT_NAME -ne 'push' -or $env:GITHUB_REPOSITORY -ne 'Misakamiro/MiroPinyin' -or
   $env:GITHUB_REF -cne 'refs/heads/test/windows-v163-signed-update'){throw 'Disposable GitHub runner required'}
if(!(New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Runner needs Administrator'}
$home15="$env:LOCALAPPDATA\MiroPinyin"; $home16="$home15\Independent"; $data="$env:APPDATA\MiroPinyin\data"; $legacyData="$env:APPDATA\Rime"; $key='HKLM:\Software\MiroPinyin\Runtime'
foreach($path in @($home15,$data,$legacyData,$key,'HKCU:\Software\Rime\Weasel',"$env:ProgramFiles\MiroPinyin")){if(Test-Path -LiteralPath $path){throw 'Existing installation; refusing to proceed'}}
$lab=(New-Item -ItemType Directory -Path "$env:RUNNER_TEMP/miro-v163-acceptance").FullName
$official=(New-Item -Type Directory -Path "$lab/official").FullName
$old="$official/MiroPinyin.exe"
$oldHash='107CC35CD5C3AD672A8876E06A87214BBC0404DFB7F8FFBC6243E22C249BD6F1'
$release=gh api "repos/$env:GITHUB_REPOSITORY/releases/latest"|ConvertFrom-Json
if($LASTEXITCODE -or !$release.immutable -or $release.draft -or $release.prerelease -or $release.tag_name -ne 'v1.6.3'){throw 'Unexpected latest release'}
$asset=@($release.assets|Where-Object name -eq 'MiroPinyin.exe')
if($asset.Count -ne 1 -or $asset[0].digest -notmatch '^sha256:[a-fA-F0-9]{64}$'){throw 'Missing release digest'}
$nextHash=$asset[0].digest.Substring(7).ToUpperInvariant()
Invoke-WebRequest 'https://github.com/Misakamiro/MiroPinyin/releases/download/v1.6.2/MiroPinyin.exe' -OutFile $old -MaximumRetryCount 2 -RetryIntervalSec 3
if((Get-FileHash -LiteralPath $old).Hash -cne $oldHash -or (Get-Item $old).VersionInfo.FileVersion -ne '1.6.2.0'){throw 'Old release identity mismatch'}
function Invoke-CheckedProgram([string]$file,[string]$arg,[string]$cwd,[int]$seconds=120){
    $p=Start-Process -FilePath $file -ArgumentList $arg -WorkingDirectory $cwd -WindowStyle Hidden -PassThru
    if(!$p.WaitForExit($seconds*1000) -or $p.ExitCode -ne 0){if(Test-Path "$cwd/failure.txt"){Get-Content "$cwd/failure.txt" -Tail 10}; throw "$arg failed or timed out"}
}
Invoke-CheckedProgram $old '--test' $official 240
$fixture=(Get-Content "$official/sandbox.txt" -Raw).Trim()
if((Split-Path $fixture -Leaf) -notlike 'Miro-Test-*'){throw 'Unexpected test fixture'}
Copy-Item -LiteralPath "$fixture/data" -Destination $legacyData -Recurse
$null=New-Item -ItemType Directory -Path $home15
$options=Get-Content "$fixture/MiroPinyin/options.json" -Raw|ConvertFrom-Json
$options.Smart=$false; $options.Import=$false; $options.Ice=$true; $options.Days=0; $options.Count=7
$options|ConvertTo-Json -Depth 30|Set-Content "$home15/options.json" -Encoding utf8
[IO.File]::WriteAllText("$legacyData/miro_words.tsv","飞蓝星站"+[char]9+"feilanxingzhan"+[char]9+"87"+[char]10)
[IO.File]::WriteAllText("$legacyData/miro_choices.stats","drill"+[char]10+"shuru"+[char]9+"输入"+[char]9+"4"+[char]9+"1"+[char]9+[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()+[char]10)
function Test-Installation([string]$program,[string]$version,[string]$mode){
    $here=(New-Item -Type Directory -Path "$lab/$version-$mode-$(Get-Random)").FullName
    $listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0); $listener.Start(); $port=$listener.LocalEndpoint.Port; $listener.Stop()
    $settings=@{WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS="--remote-debugging-port=$port --remote-debugging-address=127.0.0.1"; WEBVIEW2_USER_DATA_FOLDER="$here\WebView"}
    $client=Start-Process -FilePath $program -WorkingDirectory $here -PassThru -WindowStyle Hidden -Environment $settings
    $until=(Get-Date).AddSeconds(45)
    do{$uiProcess=Get-CimInstance Win32_Process -Filter "ParentProcessId=$($client.Id) AND Name='MiroUI.exe'"; if($uiProcess){break}; Start-Sleep -Milliseconds 250}while((Get-Date) -lt $until)
    if(!$uiProcess -or @($uiProcess).Count -ne 1){throw 'Expected one settings child'}
    $ui=Get-Process -Id $uiProcess.ProcessId; $null=$ui.Handle
    node "$PSScriptRoot/upgrade.cjs" $port $version $mode
    if($LASTEXITCODE){throw "$mode UI failed for $version"}
    $ui.Refresh(); if(!$ui.HasExited){[void]$ui.CloseMainWindow()}
    if(!$client.WaitForExit(15000) -or $client.ExitCode -ne 0 -or !$ui.WaitForExit(3000) -or $ui.ExitCode -ne 0){throw "Unclean UI exit for $version"}
}
function Check-Active([string]$version,[string]$sha,[int]$protocol){
    $id="$version-"+$sha.Substring(0,16); $bin="$env:ProgramFiles\MiroPinyin\$id"
    if((Get-ItemProperty $key).Active -cne $id -or (Get-FileHash "$bin/MiroPinyin.exe").Hash -cne $sha){throw 'Active version mismatch'}
    if((Get-Content "$bin/runtime.json" -Raw|ConvertFrom-Json).protocol -ne $protocol){throw 'Protocol mismatch'}
    foreach($arch in 'x86','x64'){
        $view=if($arch -eq 'x86'){'Registry32'}else{'Registry64'}
        $hive=[Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine',$view); $tip=$hive.OpenSubKey('Software\Classes\CLSID\{3C5F0341-A49A-49E9-9BFD-91D58C89C2EC}\InprocServer32')
        try{if(!$tip -or $tip.GetValue('') -ne "$bin\$arch\MiroTSF.dll"){throw "Missing $arch COM registration"}}finally{if($tip){$tip.Dispose()};$hive.Dispose()}
    }
    if(!(Get-Process MiroServer -ErrorAction SilentlyContinue|Where-Object Path -eq "$bin\MiroServer.exe")){throw 'Service is not active'}
    Write-Host "PASS actual registration both bitnesses, running server, protocol $protocol, $version"
    return $bin
}
Test-Installation $old '1.6.2' 'install'
$previous=Check-Active '1.6.2' $oldHash 1
$oldWords=(Get-FileHash "$data/miro_words.tsv").Hash; $oldChoices=(Get-FileHash "$data/miro_choices.stats").Hash
# Launch the installed OLD version and use only its ordinary update UI.
$listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0); $listener.Start(); $port=$listener.LocalEndpoint.Port; $listener.Stop()
$settings=@{WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS="--remote-debugging-port=$port --remote-debugging-address=127.0.0.1"; WEBVIEW2_USER_DATA_FOLDER="$lab\OnlineWebView"}
$client=Start-Process -FilePath "$previous/MiroPinyin.exe" -WorkingDirectory $previous -PassThru -WindowStyle Hidden -Environment $settings
$until=(Get-Date).AddSeconds(45)
do{$uiProcess=Get-CimInstance Win32_Process -Filter "ParentProcessId=$($client.Id) AND Name='MiroUI.exe'"; if($uiProcess){break}; Start-Sleep -Milliseconds 250}while((Get-Date) -lt $until)
if(!$uiProcess -or @($uiProcess).Count -ne 1){throw 'Expected one old settings child'}
$ui=Get-Process -Id $uiProcess.ProcessId; $null=$ui.Handle; $uiFile=Get-Item -LiteralPath $ui.Path
node "$PSScriptRoot/upgrade.cjs" $port '1.6.2' 'online'
if($LASTEXITCODE){throw 'Old stable online update UI failed'}
if(!$client.WaitForExit(20000) -or $client.ExitCode -ne 0 -or !$ui.WaitForExit(3000) -or $ui.ExitCode -ne 0){throw 'Old manager or UI exited uncleanly'}
if(Test-Path -LiteralPath $uiFile.Directory.FullName){throw 'Old temporary UI remains'}
$nextId='1.6.3-'+$nextHash.Substring(0,16)
$until=(Get-Date).AddMinutes(4)
do{Start-Sleep -Seconds 2; $done=(Get-ItemProperty $key).Active -eq $nextId -and !(Test-Path "$home16/activation.json") -and !(Test-Path "$home16/activate-later"); if($done){break}}while((Get-Date) -lt $until)
if(!$done){throw 'Signed update did not become active'}
if((Get-FileHash "$home16/packages/1.6.3/MiroPinyin.exe").Hash -ne $nextHash){throw 'Staged signed update hash mismatch'}
$next=Check-Active '1.6.3' $nextHash 2
if((Get-FileHash "$data/miro_words.tsv").Hash -ne $oldWords -or (Get-FileHash "$data/miro_choices.stats").Hash -ne $oldChoices){throw 'Synthetic data changed during update'}
$options=Get-Content "$home16/options.json" -Raw|ConvertFrom-Json
if($options.Smart -or !$options.Ice -or $options.Days -ne 0 -or $options.Count -ne 7){throw 'User choices changed'}
Write-Output 'PASS genuine stable 1.6.2 -> signed public stable 1.6.3, data and options preserved'
# The new manager is reopened with the inherited WebView2 loopback settings.
node "$PSScriptRoot/upgrade.cjs" $port '1.6.3' 'latest'
if($LASTEXITCODE){throw 'New release static update check failed'}
Write-Output 'PASS new stable UI verified the public latest signed manifest and found no newer release'

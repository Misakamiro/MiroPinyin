# Disposable hosted runner only. Never run on a person's Windows profile.
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -ne 'Windows' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
   $env:GITHUB_EVENT_NAME -ne 'push' -or $env:GITHUB_REPOSITORY -ne 'Misakamiro/MiroPinyin' -or
   $env:GITHUB_REF -cne 'refs/heads/test/windows-v163-audit-acceptance'){throw 'Disposable GitHub runner required'}
if(!(New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Runner needs Administrator'}
$home15="$env:LOCALAPPDATA\MiroPinyin"; $home16="$home15\Independent"; $data="$env:APPDATA\MiroPinyin\data"; $legacyData="$env:APPDATA\Rime"; $key='HKLM:\Software\MiroPinyin\Runtime'
foreach($path in @($home15,$data,$legacyData,$key,'HKCU:\Software\Rime\Weasel',"$env:ProgramFiles\MiroPinyin")){if(Test-Path -LiteralPath $path){throw 'Existing installation; refusing to proceed'}}
$lab=(New-Item -ItemType Directory -Path "$env:RUNNER_TEMP/miro-v163-acceptance").FullName
$official=(New-Item -Type Directory -Path "$lab/official").FullName
$old="$official/MiroPinyin.exe"; $current="$env:RUNNER_TEMP/candidate/MiroPinyin.exe"
$oldHash='107CC35CD5C3AD672A8876E06A87214BBC0404DFB7F8FFBC6243E22C249BD6F1'
$nextHash=(Get-FileHash -LiteralPath $current).Hash
$expected=((Get-Content "$env:RUNNER_TEMP/candidate/SHA256SUMS.txt" -Raw).Trim() -split '\s+')[0]
if($nextHash -ne $expected -or (Get-Item $current).VersionInfo.FileVersion -ne '1.6.3.0'){throw 'Candidate identity mismatch'}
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
$vs=& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if(!$vs){throw 'Compiler missing'}
foreach($arch in 'x86','x64'){
    $platform=if($arch -eq 'x86'){'32'}else{'64'}
    $env:MIRO_TEST_VC=Join-Path $vs "VC/Auxiliary/Build/vcvars$platform.bat"
    $env:MIRO_CLIENT_SOURCE=Join-Path $PSScriptRoot 'hold.cpp'; $env:MIRO_CLIENT_OUT="$lab/hold-$arch.exe"; $env:MIRO_CLIENT_OBJ="$lab/hold-$arch.obj"
    & $env:ComSpec /d /c 'call "%MIRO_TEST_VC%" >nul && cl /nologo /EHsc /MT /W3 /Fe:"%MIRO_CLIENT_OUT%" /Fo:"%MIRO_CLIENT_OBJ%" "%MIRO_CLIENT_SOURCE%" ole32.lib uuid.lib'
    if($LASTEXITCODE){throw "Could not build $arch holder"}
}
function Hold-RealClient([string]$arch,[string]$bin,[string]$name){
    $dll="$bin\$arch\MiroTSF.dll"; $ready="$lab/$name-ready.txt"; $done="$lab/$name-done.txt"
    $p=Start-Process -FilePath "$lab/hold-$arch.exe" -ArgumentList @('"'+$dll+'"','"'+$ready+'"','"'+$done+'"') -WindowStyle Hidden -PassThru
    $until=(Get-Date).AddSeconds(12)
    while(!(Test-Path -LiteralPath $ready) -and !$p.HasExited -and (Get-Date) -lt $until){Start-Sleep -Milliseconds 100}
    if(!(Test-Path -LiteralPath $ready) -or $p.HasExited){throw "Real $arch TIP not loaded"}
    $marker=$null; $id=Split-Path $bin -Leaf
    if(![Threading.EventWaitHandle]::TryOpenExisting("Local\MiroPinyin.Client.$id",[ref]$marker)){throw 'Real client marker missing'}
    $marker.Dispose(); Write-Host (Get-Content $ready -Raw).Trim()
    return @{Process=$p; Done=$done; Id=$id}
}
function Release-RealClient($h){
    Set-Content -LiteralPath $h.Done -Value 'release'; if(!$h.Process.WaitForExit(20000) -or $h.Process.ExitCode -ne 0){throw 'Real TIP holder failed to exit'}
    $mark=$null; if([Threading.EventWaitHandle]::TryOpenExisting("Local\MiroPinyin.Client.$($h.Id)",[ref]$mark)){$mark.Dispose();throw 'Client marker remained'}
}
foreach($arch in 'x86','x64'){
    $h=Hold-RealClient $arch $previous "old-$arch"
    try{Test-Installation $current '1.6.3' 'blocked'; $null=Check-Active '1.6.2' $oldHash 1}finally{Release-RealClient $h}
}
Test-Installation $current '1.6.3' 'upgrade'
$next=Check-Active '1.6.3' $nextHash 2
if((Get-FileHash "$data/miro_words.tsv").Hash -ne $oldWords -or (Get-FileHash "$data/miro_choices.stats").Hash -ne $oldChoices){throw 'Synthetic words or learning changed during migration'}
$options=Get-Content "$home16/options.json" -Raw|ConvertFrom-Json
if($options.Smart -or !$options.Ice -or $options.Days -ne 0 -or $options.Count -ne 7){throw 'User choices changed'}
if(Test-Path "$home16/activation.json"){throw 'Activation journal remained'}
foreach($arch in 'x86','x64'){$h=Hold-RealClient $arch $next "new-$arch"; Release-RealClient $h}
Invoke-CheckedProgram "$next/MiroServer.exe" '/q' $next
$service=Get-Process MiroServer -ErrorAction SilentlyContinue; if($service -and !$service.WaitForExit(15000)){throw 'Service still active'}
$probe=[IO.Directory]::CreateTempSubdirectory('Miro-Test-v163-accepted-').FullName
Copy-Item -LiteralPath $data -Destination "$probe/data" -Recurse
$env:MIRO_STAGE_DATA="$probe\data"; try{Invoke-CheckedProgram "$next/MiroDeployer.exe" '/probe' $next}finally{$env:MIRO_STAGE_DATA=$null}
Write-Output 'PASS upgraded runtime actual probe, both client factories, synthetic personal data and options preserved'

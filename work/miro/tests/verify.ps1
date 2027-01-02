param([Parameter(Mandatory)][string]$Destination,[string]$Lab,[switch]$NoBenchmark,[switch]$ManifestOnly,[switch]$UseReleaseKey)
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot/../../..").Path
$dest=[IO.Path]::GetFullPath($Destination)
if($ManifestOnly){
    & "$PSScriptRoot/manifest.ps1" -Destination $dest
    return
}
$model="$root/dist/miro15-models"
$env:PYTHONPATH="$root/work/full/modules"
$env:NODE_PATH="$root/dist/ui-test/node_modules"
if(!$env:MIRO_TEST_MODEL){$env:MIRO_TEST_MODEL="$root/work/full/wx/wanxiang-lts-zh-hans.gram"}
if(!(Test-Path -LiteralPath $env:MIRO_TEST_MODEL)){throw 'Set MIRO_TEST_MODEL to a clean Wanxiang model file'}
function Run-Py([string[]]$arguments){
    & python -X utf8 @arguments
    if($LASTEXITCODE){throw "Failed: $arguments"}
}
if(!$Lab){
    & "$PSScriptRoot/../build.ps1" -RebuildWindow -Destination $dest -UseReleaseKey:$UseReleaseKey
    $Lab=$env:MIRO_LAB
}
$env:MIRO_LAB=[IO.Path]::GetFullPath($Lab)
if((Split-Path $env:MIRO_LAB -Leaf) -ne 'data' -or (Split-Path (Split-Path $env:MIRO_LAB -Parent) -Leaf) -notlike 'Miro-Test-*'){
    throw 'Only a disposable Miro test directory is allowed'
}
$labDir=Get-Item -LiteralPath $env:MIRO_LAB
if($labDir.LinkType -or $labDir.Parent.LinkType){throw 'Test path must not be a link'}
$suite="$PSScriptRoot/engine.py"
$env:IME_BIN=Join-Path $labDir.Parent.FullName 'runtime'
$env:MIRO_TEST_VERSION=([version](Get-Item -LiteralPath "$dest/MiroPinyin.exe").VersionInfo.FileVersion).ToString(3)
$env:MIRO_TEST_OUTPUT=$dest
$env:PYTHONDONTWRITEBYTECODE='1'
$manifest=Get-Content "$env:IME_BIN/runtime.json" -Raw|ConvertFrom-Json -AsHashtable
foreach($name in $manifest.files.Keys){
    if((Get-FileHash -LiteralPath (Join-Path $env:IME_BIN $name)).Hash -ne $manifest.files[$name]){throw "Test runtime mismatch $name"}
}
if((Get-FileHash -LiteralPath "$Lab/wanxiang-lts-zh-hans.gram").Hash -ne (Get-FileHash -LiteralPath $env:MIRO_TEST_MODEL).Hash){throw 'Model mismatch'}
foreach($lua in Get-ChildItem "$PSScriptRoot/../miro*.lua"){
    if((Get-FileHash -LiteralPath $lua.FullName).Hash -ne (Get-FileHash -LiteralPath (Join-Path "$Lab/lua" $lua.Name)).Hash){throw "Lua mismatch: $lua"}
}
if(Test-Path -LiteralPath "$Lab/build"){
    $fresh=[IO.Directory]::CreateTempSubdirectory('Miro-Test-replay-').FullName
    $target=New-Item -ItemType Directory -Path (Join-Path $fresh 'data')
    Get-ChildItem $Lab -Exclude 'build','*.userdb','miro_choices.stats*','user.yaml','*.log'|Copy-Item -Recurse -Destination $target.FullName
    $Lab=$env:MIRO_LAB=$target.FullName
}
Copy-Item -LiteralPath "$env:IME_BIN/runtime.json" -Destination $dest
Run-Py @($suite,'--compile')
Select-String -LiteralPath "$Lab/build/rime_ice.schema.yaml" -Pattern 'miro_gc|force_gc' | ForEach-Object { $_.Line }
$failures=@()
function Invoke-Check($label,[scriptblock]$action){
    try{ & $action; Write-Output "PASS $label" }
    catch{ $script:failures+=$label; Write-Output "FAIL $label : $_" }
}
Invoke-Check 'TSF clients' { & "$PSScriptRoot/clients.ps1" -Runtime $env:IME_BIN }
Invoke-Check 'candidate window' {
    $panel=[IO.Directory]::CreateTempSubdirectory('Miro-Test-panel-')
    & "$PSScriptRoot/candidate-window.ps1" -Destination (Join-Path $panel.FullName 'check') -Isolated
}
Invoke-Check 'edit sessions' { & "$PSScriptRoot/context-host.ps1" -Source "$root/dist/independent-018/src" }
Invoke-Check 'native session' {
    # Use a non-ASCII data path even on machines with an English user name.
    $copy=[IO.Directory]::CreateTempSubdirectory('Miro-Test-host-中文-').FullName
    $data=Join-Path $copy 'data'
    Copy-Item -LiteralPath $Lab -Destination $data -Recurse
    $originalStage=$env:MIRO_STAGE_DATA
    try{
        $env:MIRO_STAGE_DATA=$data
        foreach($command in 'MiroDeployer.exe /deploy','MiroDeployer.exe /probe','MiroServer.exe /test-segments'){
            $file,$argument=$command.Split(' ')
            $native=Start-Process -FilePath (Join-Path $env:IME_BIN $file) -ArgumentList $argument -WorkingDirectory $env:IME_BIN -WindowStyle Hidden -PassThru
            if(!$native.WaitForExit(180000)){ $native.Kill();throw "$command timed out" }
            if($native.ExitCode){throw "$command failed: $($native.ExitCode)"}
        }
    }finally{$env:MIRO_STAGE_DATA=$originalStage}
}
Invoke-Check 'desktop' {
    & node "$root/desktop/test-ui.cjs"
    if($LASTEXITCODE){throw 'UI tests failed'}
}
if(!$env:MIRO_IMPORT_LAB){throw 'Missing isolated import fixture'}
if($env:MIRO_IMPORT_LAB){
    Invoke-Check 'imported words' {
        $oldLab=$env:MIRO_LAB
        try{
            $env:MIRO_LAB=$env:MIRO_IMPORT_LAB
            Run-Py @($suite,'--compile')
            Run-Py @($suite,'--imports')
        }finally{$env:MIRO_LAB=$oldLab}
    }
}
Invoke-Check 'accuracy' {
    try{Run-Py @($suite,'--suite')}
    finally{if(Test-Path -LiteralPath "$Lab/accuracy.json"){Copy-Item -LiteralPath "$Lab/accuracy.json" -Destination $dest}}
}
if(!$NoBenchmark){
    Invoke-Check 'holdout' {
        if(!(Test-Path "$model/holdout.json")){Run-Py @("$PSScriptRoot/holdout.py",'freeze',"$model/holdout.json")}
        Run-Py @("$PSScriptRoot/holdout.py","$model/holdout.json","$dest/measured.json")
        if((Get-Content "$dest/measured.json" -Raw|ConvertFrom-Json).Count -ne 3000){throw "Incomplete holdout"}
    }
    Invoke-Check 'short typo retyping' {
        $report = Run-Py @("$PSScriptRoot/retype.py")
        $stats = $report | ConvertFrom-Json
        if($stats.samples -ne 451 -or $stats.committed -le 0){throw "Incomplete retyping replay"}
        Set-Content -LiteralPath "$dest/retype.json" -Value $report -Encoding utf8
        Write-Output $report
        $repeat = Run-Py @("$PSScriptRoot/retype.py",'--repeat')
        $pair = $repeat | ConvertFrom-Json
        if($pair.initial.samples -ne 451 -or $pair.again.samples -ne 451 -or $pair.recalled -le 0){throw 'Incomplete repeated spelling replay'}
        Set-Content -LiteralPath "$dest/retype-repeat.json" -Value $repeat -Encoding utf8
        Write-Output $repeat
    }
}
Invoke-Check 'long' { Run-Py @("$PSScriptRoot/engine.py",'--long') }
Invoke-Check 'prediction' { Run-Py @("$PSScriptRoot/engine.py",'--verify') }
Invoke-Check 'continuous prediction' {
    Run-Py @($suite,'--isolated','--continuation')
    Run-Py @($suite,'--isolated','--continuation','--learning-off')
    Run-Py @($suite,'--isolated','--continuation','--prediction-off')
}
Invoke-Check 'rejection' { Run-Py @("$PSScriptRoot/engine.py",'--reject') }
Invoke-Check 'local' { Run-Py @($suite,'--isolated','--local') }
Invoke-Check 'personal phrases' { Run-Py @($suite,'--isolated','--personal') }
Invoke-Check 'contextual endings' { Run-Py @($suite,'--isolated','--tail') }
Invoke-Check 'short spelling recovery' { Run-Py @($suite,'--isolated','--short-repair') }
Invoke-Check 'spelling order' { Run-Py @($suite,'--isolated','--repair-order') }
Invoke-Check 'spelling commit' { Run-Py @($suite,'--isolated','--repair-commit') }
Invoke-Check 'limited spelling search' { Run-Py @($suite,'--isolated','--skip-search','--repair-commit') }
Invoke-Check 'unmarked terms' { Run-Py @($suite,'--isolated','--unmarked') }
Invoke-Check 'model memory' { Run-Py @("$PSScriptRoot/model_learning.py") }
Invoke-Check 'correction votes' { Run-Py @("$PSScriptRoot/correction_votes.py") }
Invoke-Check 'host-confirmed learning' { Run-Py @("$PSScriptRoot/host_learning.py") }
Invoke-Check 'personal pairs' { Run-Py @("$PSScriptRoot/personal_pairs.py") }
Invoke-Check 'spelling memory' {
    Run-Py @($suite,'--isolated','--relearn')
    Run-Py @($suite,'--isolated','--relearn','--learning-off')
}
Invoke-Check 'personal priority' { Run-Py @($suite,'--isolated','--priority') }
Invoke-Check 'reranking policy' { Run-Py @($suite,'--isolated','--rank-policy') }
Invoke-Check 'single-character context' { Run-Py @($suite,'--isolated','--single-context') }
Invoke-Check 'spelling table' { Run-Py @("$PSScriptRoot/spelling_table.py") }
Invoke-Check 'indexed spelling' { Run-Py @($suite,'--isolated','--indexed') }
Invoke-Check 'verified choice' {
    Run-Py @($suite,'--isolated','--verified-choice')
    Run-Py @($suite,'--isolated','--skip-search','--verified-choice')
}
Invoke-Check 'repair frequency' { Run-Py @($suite,'--isolated','--repair-frequency') }
Invoke-Check 'repair model' { Run-Py @($suite,'--isolated','--repair-model') }
Invoke-Check 'repair context' {
    Run-Py @($suite,'--isolated','--repair-context')
    Run-Py @($suite,'--isolated','--repair-context','--learning-off')
}
Invoke-Check 'repair span' { Run-Py @($suite,'--isolated','--repair-span') }
Invoke-Check 'compound boundaries' { Run-Py @($suite,'--isolated','--compound-tail') }
Invoke-Check 'session characters' { Run-Py @("$PSScriptRoot/session_characters.py") }
Invoke-Check 'public continuation' { Run-Py @($suite,'--isolated','--skip-search','--public-head') }
Invoke-Check 'verified fragments' { Run-Py @($suite,'--isolated','--verified-fragments') }
Invoke-Check 'single-character recall' { Run-Py @($suite,'--isolated','--recall') }
Invoke-Check 'preview depth' { Run-Py @($suite,'--isolated','--preview-depth') }
Invoke-Check 'mixed pinyin' { Run-Py @($suite,'--isolated','--mixed-spelling') }
Invoke-Check 'mixed sentences' { Run-Py @($suite,'--isolated','--mixed-sentences') }
Invoke-Check 'mixed sentence model' { Run-Py @($suite,'--isolated','--mixed-model') }
Invoke-Check 'field history' { Run-Py @("$PSScriptRoot/context_history.py") }
Invoke-Check 'words' {
    Run-Py @($suite,'--words')
    $words=Get-Content "$Lab/words.json" -Raw|ConvertFrom-Json
    if(!$NoBenchmark -and ($words.phrases.stats.scenes -ne 120 -or $words.contrast.stats.scenes -ne 40 -or $words.space.stats.scenes -ne 40)){throw 'Required streams missing'}
    Copy-Item -LiteralPath "$Lab/words.json" -Destination $dest
}
Invoke-Check 'manifest' {
    & "$PSScriptRoot/manifest.ps1" -Destination $dest
}
Invoke-Check 'native ranking' { & "$PSScriptRoot/native-stream.ps1" -Destination $dest -NoBenchmark:$NoBenchmark }
Get-FileHash -LiteralPath "$dest/MiroPinyin.exe" | Select-Object Hash,Path
if($failures.Count){throw "Tests failed: $failures"}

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
if(!$env:IME_BIN){$env:IME_BIN="$env:ProgramFiles/Rime/weasel-0.17.4"}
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
if(!(Test-Path -LiteralPath "$Lab/build/rime_ice.schema.yaml")){
    Run-Py @($suite,'--compile')
}
Select-String -LiteralPath "$Lab/build/rime_ice.schema.yaml" -Pattern 'miro_gc|force_gc' | ForEach-Object { $_.Line }
$failures=@()
function Invoke-Check($label,[scriptblock]$action){
    try{ & $action; Write-Output "PASS $label" }
    catch{ $script:failures+=$label; Write-Output "FAIL $label : $_" }
}
Invoke-Check 'desktop' {
    & node "$root/desktop/test-ui.cjs"
    if($LASTEXITCODE){throw 'UI tests failed'}
}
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
    Run-Py @($suite,'--suite')
    Copy-Item -LiteralPath "$Lab/miro15final.json" -Destination $dest
}
if(!$NoBenchmark){
    Invoke-Check 'holdout' {
        if(!(Test-Path "$model/holdout.json")){Run-Py @("$PSScriptRoot/holdout.py",'freeze',"$model/holdout.json")}
        Run-Py @("$PSScriptRoot/holdout.py","$model/holdout.json","$dest/measured.json")
        if(Test-Path "$model/control.json"){Run-Py @("$PSScriptRoot/holdout.py",'compare',"$model/control.json","$dest/measured.json")}
    }
}
Invoke-Check 'long' { Run-Py @("$PSScriptRoot/engine.py",'--long') }
Invoke-Check 'prediction' { Run-Py @("$PSScriptRoot/engine.py",'--verify') }
Invoke-Check 'rejection' { Run-Py @("$PSScriptRoot/engine.py",'--reject') }
Invoke-Check 'local' { Run-Py @("$PSScriptRoot/engine.py",'--local') }
Invoke-Check 'words' {
    Run-Py @($suite,'--words')
    Copy-Item -LiteralPath "$Lab/words.json" -Destination $dest
}
Invoke-Check 'manifest' {
    & "$PSScriptRoot/manifest.ps1" -Destination $dest
}
Get-FileHash -LiteralPath "$dest/MiroPinyin.exe" | Select-Object Hash,Path
if($failures.Count){throw "Tests failed: $failures"}

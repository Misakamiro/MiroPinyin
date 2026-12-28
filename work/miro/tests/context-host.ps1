param([Parameter(Mandatory)][string]$Source)
$ErrorActionPreference='Stop'
$dir=[IO.Directory]::CreateTempSubdirectory('Miro-Test-context-host-').FullName
$tsf=Join-Path $Source 'WeaselTSF'
function Get-SourceSection($path,$first,$end){
    $body=Get-Content -LiteralPath "$tsf/$path" -Raw -Encoding utf8
    $start=$body.IndexOf($first,[StringComparison]::Ordinal)
    $stop=$body.IndexOf($end,$start,[StringComparison]::Ordinal)
    if($start -lt 0 -or $stop -lt $start){throw "Missing section $first"}
    return $body.Substring($start,$stop-$start)
}
$state=Get-SourceSection 'WeaselTSF.h' '  com_ptr<ITfContext> _miroContext;' '  std::wstring _editSessionText;'
$state=$state -replace '(?m)^\s*com_ptr<ITfMouseTracker>.*$','' -replace '(?m)^\s*DWORD _miroCookie.*$',''
$hostEdits=Get-SourceSection 'TextEditSink.cpp' 'static BOOL IsRangeCovered' 'STDMETHODIMP WeaselTSF::OnLayoutChange'
$insert=Get-SourceSection 'Composition.cpp' 'class CInsertTextEditSession' '/* Composition State */'
Set-Content "$dir/context-state.inc" -Value $state -Encoding utf8
Set-Content "$dir/context-code.inc" -Value ($insert+$hostEdits) -Encoding utf8
$vs=& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$env:MIRO_HOST_VC=Join-Path $vs 'VC/Auxiliary/Build/vcvars64.bat'
$env:MIRO_HOST_TEST=Join-Path $PSScriptRoot 'context-host.cpp'
Push-Location $dir
try{
    & $env:ComSpec /d /c 'call "%MIRO_HOST_VC%" >nul && cl /nologo /std:c++17 /utf-8 /EHsc /W3 /I. /Fetest.exe "%MIRO_HOST_TEST%"'
    if($LASTEXITCODE){throw 'Failed to compile edit-session tests'}
    & ./test.exe
    if($LASTEXITCODE){throw 'Edit-session regression'}
}finally{Pop-Location}

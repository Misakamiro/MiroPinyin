param([Parameter(Mandatory)][string]$Destination,[switch]$NoBenchmark)
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot/../../..").Path
$source=(Resolve-Path "$root/dist/independent-018/src").Path
$vs=& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if(!$vs){throw 'Visual Studio C++ tools required'}
$atl=if(Test-Path "$root/work/full/atl"){"$root/work/full/atl"}else{"$vs/VC/Tools/MSVC"}
$folder=[IO.Directory]::CreateTempSubdirectory('Miro-Test-native-').FullName
$env:MIRO_VC="$vs\VC\Auxiliary\Build\vcvars64.bat"
$env:MIRO_ATL=(Get-ChildItem $atl -Filter atlbase.h -Recurse|Select-Object -First 1).Directory.FullName
$env:MIRO_SRC=$source
$env:MIRO_LIBS="$root/work/full/boost_1_86_0"
foreach($probe in 'notifications','native-stream'){
    $env:MIRO_OUT="$folder/$probe"
    $env:MIRO_CODE=Join-Path $PSScriptRoot "$probe.cpp"
    & $env:ComSpec /d /c 'call "%MIRO_VC%" >nul && cl /nologo /MT /O2 /utf-8 /std:c++17 /EHsc /DUNICODE /D_UNICODE /DNDEBUG /DWIN32 /I"%MIRO_ATL%" /I"%MIRO_SRC%\include" /I"%MIRO_SRC%\WeaselServer" /I"%MIRO_SRC%\librime\include" /I"%MIRO_LIBS%" /Fo"%MIRO_OUT%.obj" /Fe:"%MIRO_OUT%.exe" "%MIRO_CODE%" "%MIRO_SRC%\msbuild\Release\x64\WeaselServer\WeaselServer.res" /link /LTCG /libpath:"%MIRO_SRC%\msbuild\Release\x64" /libpath:"%MIRO_SRC%\lib64" /libpath:"%MIRO_LIBS%\stage\lib" WeaselUI.lib RimeWithWeasel.lib WeaselIPC.lib rime.lib usp10.lib gdiplus.lib user32.lib gdi32.lib ole32.lib shell32.lib shcore.lib shlwapi.lib imm32.lib dcomp.lib d3d11.lib d2d1.lib dwrite.lib dxgi.lib dwmapi.lib windowscodecs.lib advapi32.lib uuid.lib oleaut32.lib'
    if($LASTEXITCODE){throw "Could not build $probe"}
}
python -B -X utf8 "$PSScriptRoot/native_stream.py" "$folder/notifications.exe" "$Destination/notifications.json" --mode notifications
if($LASTEXITCODE){throw 'Status notification regression'}
foreach($selection in 'number','click'){
    python -B -X utf8 "$PSScriptRoot/native_stream.py" "$env:MIRO_OUT.exe" "$Destination/native-choices-$selection.json" --mode choices --selection $selection
    if($LASTEXITCODE){throw "Candidate commit failed for $selection"}
}
$modes=if($NoBenchmark){'smoke'}else{'smoke','space','phrases','extra'}
foreach($mode in $modes){
    $policies=if($mode -eq 'smoke'){'off','missing','default'}else{'off','default'}
    foreach($policy in $policies){
        python -B -X utf8 "$PSScriptRoot/native_stream.py" "$env:MIRO_OUT.exe" "$Destination/native-$mode-$policy.json" --mode $mode --model $policy
        if($LASTEXITCODE){throw "Native session failed for $mode $policy"}
    }
    if($mode -in 'phrases','extra'){
        python -B -X utf8 "$PSScriptRoot/native_stream.py" "$env:MIRO_OUT.exe" "$Destination/native-$mode-number.json" --mode $mode --selection number
        if($LASTEXITCODE){throw "Numeric selection failed for $mode"}
    }
}

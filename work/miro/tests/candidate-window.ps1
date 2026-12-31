# Run after build-window.ps1. Use -Isolated for an unselected desktop without screenshots.
# Example: ./work/miro/tests/candidate-window.ps1 -Destination dist/panel-test -IncludeScaled
# The native run uses the desktop DPI. Additional runs simulate layout DPI only.
# Only the standalone UI library is loaded. No TIP registration or installed IME is needed.
param([Parameter(Mandatory)][string]$Destination, [switch]$IncludeScaled, [switch]$Isolated)
$ErrorActionPreference='Stop'
$src=(Resolve-Path "$PSScriptRoot/../../../dist/independent-018/src").Path
$work=(Resolve-Path "$PSScriptRoot/../../full").Path
$vs=& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$atl=if(Test-Path "$work/atl"){"$work/atl"}else{"$vs/VC/Tools/MSVC"}
$inc=Get-ChildItem -LiteralPath $atl -Recurse -Filter atlbase.h|Select-Object -First 1 -ExpandProperty DirectoryName
if(!$inc -or !(Test-Path "$src/msbuild/Release/x64/WeaselUI.lib")){throw "Build the native x64 components first"}
if(Test-Path -LiteralPath $Destination){throw "Choose a fresh, empty output path"}
$dest=(New-Item -ItemType Directory -Path $Destination).FullName
$env:MIRO_VC=Join-Path $vs 'VC/Auxiliary/Build/vcvars64.bat'
$env:MIRO_SRC=$src
$env:MIRO_ATL=$inc
$env:MIRO_LIBS="$work/boost_1_86_0"
$env:MIRO_CODE="$PSScriptRoot/candidate-window.cpp"
$build='call "%MIRO_VC%" >nul && cl /nologo /MT /O2 /utf-8 /std:c++17 /EHsc /DUNICODE /D_UNICODE /DNDEBUG /DWIN32 /I"%MIRO_ATL%" /I"%MIRO_SRC%\include" /I"%MIRO_SRC%\WeaselUI" /I"%MIRO_LIBS%" /Fe:panel.exe "%MIRO_CODE%" /link /LTCG /libpath:"%MIRO_SRC%\msbuild\Release\x64" /libpath:"%MIRO_SRC%\lib64" /libpath:"%MIRO_LIBS%\stage\lib" WeaselUI.lib gdiplus.lib user32.lib gdi32.lib ole32.lib shell32.lib shcore.lib imm32.lib dcomp.lib d3d11.lib d2d1.lib dwrite.lib dxgi.lib dwmapi.lib windowscodecs.lib advapi32.lib uuid.lib oleaut32.lib'
Push-Location $dest
try{
    $variants=@(0)
    if($IncludeScaled){$variants+=120,144,192}
    if($Isolated -or $IncludeScaled){$variants+='fallback'}
    if($Isolated){$variants+='direct','copy-failure'}
    foreach($dpi in $variants){
        $command=$build
        $label='native'
        if($dpi -in 'fallback','direct','copy-failure'){
            # Inject faults only in the test object, keeping the shipping library intact.
            $label=$dpi
            $code=Get-Content -LiteralPath "$src/WeaselUI/d2d.cpp" -Raw -Encoding utf8
            if($label -eq 'direct'){
                $from='presentation = draw ? next : nullptr;'
                $replacement='draw.Reset(); '+$from
            }elseif($label -eq 'copy-failure'){
                $code=$code.Replace('const UINT dpi = GetDpiForWindowCompat(m_hWnd);','const UINT dpi = 96;')
                $from='if (presentation && FAILED(presentation->CopyFromBitmap('
                $replacement='if (presentation && GetPropW(m_hWnd, L"MiroTestRejectFrame")) return false; '+$from
            }else{
                $from='const BOOL ok = UpdateLayeredWindow('
                $replacement='const BOOL ok = !GetPropW(m_hWnd, L"MiroTestRejectFrame") && UpdateLayeredWindow('
            }
            if(!$code.Contains($from)){throw "Missing fault injection point: $label"}
            Set-Content -LiteralPath 'test-fallback.cpp' -Value $code.Replace($from,$replacement) -Encoding utf8
            $command=$build.Replace('/link /LTCG','test-fallback.cpp /link /LTCG')
            $dpi=0
        }elseif($dpi){
            # Override the DPI source only in a test object. The production library stays unchanged.
            $label="simulated-$dpi"
            $from='const UINT dpi = GetDpiForWindowCompat(m_hWnd);'
            $code=Get-Content -LiteralPath "$src/WeaselUI/d2d.cpp" -Raw -Encoding utf8
            if(!$code.Contains($from)){throw 'Missing DPI source'}
            Set-Content -LiteralPath 'test-dpi.cpp' -Value $code.Replace($from,"const UINT dpi = $dpi;") -Encoding utf8
            $command=$build.Replace('/link /LTCG','test-dpi.cpp /link /LTCG')
        }
        & $env:ComSpec /d /c $command
        if($LASTEXITCODE){throw "Candidate-window build failed: $label"}
        $arguments=@($label,"$dpi")
        if($Isolated){$arguments+='isolated'}
        if($label -in 'fallback','copy-failure'){$arguments+='fallback'}
        $p=Start-Process -FilePath "$dest/panel.exe" -ArgumentList $arguments -WorkingDirectory $dest -WindowStyle Hidden -RedirectStandardOutput "$dest/$label.log" -PassThru
        if(!$p.WaitForExit(15000)){$p.Kill();throw "Candidate window timed out: $label"}
        Write-Output $label
        Get-Content "$dest/$label.log"
        if($p.ExitCode){throw "Candidate-window check failed at $label with code $($p.ExitCode)"}
    }
}finally{Pop-Location}

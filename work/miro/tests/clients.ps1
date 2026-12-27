param([Parameter(Mandatory)][string]$Runtime)
$ErrorActionPreference='Stop'
$vs=& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if(!$vs){throw 'Visual Studio tools missing'}
$folder=[IO.Directory]::CreateTempSubdirectory('Miro-Test-clients-').FullName
$runtimePath=(Resolve-Path -LiteralPath $Runtime).Path
if((Split-Path (Split-Path $runtimePath -Parent) -Leaf) -notlike 'Miro-Test-*'){throw 'Expected isolated runtime'}
$manifest=Get-Content -LiteralPath "$runtimePath/runtime.json" -Raw|ConvertFrom-Json -AsHashtable
foreach($arch in 'x86','x64'){
    $dll=Join-Path $runtimePath "$arch/MiroTSF.dll"
    if((Get-FileHash -LiteralPath $dll).Hash -ne $manifest.files["$arch/MiroTSF.dll"]){throw "Invalid $arch DLL"}
    $probe=Join-Path $folder "$arch.exe"
    $platform=if($arch -eq 'x86'){'32'}else{'64'}
    $env:MIRO_TEST_VC=Join-Path $vs "VC/Auxiliary/Build/vcvars$platform.bat"
    $env:MIRO_CLIENT_SOURCE=Join-Path $PSScriptRoot 'client.cpp'
    $env:MIRO_CLIENT_INCLUDE=(Resolve-Path "$PSScriptRoot/../../../dist/independent-018/src/include").Path
    $env:MIRO_CLIENT_OUT=$probe
    $env:MIRO_CLIENT_OBJ=Join-Path $folder "$arch.obj"
    & $env:ComSpec /d /c 'call "%MIRO_TEST_VC%" >nul && cl /nologo /EHsc /MT /W3 /I"%MIRO_CLIENT_INCLUDE%" /Fe:"%MIRO_CLIENT_OUT%" /Fo:"%MIRO_CLIENT_OBJ%" "%MIRO_CLIENT_SOURCE%" ole32.lib uuid.lib user32.lib'
    if($LASTEXITCODE){throw "Could not build $arch test"}
    # Use a unique package directory just as a real installation would.
    $id='1.6.0-'+[Guid]::NewGuid().ToString('N').Substring(0,16).ToUpperInvariant()
    $bin=New-Item -Type Directory -Path "$folder/$id/$arch" -Force
    $client=Copy-Item -LiteralPath $dll -Destination $bin.FullName -PassThru
    & $probe $client.FullName
    if($LASTEXITCODE){throw "$arch TSF check failed with $LASTEXITCODE"}
    $marker=$null
    if([Threading.EventWaitHandle]::TryOpenExisting("Local\MiroPinyin.Client.$id",[ref]$marker)){
        $marker.Dispose()
        throw "$arch client marker survived host exit"
    }
    Write-Output "PASS $arch package identity and host exit"
}

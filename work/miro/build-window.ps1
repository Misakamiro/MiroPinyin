$ErrorActionPreference = 'Stop'
$src=(Resolve-Path "$PSScriptRoot/../../dist/independent-018/src").Path
$w=(Resolve-Path "$PSScriptRoot/../full").Path
$vs=& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$atl=if(Test-Path "$w/atl"){ "$w/atl" }else{ "$vs/VC/Tools/MSVC" }
$inc=Get-ChildItem -LiteralPath $atl -Recurse -Filter atlbase.h | Select-Object -First 1 -ExpandProperty DirectoryName
if(!$inc){throw 'VS 2022 ATL is required'}
if(Test-Path "$w/atl"){
    $localLib=Join-Path (Split-Path $inc -Parent) 'lib'
    $v86=Join-Path $localLib 'x86/atls.lib'
    if(!(Test-Path $v86)){
        $digest='a5d98b99d8d874be29532e26f9b6cf40f961d8b019a60aa13bfb42114a928563'
        $work=Split-Path $src -Parent
        $archive="$work/atl32.vsix"
        if(!(Test-Path $archive)){
            Invoke-WebRequest "https://download.visualstudio.microsoft.com/download/pr/d2fa077f-a814-4fb2-b903-1fca7658d17e/$digest/Microsoft.VC.14.44.17.14.ATL.X86.base.vsix" -OutFile $archive -TimeoutSec 90 -MaximumRetryCount 2
        }
        if((Get-FileHash $archive).Hash -ne $digest){throw 'Unexpected ATL x86 package'}
        tar -xf $archive -C $work 'Contents/VC/Tools/MSVC/14.44.35207/atlmfc/lib/x86/atls.lib'
        if($LASTEXITCODE){throw 'Missing x86 ATL library'}
        $v86="$work/Contents/VC/Tools/MSVC/14.44.35207/atlmfc/lib/x86/atls.lib"
    }
    Copy-Item "$localLib/x64/atls.lib" "$src/lib64/atls.lib" -Force
    Copy-Item $v86 "$src/lib/atls.lib" -Force
}
$build="$vs/MSBuild/Current/Bin/MSBuild.exe"
$v=[Version]([xml](Get-Content "$PSScriptRoot/MiroPinyin.csproj" -Raw)).Project.PropertyGroup.Version
$buildId=($v.Major -shl 20) + ($v.Minor -shl 10) + $v.Build
$cl=$env:CL; $link=$env:LINK
try {
    $env:CL="/DMIRO_BUILD=$buildId /I`"$inc`" /experimental:deterministic /pathmap:`"$((Resolve-Path "$PSScriptRoot/../..").Path)`"=X:\miro"
    foreach($target in 'x64/WeaselServer','x64/WeaselDeployer','x64/WeaselTSF','Win32/WeaselTSF'){
        $arch,$name=$target.Split('/')
        $lib=if($arch -eq 'x64'){'lib64'}else{'lib'}
        $env:LINK="/LIBPATH:`"$src\$lib`" /PDBALTPATH:%_PDB%"
        Write-Host "Building $target"
        & $build "$src/$name/$name.vcxproj" "/p:Platform=$arch" /p:Configuration=Release /p:PlatformToolset=v143 /p:PostBuildEventUseInBuild=false "/p:BOOST_ROOT=$w\boost_1_86_0" "/p:SolutionDir=$src\" "/p:IncludePath=$inc%3B`$(VC_IncludePath)%3B`$(WindowsSDK_IncludePath)" /nologo /clp:ErrorsOnly
        if($LASTEXITCODE){throw "$target failed"}
    }
}finally{$env:CL=$cl;$env:LINK=$link}

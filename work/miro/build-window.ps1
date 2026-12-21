$ErrorActionPreference = 'Stop'
$src=Resolve-Path "$PSScriptRoot/../weasel-0.17.4"
$w=Resolve-Path "$PSScriptRoot/../full"
$vs=& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products '*' -requires Microsoft.Component.MSBuild -property installationPath
if(Test-Path -LiteralPath "$w/atl"){
    $inc=Get-ChildItem "$w/atl" -Recurse -Filter atlbase.h | Select-Object -First 1 -ExpandProperty DirectoryName
}else{
    $inc=Get-ChildItem "$vs/VC/Tools/MSVC" -Recurse -Filter atlbase.h | Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty DirectoryName
}
if(!$inc){throw 'VS 2022 ATL is required'}
$env:CL="/I`"$inc`""
$env:LINK="/LIBPATH:`"$src\lib64`" /PDBALTPATH:%_PDB%"
$build="$vs\MSBuild\Current\Bin\MSBuild.exe"
foreach($name in 'WeaselTSF','WeaselServer'){
    & $build "$src/$name/$name.vcxproj" /p:Platform=x64 /p:Configuration=Release /p:PlatformToolset=v143 /p:PostBuildEventUseInBuild=false "/p:BOOST_ROOT=$w\boost_1_86_0" "/p:SolutionDir=$src\" "/p:IncludePath=$inc%3B`$(VC_IncludePath)%3B`$(WindowsSDK_IncludePath)" /nologo /clp:ErrorsOnly
    if($LASTEXITCODE){throw "$name failed"}
}

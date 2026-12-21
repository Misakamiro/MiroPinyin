$ErrorActionPreference = 'Stop'
$src=Resolve-Path "$PSScriptRoot/../weasel-0.17.4"
$w=Resolve-Path "$PSScriptRoot/../full"
$inc=Get-ChildItem "$w/atl" -Recurse -Filter atlbase.h | Select-Object -First 1 -ExpandProperty DirectoryName
$env:CL="/I`"$inc`""
$env:LINK="/LIBPATH:`"$src\lib64`" /PDBALTPATH:%_PDB%"
$build="${env:ProgramFiles(x86)}\Microsoft Visual Studio\2022\BuildTools\MSBuild\Current\Bin\MSBuild.exe"
foreach($name in 'WeaselTSF','WeaselServer'){
    & $build "$src/$name/$name.vcxproj" /p:Platform=x64 /p:Configuration=Release /p:PlatformToolset=v143 /p:PostBuildEventUseInBuild=false "/p:BOOST_ROOT=$w\boost_1_86_0" "/p:SolutionDir=$src\" "/p:IncludePath=$inc%3B`$(VC_IncludePath)%3B`$(WindowsSDK_IncludePath)" /nologo /clp:ErrorsOnly
    if($LASTEXITCODE){throw "$name failed"}
}

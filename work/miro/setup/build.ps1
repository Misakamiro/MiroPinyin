param([Parameter(Mandatory)][string]$Destination,[string]$Compiler)
$ErrorActionPreference='Stop'
$base=[IO.Path]::GetFullPath($Destination)
$manager=Join-Path $base 'MiroPinyin.exe'
if(!(Test-Path -LiteralPath $manager -PathType Leaf)){throw 'Build MiroPinyin.exe first'}
$version=([xml](Get-Content -LiteralPath "$PSScriptRoot/../MiroPinyin.csproj" -Raw)).Project.PropertyGroup.Version
if((Get-Item -LiteralPath $manager).VersionInfo.FileVersion -ne "$version.0"){throw 'Manager version does not match source'}
if(!$Compiler){
    $inPath=Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if($inPath){$Compiler=$inPath.Source}
    else{
        $programFiles32=[Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
        $Compiler=@("$programFiles32\Inno Setup 6\ISCC.exe","$env:ProgramFiles\Inno Setup 6\ISCC.exe") |
            Where-Object {Test-Path -LiteralPath $_ -PathType Leaf} | Select-Object -First 1
    }
}
if(!$Compiler -or !(Test-Path -LiteralPath $Compiler -PathType Leaf)){
    throw 'Install Inno Setup 6 from https://jrsoftware.org/ or pass -Compiler to its ISCC.exe.'
}
# Translation from the pinned official is-6_7_1 source tree.
$language=Join-Path $PSScriptRoot 'ChineseSimplified.isl'
if((Get-FileHash -LiteralPath $language -Algorithm SHA256).Hash -cne '7D544B9BB1D142CFA11F2E5D3CC8ABE2E55F8E066C5124E3772675AA236E1278'){
    throw 'Pinned Inno Chinese translation changed'
}
$managerHash=(Get-FileHash -LiteralPath $manager -Algorithm SHA256).Hash.ToLowerInvariant()
& $Compiler "/DManagerExe=$manager" "/DMiroVersion=$version" "/DManagerSha256=$managerHash" "/O$base" "$PSScriptRoot/MiroPinyin.iss"
if($LASTEXITCODE){throw 'Inno Setup compilation failed'}
$setup=Join-Path $base 'MiroPinyin-Setup.exe'
if(!(Test-Path -LiteralPath $setup -PathType Leaf)){throw 'Setup output missing'}
if((Get-Item -LiteralPath $setup).VersionInfo.FileVersion.Trim() -ne "$version.0"){throw 'Setup version does not match source'}
$setupHash=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash.ToLowerInvariant()
if((Get-FileHash -LiteralPath $manager -Algorithm SHA256).Hash.ToLowerInvariant() -cne $managerHash){throw 'Manager changed while compiling Setup'}
Set-Content -LiteralPath (Join-Path $base 'SHA256SUMS.txt') -Value @("$managerHash  MiroPinyin.exe","$setupHash  MiroPinyin-Setup.exe") -Encoding ascii
Write-Output "Setup generated and verified: $setupHash"

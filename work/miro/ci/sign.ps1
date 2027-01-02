param([Parameter(Mandatory)][string]$Tag,[Parameter(Mandatory)][string]$Directory,[switch]$RequireSetup)
$ErrorActionPreference='Stop'
if($Tag -cnotmatch '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'){throw 'Stable release tag required'}
$file=Get-Item -LiteralPath (Join-Path $Directory 'MiroPinyin.exe')
$version=$Tag.Substring(1)
if($file.VersionInfo.FileVersion -ne "$version.0"){throw 'EXE version does not match tag'}
$manifest=[ordered]@{Project='Misakamiro/MiroPinyin';Version=$version;Asset=$file.Name;Size=$file.Length;Sha256=(Get-FileHash -LiteralPath $file.FullName).Hash}
# Keep the original update fields unchanged for already installed clients.
# Bind the separately downloadable Setup wrapper to the same release signature.
$setupPath=Join-Path $Directory 'MiroPinyin-Setup.exe'
if(Test-Path -LiteralPath $setupPath -PathType Leaf){
    $setup=Get-Item -LiteralPath $setupPath
    if($setup.VersionInfo.FileVersion.Trim() -ne "$version.0" -or $setup.Length -le 0 -or $setup.Length -gt 512MB){throw 'Setup version or size does not match tag'}
    $manifest.SetupAsset=$setup.Name
    $manifest.SetupSize=$setup.Length
    $manifest.SetupSha256=(Get-FileHash -LiteralPath $setup.FullName).Hash
}elseif($RequireSetup){throw 'Setup package missing'}
$bytes=[Text.Encoding]::UTF8.GetBytes(($manifest|ConvertTo-Json -Compress))
$key=[Security.Cryptography.ECDsa]::Create()
try{
    $consumed=0
    $key.ImportPkcs8PrivateKey([Convert]::FromBase64String($env:MIRO_UPDATE_SIGNING_KEY),[ref]$consumed)
    if($key.KeySize -ne 256 -or [Convert]::ToBase64String($key.ExportSubjectPublicKeyInfo()) -cne $env:MIRO_UPDATE_PUBLIC_KEY){throw 'Release key mismatch'}
    $sig=$key.SignData($bytes,[Security.Cryptography.HashAlgorithmName]::SHA256)
    if(!$key.VerifyData($bytes,$sig,[Security.Cryptography.HashAlgorithmName]::SHA256)){throw 'Signature self-check failed'}
    [IO.File]::WriteAllBytes((Join-Path $Directory 'release.json'),$bytes)
    [IO.File]::WriteAllBytes((Join-Path $Directory 'release.sig'),$sig)
}finally{$key.Dispose()}

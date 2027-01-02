param([Parameter(Mandatory)][string]$Destination,[switch]$RequireSetup)
$ErrorActionPreference='Stop'
$file=Get-Item -LiteralPath (Join-Path $Destination 'MiroPinyin.exe')
$version=([Version]$file.VersionInfo.FileVersion).ToString(3)
$dir=[IO.Directory]::CreateTempSubdirectory('Miro-Sign-Test-')
$temporary=[Security.Cryptography.ECDsa]::Create([Security.Cryptography.ECCurve+NamedCurves]::nistP256)
$savedPublic=$env:MIRO_UPDATE_PUBLIC_KEY
$savedPrivate=$env:MIRO_UPDATE_SIGNING_KEY
try{
    Copy-Item -LiteralPath $file.FullName -Destination $dir.FullName
    $setupPath=Join-Path $Destination 'MiroPinyin-Setup.exe'
    $setup=$null
    if(Test-Path -LiteralPath $setupPath -PathType Leaf){
        $setup=Get-Item -LiteralPath $setupPath
        Copy-Item -LiteralPath $setup.FullName -Destination $dir.FullName
    }elseif($RequireSetup){throw 'Setup package missing'}
    $env:MIRO_UPDATE_PUBLIC_KEY=[Convert]::ToBase64String($temporary.ExportSubjectPublicKeyInfo())
    $env:MIRO_UPDATE_SIGNING_KEY=[Convert]::ToBase64String($temporary.ExportPkcs8PrivateKey())
    & "$PSScriptRoot/../ci/sign.ps1" -Tag "v$version" -Directory $dir.FullName -RequireSetup:$RequireSetup
    $body=[IO.File]::ReadAllBytes((Join-Path $dir.FullName 'release.json'))
    $signature=[IO.File]::ReadAllBytes((Join-Path $dir.FullName 'release.sig'))
    $hash=[Security.Cryptography.HashAlgorithmName]::SHA256
    if(!$temporary.VerifyData($body,$signature,$hash)){throw 'Bad signature'}
    $manifest=[Text.Encoding]::UTF8.GetString($body)|ConvertFrom-Json
    if($manifest.Version -ne $version -or $manifest.Sha256 -ne (Get-FileHash -LiteralPath $file.FullName).Hash -or $manifest.Size -ne $file.Length){throw 'Invalid release manifest'}
    if($setup -and ($manifest.SetupAsset -ne $setup.Name -or $manifest.SetupSize -ne $setup.Length -or $manifest.SetupSha256 -ne (Get-FileHash -LiteralPath $setup.FullName).Hash)){throw 'Setup signature manifest mismatch'}
    if(!$setup -and $manifest.PSObject.Properties['SetupAsset']){throw 'Unexpected setup metadata'}
    if($setup){Write-Output "PASS signed Setup identity $version, size and digest"}
    $body[0]=$body[0] -bxor 1
    if($temporary.VerifyData($body,$signature,$hash)){throw 'Modified manifest was accepted'}
    Write-Output "PASS software manifest $version, size, digest and tamper rejection"
}finally{
    $temporary.Dispose()
    $env:MIRO_UPDATE_SIGNING_KEY=$savedPrivate
    $env:MIRO_UPDATE_PUBLIC_KEY=$savedPublic
    foreach($name in 'MiroPinyin.exe','MiroPinyin-Setup.exe','release.sig','release.json'){
        [IO.File]::Delete((Join-Path $dir.FullName $name))
    }
    $dir.Delete()
}

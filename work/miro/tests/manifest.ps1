param([Parameter(Mandatory)][string]$Destination)
$ErrorActionPreference='Stop'
$file=Get-Item -LiteralPath (Join-Path $Destination 'MiroPinyin.exe')
$version=([Version]$file.VersionInfo.FileVersion).ToString(3)
$dir=[IO.Directory]::CreateTempSubdirectory('Miro-Sign-Test-')
$temporary=[Security.Cryptography.ECDsa]::Create([Security.Cryptography.ECCurve+NamedCurves]::nistP256)
$savedPublic=$env:MIRO_UPDATE_PUBLIC_KEY
$savedPrivate=$env:MIRO_UPDATE_SIGNING_KEY
try{
    Copy-Item -LiteralPath $file.FullName -Destination $dir.FullName
    $env:MIRO_UPDATE_PUBLIC_KEY=[Convert]::ToBase64String($temporary.ExportSubjectPublicKeyInfo())
    $env:MIRO_UPDATE_SIGNING_KEY=[Convert]::ToBase64String($temporary.ExportPkcs8PrivateKey())
    & "$PSScriptRoot/../ci/sign.ps1" -Tag "v$version" -Directory $dir.FullName
    $body=[IO.File]::ReadAllBytes((Join-Path $dir.FullName 'release.json'))
    $signature=[IO.File]::ReadAllBytes((Join-Path $dir.FullName 'release.sig'))
    $hash=[Security.Cryptography.HashAlgorithmName]::SHA256
    if(!$temporary.VerifyData($body,$signature,$hash)){throw 'Bad signature'}
    $manifest=[Text.Encoding]::UTF8.GetString($body)|ConvertFrom-Json
    if($manifest.Version -ne $version -or $manifest.Sha256 -ne (Get-FileHash -LiteralPath $file.FullName).Hash -or $manifest.Size -ne $file.Length){throw 'Invalid release manifest'}
    $body[0]=$body[0] -bxor 1
    if($temporary.VerifyData($body,$signature,$hash)){throw 'Modified manifest was accepted'}
    Write-Output "PASS software manifest $version, size, digest and tamper rejection"
}finally{
    $temporary.Dispose()
    $env:MIRO_UPDATE_SIGNING_KEY=$savedPrivate
    $env:MIRO_UPDATE_PUBLIC_KEY=$savedPublic
    foreach($name in 'MiroPinyin.exe','release.sig','release.json'){
        [IO.File]::Delete((Join-Path $dir.FullName $name))
    }
    $dir.Delete()
}

# Branch-only Windows integration test. Never runs for tags, PRs or local builds.
if($env:GITHUB_ACTIONS -eq 'true' -and $env:GITHUB_EVENT_NAME -eq 'push' -and
    $env:GITHUB_REF -ceq 'refs/heads/test/windows-v150-to-independent-20261227'){
    & "$PSScriptRoot/upgrade150/run.ps1"
}

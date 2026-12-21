# One-time provisioning. Neither the private key nor its base64 form goes to disk or the command line.
$ErrorActionPreference='Stop'
$repo='Misakamiro/MiroPinyin'
$public=gh variable list -R $repo --json name --jq '.[].name'
if($LASTEXITCODE){throw 'Cannot check release variables'}
$secret=gh secret list -R $repo --json name --jq '.[].name'
if($LASTEXITCODE){throw 'Cannot check release secrets'}
if($public -contains 'MIRO_UPDATE_PUBLIC_KEY' -or $secret -contains 'MIRO_UPDATE_SIGNING_KEY'){
    throw 'Release key already exists; refusing to replace it'
}
$signer=[Security.Cryptography.ECDsa]::Create([Security.Cryptography.ECCurve+NamedCurves]::nistP256)
try{
    $pub=[Convert]::ToBase64String($signer.ExportSubjectPublicKeyInfo())
    $privateBytes=$signer.ExportPkcs8PrivateKey()
    try{
        [Convert]::ToBase64String($privateBytes) | gh secret set MIRO_UPDATE_SIGNING_KEY -R $repo
        if($LASTEXITCODE){throw 'Signing secret could not be configured'}
    }finally{[Array]::Clear($privateBytes,0,$privateBytes.Length)}
    gh variable set MIRO_UPDATE_PUBLIC_KEY -R $repo --body $pub
    if($LASTEXITCODE){throw "Keep this PUBLIC value and set MIRO_UPDATE_PUBLIC_KEY manually: $pub"}
    if((gh variable get MIRO_UPDATE_PUBLIC_KEY -R $repo) -cne $pub){throw 'Public key mismatch'}
    Write-Output 'Release signing provisioned and public key confirmed.'
}finally{$signer.Dispose()}

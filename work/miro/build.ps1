param([string]$Destination="$PSScriptRoot/../../dist",[switch]$RebuildWindow,[switch]$UseReleaseKey)
$ErrorActionPreference='Stop'
$base=[IO.Path]::GetFullPath($Destination)
$root=(Resolve-Path "$PSScriptRoot/../..").Path
if($UseReleaseKey){
    $env:MIRO_UPDATE_PUBLIC_KEY=gh variable get MIRO_UPDATE_PUBLIC_KEY -R Misakamiro/MiroPinyin
    if($LASTEXITCODE -or !$env:MIRO_UPDATE_PUBLIC_KEY){throw 'Cannot load release public key'}
}
if($env:MIRO_UPDATE_PUBLIC_KEY){
    $checkKey=[Security.Cryptography.ECDsa]::Create()
    try{
        $count=0
        $checkKey.ImportSubjectPublicKeyInfo([Convert]::FromBase64String($env:MIRO_UPDATE_PUBLIC_KEY),[ref]$count)
        if($checkKey.KeySize -ne 256){throw 'Invalid release key'}
    }finally{$checkKey.Dispose()}
}
$installer="$root/dist/weasel-0.17.4.0-installer.exe"
[void][IO.Directory]::CreateDirectory("$root/dist")
if(!(Test-Path -LiteralPath $installer)){
    Invoke-WebRequest 'https://github.com/rime/weasel/releases/download/0.17.4/weasel-0.17.4.0-installer.exe' -OutFile $installer
}
if((Get-FileHash $installer).Hash -ne 'CF509534A8F5F8AF9C98ED7CBB8F135439F145A8CBE7E50EDE42BB5B5AB45C29'){throw 'Invalid Weasel installer'}
$originalRustFlags=$env:CARGO_ENCODED_RUSTFLAGS
$buildFlags=@("--remap-path-prefix=$env:USERPROFILE=/builder","--remap-path-prefix=$root=/miro","-Clink-arg=/PDBALTPATH:%_PDB%")
if($originalRustFlags){$buildFlags=@($originalRustFlags)+$buildFlags}
$env:CARGO_ENCODED_RUSTFLAGS=$buildFlags -join [char]31
$env:MIRO_BUILT_WINDOW='0'
try{
    cargo build --manifest-path "$root/desktop/Cargo.toml" --locked --release --bin miro-preview --quiet
    if($LASTEXITCODE){throw 'Rust UI build failed'}
    if($RebuildWindow){
        cargo build --manifest-path "$PSScriptRoot/engine/Cargo.toml" --locked --release --lib
        if($LASTEXITCODE){throw 'Rust reranker build failed'}
        & "$PSScriptRoot/ci/model.ps1"
    }
}finally{
    $env:CARGO_ENCODED_RUSTFLAGS=$originalRustFlags
}
if($RebuildWindow){
    & "$PSScriptRoot/build-window.ps1"
    $env:MIRO_BUILT_WINDOW='1'
}
python -X utf8 "$PSScriptRoot/package.py"
if($LASTEXITCODE){throw 'Resource generation failed'}
$stable=$env:GITHUB_EVENT_NAME -eq 'push' -and $env:GITHUB_REF_TYPE -eq 'tag' -and $env:GITHUB_REF_NAME -cmatch '^v[0-9]+\.[0-9]+\.[0-9]+$'
if($stable -and (!$RebuildWindow -or !$env:MIRO_UPDATE_PUBLIC_KEY)){throw 'Stable builds require native components and a release key'}
dotnet publish "$PSScriptRoot/MiroPinyin.csproj" -c Release -o $base -r win-x64 --self-contained true "-p:MiroStable=$stable" -v:minimal
if($LASTEXITCODE){throw 'Publish failed'}
$sandbox=New-Item -Type Directory -Path ([IO.Path]::Combine([IO.Path]::GetTempPath(),[guid]::NewGuid().ToString()))
Copy-Item -LiteralPath "$base/MiroPinyin.exe" -Destination $sandbox.FullName
$test=Start-Process -FilePath "$sandbox/MiroPinyin.exe" -ArgumentList '--test' -WorkingDirectory $sandbox.FullName -WindowStyle Hidden -PassThru
if(!$test.WaitForExit(240000)){
    Get-Content "$sandbox/check.log" -ErrorAction SilentlyContinue
    $test.Kill()
    throw 'Isolated installation timeout'
}
Get-Content "$sandbox/check.log" -ErrorAction SilentlyContinue
if($test.ExitCode -ne 0){
    Get-Content "$sandbox/failure.txt" -ErrorAction SilentlyContinue
    throw 'Isolated installation test failed'
}
$sum=(Get-FileHash "$base/MiroPinyin.exe" -Algorithm SHA256).Hash.ToLowerInvariant()
Set-Content -LiteralPath "$base/SHA256SUMS.txt" -Value "$sum  MiroPinyin.exe" -Encoding ascii
Write-Output "Isolated configuration and restore passed: $sum"
$env:MIRO_IMPORT_LAB=(Get-Content "$sandbox/import-lab.txt" -Raw).Trim()
Write-Output "Import test data: $env:MIRO_IMPORT_LAB"
if($env:MIRO_TEST_MODEL){
    $env:MIRO_LAB=(Get-Content "$sandbox/sandbox.txt" -Raw).Trim()+'/data'
    Write-Output "Isolated data: $env:MIRO_LAB"
}

param([string]$Destination="$PSScriptRoot/../../dist")
$ErrorActionPreference='Stop'
$base=[IO.Path]::GetFullPath($Destination)
$root=(Resolve-Path "$PSScriptRoot/../..").Path
$installer="$root/dist/weasel-0.17.4.0-installer.exe"
[void][IO.Directory]::CreateDirectory("$root/dist")
if(!(Test-Path -LiteralPath $installer)){
    Invoke-WebRequest 'https://github.com/rime/weasel/releases/download/0.17.4/weasel-0.17.4.0-installer.exe' -OutFile $installer
}
if((Get-FileHash $installer).Hash -ne 'CF509534A8F5F8AF9C98ED7CBB8F135439F145A8CBE7E50EDE42BB5B5AB45C29'){throw 'Invalid Weasel installer'}
cargo build --manifest-path "$root/desktop/Cargo.toml" --locked --release --bin miro-preview --quiet
if($LASTEXITCODE){throw 'Rust UI build failed'}
python -X utf8 "$PSScriptRoot/package.py"
if($LASTEXITCODE){throw 'Resource generation failed'}
dotnet publish "$PSScriptRoot/MiroPinyin.csproj" -c Release -o $base -r win-x64 --self-contained true -v:minimal
if($LASTEXITCODE){throw 'Publish failed'}
$sandbox=New-Item -Type Directory -Path ([IO.Path]::Combine([IO.Path]::GetTempPath(),[guid]::NewGuid().ToString()))
Copy-Item -LiteralPath "$base/MiroPinyin.exe" -Destination $sandbox.FullName
$test=Start-Process -FilePath "$sandbox/MiroPinyin.exe" -ArgumentList '--test' -WorkingDirectory $sandbox.FullName -WindowStyle Hidden -PassThru
if(!$test.WaitForExit(90000)){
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
if($env:MIRO_TEST_MODEL){$env:MIRO_LAB=(Get-Content "$sandbox/sandbox.txt" -Raw)+'/data'}

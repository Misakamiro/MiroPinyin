param([string]$Destination="$PSScriptRoot/../../dist")
$ErrorActionPreference='Stop'
$base=[IO.Path]::GetFullPath($Destination)
python -X utf8 "$PSScriptRoot/package.py"
if($LASTEXITCODE){throw 'Resource generation failed'}
dotnet publish "$PSScriptRoot/MiroPinyin.csproj" -c Release -o $base -r win-x64 --self-contained true -v:minimal
if($LASTEXITCODE){throw 'Publish failed'}
$sandbox=New-Item -Type Directory -Path ([IO.Path]::Combine([IO.Path]::GetTempPath(),[guid]::NewGuid().ToString()))
$test=Start-Process -FilePath "$base/MiroPinyin.exe" -ArgumentList '--test' -WorkingDirectory $sandbox.FullName -WindowStyle Hidden -Wait -PassThru
if($test.ExitCode -ne 0){
    Get-Content "$sandbox/failure.txt" -ErrorAction SilentlyContinue
    throw 'Isolated installation test failed'
}
$sum=(Get-FileHash "$base/MiroPinyin.exe" -Algorithm SHA256).Hash.ToLowerInvariant()
Set-Content -LiteralPath "$base/SHA256SUMS.txt" -Value "$sum  MiroPinyin.exe" -Encoding ascii
Write-Output "Isolated configuration and restore passed: $sum"
if($env:MIRO_TEST_MODEL){$env:MIRO_LAB=(Get-Content "$sandbox/sandbox.txt" -Raw)+'/data'}

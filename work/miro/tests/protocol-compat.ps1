param([Parameter(Mandatory)][string]$LegacySource,[Parameter(Mandatory)][string]$Source,[Parameter(Mandatory)][string]$Boost)
$ErrorActionPreference='Stop'
$legacy=(Resolve-Path $LegacySource).Path
$current=(Resolve-Path $Source).Path
$boost=(Resolve-Path $Boost).Path
$test=[IO.Directory]::CreateTempSubdirectory('Miro-Test-protocol-').FullName
$old=Join-Path $test 'oldinclude'
Copy-Item "$legacy/include" $old -Recurse
$header=Join-Path $old 'WeaselIPC.h'
$body=Get-Content $header -Raw -Encoding utf8
$start=$body.IndexOf('inline std::wstring GetPipeName() {')
$end=$body.IndexOf('}  // namespace weasel',$start)
if($start -lt 0 -or $end -le $start){throw 'Expected exact historical GetPipeName'}
$replacement=@"
inline std::wstring GetPipeName() {
  wchar_t value[128]{};
  DWORD n=GetEnvironmentVariableW(L"MIRO_TEST_PIPE",value,128);
  std::wstring pipe(value,n<128?n:0);
  if(pipe.rfind(L"\\\\.\\pipe\\Miro-Test-protocol-",0)!=0) std::abort();
  return pipe;
}
"@
Set-Content $header -Encoding utf8 -Value ($body.Substring(0,$start)+$replacement+$body.Substring($end))
$vs=& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if(!$vs){throw 'Visual Studio missing'}
$env:MIRO_VC=Join-Path $vs 'VC/Auxiliary/Build/vcvars64.bat'
$env:MIRO_TEST_CPP=Join-Path $PSScriptRoot 'protocol-compat.cpp'
$env:MIRO_TEST_LEGACY=$legacy
$env:MIRO_TEST_OLD_INCLUDE=$old
$env:MIRO_TEST_CURRENT=$current
$env:MIRO_TEST_BOOST=$boost
$version=[version]([xml](Get-Content "$PSScriptRoot/../MiroPinyin.csproj" -Raw)).Project.PropertyGroup.Version
$env:MIRO_TEST_CURRENT_BUILD=(($version.Major -shl 20)+($version.Minor -shl 10)+$version.Build).ToString()
$env:MIRO_TEST_PIPE='\\.\pipe\Miro-Test-protocol-'+[Guid]::NewGuid().ToString('N')
Push-Location $test
try {
    & $env:ComSpec /d /c 'call "%MIRO_VC%" >nul && cl /nologo /EHsc /MT /std:c++17 /utf-8 /DUNICODE /D_UNICODE /DMIRO_BUILD=1054720 /DMIRO_TEST_CURRENT_BUILD=%MIRO_TEST_CURRENT_BUILD% /I"%MIRO_TEST_OLD_INCLUDE%" /I"%MIRO_TEST_BOOST%" /Fe:legacy.exe "%MIRO_TEST_CPP%" "%MIRO_TEST_LEGACY%\WeaselIPC\WeaselClientImpl.cpp" "%MIRO_TEST_LEGACY%\WeaselIPC\PipeChannel.cpp" /link /LIBPATH:"%MIRO_TEST_BOOST%\stage\lib" advapi32.lib user32.lib'
    if($LASTEXITCODE){throw 'Legacy source compilation failed'}
    & $env:ComSpec /d /c 'call "%MIRO_VC%" >nul && cl /nologo /EHsc /MT /std:c++17 /utf-8 /DUNICODE /D_UNICODE /DMIRO_BUILD=%MIRO_TEST_CURRENT_BUILD% /DMIRO_TEST_CURRENT_BUILD=%MIRO_TEST_CURRENT_BUILD% /DMIRO_FIXTURE_SERVER /I"%MIRO_TEST_CURRENT%\include" /I"%MIRO_TEST_BOOST%" /Fe:server.exe "%MIRO_TEST_CPP%" "%MIRO_TEST_CURRENT%\WeaselIPC\PipeChannel.cpp" /link /LIBPATH:"%MIRO_TEST_BOOST%\stage\lib" advapi32.lib user32.lib'
    if($LASTEXITCODE){throw 'Current transport source compilation failed'}
    $server=Start-Process "$test/server.exe" -PassThru -WindowStyle Hidden -RedirectStandardOutput "$test/server.log" -RedirectStandardError "$test/server.err"
    Start-Sleep -Milliseconds 500
    $client=Start-Process "$test/legacy.exe" -PassThru -WindowStyle Hidden -RedirectStandardOutput "$test/client.log" -RedirectStandardError "$test/client.err"
    try {
      if(!$client.WaitForExit(20000) -or !$server.WaitForExit(20000)){throw 'Private pipe test timed out'}
      Get-Content "$test/client.log","$test/client.err","$test/server.log","$test/server.err"
      if($client.ExitCode -or $server.ExitCode){throw "Protocol failed: client=$($client.ExitCode) server=$($server.ExitCode)"}
    } finally {
      if(!$client.HasExited){$client.Kill()}
      if(!$server.HasExited){$server.Kill()}
    }
} finally {Pop-Location;Remove-Item Env:MIRO_TEST_PIPE -ErrorAction SilentlyContinue}

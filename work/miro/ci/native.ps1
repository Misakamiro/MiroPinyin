param([switch]$PrepareOnly,[switch]$BuildOnly)
$ErrorActionPreference='Stop'
$work=(Resolve-Path "$PSScriptRoot/../..").Path
$deps="$work/full"
$boost="$deps/boost_1_86_0"
if($BuildOnly){
    Push-Location $boost
    try{
        Write-Host 'Bootstrapping Boost.Build for VS 2022'
        & ./bootstrap.bat vc143
        if($LASTEXITCODE){throw 'Boost bootstrap failed'}
        foreach($bits in 32,64){
            & ./b2.exe toolset=msvc-14.3 address-model=$bits variant=release link=static runtime-link=static threading=multi --with-thread --with-serialization --with-chrono --with-date_time --with-filesystem --with-regex --with-locale stage -j4
            if($LASTEXITCODE){throw "Boost $bits-bit build failed"}
        }
    }finally{Pop-Location}
    return
}
[void][IO.Directory]::CreateDirectory($deps)
function Fetch-Checked($url,$file,$digest){
    Write-Host "Checking $file"
    if(!(Test-Path -LiteralPath $file)){
        Invoke-WebRequest -Uri $url -OutFile $file -TimeoutSec 120 -MaximumRetryCount 2 -RetryIntervalSec 5
    }
    if((Get-FileHash -LiteralPath $file).Hash -ne $digest){throw "Checksum mismatch: $file"}
}
Fetch-Checked 'https://archives.boost.io/release/1.86.0/source/boost_1_86_0.tar.bz2' "$deps/boost.tar.bz2" '1bed88e40401b2cb7a1f76d4bab499e352fa4d0c5f31c0dbae64e24d34d7513b'
python -X utf8 "$PSScriptRoot/runtime.py"
if($LASTEXITCODE){throw 'Miro runtime preparation failed'}
if(!(Test-Path "$boost/.miro-extracted")){
    Write-Host 'Extracting verified Boost headers, build tools and library sources'
    python -u "$PSScriptRoot/extract-boost.py" $deps
    if($LASTEXITCODE){throw 'Boost extraction failed'}
    Set-Content "$boost/.miro-extracted" -Value '1.86.0'
}
if(!$PrepareOnly){& $PSCommandPath -BuildOnly}

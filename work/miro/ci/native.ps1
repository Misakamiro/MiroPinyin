$ErrorActionPreference='Stop'
$work=(Resolve-Path "$PSScriptRoot/../..").Path
$src="$work/weasel-0.17.4"
$deps="$work/full"
foreach($folder in @($deps,"$src/lib64","$src/librime/include","$src/output")){
    [void][IO.Directory]::CreateDirectory($folder)
}
function Fetch-Checked($url,$file,$digest){
    if(!(Test-Path -LiteralPath $file)){Invoke-WebRequest -Uri $url -OutFile $file}
    if((Get-FileHash -LiteralPath $file).Hash -ne $digest){throw "Checksum mismatch: $file"}
}
Fetch-Checked 'https://archives.boost.io/release/1.86.0/source/boost_1_86_0.tar.bz2' "$deps/boost.tar.bz2" '1bed88e40401b2cb7a1f76d4bab499e352fa4d0c5f31c0dbae64e24d34d7513b'
Fetch-Checked 'https://raw.githubusercontent.com/rime/librime/1.13.1/src/rime_api.h' "$src/librime/include/rime_api.h" '6eb5629162c44761e7b878f1b122f464de5c8685bd3cd5ac1e8519badc6d6424'
$vs=& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$lib=Get-ChildItem "$vs/VC/Tools/MSVC/*/bin/Hostx64/x64/lib.exe" | Sort-Object FullName -Descending | Select-Object -First 1
if(!$lib){throw 'x64 lib.exe missing'}
foreach($name in 'rime','WinSparkle'){
    & $lib.FullName /nologo /machine:x64 "/def:$PSScriptRoot/$name.def" "/out:$src/lib64/$name.lib"
    if($LASTEXITCODE){throw "Import library $name failed"}
}
$props=Get-Content "$src/weasel.props.template" -Raw
foreach($item in @{BOOST_ROOT='';PLATFORM_TOOLSET='v143';VERSION_MAJOR=0;VERSION_MINOR=17;VERSION_PATCH=4;PRODUCT_VERSION='0.17.4';FILE_VERSION='0,17,4,0'}.GetEnumerator()){
    $props=$props.Replace(('$'+$item.Key),[string]$item.Value)
}
Set-Content "$src/weasel.props" -Value $props -Encoding utf8
if(!(Test-Path "$deps/boost_1_86_0/bootstrap.bat")){
    tar -xf "$deps/boost.tar.bz2" -C $deps
    if($LASTEXITCODE){throw 'Boost extraction failed'}
}
Push-Location "$deps/boost_1_86_0"
try{
    & ./bootstrap.bat
    if($LASTEXITCODE){throw 'Boost bootstrap failed'}
    & ./b2.exe toolset=msvc-14.3 address-model=64 variant=release link=static runtime-link=static,shared threading=multi --with-thread --with-serialization --with-chrono --with-date_time --with-filesystem --with-regex --with-locale stage -j4
    if($LASTEXITCODE){throw 'Boost build failed'}
}finally{Pop-Location}

$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot/../../..").Path
$model="$root/dist/miro15-models/v2"
[void][IO.Directory]::CreateDirectory($model)
foreach($extension in 'ort','vocab.json','model.json'){
    $name="rerank-6x256.$extension"
    if(!(Test-Path -LiteralPath "$model/$name")){
        Invoke-WebRequest "https://github.com/metasequoiaime/chinese-ime-lm/releases/download/rerank-v2/$name" -OutFile "$model/$name"
    }
}
if(!(Test-Path -LiteralPath "$model/Apache-2.0.txt")){
    Invoke-WebRequest 'https://www.apache.org/licenses/LICENSE-2.0.txt' -OutFile "$model/Apache-2.0.txt"
}
if(!(Get-Content "$model/Apache-2.0.txt" -Raw).Contains('TERMS AND CONDITIONS FOR USE')){throw 'Missing model license'}
if(!(Test-Path -LiteralPath "$root/work/guide-tools/onnxruntime/capi/onnxruntime.dll")){
    python -m pip install --no-deps --only-binary=:all: --target "$root/work/guide-tools" onnxruntime==1.32.0
    if($LASTEXITCODE){throw 'Runtime installation failed'}
}

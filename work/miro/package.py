from pathlib import Path
import hashlib
import json
import zipfile
import os
import smart

root = Path(__file__).resolve().parent
assets = root / 'resources'
for name, expected in {
    'offline.zip': 'ab061f960390b68e7690adb13bf8b36ebff5d9bf2dc4b865cb73f1c93a78e791',
    'WeaselServer.exe': '1acac352a161b0f17c1810501644d78a863663e112acc79aa5b62c548e3b715a',
    'weaselx64.dll': '660bf965d505e100cb3ae596d14cc633558d643da8c6867362b141c665078a87',
}.items():
    if hashlib.sha256((assets/name).read_bytes()).hexdigest()!=expected:
        raise ValueError('Resource checksum mismatch: '+name)

with zipfile.ZipFile(assets/'offline.zip') as archive:
    files={name:archive.read(name) for name in archive.namelist()}
groups='ai dev hardware performance windows anime game internet general'.split()
payload={f'cn_dicts/miro_{group}.dict.yaml':(assets/f'miro_{group}.dict.yaml').read_bytes() for group in groups}
payload['miro_rank.tsv']=smart.build(files,payload).encode()
payload['original.json']=json.dumps({name:hashlib.sha256(data).hexdigest() for name,data in files.items()}).encode()
payload['dict.yaml']=files['rime_ice.dict.yaml']
for name in ['COPYING','miro_terms.txt','skin.json','pinyin.txt','native/WeaselServer.exe','native/weaselx64.dll']:
    payload[name]=(assets/Path(name).name).read_bytes()
if os.environ.get('MIRO_BUILT_WINDOW')=='1':
    for name in ('WeaselServer.exe','weaselx64.dll'):
        payload['native/'+name]=(root.parent/'weasel-0.17.4'/'output'/name).read_bytes()
    model=root.parent.parent/'dist/miro15-models/v2'
    runtime=root.parent/'guide-tools/onnxruntime'
    payload['native/miro-lm/miro_lm.dll']=(root/'engine/target/release/miro_lm.dll').read_bytes()
    for path,expected in [
        (model/'rerank-6x256.ort','e036febfb8f7bdf941f1637be127ff539ea95b937a4c2a27f4c6ab897138fc6c'),
        (model/'rerank-6x256.vocab.json','d7fb2e70de9f0c2c65b822a8fbf604655bfef6d0dcd8f1975d73f1cd5ea7f038'),
        (model/'rerank-6x256.model.json','33e2b903a0d576730488864a007e67d518d8c7123572e6f4f77a80487fb5eda5'),
        (runtime/'capi/onnxruntime.dll','443c0065fcdba17618ddef05050308f4b471893c5c7da0337d6957c9073ad8a7')]:
        data=path.read_bytes()
        if hashlib.sha256(data).hexdigest()!=expected: raise ValueError('Invalid dependency: '+path.name)
        payload['native/miro-lm/'+path.name]=data
    for name in ('LICENSE','ThirdPartyNotices.txt'):
        payload['native/miro-lm/'+name]=(runtime/name).read_bytes()
    payload['native/miro-lm/NOTICE.md']=(root.parent.parent/'docs/model-notice.md').read_bytes()
    payload['native/miro-lm/Apache-2.0.txt']=(model/'Apache-2.0.txt').read_bytes()
for name in ['miro.lua','miro_rank.lua','miro_assist.lua','miro_lattice.lua','miro_gc.lua','miro_next.lua','miro_memory.lua']:
    payload['lua/'+name]=(root/name).read_bytes()
for name,data in {**files,**payload}.items():
    if '..' in Path(name).parts or Path(name).is_absolute() or any(token in name.lower() for token in ['.userdb','personal_','miro_words','ms_learned','miro_microsoft','custom_phrase.txt']):
        raise ValueError('Unexpected entry '+name)
    if b'c:\\users\\' in data.lower() or 'c:\\users\\'.encode('utf-16le') in data.lower():
        raise ValueError('Local path in '+name)
with zipfile.ZipFile(root/'pack.zip','w') as archive:
    for name,data in sorted(payload.items()):
        archive.writestr(zipfile.ZipInfo(name),data,compress_type=zipfile.ZIP_DEFLATED)
print('Embedded resources:',len(files),len(payload))

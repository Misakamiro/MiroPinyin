from pathlib import Path
import hashlib
import json
import zipfile
import smart

root = Path(__file__).resolve().parent
assets = root / 'resources'
for name, expected in {
    'offline.zip': 'ab061f960390b68e7690adb13bf8b36ebff5d9bf2dc4b865cb73f1c93a78e791',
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
for name in ['COPYING','miro_terms.txt','skin.json','pinyin.txt']:
    payload[name]=(assets/Path(name).name).read_bytes()
native=root.parent.parent/'dist/independent-018/src/output'
for dest,src in {
    'MiroServer.exe':'WeaselServer.exe','MiroDeployer.exe':'WeaselDeployer.exe',
    'x86/MiroTSF.dll':'weasel.dll','x64/MiroTSF.dll':'weaselx64.dll','rime.dll':'rime.dll'
}.items():
    payload['native/'+dest]=(native/src).read_bytes()
if hashlib.sha256(payload['native/rime.dll']).hexdigest()!='61f5793a3dffd532b06cd9aef4db0314c4abcbf75d007e4b4da813bd910c7e62':
    raise ValueError('Unexpected librime build')
for file in sorted((native/'data').rglob('*')):
    if file.is_file() and file.suffix in ('.yaml','.json','.ocd2','.txt'):
        payload['native/'+file.relative_to(native).as_posix()]=file.read_bytes()
payload['native/LICENSE-Weasel.txt']=(native.parent/'LICENSE.txt').read_bytes()
payload['native/LICENSE-Rime-Ice.txt']=files['LICENSE']
payload['native/miro.ico']=(root/'miro.ico').read_bytes()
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
manifest={name[7:]:hashlib.sha256(data).hexdigest() for name,data in payload.items() if name.startswith('native/')}
payload['runtime.json']=json.dumps({'weasel':'0.18.0','librime':'1.18.0','protocol':2,'acceptedClientProtocols':[1,2],'files':manifest},sort_keys=True).encode()
for name in ['miro.lua','miro_rank.lua','miro_assist.lua','miro_lattice.lua','miro_gc.lua','miro_next.lua','miro_memory.lua','miro_long_word.lua']:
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

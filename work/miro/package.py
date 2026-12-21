from pathlib import Path
import hashlib
import json
import zipfile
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
for name in ['miro.lua','miro_rank.lua']:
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

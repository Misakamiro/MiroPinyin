"""Prepare exactly the sources and runtime used by the standalone Windows build."""
from pathlib import Path
from hashlib import sha256
import shutil
import subprocess
import time
import urllib.request
import zipfile

here = Path(__file__).resolve().parent
root = here.parents[2]
work = root / 'dist/independent-018'
src = work / 'src'
patch = here / 'weasel-0.18.0.patch'
work.mkdir(parents=True, exist_ok=True)


def download(url, digest):
    path = work / url.rsplit('/', 1)[1]
    if url.endswith('/0.18.0'):
        path = work / 'weasel-0.18.0.zip'
    if not path.is_file() or sha256(path.read_bytes()).hexdigest() != digest:
        pending = path.with_suffix('.part')
        for i in range(3):
            try:
                print('Downloading', path.name, flush=True)
                with urllib.request.urlopen(url, timeout=90) as response, pending.open('wb') as out:
                    shutil.copyfileobj(response, out)
                if sha256(pending.read_bytes()).hexdigest() != digest:
                    raise ValueError('Checksum mismatch: ' + path.name)
                pending.replace(path)
                break
            except OSError:
                if i == 2:
                    raise
                time.sleep(2)
    return path


weasel = download('https://codeload.github.com/rime/weasel/zip/refs/tags/0.18.0',
                  'b3c4ccdbc71384cd87d9035294f279dd54b19c9877dfcb4c104ec256018b3500')
rime = 'https://github.com/rime/librime/releases/download/1.18.0/'
binary = download(rime + 'rime-1.18.0-Windows-msvc-x64.7z',
                  'a10f0adabbe4aff889ce9555f9ebea9857d2ce565e25246efe9c9d878d3cbad7')
deps = download(rime + 'rime-deps-1.18.0-Windows-msvc-x64.7z',
                '902c07599443ac77b45247e8f08e336c4fb2fcad0f6705c894f717d9cdedd547')

# The original 0.17.4 checkout is a reference only. Apply the port to a fresh
# pinned tree, never the product checkout or an installed Weasel directory.
def prepare_sources(dest):
    dest.mkdir(parents=True, exist_ok=True)
    projects = {'RimeWithWeasel','WeaselIPC','WeaselIPCServer','WeaselServer',
                'WeaselTSF','WeaselUI','WeaselDeployer','resource','include'}
    with zipfile.ZipFile(weasel) as archive:
        for member in archive.infolist():
            rel = Path(member.filename).relative_to('weasel-0.18.0')
            if member.is_dir() or rel.parts[0] not in projects:
                continue
            target = dest / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            data = archive.read(member)
            if rel.as_posix() in ('WeaselTSF/WeaselTSF.rc', 'WeaselServer/WeaselServer.rc', 'WeaselDeployer/WeaselDeployer.rc'):
                rc = data.decode('utf-16')
                if rel.name == 'WeaselServer.rc':
                    rc = rc[:rc.index('// APPCAST')] + rc[rc.index('// Version'):]
                for old, new in [('小狼毫', 'Miro 拼音'), ('Weasel Server', 'Miro Pinyin Server'),
                                 ('Weasel TSF', 'Miro Pinyin TSF'), ('"Weasel"', '"Miro Pinyin"'),
                                 ('"WeaselServer', '"MiroServer'), ('"WeaselDeployer', '"MiroDeployer'),
                                 ('"WeaselTSF"', '"MiroTSF"')]:
                    rc = rc.replace(old, new)
                data = rc.encode('utf-16')
            if target.suffix in ('.h', '.cpp', '.vcxproj', '.def', '.hpp'):
                data = data.replace(b'\r\n', b'\n')
                if data and not data.endswith(b'\n'):
                    data += b'\n'
            target.write_bytes(data)
        props = archive.read('weasel-0.18.0/weasel.props.template').decode()
        for key, value in dict(BOOST_ROOT='', PLATFORM_TOOLSET='v143', VERSION_MAJOR='0', VERSION_MINOR='18',
                               VERSION_PATCH='0', PRODUCT_VERSION='0.18.0', FILE_VERSION='0,18,0,0').items():
            props = props.replace('$'+key, value)
        (dest/'weasel.props').write_text(props, encoding='utf8')
        (dest/'LICENSE.txt').write_bytes(archive.read('weasel-0.18.0/LICENSE.txt'))
    subprocess.run(['git', 'apply', '--no-index', '--whitespace=nowarn',
                    '--directory='+dest.relative_to(root).as_posix(), str(patch)], cwd=root, check=True)


# Preserve the standard Rime schemes referenced by upgraded users' schema lists.
SCHEMAS = [
    ('rime-luna-pinyin', 'f37b542c8cc41e79682e5e3040154ce6e3f17ff8',
     '678abe0032898e66f5cec3de18d2ad299e033a9f6d755d7c42dc9360ee20099c'),
    ('rime-stroke', 'f82e1d854e8bed022a743e6bbdeb798b6193ce07',
     '358e759416392b00919f33a47f8b41682166eebc9276427206db4ebc3a961969'),
    ('rime-essay', '231c194e114d0cdd33cb8efb436d31faac55b8bc',
     '94c3a9032d26f19036d10c6c6ffdd1d366d467c09990a82a763190ade7634d9e'),
    ('rime-prelude', 'f84155789a78912f7b7dada7549618a7146345b7',
     '0ed52d43da8b47392c4d6b539ec0f34d8d247c08c0818942373cb1fd9efac0b1'),
    ('rime-bopomofo', '03edcf12bc5bcabf79a876eefc849943e8323eda',
     'cb59c777094e8d0a316c8b7a9b66153a6fbb3bdf8ed8d5ed2bb528c848c0a75e'),
    ('rime-cangjie', '09f8650c378229eeeb720f8e4a00eccb36175382',
     'c1797c9cda49c8ad95b2129e11d85b8473b716a01390ce9c776410d948067908'),
    ('rime-terra-pinyin', '9883eb491ee51be286767c48999a47b6749fdba6',
     'c1d1dd31f7d361405567e57b607bfb0b3130d043308d7dd12ca16bb5e3b39a6d'),
]


def shared_data():
    target = src/'output/data'
    for repo, commit, digest in SCHEMAS:
        data = download('https://codeload.github.com/rime/'+repo+'/zip/'+commit, digest)
        with zipfile.ZipFile(data) as archive:
            for item in archive.namelist():
                name = Path(item).name
                if item.count('/') != 1 or item.endswith('/'):
                    continue
                if name in ('AUTHORS','LICENSE'):
                    name = repo+'-'+name+'.txt'
                elif not (name.endswith('.yaml') or name=='essay.txt'):
                    continue
                (target/name).write_bytes(archive.read(item))


if __name__ == '__main__':
    stamp = src / '.miro-source'
    expected = sha256(patch.read_bytes() + Path(__file__).read_bytes()).hexdigest()
    if not stamp.is_file() or stamp.read_text() != expected:
        # All generated source is pinned. A removed patch hunk must not survive.
        (src / 'include/MiroGame.h').unlink(missing_ok=True)
        prepare_sources(src)
        stamp.write_text(expected)
    lib = work/'librime'
    lib.mkdir(exist_ok=True)
    sevenzip = shutil.which('7z')
    for asset in (binary, deps):
        # Server 2022's bundled tar lacks the LZMA codec for these 7z files.
        cmd = ([sevenzip, 'x', '-y', '-o'+str(lib), str(asset)] if sevenzip
               else ['tar', '-xf', str(asset), '-C', str(lib)])
        subprocess.run(cmd, check=True)
    for sub in ('lib','lib64','output/data'):
        (src/sub).mkdir(parents=True, exist_ok=True)
    shutil.copytree(lib/'dist/include',src/'librime/include',dirs_exist_ok=True)
    shutil.copyfile(lib/'dist/lib/rime.lib',src/'lib64/rime.lib')
    shutil.copyfile(lib/'dist/lib/rime.dll',src/'output/rime.dll')
    shutil.copytree(lib/'share/opencc',src/'output/data/opencc',dirs_exist_ok=True)
    with zipfile.ZipFile(weasel) as archive:
        (src/'output/data/weasel.yaml').write_bytes(archive.read('weasel-0.18.0/output/data/weasel.yaml'))
    shared_data()
    print('Miro standalone sources ready: Weasel 0.18.0, librime 1.18.0 x64')

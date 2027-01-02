"""Prepare the exact historical released protocol-1 source in a disposable build tree."""
from pathlib import Path
from hashlib import sha256
import importlib.util
import subprocess
import tempfile

root=Path(__file__).resolve().parents[3]
commit='335b56745e44c84a45e359684c63f6e5258815fd'
expected='a29721e0b41bda83d5f0799ec07789a090a2ca82fcfe239d28c6115fce90e366'
# A shallow CI checkout may not contain the historical tag. Fetch its exact
# commit (the repository is public), never use a branch or mutable source.
if subprocess.run(['git','cat-file','-e',commit+'^{commit}'],cwd=root).returncode:
    subprocess.run(['git','fetch','--no-tags','origin',commit],cwd=root,check=True)
old_patch=subprocess.check_output(['git','show',commit+':work/miro/ci/weasel-0.18.0.patch'],cwd=root)
if sha256(old_patch).hexdigest()!=expected:
    raise RuntimeError('Historical client patch digest mismatch')
spec=importlib.util.spec_from_file_location('miro_runtime',root/'work/miro/ci/runtime.py')
module=importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
base=root/'dist/legacy-protocol-ci'
base.mkdir(parents=True,exist_ok=True)
patch=base/'historical.patch'
patch.write_bytes(old_patch)
module.patch=patch
legacy=Path(tempfile.mkdtemp(prefix='legacy-src-',dir=base))
module.prepare_sources(legacy)
(base/'source-path.txt').write_text(str(legacy),encoding='utf-8')
print('Prepared exact historical release client source for private pipe test')

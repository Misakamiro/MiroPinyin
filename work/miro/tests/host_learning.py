"""Real-librime regression of the host-confirmed learning notifier.

The native Windows edit ACK itself is emulated using the same Rime properties
and option toggle; native TSF document-edit delivery is tested separately.
Uses the project's existing isolated engine harness and no new dependency.
"""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def worker(mode):
    import engine as e

    def prop(name, value):
        e.api.RimeSetProperty(e.session, name.encode(), str(value).encode())

    def opt(name, value):
        e.api.RimeSetOption(e.session, name.encode(), int(value))

    ack_bit = False

    def ack(serial):
        nonlocal ack_bit
        prop('miro_host_commit_result', serial)
        ack_bit = not ack_bit
        opt('miro_host_ack', ack_bit)

    path = e.root / 'miro_choices.stats'

    def data():
        return path.read_text('utf8').splitlines()[1:] if path.exists() else []

    prop('miro_host_scope', 42)
    opt('miro_host_commit', mode != 'direct')
    opt('miro_local_context', True)
    try:
        for serial, raw in enumerate(('beijing', 'shijian', 'jingli'), 1):
            prop('miro_host_commit_id', serial)
            items = e.enter(raw)
            # Non-first, ordinary Chinese word selection exercises the
            # existing memory commit notifier, not a synthetic Lua action.
            index = next(i for i, word in enumerate(items[1:], 1)
                         if 1 <= len(word) <= 5 and
                         all('\u4e00' <= ch <= '\u9fff' for ch in word))
            e.keypress(str(index + 1))
            assert e.commit() == items[index], (raw, items)
            if mode == 'confirmed':
                if serial == 1:
                    ack(999)
                    assert not data(), 'Mismatched acknowledgement learned'
                ack(serial)
        if mode == 'denied':
            assert not data(), 'Unacknowledged document edits learned'
            opt('miro_local_context', False)
            ack(3)
            opt('miro_local_context', True)
            assert not data(), 'A discarded scope was resurrected by ACK'
        elif mode == 'confirmed':
            before = data()
            assert before, 'Confirmed host edits did not flush learning'
            ack(3)
            assert before == data(), 'Duplicate ACK changed persisted records'
    finally:
        e.api.RimeDestroySession(e.session)
        e.api.RimeFinalize()
    records = data()
    if mode == 'denied':
        assert not records, ('Unconfirmed edits persisted during finalization', records)
    else:
        assert records, (mode, 'Manual choices did not persist')
    print('PASS host learning', mode, 'rows', len(records))


if __name__ == '__main__':
    lab = Path(os.environ['MIRO_LAB']).resolve()
    if lab.name != 'data' or not lab.parent.name.startswith('Miro-Test-') or lab.is_symlink():
        raise SystemExit('Use an isolated engine profile')
    if len(sys.argv) == 2:
        if not lab.parent.name.startswith('Miro-Test-host-learning-'):
            raise SystemExit('Worker must use disposable test clone')
        worker(sys.argv[1])
    else:
        source = Path(__file__).resolve().parents[1]
        for mode in ('denied', 'confirmed', 'direct'):
            with tempfile.TemporaryDirectory(prefix='Miro-Test-host-learning-') as tmp:
                clone = Path(tmp) / 'data'
                shutil.copytree(lab, clone, ignore=shutil.ignore_patterns(
                    '*.userdb*', 'miro_choices.stats*', 'user.yaml', '*.log'))
                for name in ('miro_memory.lua', 'miro_next.lua'):
                    shutil.copyfile(source / name, clone / 'lua' / name)
                schema = clone / 'build/rime_ice.schema.yaml'
                body = schema.read_text('utf8')
                # Native Rime dictionary learning is independent of Miro
                # choice memory; disable it to keep fixtures deterministic.
                schema.write_text(body.replace('enable_user_dict: true',
                                               'enable_user_dict: false'), 'utf8')
                env = dict(os.environ, MIRO_LAB=str(clone))
                env.pop('MIRO_NATIVE_STATS', None)
                subprocess.run([sys.executable, '-B', '-X', 'utf8', __file__, mode],
                               env=env, check=True)

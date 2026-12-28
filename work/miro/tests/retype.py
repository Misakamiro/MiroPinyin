"""Replay a fixed first-page selection and retyping policy on a disposable engine."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from pypinyin import lazy_pinyin


def replay():
    import engine
    source = Path(__file__).resolve().parents[3]/'dist/miro15-models/holdout.json'
    counts = dict(samples=0, first=0, manual=0, retyped=0, backspaces=0, letters=0, committed=0)
    try:
        for _, kind, raw, goal, prior, _ in json.loads(source.read_text('utf8')):
            if kind == 'clean' or len(goal) not in (2, 3) or not all('一' <= c <= '鿿' for c in goal):
                continue
            correct = ''.join(lazy_pinyin(goal))
            if correct == raw:
                continue
            counts['samples'] += 1
            items = engine.enter(raw, prior)
            if items[:1] == [goal]:
                counts['first'] += 1
            if goal not in items:
                # Only the simulated typist gets the reference spelling.
                # Keep the matching prefix, then send real Rime BackSpace keys.
                counts['retyped'] += 1
                start = len(os.path.commonprefix((raw, correct)))
                for _ in raw[start:]:
                    _, items = engine.keypress(0xff08)
                    counts['backspaces'] += 1
                for letter in correct[start:]:
                    _, items = engine.keypress(letter)
                    counts['letters'] += 1
            if goal in items:
                index = items.index(goal)
                counts['manual'] += int(index > 0)
                engine.keypress(str(index + 1) if index else ' ')
                counts['committed'] += int(engine.commit() == goal)
        print(json.dumps(counts))
    finally:
        engine.api.RimeDestroySession(engine.session)
        engine.api.RimeFinalize()


if __name__ == '__main__':
    lab = Path(os.environ['MIRO_LAB']).resolve()
    if lab.name != 'data' or not lab.parent.name.startswith('Miro-Test-'):
        raise SystemExit('Expected an isolated test bundle')
    if sys.argv[1:] == ['--worker'] and lab.parent.name.startswith('Miro-Test-retype-'):
        replay()
    else:
        # Rime's logging handles live until process exit on Windows.
        with tempfile.TemporaryDirectory(prefix='Miro-Test-retype-') as tmp:
            copy = Path(tmp)/'data'
            shutil.copytree(lab, copy, ignore=shutil.ignore_patterns('*.userdb*','user.yaml','miro_choices.stats*','*.log'))
            subprocess.run([sys.executable, '-B', '-X', 'utf8', __file__, '--worker'],
                           env=dict(os.environ, MIRO_LAB=str(copy)), check=True)

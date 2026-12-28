"""Replay a fixed first-page selection and retyping policy on a disposable engine."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from pypinyin import lazy_pinyin


def attempt(engine, counts, raw, prior, correct, goal):
    counts['samples'] += 1
    items = engine.enter(raw, prior)
    retyped = goal not in items
    if retyped:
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
    if goal not in items:
        return False, False
    index = items.index(goal)
    counts['manual'] += int(index > 0)
    engine.keypress(str(index + 1) if index else ' ')
    committed = engine.commit() == goal
    first = committed and not retyped and not index
    counts['committed'] += int(committed)
    counts['first'] += int(first)
    return retyped and committed, first


def replay(repeat):
    import engine
    source = Path(__file__).resolve().parents[3]/'dist/miro15-models/holdout.json'
    initial = dict(samples=0, first=0, manual=0, retyped=0, backspaces=0, letters=0, committed=0)
    again = initial.copy()
    corrected = recalled = 0
    try:
        for _, kind, raw, goal, prior, _ in json.loads(source.read_text('utf8')):
            if kind == 'clean' or len(goal) not in (2, 3) or not all('一' <= c <= '鿿' for c in goal):
                continue
            correct = ''.join(lazy_pinyin(goal))
            if correct == raw:
                continue
            fixed, _ = attempt(engine, initial, raw, prior, correct, goal)
            if repeat:
                _, first = attempt(engine, again, raw, prior, correct, goal)
                corrected += int(fixed)
                recalled += int(fixed and first)
        result = dict(initial=initial, again=again, corrected=corrected, recalled=recalled)
        print(json.dumps(result if repeat else initial))
    finally:
        engine.api.RimeDestroySession(engine.session)
        engine.api.RimeFinalize()


if __name__ == '__main__':
    lab = Path(os.environ['MIRO_LAB']).resolve()
    if lab.name != 'data' or not lab.parent.name.startswith('Miro-Test-'):
        raise SystemExit('Expected an isolated test bundle')
    if '--worker' in sys.argv and lab.parent.name.startswith('Miro-Test-retype-'):
        replay('--repeat' in sys.argv)
    else:
        # Rime's logging handles live until process exit on Windows.
        with tempfile.TemporaryDirectory(prefix='Miro-Test-retype-') as tmp:
            copy = Path(tmp)/'data'
            shutil.copytree(lab, copy, ignore=shutil.ignore_patterns('*.userdb*','user.yaml','miro_choices.stats*','*.log'))
            subprocess.run([sys.executable, '-B', '-X', 'utf8', __file__, '--worker', *sys.argv[1:]],
                           env=dict(os.environ, MIRO_LAB=str(copy)), check=True)

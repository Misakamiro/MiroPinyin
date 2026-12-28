"""Read Rime's own history at the processor boundary on a disposable profile."""
import ctypes as ct
import os
from pathlib import Path


def check():
    import engine as e

    def history():
        result = ct.create_string_buffer(256)
        e.api.RimeGetProperty(e.session, b'test_history', result, len(result))
        return result.value.decode()

    def type_word():
        e.enter('nihao')
        e.keypress(' ')
        assert e.commit() == '你好'
        e.api.RimeClearComposition(e.session)

    def option(name, value):
        e.api.RimeSetOption(e.session, name.encode(), value)

    try:
        type_word()
        e.keypress('x')
        assert history() == '你好', 'lost the same-field history'
        e.api.RimeClearComposition(e.session)
        for boundary in ('focus', 'move', 'unknown', 'ascii'):
            type_word()
            if boundary == 'focus':
                option('miro_local_context', 0)
                option('miro_local_context', 1)
            elif boundary == 'move':
                e.keypress(0xff51)  # Left
            elif boundary == 'unknown':
                option('miro_local_context', 0)
                type_word()
                e.keypress('x')
                e.api.RimeClearComposition(e.session)
            else:
                option('ascii_mode', 1)
                option('ascii_mode', 0)
            e.keypress('x')
            assert not history(), 'native history survived ' + boundary
            e.api.RimeClearComposition(e.session)
            option('miro_local_context', 1)
        print('PASS native history retained in-field, cleared on focus, move, untrusted input and ASCII')
    finally:
        e.api.RimeDestroySession(e.session)
        e.api.RimeFinalize()


if __name__ == '__main__':
    lab = Path(os.environ['MIRO_LAB']).resolve()
    if lab.name != 'data' or not lab.parent.name.startswith('Miro-Test-'):
        raise SystemExit('Use a disposable Miro profile')
    script = lab / 'lua/miro_next.lua'
    if not script.resolve().is_relative_to(lab) or script.stat().st_nlink != 1:
        raise SystemExit('Expected a private copy of the Lua processor')
    original = script.read_bytes()
    needle = b'function M.func(key,env)\n'
    assert original.count(needle) == 1
    hook = b'  env.engine.context:set_property("test_history", env.engine.context.commit_history:latest_text())\n'
    try:
        script.write_bytes(original.replace(needle, needle + hook))
        check()
    finally:
        script.write_bytes(original)

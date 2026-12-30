"""Check the optional spelling table in a private Rime profile."""
import ctypes as ct
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile


def trailer(index):
    # MLEX15 may be followed by RLEX1. Both store absolute offsets.
    with index.open('rb') as f:
        assert f.read(7)==b'MLEX15\n'
        f.seek(7+4*2*26**3)
        pos=struct.unpack('<I',f.read(4))[0]
        f.seek(pos)
        if f.read(6)==b'RLEX1\n':
            f.seek(pos+6+4*65536)
            pos=struct.unpack('<I',f.read(4))[0]
        f.seek(pos)
        assert f.read(6)==b'SLEX1\n'
        return pos


def worker(index,case):
    import engine as e
    sessions=[e.session]
    def loaded():
        buf=ct.create_string_buffer(32)
        e.api.RimeGetProperty(sessions[-1],b'test_index_reads',buf,len(buf))
        return buf.value.decode()
    def open_session():
        sid=e.ptr(e.api.RimeCreateSession())
        sessions.append(sid)
        assert sid.value and e.api.RimeSelectSchema(sid,b'rime_ice')
    try:
        if case=='current':
            assert loaded()=='1',loaded()
            open_session()
            assert loaded()=='1','Table read again in the same process'
            # A new generation of the same length must invalidate the cache.
            with index.open('r+b') as f:
                f.seek(trailer(index)+10)
                value=f.read(1)[0]
                f.seek(-1,1)
                f.write(bytes([value^1]))
            open_session()
            assert loaded()=='2',loaded()
        elif case=='private':
            assert '酒店吗' not in e.enter('jiuddianma'),'Private-only pair was combined'
            assert e.enter('jiudian')[0]=='酒店'
            for code,left,raw,target in [('yunqian','孕前','jian','检'),('jiaotong','交通','anqan','安全')]:
                items=e.enter(code)
                e.keypress(str(items.index(left)+1))
                assert e.commit()==left
                items=e.enter(raw,left)
                if target=='检':
                    assert target not in items,'Private pair became a public hint'
                else:
                    assert items[0]!=target,'Private compound promoted a repair'
        else:
            assert loaded()=='off',loaded()
            assert e.enter('shwnme')[0]=='什么'
            assert '沟通联络' in e.enter('goutonglanluo')
    finally:
        for sid in reversed(sessions):e.api.RimeDestroySession(sid)
        e.api.RimeFinalize()


if __name__=='__main__':
    src=Path(os.environ['MIRO_LAB']).resolve()
    if src.name!='data' or not src.parent.name.startswith('Miro-Test-'):
        raise SystemExit('Use a disposable profile')
    if len(sys.argv)==2 and src.parent.name.startswith('Miro-Test-index-'):
        worker(src/'miro_lex.idx',sys.argv[1])
    else:
        with tempfile.TemporaryDirectory(prefix='Miro-Test-index-')as tmp:
            lab=Path(tmp)/'data'
            shutil.copytree(src,lab,ignore=shutil.ignore_patterns('*.userdb*','user.yaml','miro_choices.stats*','*.log'))
            index=lab/'miro_lex.idx'
            pos=trailer(index)
            script=lab/'lua/miro_lattice.lua'
            body=script.read_text('utf8')
            read='  local body=f:read(n)'
            ready='  sessions[env]=true'
            assert body.count(read)==body.count(ready)==1
            body=body.replace(read,'  reads=reads+1\n'+read)
            body=body.replace(ready,ready+"\n  env.engine.context:set_property('test_index_reads',env.short and tostring(reads) or 'off')")
            script.write_text('local reads=0\n'+body,'utf8')
            for case in ('current','private','truncated','old'):
                if case=='private':
                    # Mark only the test rows private without changing offsets.
                    with index.open('r+b')as f:
                        f.seek(pos+26)
                        data=f.read()
                        for row in ('jiudian:酒店:','jiancha:检查:','jiaotonganquan:交通安全:'):
                            start=data.index(row.encode())
                            end=data.index(b'\n',start)
                            assert data[end-2:end].isdigit()
                            f.seek(pos+26+end-1)
                            f.write(b':')
                elif case!='current':
                    with index.open('r+b')as f:f.truncate(pos+11 if case=='truncated' else pos)
                subprocess.run([sys.executable,'-X','utf8','-B',__file__,case],env=dict(os.environ,MIRO_LAB=str(lab)),check=True)
        print('PASS shared index, changed generation, truncated trailer and legacy dictionaries')

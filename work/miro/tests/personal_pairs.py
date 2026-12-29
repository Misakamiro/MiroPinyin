"""Replay adjacent Miro confirmations. Restart with just the Miro records."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def check(phase):
    import engine as e

    def option(key,value):
        e.api.RimeSetOption(e.session,key.encode(),value)

    def submit(code,word,prior=''):
        items=e.enter(code,prior)
        assert word in items,(code,word,items)
        pos=items.index(word)
        e.keypress(str(pos+1) if pos else ' ')
        assert e.commit()==word
        e.api.RimeSetProperty(e.session,b'miro_previous',(prior+word).encode())
        return pos

    try:
        if phase in ('train','twice','disabled'):
            for i in range(2 if phase=='twice' else 3):
                submit('zhuan','专')
                p=submit('ji','辑','专')
                if phase!='disabled':
                    assert (p>0)==(i==0),p
            if phase=='train':
                for i in range(3):
                    submit('kaifa','开发')
                    submit('jingli','经理','开发')
            return
        if phase=='undo-saved':
            submit('xitong','系统')
            assert submit('huifu','回复','系统')>0
            e.api.RimeSetProperty(e.session,b'miro_previous','系统回复'.encode())
            e.keypress(0xff08)
            e.keypress(0xff08)
            e.api.RimeSetProperty(e.session,b'miro_erased',b'2')
            submit('huifu','恢复','系统')
            return
        if phase=='replaced':
            for i in range(3):
                submit('zhuan','专')
                submit('ji','辑','专')
            e.api.RimeSetProperty(e.session,b'miro_previous','专辑'.encode())
            e.keypress(0xff08)
            e.api.RimeSetProperty(e.session,b'miro_erased',b'1')
            submit('ji','级','专')
            return
        if phase=='restart':
            assert '辑' not in e.enter('ji','专'),'Unverified previous text'
            submit('zhuan','专')
            assert e.enter('ji','专')[0]=='辑'
            assert submit('ji','级','专')>0
            submit('zhuan','专')
            assert e.enter('ji','专')[0]=='级','Prefer a new explicit selection'
            submit('kaifa','开发')
            assert e.enter('jingli','开发')[0]=='经理'
            submit('gongzuo','工作')
            assert e.enter('jingli','工作')[0]=='经历'
            return
        if phase=='protect':
            submit('zhuan','专')
            assert e.enter('ji','专')[0]=='季','Pinned choice lost'
            submit('xitong','系统')
            assert e.enter('huifu','系统')[0]=='恢复','A clearer context must win'
            return
        if phase=='off':
            submit('zhuan','专')
            assert e.enter('ji','专')[0]!='辑'
            return
        if phase=='boundaries':
            for i in range(4):
                assert not submit('xuexi','学习')
                assert not submit('jihua','计划','学习')
            for boundary in ('focus','moved','untrusted','changed','erase','paste','insert','ascii_mode','traditionalization'):
                for i in range(3):
                    submit('kaifa','开发')
                    if boundary=='focus':
                        option('miro_local_context',0)
                        option('miro_local_context',1)
                    elif boundary=='moved':
                        e.keypress(0xff51)
                    elif boundary=='untrusted':
                        option('miro_local_context',0)
                    elif boundary=='paste':
                        e.api.RimeProcessKey(e.session,ord('v'),4)
                    elif boundary=='insert':
                        e.api.RimeProcessKey(e.session,0xff63,1)
                    elif boundary in ('ascii_mode','traditionalization'):
                        option(boundary,1)
                        option(boundary,0)
                    elif boundary=='erase':
                        e.keypress(0xff08)
                    prior='其他' if boundary=='changed' else '开发'
                    e.enter('jingli',prior)
                    buf=e.ct.create_string_buffer(64)
                    e.api.RimeGetProperty(e.session,b'miro_left',buf,len(buf))
                    assert not buf.value,(boundary,buf.value.decode())
                    submit('jingli','经理',prior)
                    option('miro_local_context',1)
            return
        raise AssertionError(phase)
    finally:
        e.api.RimeDestroySession(e.session)
        e.api.RimeFinalize()


if __name__=='__main__':
    if len(sys.argv)>1:
        check(sys.argv[1])
    else:
        root=Path(os.environ['MIRO_LAB']).resolve()
        if root.name!='data' or not root.parent.name.startswith('Miro-Test-'):
            raise SystemExit('Use a disposable Miro profile')

        def replay(phase,seed=''):
            with tempfile.TemporaryDirectory(prefix='Miro-Test-pairs-') as tmp:
                lab=Path(tmp)/'data'
                shutil.copytree(root,lab,ignore=shutil.ignore_patterns('*.userdb*','user.yaml','miro_choices.stats*','*.log'))
                path=lab/'miro_choices.stats'
                if seed:
                    path.write_text(seed,'utf8')
                if phase in ('off','disabled'):
                    schema=lab/'build/rime_ice.schema.yaml'
                    body=schema.read_text('utf8')
                    assert body.count('  remember: true')==1
                    schema.write_text(body.replace('  remember: true','  remember: false'),'utf8')
                if phase=='protect':
                    (lab/'miro_words.tsv').write_text('季\tji\t100\n','utf8')
                subprocess.run([sys.executable,'-B','-X','utf8',__file__,phase],
                               env=dict(os.environ,MIRO_LAB=str(lab)),check=True)
                return path.read_text('utf8') if path.exists() else ''

        def pairs(data):
            return [(s[5],s[0],s[1],s[2]) for row in data.splitlines()[1:] if len(s:=row.split('\t'))==6]

        for phase in ('replaced','twice','boundaries','disabled'):
            assert not pairs(replay(phase)),phase
        learned=replay('train')
        assert sorted(pairs(learned))==[('专','ji','辑','3'),('开发','jingli','经理','3')],learned
        replay('restart',learned)
        replay('off',learned)
        import time
        seed=f'1\nhuifu\t回复\t3\t0\t{int(time.time())}\t系统\n'
        assert pairs(replay('undo-saved',seed))==[('系统','huifu','回复','3')]
        replay('protect',learned+seed.split('\n',1)[1])
        print('PASS personal pairs, confirmation threshold, context boundaries, restart and priority')

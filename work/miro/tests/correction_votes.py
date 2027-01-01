"""Real Rime keys and persistent spelling votes, confined to a disposable profile."""
from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile


def run(phase):
    import engine as e

    def confirm(word, items):
        assert word in items, (word, items)
        pos=items.index(word)
        e.keypress(str(pos+1) if pos else ' ')
        assert e.commit()==word, (word, items)

    def erase(word, verified=True):
        for _ in word:
            e.keypress(0xff08)
        if verified:
            e.api.RimeSetProperty(e.session,b'miro_erased',str(len(word)).encode())

    def type_again(code):
        for letter in code:
            _,items=e.keypress(letter)
        return items

    try:
        if phase in ('simultaneous','reopen'):
            for code,word in ([('shi','实'),('xin','信'),('he','合')] if phase=='simultaneous'
                              else [('ming','名'),('hai','海'),('ni','尼')]):
                confirm(word,e.enter(code))
            return
        raw='dyoqian'
        if phase=='restart':
            assert e.enter(raw,'费用合计')[0]=='多钱'
            assert e.enter('beijing','中性场景')[0]=='背景'
            assert e.enter('suibin','黑龙江省')[:2]==['绥滨','随便']
            return
        if phase=='no-proof':
            # An unrelated stale notification is not proof of the next edit.
            e.api.RimeSetProperty(e.session,b'miro_erased',b'2')
            confirm('北京',e.enter('beijing','原来'))
            erase('北京',False)
            items=type_again('beijing')
            assert not property_text(e,'miro_retry')
            assert not property_text(e,'miro_previous')
            confirm('背景',items)
            # Without host verification, never infer the replacement's prior.
            e.enter('beijing','原来')
            assert 'beijing:r:' not in property_text(e,'miro_recent')
            for mode in ('partial','count','other','focus','same'):
                confirm('北京',e.enter('beijing','颜色'))
                erase('北' if mode=='partial' else '北京',False)
                e.api.RimeSetProperty(e.session,b'miro_erased',b'1' if mode=='count' else b'2')
                if mode=='focus':
                    e.api.RimeSetOption(e.session,b'miro_local_context',0)
                    e.api.RimeSetOption(e.session,b'miro_local_context',1)
                values=type_again('beijiao' if mode=='other' else 'beijing')
                if mode=='same':
                    confirm('北京',values)
                    e.enter('beijing','颜色')
                    assert 'beijing:r:' not in property_text(e,'miro_recent')
                else:
                    assert not property_text(e,'miro_retry'),mode
            return
        if phase=='mistake':
            confirm('背景',e.enter('beijing','明天出差去'))
            erase('背景')
            confirm('北京',type_again('beijing'))
            assert e.enter('beijing','明天出差去')[0]=='北京'
            return
        if phase=='spelling':
            e.enter(raw,'酒店房费')
            for _ in range(6):
                e.keypress(0xff08)
            confirm('多钱',type_again('uoqian'))
            for n in (1,2):
                assert e.enter(raw,'费用合计')[0]!='多钱',n
                items=e.enter(raw,'酒店房费')
                assert items[0]=='多钱' and items.count('多钱')==1,items
                confirm('多钱',items)
            assert e.enter(raw,'费用合计')[0]=='多钱'
            e.enter('suibin','一般人能')
            e.keypress(0xff08)
            confirm('随便',type_again('an'))
            for _ in range(2):
                confirm('随便',e.enter('suibin','一般人能'))
            assert e.enter('suibin','一般人能')[0]=='随便'
            assert e.enter('suibin','黑龙江省')[:2]==['绥滨','随便']
            return
        confirm('北京',e.enter('beijing','调整颜色'))
        erase('北京')
        items=type_again('beijing')
        assert property_text(e,'miro_previous')=='调整颜色'
        confirm('背景',items)
        for n in (1,2):
            assert e.enter('beijing','中性场景')[0]=='北京',n
            items=e.enter('beijing','调整颜色')
            assert items[:2]==['背景','北京'],items
            confirm('背景',items)
        assert e.enter('beijing','中性场景')[0]=='背景'
        # The model still compares exact homophones in a strong context.
        e.api.RimeSetOption(e.session,b'miro_neural',1)
        e.enter('beijing','明天出差去')
        assert property_text(e,'miro_pool')=='beijing|背景|北京'
    finally:
        e.api.RimeDestroySession(e.session)
        e.api.RimeFinalize()


def property_text(engine,key):
    import ctypes as ct
    value=ct.create_string_buffer(4096)
    engine.api.RimeGetProperty(engine.session,key.encode(),value,len(value))
    return value.value.decode()


if __name__=='__main__':
    root=Path(os.environ['MIRO_LAB']).resolve()
    if root.name!='data' or not root.parent.name.startswith('Miro-Test-'):
        raise SystemExit('Isolated profile required')
    if len(sys.argv)==2 and root.parent.name.startswith('Miro-Test-correction-votes-'):
        run(sys.argv[1])
    else:
        for steps in (('no-proof',),('mistake',),('spelling','replace','restart'),('simultaneous','reopen')):
            with tempfile.TemporaryDirectory(prefix='Miro-Test-correction-votes-') as folder:
                lab=Path(folder)/'data'
                shutil.copytree(root,lab,ignore=shutil.ignore_patterns('*.userdb*','user.yaml','miro_choices.stats*','*.log'))
                if steps[0]=='simultaneous':
                    # Many records can share the one-second timestamp. The
                    # newest manual choices must survive a flush and reload.
                    src=lab/'lua/miro_memory.lua'
                    clock='local os=setmetatable({time=function() return 1700000000 end},{__index=os})\n'
                    src.write_text(clock+src.read_text('utf8'),'utf8')
                    path=lab/'miro_choices.stats'
                    seeded=[f'zzz\t{chr(0x4e00+n)}\t1\t0\t1700000000' for n in range(512)]
                    path.write_text('1\n'+'\n'.join(seeded)+'\n','utf8')
                for phase in steps:
                    subprocess.run([sys.executable,'-B','-X','utf8',__file__,phase],
                                   env=dict(os.environ,MIRO_LAB=str(lab)),check=True)
                if steps[0]=='simultaneous':
                    rows=path.read_text('utf8').splitlines()[1:]
                    assert rows[6:]==seeded[:506],'Unstable eviction of equal-time choices'
                    assert [r.split('\t')[1] for r in rows[:6]]==list('尼海名合信实')
                    assert all(len(r.split('\t'))==5 for r in rows)
                    continue
                if steps==('mistake',):
                    lines=(lab/'miro_choices.stats').read_text('utf8').splitlines()[1:]
                    net={s[1]:int(s[2])-int(s[3]) for s in (line.split('\t') for line in lines)}
                    assert net.get('背景',0)==0 and net['北京']==1,net
                if len(steps)>1:
                    lines=(lab/'miro_choices.stats').read_text('utf8').splitlines()[1:]
                    rows=[s.split('\t') for s in lines]
                    for code,word in [('beijing','背景'),('dyoqian','多钱')]:
                        assert [r[2] for r in rows if r[:2]==[code,word]]==['3'],rows
                    assert all(len(r)==5 and r[1] not in ('酒店房费','调整颜色') for r in rows),rows
        print('PASS verified replacement, three confirmations, context precedence, restart and vote limits')

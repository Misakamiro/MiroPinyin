"""Verify single-character recall across ordinary fields without Rime frequency."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def verify(phase):
    import engine as e
    original=e.session

    def focus():
        e.api.RimeClearComposition(e.session)
        e.api.RimeSetOption(e.session,b'miro_local_context',0)
        e.api.RimeSetOption(e.session,b'miro_local_context',1)

    def accept(raw,word,prior='',manual=False):
        items=e.enter(raw,prior)
        assert word in items,(prior,raw,items)
        pos=items.index(word)
        assert bool(pos)==manual,(word,items)
        e.keypress(str(pos+1) if pos else ' ')
        assert e.commit()==word

    def location():
        accept('fujin','附近')
        accept('you','有','附近')
        accept('naxie','哪些','附近有')
        accept('jing','景','附近有哪些')

    try:
        plain=e.enter('jing','这个')
        short=e.enter('ji')
        assert len(plain)==len(short)==7 and '景' not in plain and '辑' not in short
        if phase=='restart':
            accept('qu','去')
            assert '试' not in e.enter('shi','去'),'A word ending survived restart'
            return
        if phase in ('end-conflicts','public-starts'):
            def select(code,word,prior=''):
                items=e.enter(code,prior)
                for _ in range(2):
                    if word in items:break
                    items=e.keypress(0xff56)[1]
                pos=items.index(word)
                e.keypress(str(pos+1) if pos else ' ')
                assert e.commit()==word

            if phase=='public-starts':
                for raw,left,train,prior,head,wanted in (
                    ('shi',('fangyan','方言'),('shichang','市场'),'市','识','识'),
                    ('zhi',('kuanxiang','款项'),('zhineng','智能'),'智','支','支'),
                    ('chen',('putong','普通'),('chenzhi','称职'),'称','衬','衬'),
                    ('bi',('xuanze','选择'),('bizhi','壁纸'),'壁','彼','彼'),
                    ('ci',('shiyong','使用'),('cizhuan','瓷砖'),'瓷','磁','瓷'),
                    ('ban',('shebei','设备'),('banfa','颁发'),'颁','搬','颁'),
                    ('ba',('sanda','三大'),('bashang','坝上'),'坝','霸','坝')):
                    focus()
                    select(*left)
                    before=e.enter(raw,left[1])
                    assert before[-1]==head
                    for _ in range(3):
                        focus()
                        select(*train)
                    focus()
                    select(raw,prior)
                    focus()
                    assert prior in e.enter(raw,left[1]),'Host text alone displaced a choice'
                    focus()
                    select(*left)
                    # Distinguish chen from cheng and bi from biao. 设备搬运 and 使用次数 are real competitors.
                    # 大坝 supports the old choice even with just one longer match.
                    assert e.enter(raw,left[1])==before[:6]+[wanted]
                    e.keypress('7')
                    assert e.commit()==wanted
                    if wanted!=prior:
                        focus()
                        select(*left)
                        select(raw,prior,left[1])
                        select(*left)
                        assert e.enter(raw,left[1])[0]==prior
                return

            for raw,manual,before,proof,first,second,left,wanted in (
                ('jian','检',('tiao','条'),'件',('tiaojian','条件'),('wenjian','文件'),('jiakuai','加快'),'检'),
                ('han','悍',('yi','遗'),'憾',('quehan','缺憾'),('wuhan','无憾'),('bao','抱'),'憾'),
                ('ge','隔',('nei','内'),'阁',('louge','楼阁'),('yage','雅阁'),('gao','高'),'隔'),
                ('wei','胃',('kou','口'),'味',('ziwei','滋味'),('pinwei','品味'),('mei','没'),'胃')):
                def query():
                    focus()
                    select(*left)
                    return e.enter(raw,left[1])

                focus()
                select(raw,manual)
                original_page=query()
                assert original_page[-1]==manual
                focus()
                select(*before)
                accept(raw,proof,before[1])
                focus()
                select(*first)
                assert query()==original_page
                focus()
                select(*second)
                focus()
                assert e.enter(raw,left[1])[-1]==manual
                # Only 抱憾 is unique. Keep alternatives for 高歌, 没胃口 and
                # a suffix-only match such as 快件 after committing 加快.
                assert query()==original_page[:6]+[wanted]
                e.keypress('7')
                assert e.commit()==wanted
                if wanted!=manual:
                    focus()
                    select(*left)
                    select(raw,manual,left[1])
                    select(*left)
                    assert e.enter(raw,left[1])[0]==manual
            return
        if phase in ('word-starts','keep-start','keep-repeat'):
            original_page=e.enter('ji')
            assert '技' not in original_page and '机' in original_page
            for code,word in [('jishu','技术'),('jipiao','机票')]:
                for _ in range(3):
                    focus()
                    accept(code,word)
                focus()
                if code=='jishu':
                    accept('ke','科',manual=True)
                    accept('ji','技','科')
                else:
                    accept('shou','手')
                    accept('ji','机','手')
                focus()
                page=e.enter('ji')
                assert page==original_page[:6]+['技'],('Visible word start hid another eligible one',word,page)
            if phase=='word-starts':
                e.keypress('7')
                assert e.commit()=='技'
            elif phase=='keep-start':
                assert original_page[-1]=='季'
                for n in range(3):
                    focus()
                    accept('jijie','季节')
                    focus()
                    assert e.enter('ji')==(page if n<2 else original_page)
                e.keypress('7')
                assert e.commit()=='季'
            else:
                for _ in range(2):
                    focus()
                    accept('si','四',manual=True)
                    accept('ji','季','四',True)
                focus()
                assert '季' in e.enter('ji')
            return
        if phase=='end-memory':
            accept('ce','测')
            accept('shi','试','测')
            for code,word in [('ceshi','测试'),('mianshi','面试')]:
                focus()
                accept(code,word)
            focus()
            accept('qu','去')
            assert e.enter('shi','去')[-1]=='试'
            return
        if phase=='end-reading':
            accept('chao','超')
            accept('bao','薄','超')
            for ending in ('bo','bao'):
                for prefix,word in [('qing','轻薄'),('dan','单薄')]:
                    focus()
                    accept(prefix+ending,word,manual=ending=='bao')
                focus()
                accept('zhen','真')
                items=e.enter('bao','真')
                if ending=='bo':assert '薄' not in items,items
                else:assert items[-1]=='薄',items
            return
        if phase in ('end-first','end-last','undo-end','shared-edges','end-disabled'):
            def after_go():
                focus()
                accept('qu','去')
                return e.enter('shi','去')

            def single():
                focus()
                items=e.enter('kao')
                e.keypress(str(items.index('考')+1))
                assert e.commit()=='考'
                accept('shi','试','考')

            original_page=after_go()
            assert len(original_page)==7 and '试' not in original_page
            if phase!='end-first':single()
            focus()
            e.api.RimeSetOption(e.session,b'miro_local_context',0)
            accept('ceshi','测试')
            for raw in ('cshi','cesh','cehsi'):
                focus()
                words=e.enter(raw)
                e.keypress(str(words.index('测试')+1))
                assert e.commit()=='测试'
            focus()
            if phase=='shared-edges':accept('qimokaoshi','期末考试')
            else:accept('ceshi','测试')
            assert after_go()==original_page,'One full ending, a private word or an abbreviation counted'
            focus()
            raw,word,other=('shiyishi','试一试','失意时') if phase=='shared-edges' else ('mianshi','面试','面世')
            accept(raw,word)
            if phase in ('undo-end','shared-edges'):
                for _ in word:e.keypress(0xff08)
                e.api.RimeSetProperty(e.session,b'miro_erased',str(len(word)).encode())
                for ch in raw:_,words=e.keypress(ch)
                e.keypress(str(words.index(other)+1))
                assert e.commit()==other
                assert after_go()==original_page,'A replaced ending still counted'
                focus()
                accept(raw,word)
            if phase=='end-disabled':
                assert after_go()==original_page,'Learning was disabled'
                return
            if phase=='end-first':
                assert after_go()==original_page,'Word endings alone changed the menu'
                single()
            focus()
            assert '试' not in e.enter('shi','去'),'Unconfirmed host text granted a vote'
            assert '试' not in e.enter('shi')
            accept('xue','学')
            assert '试' not in e.enter('shi','学'),'No matching compound'
            page=after_go()
            assert page==original_page[:6]+['试'],('Missing confirmed ending',page)
            assert original_page[-1] in e.keypress(0xff56)[1]
            assert '试' not in e.enter('shi','去。')
            assert after_go()==page
            e.keypress('7')
            assert e.commit()=='试'
            return
        if phase=='cue':
            assert '试' not in e.enter('shi','你想')
            accept('ni','你')
            accept('xiang','想','你')
            split=e.enter('shi','你想')
            for code,word in [('nixiang','你想'),('yaoqu','要去')]:
                focus()
                words=e.enter(code)
                e.keypress(str(words.index(word)+1))
                assert e.commit()==word
                page=e.enter('shi',word)
                assert page[-1]=='试' and page.count('试')==1,(word,page)
                if word=='你想':assert split==page,(split,page)
                assert '试' not in e.enter('shi',word+'。')
                assert '试' not in e.enter('shi','其他')
                assert e.enter('shi',word)==page
            e.keypress('7')
            assert e.commit()=='试'
            focus()
            accept('zhuanye','专业')
            accept('dingzhi','定制','专业')
            assert e.enter('shi','专业定制')[-1]=='式','An unrelated manual choice hid the current pair'
            return
        if phase=='weak':
            page=e.enter('ji')
            assert '辑' not in page and page[-1]=='季'
            for code,word in [('bian','编'),('luo','逻')]:
                focus()
                items=e.enter(code)
                if word not in items:items=e.keypress(0xff56)[1]
                e.keypress(str(items.index(word)+1))
                assert e.commit()==word
                accept('ji','辑',word)
                focus()
                accept('ji',page[0])
            focus()
            assert e.enter('ji')==page,'A weak repeat displaced a common character'
            for _ in range(2):
                focus()
                accept('yi','一')
            for attempt in range(3):
                focus()
                accept('wen','文',manual=True)
                accept('yi','艺','文')
                focus()
                if attempt==0:
                    accept('yi','一')
                elif attempt==1:
                    assert e.enter('yi')[-1]=='艺','An older streak suppressed a more recent repeat'
            focus()
            assert e.enter('yi')[-1]=='艺','Two consecutive confirmations lost their original priority'
            return
        if phase=='opening':
            assert e.enter('hai')[0]=='还'
            accept('hai','孩','我家',True)
            focus()
            words=e.enter('hai')
            assert words[:2]==['还','孩'],('Context choice escaped into a new sentence',words)
            assert e.enter('hai','我家')[0]=='孩'
            focus()
            accept('hai','孩',manual=True)
            focus()
            assert e.enter('hai')[0]=='孩','Explicit opening choice was lost'
            assert e.enter('xin')[0]=='新'
            accept('xin','信','我家',True)
            focus()
            assert e.enter('xin')[0]=='信','A modest frequency difference changed the opening'
            return
        if phase=='competing':
            original_page=e.enter('zhi')
            assert '智' not in original_page and '址' not in original_page
            accept('rengong','人工')
            accept('zhi','智','人工')
            for _ in range(3):
                focus()
                words=e.enter('zhineng')
                e.keypress(str(words.index('智能')+1))
                assert e.commit()=='智能'
            focus()
            assert e.enter('zhi')==original_page[:6]+['智']
            for _ in range(2):
                focus()
                accept('di','地')
                accept('zhi','址','地')
            focus()
            assert e.enter('zhi')==original_page[:6]+['智'],'A repeat displaced a verified word start'
            accept('zhi','智',manual=True)
            for _ in range(3):
                focus()
                accept('zhidu','制度')
            focus()
            accept('qiang','强')
            accept('zhi','制','强')
            focus()
            accept('qiye','企业')
            accept('sheli','设立','企业')
            assert e.enter('zhi','企业设立')[-1]=='智','A partial suffix hid an explicitly confirmed word start'
            return
        if phase=='separated':
            location()
            focus()
            accept('jing',plain[0])
            focus()
            assert e.enter('jing','这个')==plain
            location()
            focus()
            expected=plain[:6]+['景']
            assert e.enter('jing','这个')==expected,'Intervening homophone erased the first confirmation'
            accept('jing',plain[0])
            focus()
            assert e.enter('jing','这个')==expected,'An already visible repeat hid the missing character'
            assert plain[-1] in e.keypress(0xff56)[1]
            focus()
            assert '景' not in e.enter('jin','这个')
            e.api.RimeSetOption(e.session,b'miro_local_context',0)
            assert '景' not in e.enter('jing')
            return
        if phase=='frequencies':
            location()
            focus()
            for char in reversed(plain):
                items=e.enter('jing')
                pos=items.index(char)
                e.keypress(str(pos+1) if pos else ' ')
                assert e.commit()==char
                focus()
            before=e.enter('jing')
            assert '景' not in before
            for _ in range(3):
                accept('jingse','景色')
                focus()
            after=e.enter('jing')
            assert after==before[:6]+['景'],(before,after)
            assert before[-1] in e.keypress(0xff56)[1]
            return
        if phase in ('words-first','single-first','replace-word'):
            if phase!='words-first':
                location()
                focus()
            for _ in range(3):
                accept('fengjing','风景')
                focus()
            for _ in range(3):
                e.api.RimeSetOption(e.session,b'miro_local_context',0)
                accept('jingse','景色')
                focus()
            for code,word in [('jqu','景区'),('jingq','景区'),('jignse','景色')]:
                accept(code,word)
                focus()
            for _ in range(2):
                accept('jingse','景色')
                focus()
            assert e.enter('jing','这个')==plain,'Two words or an unrelated last character counted'
            accept('jingqu','景区')
            if phase=='replace-word':
                for _ in range(2):e.keypress(0xff08)
                e.api.RimeSetProperty(e.session,b'miro_erased',b'2')
                for ch in 'jingqu':
                    _,items=e.keypress(ch)
                e.keypress(str(items.index('警区')+1))
                assert e.commit()=='警区'
                focus()
                assert e.enter('jing','这个')==plain,'The deleted word still counted'
                accept('jingse','景色')
            focus()
            if phase=='words-first':
                assert e.enter('jing','这个')==plain,'Words alone changed the page'
                location()
                focus()
            assert e.enter('jing','这个')==plain[:6]+['景'],'Expected one single plus three complete word starts'
            return
        if phase=='private':
            e.api.RimeSetOption(e.session,b'miro_local_context',0)
            items=e.enter('jing')
            for _ in range(4):
                if '景' in items:break
                items=e.keypress(0xff56)[1]
            e.keypress(str(items.index('景')+1))
            assert e.commit()=='景'
            focus()
            assert e.enter('jing','这个')==plain,'Private choice was retained'
            return
        location()
        focus()
        assert e.enter('jing','这个')==plain,'One automatic choice became a habit'
        location()
        if phase=='replace':
            e.keypress(0xff08)
            e.api.RimeSetProperty(e.session,b'miro_erased',b'1')
            for ch in 'jing':
                _,items=e.keypress(ch)
            e.keypress(str(items.index('经')+1))
            assert e.commit()=='经'
            focus()
            assert e.enter('jing','这个')==plain,'Immediate replacement left the old vote'
            return
        focus()
        if phase=='disabled':
            assert e.enter('jing','这个')==plain
            return
        expected=plain[:6]+['景']
        items=e.enter('jing','这个')
        assert items==expected,(plain,items)
        assert '景' not in e.enter('jin','这个')
        assert '景' not in e.enter('j','这个')[:1]
        e.api.RimeSetOption(e.session,b'miro_local_context',0)
        assert '景' not in e.enter('jing','这个')
        e.api.RimeSetOption(e.session,b'miro_local_context',1)
        accept('jing','景','这个',True)
        assert e.enter('jing','这个')[0]=='景'
        focus()
        assert e.enter('jing','这个')==expected
        accept('zhuan','专',manual=True)
        accept('ji','辑','专',True)
        focus()
        e.session=e.ptr(e.api.RimeCreateSession())
        assert e.session.value and e.api.RimeSelectSchema(e.session,b'rime_ice')
        e.api.RimeSetOption(e.session,b'ascii_mode',0)
        e.api.RimeSetOption(e.session,b'miro_local_context',1)
        items=e.enter('ji')
        assert items==short[:6]+['辑'],(short,items)
        assert e.enter('jing','这个')==expected
        more=e.keypress(0xff56)[1]
        assert plain[-1] in more and '景' not in more,more
        focus()
        for code,word in [('xuewei','学位'),('xin','新')]:
            items=e.enter(code)
            key=items.index(word)
            e.keypress(' ' if not key else str(key+1))
            assert e.commit()==word
            if word=='学位':
                accept('shou','授',word,True)
                focus()
            else:
                menu=e.enter('shou',word)
                assert '兽' in menu,menu
    finally:
        if e.session!=original:e.api.RimeDestroySession(e.session)
        e.api.RimeDestroySession(original)
        e.api.RimeFinalize()


if __name__=='__main__':
    src=Path(os.environ['MIRO_LAB']).resolve()
    if src.name!='data' or not src.parent.name.startswith('Miro-Test-'):
        raise SystemExit('Use a disposable Miro profile')
    if len(sys.argv)==2 and src.parent.name.startswith('Miro-Test-single-'):
        verify(sys.argv[1])
    else:
        with tempfile.TemporaryDirectory(prefix='Miro-Test-single-')as tmp:
            lab=Path(tmp)/'data'
            shutil.copytree(src,lab,ignore=shutil.ignore_patterns('*.userdb*','user.yaml','miro_choices.stats*','*.log'))
            schema=lab/'build/rime_ice.schema.yaml'
            original=schema.read_text('utf8')
            text=original.replace('enable_user_dict: true','enable_user_dict: false')
            assert '  remember: true' in text
            for phase in ('end-memory','restart','end-reading','end-conflicts','public-starts','word-starts','keep-start','keep-repeat',
                          'private','words-first','single-first','replace-word',
                          'enabled','separated','competing','weak','cue','end-first','end-last','undo-end','shared-edges','end-disabled',
                          'replace','disabled','frequencies','opening'):
                # Only the restart check shares the preceding test's votes.
                if phase!='restart':(lab/'miro_choices.stats').unlink(missing_ok=True)
                body=original if phase in ('frequencies','opening') else text
                schema.write_text(body.replace('  remember: true','  remember: false') if phase in ('disabled','end-disabled') else body,'utf8')
                subprocess.run([sys.executable,'-X','utf8','-B',__file__,phase],check=True,
                               env=dict(os.environ,MIRO_LAB=str(lab)))
                if phase=='end-memory':
                    assert not list(lab.glob('miro_choices.stats*')),'A word ending produced persistent votes'
                for path in lab.glob('miro_choices.stats*'):
                    assert '景' not in path.read_text('utf8'),'Session-only character was persisted'
        print('PASS single-character recall, field boundaries, exact syllables and restart')

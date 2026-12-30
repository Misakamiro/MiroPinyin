"""Distinguish implicit model wins from confirmed preferences across processes."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def worker(phase):
    import ctypes as ct
    import engine as e

    def prop(name):
        buf=ct.create_string_buffer(512)
        e.api.RimeGetProperty(e.session,name,buf,len(buf))
        return buf.value.decode()

    def set_value(name,value):
        e.api.RimeSetProperty(e.session,name,value.encode())

    try:
        if phase=='corrected':
            e.api.RimeSetOption(e.session,b'miro_neural',1)
            items=e.enter('wnagfu','最大的一座')
            request=prop(b'miro_pool')
            assert request=='wnagfu|往复|王府',(items,request)
            set_value(b'miro_best',request+'|王府')
            set_value(b'miro_refresh','1')
            assert e.keypress(0xffcd)[1][0]=='王府'
            e.keypress(' ')
            assert e.commit()=='王府'
            e.enter('wangfu')
            assert '王府:user_phrase' not in prop(b'test_types')
            for raw,prior,word,spelling in [('chognzhi','话费','充值','chongzhi'),
                                            ('shijain','突发','事件','shijian')]:
                assert e.enter(raw,prior)[0]==word
                e.keypress(' ')
                assert e.commit()==word
                e.enter(spelling)
                assert word+':user_phrase' not in prop(b'test_types'),'Automatic correction became a user phrase'
            return
        if phase=='pair':
            assert e.enter('kaifa')[0]=='开发'
            e.keypress(' ')
            assert e.commit()=='开发'
            assert e.enter('jingli','开发')[0]=='经理'
            e.keypress(' ')
            assert e.commit()=='经理'
            return
        if phase=='pair-check':
            e.enter('jingli')
            assert '经理:user_phrase' not in prop(b'test_types'),'A local pair escaped into global word frequency'
            return
        if phase=='long':
            raw='womenjintianxiawuquchifan'
            word=e.enter(raw)[0]
            assert len(word)>=7 and word+':sentence' in prop(b'test_types'),(word,prop(b'test_types'))
            e.keypress(' ')
            assert e.commit()==word
            e.enter(raw)
            assert word+':user_phrase' not in prop(b'test_types'),'Automatic long sentence was stored'
            return
        if phase=='mixed':
            assert e.enter('gongsyemeishuo')[0]=='公司也没说'
            e.keypress(' ')
            assert e.commit()=='公司也没说'
            e.enter('gongsiyemeishuo')
            assert '公司也没说:user_phrase' not in prop(b'test_types')
            e.keypress(' ')
            assert e.commit()=='公司也没说'
            e.enter('gongsiyemeishuo')
            assert '公司也没说:user_phrase' in prop(b'test_types'),'Full spelling must still learn'
            e.enter('gongsyemeishuo')
            assert '公司也没说:user_phrase' not in prop(b'test_types'),'Mixed spelling read the user dictionary'
            # Six initials exceed the local phrase expansion budget. This
            # must not make a native sentence into a persistent user phrase.
            word='我们同学一起看电影'
            assert e.enter('wmtxyqkandianying')[0]==word and word+':sentence' in prop(b'test_types')
            e.keypress(' ')
            assert e.commit()==word
            e.enter('womentongxueyiqikandianying')
            assert word+':user_phrase' not in prop(b'test_types'),'Dense mixed spelling trained the entire sentence'
            return
        if phase=='page':
            # Keep Rime's separate user dictionary from masking a missed
            # short-term selection at the end of the visible page.
            items=e.enter('yuan','员工')
            assert len(items)>=7
            e.keypress('7')
            chosen=e.commit()
            assert chosen==items[6]
            same=e.enter('yuan','员工')
            assert same[0]==chosen, (chosen,same)
            assert e.enter('yuan','普通员工')[0]!=chosen
            # A correction inserted after the original Rime page is still a
            # deliberate choice. Never apply that vote to a different context.
            # A clear transposition now wins. Keep testing the same word
            # behind an omission and a valid spelling, plus the other homophone.
            assert e.enter('jaige','请提供')[0]=='价格'
            for raw,word in [('tonfyifuwu','统一服务'),('jage','价格'),
                             ('jiahe','价格'),('jaige','加个')]:
                items=e.enter(raw,'请提供')
                assert word in items[1:], (raw,items)
                if raw=='tonfyifuwu':
                    assert '同一服务' in items[1:],items
                e.keypress(str(items.index(word)+1))
                assert e.commit()==word
                assert e.enter(raw,'请提供')[0]==word,raw
                assert e.enter(raw,'其他')[0]!=word,raw
            return
        if phase!='once':
            e.enter('zhineng')
            learned='智能:user_phrase' in prop(b'test_types')
            assert learned==(phase=='final'), (phase,prop(b'test_types'))
            if phase=='final':
                e.enter('beijing')
                assert '背景:user_phrase' in prop(b'test_types')
                e.api.RimeSetOption(e.session,b'miro_neural',1)
                items=e.enter('beijing','明天出差去')
                assert items[:2]==['背景','北京'] and prop(b'miro_pool')=='beijing|背景|北京',(
                    items,prop(b'test_types'),prop(b'miro_pool'))
                set_value(b'miro_best','beijing|背景|北京|北京')
                set_value(b'miro_refresh','1')
                assert e.keypress(0xffcd)[1][:2]==['北京','背景']
                e.keypress(' ')
                assert e.commit()=='北京'
                assert e.enter('beijing')[0]=='背景'
                return
        e.api.RimeSetOption(e.session,b'miro_neural',1)
        for turn in range(1 if phase=='once' else 3):
            set_value(b'miro_pool','')
            set_value(b'miro_best','')
            items=e.enter('zhineng','机器人等')
            request=prop(b'miro_pool')
            if turn<2:
                assert request=='zhineng|只能|智能', (items,request)
                set_value(b'miro_best',request+'|智能')
                set_value(b'miro_refresh','1')
                items=e.keypress(0xffcd)[1]
            else:
                assert not request, 'Model must yield to the repeated choice'
            assert items[0]=='智能'
            e.keypress(' ')
            assert e.commit()=='智能'
        if phase=='repeat':
            items=e.enter('beijing')
            assert items.index('背景')>0
            e.keypress(str(items.index('背景')+1))
            assert e.commit()=='背景'
        e.enter('nihao')
        e.keypress(' ')
        e.commit()
    finally:
        e.api.RimeDestroySession(e.session)
        e.api.RimeFinalize()


if __name__=='__main__':
    lab=Path(os.environ['MIRO_LAB']).resolve()
    if lab.name!='data' or not lab.parent.name.startswith('Miro-Test-'):
        raise SystemExit('Use an isolated engine profile')
    if len(sys.argv)==2 and lab.parent.name.startswith('Miro-Test-learning-'):
        worker(sys.argv[1])
    else:
        with tempfile.TemporaryDirectory(prefix='Miro-Test-learning-') as tmp:
            clone=Path(tmp)/'data'
            shutil.copytree(lab,clone,ignore=shutil.ignore_patterns('*.userdb*','miro_choices.stats*','user.yaml','*.log'))
            rank=clone/'lua/miro_rank.lua'
            body=rank.read_text('utf8')
            # Instrument the initial ranking pass, before prediction can add a word.
            start='  if not first or first.start~=0 or first.type=='
            assert body.count(start)==1
            # The public Rime candidate structure does not expose the translator type.
            rank.write_text(body.replace(start,'''
  local kinds={}
  for i,v in ipairs(top) do kinds[i]=v.text..":"..v:get_genuine().type end
  ctx:set_property('test_types',table.concat(kinds,"|"))
'''+start),'utf8')
            for phase in ('once','repeat','final','mixed','corrected','long'):
                subprocess.run([sys.executable,'-B','-X','utf8',__file__,phase],
                               env=dict(os.environ,MIRO_LAB=str(clone)),check=True)
            import time
            (clone/'miro_choices.stats').write_text(f'pairs\njingli\t经理\t3\t0\t{int(time.time())}\t开发\n','utf8')
            for phase in ('pair','pair-check'):
                subprocess.run([sys.executable,'-B','-X','utf8',__file__,phase],
                               env=dict(os.environ,MIRO_LAB=str(clone)),check=True)
            schema=clone/'build/rime_ice.schema.yaml'
            schema.write_text(schema.read_text('utf8').replace('enable_user_dict: true','enable_user_dict: false'),'utf8')
            subprocess.run([sys.executable,'-B','-X','utf8',__file__,'page'],
                           env=dict(os.environ,MIRO_LAB=str(clone)),check=True)
        print('PASS model choice is temporary, repeated and manual choices survive engine restart')

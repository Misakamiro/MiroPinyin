"""Run only on a disposable Miro --test configuration, never the live Rime directory."""
import ctypes as ct
import hashlib
import json
import os
import sys
from pathlib import Path

root = Path(os.environ['MIRO_LAB']).resolve()
if root.name != 'data' or not root.parent.name.startswith('Miro-Test-') or root.is_symlink():
    raise SystemExit('Use an isolated Miro test directory')
if __name__=='__main__' and '--isolated' in sys.argv:
    import shutil
    import subprocess
    import tempfile

    # Earlier tests make deliberate selections. A fresh profile prevents
    # these from silently changing the candidates in an unrelated case.
    with tempfile.TemporaryDirectory(prefix='Miro-Test-case-') as folder:
        lab=Path(folder)/'data'
        shutil.copytree(root,lab,ignore=shutil.ignore_patterns('*.userdb*','user.yaml','miro_choices.stats*','*.log'))
        if '--skip-search' in sys.argv:
            lattice=lab/'lua/miro_lattice.lua'
            body=lattice.read_text('utf8')
            start='function M.search(env,raw,first,prior,started)\n'
            assert body.count(start)==1
            lattice.write_text(body.replace(start,start+'  if true then return end\n'),'utf8')
        if '--mixed-model' in sys.argv:
            (lab/'miro_words.tsv').write_text('今天安排有变化\tjintiantqyb\t100\n','utf8')
        if '--mixed-sentences' in sys.argv or '--mixed-model' in sys.argv:
            # A nonzero clock exposes rounding when subtracting two readings.
            lattice=lab/'lua/miro_lattice.lua'
            body=lattice.read_text('utf8')
            start='function M.mixedAlternative(env,raw,top)\n'
            assert body.count(start)==1
            clock="""  local times=env.engine.context:get_property('test_elapsed'):gmatch('[%d.]+')
  local keyStart=100
  local os={clock=function() return keyStart+tonumber(times() or '0') end}
"""
            lattice.write_text(body.replace(start,start+clock),'utf8')
        if any(flag in sys.argv for flag in ('--mixed-sentences','--mixed-model','--rank-policy')):
            rank=lab/'lua/miro_rank.lua'
            start='function M.func(input,env)\n'
            body=rank.read_text('utf8')
            assert body.count(start)==1
            rank.write_text(body.replace(start,start+"""
  local cfg=env.engine.schema.config
  local fields={}
  for i,k in ipairs({'enable_user_dict','enable_completion','enable_sentence','max_homophones',
                    'max_sentences','sentence_cutoff_threshold'}) do
    fields[i]=tostring(cfg:get_string('translator/'..k))
  end
  env.engine.context:set_property('test_config',table.concat(fields,'|'))
  env.test_menu=(env.test_menu or 0)+1
  env.engine.context:set_property('test_menu',tostring(env.test_menu))
"""),'utf8')
        if '--preview-depth' in sys.argv:
            assert 'lua_filter@*miro_long_word' in (lab/'build/rime_ice.schema.yaml').read_text('utf8')
            check=Path(__file__).with_name('preview_depth.lua')
            shutil.copyfile(check,lab/'lua/test_preview.lua')
            script=lab/'lua/miro_rank.lua'
            body=script.read_text('utf8')
            start='  lattice.init(env)'
            assert body.count(start)==1
            script.write_text(body.replace(start,start+"""
  local ok,reason=pcall(require('test_preview'))
  env.engine.context:set_property('test_preview',ok and 'ok' or tostring(reason))
"""),'utf8')
        if '--personal' in sys.argv:
            translator=lab/'lua/miro.lua'
            body=translator.read_text('utf8')
            # Cross a refresh interval on every key and observe the table
            # identity. This test does not depend on a particular CPU speed.
            start='  local function emit(text,rank)'
            assert body.count(start)==1
            body='local now=0\nlocal os={time=function() now=now+1 return now end}\n'+body.replace(start,
                '  env.engine.context:set_property("test_reused",env.observed==env.entries and "1" or "0")\n'
                '  env.observed=env.entries\n'+start)
            translator.write_text(body,'utf8')
            (lab/'miro_words.tsv').write_text('首份\tmiroab\t100\n','utf8')
        if '--priority' in sys.argv:
            (lab/'miro_words.tsv').write_text('经典\tjingdian\t10\n背景\tbeijing\t100\n'
                                              '市\tshi\t100\n舍\tshe\t100\n关\tguan\t100\n充值\tchongzhi\t10\n'
                                              '的\tde\t10\n你\tni\t100\n重制\tchognzhi\t100\n'
                                              '一曲\tyiqu\t10\n一区\tyiqu\t10\n'
                                              '充值\tchonghzi\t10\n','utf8')
            (lab/'miro_import_pins.tsv').write_text('时间\tshijian\n北京\tbeijing\n汇付\thuiffu\n','utf8')
            import time
            (lab/'miro_choices.stats').write_text(
                f'1\nzhineng\t智能\t4\t0\t{int(time.time())}\nshijain\t时间\t4\t0\t{int(time.time())}\n'
                f'hai\t孩\t4\t0\t{int(time.time())}\nhe\t合\t4\t0\t{int(time.time())}\n','utf8')
        if '--learning-off' in sys.argv:
            schema=lab/'build/rime_ice.schema.yaml'
            body=schema.read_text('utf8')
            assert body.count('  remember: true')==1
            schema.write_text(body.replace('  remember: true','  remember: false'),'utf8')
        if '--prediction-off' in sys.argv:
            schema=lab/'build/rime_ice.schema.yaml'
            body=schema.read_text('utf8')
            assert body.count('  predict: true')==1
            schema.write_text(body.replace('  predict: true','  predict: false'),'utf8')
        args=[arg for arg in sys.argv[1:] if arg not in ('--isolated','--skip-search')]
        subprocess.run([sys.executable,'-B','-X','utf8',__file__,*args],env=dict(os.environ,MIRO_LAB=str(lab)),check=True)
    sys.exit(0)
if '--words' in sys.argv:
    from streams import replay
    replay(root, '--baseline' in sys.argv)
    sys.exit(0)
binary = Path(os.environ['IME_BIN']).resolve()
if binary.name!='runtime' or not binary.parent.name.startswith('Miro-Test-'):
    raise SystemExit('Use the extracted standalone runtime, never the system IME')
bundle = json.loads((binary/'runtime.json').read_text('utf8'))
digest = hashlib.sha256((binary/'rime.dll').read_bytes()).hexdigest()
if digest!=bundle['files']['rime.dll'] or digest!='61f5793a3dffd532b06cd9aef4db0314c4abcbf75d007e4b4da813bd910c7e62':
    raise SystemExit('Unexpected test engine')

handle = os.add_dll_directory(str(binary))
api = ct.CDLL(str(binary/'rime.dll'))
loaded = ct.create_unicode_buffer(32768)
if not ct.windll.kernel32.GetModuleFileNameW(ct.c_void_p(api._handle),loaded,len(loaded)) or Path(loaded.value).resolve()!=binary/'rime.dll':
    raise SystemExit('Loaded a different runtime')
ptr, string, integer = ct.c_void_p, ct.c_char_p, ct.c_int

class Traits(ct.Structure):
    _fields_ = list(zip('abcdefghijkl',[integer,string,string,string,string,string,string,ptr,integer,string,string,string]))

class Candidate(ct.Structure):
    _fields_ = [('text',string),('comment',string),('reserved',ptr)]

class Context(ct.Structure):
    _fields_ = list(zip('abcdefghijklmno',[integer,integer,integer,integer,integer,string,integer,integer,integer,integer,integer,ct.POINTER(Candidate),string,string,ptr]))

class Commit(ct.Structure):
    _fields_ = [('size',integer),('text',string)]

def encoded(path):
    return str(path).encode()

build=root/'build'
traits=Traits(ct.sizeof(Traits)-4,encoded(binary/'data'),encoded(root),None,None,None,b'rime.test',None,2,encoded(root),encoded(build),encoded(build))
api.RimeSetup(ct.byref(traits))
if "--compile" in sys.argv:
    api.RimeDeployerInitialize(ct.byref(traits))
    build.mkdir(exist_ok=True)
    print('Compiled runtime',binary,bundle['librime'],digest)
    for name in ('melt_eng','radical_pinyin'):
        assert api.RimeDeploySchema(encoded(root/(name+'.schema.yaml')))
    assert api.RimeDeployConfigFile(b'default.yaml',b'config_version')
    assert api.RimeDeploySchema(encoded(root/'rime_ice.schema.yaml'))
    sys.exit(0)
api.RimeInitialize(ct.byref(traits))
api.RimeCreateSession.restype=ptr
session=ptr(api.RimeCreateSession())
assert session.value and api.RimeSelectSchema(session,b'rime_ice')
api.RimeSetOption(session,b'ascii_mode',0)
api.RimeSetOption(session,b'miro_local_context',1)

def keypress(key):
    accepted=api.RimeProcessKey(session,ord(key) if isinstance(key,str) else key,0)
    context=Context(ct.sizeof(Context)-4)
    candidates=[]
    if api.RimeGetContext(session,ct.byref(context)):
        candidates=[context.l[idx].text.decode() for idx in range(min(7,context.k))]
        api.RimeFreeContext(ct.byref(context))
    return accepted,candidates

def commit():
    value=Commit(ct.sizeof(Commit)-4)
    if not api.RimeGetCommit(session,ct.byref(value)):return ''
    text=value.text.decode()
    api.RimeFreeCommit(ct.byref(value))
    return text

def enter(code,prior=''):
    api.RimeClearComposition(session)
    commit()
    api.RimeSetProperty(session,b'miro_previous',prior.encode())
    for char in code:
        _,current=keypress(char)
    return current

cases={
    'clean':'nihao:你好 dou:都 doujiang:豆浆 jishi:即使 huiyuan:会员 xitong:系统 xuexi:学习 yijing:已经 shijian:时间 shouji:手机 xiaoxi:消息 yinyue:音乐 kaifa:开发 shoufei:收费 shanghai:上海 shanxia:山下 shangxia:上下 pinduoduo:拼多多 shangxiawen:上下文 shuru:输入 xihuan:喜欢 keyi:可以 daima:代码 yonghu:用户 xiangmu:项目',
    'typo':'pingduoduo:拼多多 shanxiawen:上下文 shenxiawen:上下文 shagnxiawen:上下文 shangxxiawen:上下文 pinnduoduo:拼多多 shurufa:输入法 shurufaa:输入法 shuurfa:输入法 shurufaangshi:输入方式 shujukuu:数据库 shujkuu:数据库 xiangmuguanlii:项目管理 jisuajni:计算机',
    'sentence':'woxiangxuedianxindongxi:我想学点新东西 woxiangzaipingduoduoshangmaidongxi:我想在拼多多上买东西 qingjieheshanxiawen:请结合上下文 wozaiyongshurufaa:我在用输入法 yujingyuyibuyiyang:语境语义不一样 meibanfa jishijiuzheng:及时纠正 jishijiuzhengleyemeiyong:即使纠正了也没用 zheyijidejiezouyoudianman:这一季的节奏有点慢',
    'mixed':'shangxw:上下文 sxiaw:上下文 sxwen:上下文 sxw:上下文 pindd:拼多多 pduod:拼多多 tishiyix:提示一下 tishiyx:提示一下 shurf:输入法 shujk:数据库 huiya:灰原哀 sdk:SDK api:API',
    'context':'结果/queshi:却是 这/queshi:确实 除此之外/haiy:还有 办完/haiy:还要 柯南/huiyuan:灰原 柯南的会员要续费/huiyuan:会员 结合/yujing:语境 暴雨/yujing:预警 发生突发/shijian:事件 付诸/shijian:实践 没办法/jishi:及时 实时/jishi:即时 结合/shenxiawen:上下文'
}

def measure():
    report={}
    for category,spec in cases.items():
        rows=[]
        for example in spec.split():
            if ':' not in example:continue
            raw,expected=example.split(':')
            prior,_,code=raw.rpartition('/')
            candidates=enter(code,prior)
            rows.append([raw,expected,candidates[:3]])
        print(category,len(rows),sum(values[:1]==[goal] for _,goal,values in rows),sum(goal in values for _,goal,values in rows),[(raw,values[:1]) for raw,goal,values in rows if values[:1]!=[goal]])
        report[category]=rows
    (root/'smart-cases.json').write_text(json.dumps(report,ensure_ascii=False,indent=1),'utf8')

def main():
    global cases
    if '--mixed-sentences' in sys.argv:
        def settings():
            enter('ni')
            value=ct.create_string_buffer(256)
            assert api.RimeGetProperty(session,b'test_config',value,len(value)) and value.value
            return value.value
        before=settings()
        for code,goal in [('zaibwchayxdbanpfsduoshaofen','在帮我查一下豆瓣评分是多少分'),
                          ('tdxinjshuyingy','推动新技术应用'),('quzhongghkong','去中国航空')]:
            items=enter(code)
            assert goal in items[:4],(code,items)
        # A plausible mixed spelling can also be a typo. Keep complete
        # short repairs at the last position of an already full page.
        for code,goal in [('yusnxuke','原许可'),('zohubianhen','周边很'),
                          ('shigugonng','是故宫'),('wwntile','问题了')]:
            items=enter(code)
            assert len(items)==7 and items[-1]==goal,(code,items)
        # The adjacent initials c and y belong to different words. The
        # primary parse must keep 尺寸 even without the secondary search.
        api.RimeSetProperty(session,b'test_elapsed',b'0.011')
        items=enter('duipingmuchicyshenme')
        assert items[0]=='对屏幕尺寸有什么',items
        assert enter('jiaqiangduisdshifeng')[0]=='加强对师德师风'
        api.RimeSetProperty(session,b'test_elapsed',b'')
        assert enter('jiudiandizsshenme')[0]=='酒店地址是什么'
        for code,goal in [('woxiangdkyx','我想打开游戏'),('woxiangxgmm','我想修改密码'),
                          ('mingtyqchifan','明天一起吃饭'),('mingtyqichifan','明天一起吃饭'),
                          ('jtwsyqchifan','今天晚上一起吃饭'),('jintwshangyiqichifan','今天晚上一起吃饭'),
                          ('jtwsyqkandianying','今天晚上一起看电影'),('zheggnengzenmeyong','这个功能怎么用')]:
            items=enter(code)
            assert goal in items[:4] and items.count(goal)==1,(code,items)
            if code in ('jtwsyqchifan','zheggnengzenmeyong'):
                assert items[0]==goal,(code,items)
                context=Context(ct.sizeof(Context)-4)
                assert api.RimeGetContext(session,ct.byref(context))
                try:
                    assert context.f.decode().replace(' ','')==code
                finally:
                    api.RimeFreeContext(ct.byref(context))
        assert enter('nintqingchuma')[0]=='你能听清楚吗'
        assert enter('wmtxyqkandianying')[0]=='我们同学一起看电影'
        for code,goal in [('yucsgongnenghe','与城市功能和'),('jiuddedzs','酒店的地址是'),
                          ('wozdnli','我知道那里')]:
            api.RimeSetProperty(session,b'test_elapsed',b'0.011')
            late=enter(code)
            api.RimeSetProperty(session,b'test_elapsed',b'')
            items=enter(code)
            assert items[0]==late[0] and goal in items[:4] and items.count(goal)==1,(code,late,items)
            if code=='yucsgongnenghe':
                assert items[:3]==late[:3] and goal==items[3],items
            else:
                # An existing Rime user phrase still has priority on the
                # next entry, but must not hide the other complete reading.
                keypress(' ')
                assert commit()==items[0]
                again=enter(code)
                assert again[0]==items[0] and goal in again[:4],(code,items,again)
        # Keep a plausible first reading. A full alternative must consume
        # every typed letter, including the two adjacent initials.
        for code,goal in [('zhuangxzyequ','装卸作业区'),('geintuijianyxia','给您推荐一下'),
                          ('tjiancaishishenm','推荐菜是什么'),('youshenmetuijc','有什么推荐菜')]:
            api.RimeSetProperty(session,b'test_elapsed',b'0.010001')
            late=enter(code)
            assert goal not in late,(code,late)
            if code=='zhuangxzyequ':
                assert late[0]=='装修专业去' and '装卸作业' in late,late
                api.RimeSetProperty(session,b'test_elapsed',b'0.010,0.013001')
                assert enter(code)==late,'A late lookup changed the page'
                for clocks in (b'0.010,0.012',b'0.009,0.013'):
                    api.RimeSetProperty(session,b'test_elapsed',clocks)
                    assert goal in enter(code)[1:3],(code,clocks)
            api.RimeSetProperty(session,b'test_elapsed',b'0.010,0.013')
            items=enter(code)
            assert items[0]==late[0] and goal in items[1:3] and items.count(goal)==1,(code,late,items)
            keypress(str(items.index(goal)+1))
            assert commit()==goal
        api.RimeSetProperty(session,b'test_elapsed',b'')
        assert enter('gongsyemshuo')[0]=='公司也没说'
        after=settings()
        assert before==after,(before,after)
        print('PASS mixed sentence alternatives, initial boundaries and complete commits')
        return
    if '--mixed-spelling' in sys.argv:
        # Verify these boundaries before any deliberate selection changes Rime's history.
        for code,goal in [('meihshuodezhongdian','美好生活的重点'),('hengxingweinifwu','很高兴为你服务')]:
            items=enter(code)
            assert items[0]==goal,(code,items)
        raw='zhaozhemchongzhixiaqu'
        reset='照这么重置下去'
        pay='照这么充值下去'
        for code in (raw,'zhaozhmchongzhixiaqu','zhaozhemchongzhixq','zhaozhemchongzxq',
                     'zhaozhemechongzhixiaqu'):
            items=enter(code)
            assert items[0]==reset and pay in items,(code,items)
            assert items.count(reset)==items.count(pay)==1
            context=Context(ct.sizeof(Context)-4)
            assert api.RimeGetContext(session,ct.byref(context))
            try:
                preedit=context.f.decode()
                assert preedit.replace(' ','')==code,preedit
                if code==raw:
                    assert preedit=='zhao zhe m chong zhi xia qu',preedit
            finally:
                api.RimeFreeContext(ct.byref(context))
            keypress(' ')
            assert commit()==reset
        for prior,goal in (('设备',reset),('余额',pay),('账户余额',pay),('密码',reset)):
            items=enter(raw,prior)
            assert items[0]==goal,(prior,items)
            other=pay if goal==reset else reset
            keypress(str(items.index(other)+1))
            assert commit()==other
        for prefix,word in [('',reset),('余额',pay)]:
            assert enter('zhaozhem',prefix)[0]=='照这么'
            keypress(' ')
            assert commit()=='照这么'
            items=enter('chongzhixiaqu',prefix+'照这么')
            assert items[0]==word[3:] and {'充值下去','重置下去'}<=set(items),items
            keypress(' ')
            assert commit()==word[3:]
        for code,goal in [('womenjtxiawuquchifan','我们今天下午去吃饭'),
                          ('zhaozhemfazhanxiaqu','照这么发展下去'),
                          ('nanzdaodianhuama','那你知道电话吗'),
                          ('baohuhezhilinl','保护和治理能力'),
                          ('zhegesrfzhendehenhaoyong','这个输入法真的很好用'),
                          ('zhaozhemshuo','照这么说')]:
            items=enter(code)
            assert items[0]==goal,(code,items)
            keypress(' ')
            assert commit()==goal
        for code,goal in [('bangwoczshebei','帮我重置设备'),('bangwoczhuafei','帮我充值话费'),
                          ('bangwohfxitong','帮我恢复系统'),('czshebei','重置设备')]:
            items=enter(code)
            assert goal in items,(code,items)
            if code=='bangwoczshebei':
                assert items[0]=='帮我操作设备',items
            keypress(str(items.index(goal)+1))
            assert commit()==goal
        print('PASS full syllables, multiple initials, competing readings and complete commits')
        return
    if '--preview-depth' in sys.argv:
        message=ct.create_string_buffer(512)
        api.RimeGetProperty(session,b'test_preview',message,len(message))
        assert message.value==b'ok',message.value
        first=enter('zhaozhemchongzhixiaqu')
        assert first[0]=='照这么重置下去'
        second=keypress(0xff56)[1]
        third=keypress(0xff56)[1]
        assert len(set(first+second+third))==21,(first,second,third)
        assert keypress(0xff55)[1]==second and keypress(0xff55)[1]==first
        print('PASS bounded first-page preview, later pages, partial input and custom settings')
        return
    if '--verified-choice' in sys.argv:
        # The same wrong key can have multiple real homophones. Only use
        # the last trusted clause, and let an explicit selection override it.
        for code,prior,word in [('jineu','点击','进入'),('jineu','赔偿','金额'),
                                ('tiuzi','证券','投资'),('chognzhi','手机话费','充值'),('chonghzi','设备','重置'),
                                ('huiffu','系统','恢复'),('huiffu','收到消息','回复'),
                                ('doujiiang','早餐','豆浆'),('shijain','突发','事件')]:
            items=enter(code,prior)
            assert items[0]==word and items.count(word)==1,(code,prior,items)
            keypress(' ')
            assert commit()==word
        api.RimeSetOption(session,b'miro_local_context',0)
        api.RimeSetOption(session,b'miro_local_context',1)
        ordinary=enter('shihi')
        items=enter('shihi','认真组织')
        assert items[0]=='实施' and '事实' in items,items
        # Only compare like-for-like menus. A missed search deadline
        # changes the original alternatives as well.
        if ordinary[:3]==items[1:4]:
            assert set(items)==set(ordinary),(ordinary,items)
        code='chognzhi'
        items=enter(code,'话费')
        assert items[0]=='充值' and '重置' in items[1:],items
        keypress(str(items.index('重置')+1))
        assert commit()=='重置'
        assert enter(code,'话费')[0]=='重置'
        assert enter(code,'余额')[0]=='充值'
        api.RimeSetOption(session,b'miro_local_context',0)
        assert enter(code,'话费')==enter(code,'设备')
        api.RimeSetOption(session,b'miro_local_context',1)
        assert enter(code,'话费。新的')==enter(code,'设备。新的')
        assert {'进入','金额','进度'} <= set(enter('jineu'))
        for code,goal in [('youdiabhua','有电话'),('xijuipan','喜剧片'),('fnayingdui','反应堆'),
                          ('zhufangbtuie','住房补贴')]:
            items=enter(code)
            assert items[0]==goal and items.count(goal)==1,(code,items)
            keypress(' ')
            assert commit()==goal
        # Start a new field before checking the original literal order.
        # Rime also uses the just-committed words in a running field.
        api.RimeSetOption(session,b'miro_local_context',0)
        api.RimeSetOption(session,b'miro_local_context',1)
        for code,goal in [('juguang','聚光'),('xiangxun','香薰'),('shuruf','输入法'),
                          ('zhaozhem','照这么'),('cangaunde','参观的')]:
            assert enter(code)[0]==goal,code
        print('PASS verified whole-word corrections, contextual homophones and explicit overrides')
        return
    if '--repair-frequency' in sys.argv:
        # Competing repairs with the same spelling can use frequency without
        # guessing which of several possible spellings was intended.
        for code,word,alt in [('degnju','灯具','等距'),('chognzhi','充值','重置'),
                              ('chidoa','迟到','持刀')]:
            items=enter(code)
            assert items[0]==word and alt in items[1:] and items.count(word)==1,(code,items)
            keypress(' ')
            assert commit()==word
        assert {'人杰','人皆'} <= set(enter('ernjie'))
        assert {'以词害意','以辞害意'} <= set(enter('yiihaiyi'))
        assert {'传达出','传达处'} <= set(enter('chuanadchu'))
        assert enter('wenhia')[0]=='文海'
        assert enter('yyaoqiu')[0]=='也要求'
        api.RimeSetOption(session,b'miro_local_context',0)
        api.RimeSetOption(session,b'miro_local_context',1)
        assert enter('yyaoqiu')[0]=='有要求'
        assert enter('shuruf')[0]=='输入法'
        assert enter('pingug')[0]!='评估'
        print('PASS unambiguous corrected readings, homophones and live prefixes')
        return
    if '--repair-context' in sys.argv:
        # The full compound is in the public dictionary. Merely seeing
        # the same characters without confirmed readings is insufficient.
        code='shijain'
        api.RimeSetProperty(session,b'miro_preceding',b'')
        plain=enter(code,'历史')
        assert plain[0]!='事件' and '事件' in plain,plain
        api.RimeSetProperty(session,b'miro_preceding','lishi:另一|'.encode())
        assert enter(code,'历史')[0]!='事件'
        api.RimeSetProperty(session,b'miro_preceding','qishi:历史|'.encode())
        assert enter(code,'历史')[0]!='事件'
        for left,before,bad,target in [('lishi','历史',code,'事件'),('renmin','人民','yiyyuan','医院'),
                                       ('shuru','输入','shouuji','手机'),('qinghua','清华','daxe','大学')]:
            items=enter(left)
            pos=items.index(before)
            keypress(' ' if not pos else str(pos+1))
            assert commit()==before
            items=enter(bad,before)
            assert items[0]==target and items.count(target)==1,(before,bad,items)
            keypress(' ')
            assert commit()==target
        api.RimeSetProperty(session,b'miro_preceding','renmin:人民|'.encode())
        assert enter('yiyan','人民')[0]=='一眼'
        assert enter('yiyuann','人民')[0]=='医院内'
        print('PASS confirmed compound readings, unmatched history and intact spelling')
        return
    if '--compound-tail' in sys.argv:
        for left,word,raw,goal in [('zhongguo','中国','sizhi','地质'),('beijing','北京','zicheng','西城'),
                                   ('jiaoxue','教学','shijiang',None)]:
            api.RimeSetOption(session,b'miro_local_context',0)
            api.RimeSetOption(session,b'miro_local_context',1)
            items=enter(left)
            keypress(str(items.index(word)+1))
            assert commit()==word
            saved=ct.create_string_buffer(512)
            assert api.RimeGetProperty(session,b'miro_preceding',saved,len(saved))
            api.RimeSetProperty(session,b'miro_preceding',b'')
            plain=enter(raw,word)
            assert goal not in plain and len(plain)==7,(raw,plain)
            api.RimeSetProperty(session,b'miro_preceding',saved.value)
            items=enter(raw,word)
            if goal is None:
                # Both 教学时间 and 教学实践 support the same repair.
                assert items==plain and not {'时间','实践'}.intersection(items),items
                continue
            assert items[:3]==plain[:3] and items[-1]==goal,(raw,plain,items)
            if word=='中国':
                second=keypress(0xff56)[1]
                assert plain[-1] in second and goal not in second,second
                assert keypress(0xff55)[1]==items
            keypress('7')
            assert commit()==goal
        def choose(left,before,raw,word,tail=''):
            api.RimeSetOption(session,b'miro_local_context',0)
            api.RimeSetOption(session,b'miro_local_context',1)
            if left:
                items=enter(left)
                assert before in items,(left,items)
                pos=items.index(before)
                keypress(str(pos+1) if pos else ' ')
                assert commit()==before
            items=enter(raw,before)
            assert items.count(word)==1,(before,raw,items)
            pos=items.index(word)
            _,rest=keypress(str(pos+1) if pos else ' ')
            actual=commit()
            if tail:
                assert not actual and rest,(before,raw,actual,rest)
                context=Context(ct.sizeof(Context)-4)
                assert api.RimeGetContext(session,ct.byref(context))
                try:
                    assert context.f and context.f.decode().replace(' ','')==word+tail,(raw,context.f)
                finally:api.RimeFreeContext(ct.byref(context))
            else:
                assert actual==word,(before,raw,items,actual,rest)
        choose('lianhe','联合','gogguan','攻关')
        choose('dangwei','党委','weiyuna','委员')
        choose('xiaoshou','销售','renyuna','人员')
        choose('sixiang','思想','guandiann','观点')
        choose('baoming','报名','didiann','地点')
        choose('yixue','医学','xinlixuen','心理学','n')
        choose('zhuyao','主要','nongchanpinx','农产品','x')
        choose('shenzhen','深圳','fangdichanj','房地产','j')
        choose('wangluo','网络','shiping','视频')
        choose('wangluo','网络',"shipin'g",'视频','g')
        choose('kaotian','靠天','chifanb','吃饭','b')
        choose('laodong','劳动','yonggongf','用工','f')
        choose('shiwan','十万','baqianlia','八千里','a')
        choose('','','shurufaa','输入法','a')
        for word in ('输入法','输入法啊'):
            api.RimeSetOption(session,b'miro_local_context',0)
            api.RimeSetOption(session,b'miro_local_context',1)
            items=enter('shurufaa','请切换')
            assert items[0]=='输入法' and '输入法啊' in items,items
            keypress(' ' if word==items[0] else str(items.index(word)+1))
            assert commit()==word
        choose('guanxi','关系','wangluoa','网络','a')
        choose('shouji','手机','haomaa','号码','a')
        choose('renmin','人民','yiyuann','医院','n')
        choose('guoji','国际','zhimingg','知名','g')
        for letter in 'ongsi':
            _,items=keypress(letter)
        assert '公司' in items,items
        keypress(str(items.index('公司')+1))
        assert commit()=='知名公司'
        choose('guoji','国际',"zhiming'g",'知名','g')
        choose('','','pinghengg','平衡','g')
        choose('','','shuruf','输入','f')
        choose('','','nihaoma','你好','ma')
        choose('jiaotong','交通','anqan','安全')
        choose('zhidu','制度','chuangxn','创新')
        choose('min','民','fadain','法典')
        choose('yimian','以免','wangluoa','网络','a')
        api.RimeSetOption(session,b'miro_local_context',0)
        api.RimeSetOption(session,b'miro_local_context',1)
        for _ in range(3):
            items=enter('shi')
            keypress(str(items.index('是')+1))
            assert commit()=='是'
        items=enter('wangluo')
        keypress(str(items.index('网络')+1))
        assert commit()=='网络'
        items=enter('shiping','网络')
        assert '视频' in items and items[0]=='时评',items
        if '是' not in items:
            assert '是' in keypress(0xff56)[1],'Keep the learned partial on a later page'
        print('PASS verified repairs and remaining syllables across a confirmed split')
        return
    if '--repair-span' in sys.argv:
        for code,goal in [('jishuzhaii','技术债'),('yanbii','言毕'),('liubinjjie','柳斌杰'),
                          ('gongxueyyi','工学椅'),('chongzhii','充值'),('quwi','区位')]:
            items=enter(code)
            assert items.count(goal)==1,(code,items)
            index=items.index(goal)
            _,rest=keypress(str(index+1) if index else ' ')
            assert commit()==goal,(code,items,rest)
        for correct,wrong,goal in [('dizhi','dizhii','地址'),('zhineng','zhinwng','智能'),
                                  ('zhishi','zhsihi','知识'),('yizhi','yzihi','一致')]:
            items=enter(correct)
            pos=items.index(goal)
            keypress(' ' if pos==0 else str(pos+1))
            assert commit()==goal
            items=enter(wrong)
            pos=items.index(goal)
            _,rest=keypress(' ' if pos==0 else str(pos+1))
            assert commit()==goal,(wrong,items,rest)
        for code,prefix,tail in [('nihaoma','你好','吗'),('shuruf','输入','法'),
                                 ('pinghengg','平衡','感')]:
            items=enter(code)
            _,rest=keypress(str(items.index(prefix)+1))
            assert not commit() and tail in rest,(code,rest)
        print('PASS repeated keys in the last syllable and intentional partial commits')
        return
    if '--verified-fragments' in sys.argv:
        alternatives=enter('cangaunde')
        assert alternatives[0]=='参观的' and '餐馆的' in alternatives[1:],alternatives
        for raw,word in [('jiuddianma','酒店吗'),('dizhisgi','地址是'),('niqugyo','你去过'),
                         ('mepniaoshi','门票是'),('danhuama','电话吗')]:
            items=enter(raw)
            assert word in items[1:] and items.count(word)==1,(raw,word,items)
            keypress(str(items.index(word)+1))
            assert commit()==word
        assert not (root/'miro_choices.stats').exists(),'A temporary combination became a correction vote'
        print('PASS verified fragments, exact commit and no correction learning')
        return
    if '--indexed' in sys.argv:
        for raw,goal in [('xiaqou','校区'),('yunqei','运维')]:
            items=enter(raw,'我想去')
            assert goal in items[1:],(raw,items)
            keypress(str(items.index(goal)+1))
            assert commit()==goal
            again=enter(raw,'我想去')
            assert again[0]==goal,(raw,again)
            assert enter(raw,'不同的前文')[0]!=goal
        api.RimeSetOption(session,b'miro_local_context',0)
        api.RimeSetOption(session,b'miro_local_context',1)
        assert '牙签肉' in enter('yaianrou','想吃')[:3]
        assert enter('xxiinde')[0]=='细心的'
        assert '清迈' in enter('qingmia')
        items=enter('biyexiaoypu')
        keypress(str(items.index('毕业校友')+1))
        assert commit()=='毕业校友',items
        assert enter('suuidong')[0]=='隧洞'
        for code,goal in [('diianmen','地安门'),('yunqei','运维'),('jdiiandao','几点到'),
                          ('cuin','促进'),('shenqibg','申请'),('xiaqou','校区')]:
            items=enter(code)
            assert goal in items and len(items)==len(set(items)),(code,goal,items)
            keypress(str(items.index(goal)+1))
            assert commit()==goal,(code,items)
        for code,literal,extra in [('juguang','聚光','激光'),('xiangxun','香薰','乡村')]:
            items=enter(code)
            assert items[0]==literal and extra in items[1:],(code,items)
            keypress(str(items.index(extra)+1))
            assert commit()==extra
        print('PASS indexed repairs for repeats, neighbours, omitted letters, transpositions and literal protection')
        return
    if '--public-head' in sys.argv:
        for code,word,raw,goal in [('yunqian','孕前','jian','检'),('chengguo','成果','shen','申'),
                                   ('zhege','这个','jing','景')]:
            api.RimeSetOption(session,b'miro_local_context',0)
            api.RimeSetOption(session,b'miro_local_context',1)
            assert goal not in enter(raw,word),'Cannot use unconfirmed text'
            items=enter(code)
            keypress(str(items.index(word)+1))
            assert commit()==word
            assert goal not in enter(raw,word+'。')
            assert goal not in enter(raw,'其他')
            items=enter(raw,word)
            assert items.count(goal)==1 and items[-1]==goal,(word,raw,items)
            if goal=='检':
                keypress(str(len(items)))
                assert commit()==goal
        api.RimeSetOption(session,b'miro_local_context',0)
        api.RimeSetOption(session,b'miro_local_context',1)
        items=enter('yangzhou')
        keypress(str(items.index('扬州')+1))
        assert commit()=='扬州'
        items=enter('chaofah','扬州')
        assert items[0]!='炒饭' and '炒饭' in items,items
        keypress(str(items.index('炒饭')+1))
        assert commit()=='炒饭',items
        print('PASS public continuation heads, trusted prefix and complete single commit')
        return
    if '--recall' in sys.argv:
        def after(code,left,raw):
            api.RimeSetOption(session,b'miro_local_context',0)
            api.RimeSetOption(session,b'miro_local_context',1)
            words=enter(code)
            assert left in words,(code,words)
            keypress(str(words.index(left)+1))
            assert commit()==left
            return enter(raw,left)

        assert '辑' not in enter('ji','专'), 'Do not invent a confirmed chunk'
        other={prior:enter('ji',prior) for prior in ('别的前文','专。')}
        assert all('辑' not in menu for menu in other.values())
        items=after('zhuan','专','ji')
        assert items[:3]==['级','集','几'] and items[3:].count('辑')==1,items
        keypress(str(items.index('辑')+1))
        assert commit()=='辑'
        assert enter('ji','专')[0]=='辑','Remember an explicit selection even outside the old page'
        assert enter('ji','专。')[0]!='辑'
        assert enter('ji','别的前文')[0]!='辑'
        items=after('zhuan','专','ji')
        assert items[0]!='辑','Reset the temporary choice on a focus change'
        assert '辑' not in enter('j','专')
        for prior,menu in other.items():
            assert enter('ji',prior)==menu[:6]+['辑'],'A confirmed single may only fill the last slot'
        api.RimeSetOption(session,b'miro_local_context',0)
        assert '辑' not in enter('ji','专')
        for code,left,raw,word in [('gao','高','zhi','质'),('xi','喜','ju','剧'),
                                   ('zunzhao','遵照','zhi','执')]:
            items=after(code,left,raw)
            assert word in items and len(items)<=7 and items.count(word)==1,(left,raw,items)
            keypress(str(items.index(word)+1))
            assert commit()==word
        items=after('weisheng','卫生','ji')
        assert '机' in items,'Keep another valid continuation in the last slot'
        items=after('zhong','中','shi')
        assert items==list('是事时实十师式'),items
        assert '使' in keypress(0xff56)[1]
        def seed(code,words):
            for text in words:
                api.RimeSetOption(session,b'miro_local_context',0)
                api.RimeSetOption(session,b'miro_local_context',1)
                menu=enter(code)
                for _ in range(4):
                    if text in menu:break
                    menu=keypress(0xff56)[1]
                assert text in menu,(text,menu)
                keypress(str(menu.index(text)+1))
                assert commit()==text
        seed('xiao','校效')
        before=enter('xiao')
        assert before[-1]=='消',before
        menu=after('quebao','确保','fangche')
        keypress(str(menu.index('房车')+1))
        assert commit()=='房车'
        assert enter('xiao','确保房车')==before,'A weak overlap displaced a common character'
        seed('jian','健荐见间件'*2)
        before=enter('jian')
        assert before[-2:]==['荐','健'] and '建' not in before,before
        items=after('gou','构','jian')
        assert items==before[:4]+before[-2:]+['建'],items
        assert before[4] in keypress(0xff56)[1]
        seed('jing','井京')
        for i in range(2):
            if i:
                assert after('bei','北','jing')[0]=='京'
                keypress(' ')
                assert commit()=='京'
            items=after('fujin','附近','you')
            keypress(str(items.index('有')+1))
            assert commit()=='有'
            items=enter('naxie','附近有')
            keypress(str(items.index('哪些')+1))
            assert commit()=='哪些'
            assert enter('jing','附近有哪些')[0]=='景'
            keypress(' ')
            assert commit()=='景'
        assert after('zhege','这个','jing')[-1]=='景','A matching public hint hid a repeated character'
        seed('xiang','响像乡相想向')
        before=after('fuwu','服务','xiang')
        assert '项目' in before and '项' not in before
        assert after('ruanjian','软件','xiang')[-1]=='项'
        keypress('7')
        assert commit()=='项'
        assert after('fuwu','服务','xiang')==before[:6]+['项'],'The prediction hid its confirmed first syllable'
        keypress('7')
        assert commit()=='项'
        seed('shi','适十实市时事是')
        def continuation(first,left,expected):
            items=after(first,left,'lao' if expected=='师' else 'zhong')
            part='老' if expected=='师' else '中'
            keypress(str(items.index(part)+1))
            assert commit()==part
            return enter('shi',left+part)
        for code,left,goal in [('dangqian','当前','式'),('shouke','授课','师')]:
            page=continuation(code,left,goal)
            assert goal==page[-1] and goal not in page[:3],(left,page)
            assert '适' in keypress(0xff56)[1]
            assert continuation(code,left,goal)==page
            keypress('7')
            assert commit()==goal
        print('PASS exact single-character recall after a confirmed segment')
        return
    if '--continuation' in sys.argv:
        def property_value(name):
            value=ct.create_string_buffer(1024)
            api.RimeGetProperty(session,name.encode(),value,len(value))
            return value.value.decode()

        # The native service appends the actual commit before the next key.
        def start(code,expected,fresh=True):
            if fresh:
                api.RimeSetOption(session,b'miro_local_context',0)
                api.RimeSetOption(session,b'miro_local_context',1)
            assert enter(code)[0]==expected
            _,menu=keypress(' ')
            actual=commit()
            assert actual==expected
            api.RimeSetProperty(session,b'miro_previous',actual.encode())
            return menu

        def type_keys(raw):
            for key in raw:
                _,items=keypress(key)
                assert not commit(),raw
            return items

        if '--prediction-off' in sys.argv:
            assert not start('shurufa','输入法')
            assert '设置' not in keypress('s')[1]
            assert not property_value('miro_prefix')
            assert not start('wangluo','网络')
            keypress('a')
            assert '安全' not in keypress('n')[1]
            print('PASS next-word predictions disabled for popup and typed prefixes')
            return
        for code,left,prefix,right,reading in [('shurufa','输入法','sh','设置','shezhi'),
                                               ('xianka','显卡','qu','驱动','qudong'),
                                               ('dashuju','大数据','fen','分析','fenxi')]:
            assert right in start(code,left)
            for key in prefix:
                _,items=keypress(key)
                assert items.count(right)==1,(left,key,items)
                assert not commit()
            _,remaining=keypress(str(items.index(right)+1))
            assert commit()==right and not remaining,(right,remaining)
            saved=property_value('miro_preceding')
            assert saved.endswith(reading+':'+right+'|'),(right,saved)
        assert not (root/'miro_choices.stats').exists(),'A prediction was recorded as a misspelling'
        for code,left,raw,word in [('wangluo','网络','an','安全'),('pingmu','屏幕','ch','尺寸')]:
            assert not start(code,left)
            assert word not in keypress(raw[0])[1]
            _,items=keypress(raw[1])
            assert word in items[1:] and len(items)<=7,(left,items)
            keypress(str(items.index(word)+1))
            assert commit()==word
        start('wangluo','网络')
        keypress(0xff51) # Move the caret without typing.
        keypress('a')
        assert '安全' not in keypress('n')[1]
        start('pingmu','屏幕')
        items=type_keys('chi')
        assert items[0]=='尺寸' and '吃' in items,items
        items=type_keys('fan')
        assert items[0]=='吃饭' and '尺寸' not in items,items
        for mouse in (False,True):
            assert start('dashuju','大数据')[0]=='分析'
            if mouse:
                api.RimeSetProperty(session,b'miro_mouse_select',b'1')
                assert api.RimeSelectCandidateOnCurrentPage(session,0)
                api.RimeSetProperty(session,b'miro_mouse_select',b'')
            assert not keypress(0xff60 if mouse else '1')[1]
            assert commit()=='分析'
            api.RimeSetProperty(session,b'miro_previous','大数据分析'.encode())
            assert '报告' not in keypress('b')[1]
            assert '报告' in keypress('a')[1],mouse
            assert property_value('miro_preceding').endswith('fenxi:分析|')
        start('shurufa','输入法')
        for key in 'sh':
            items=keypress(key)[1]
            assert items[0]=='是' and '设置' in items
        items=keypress('e')[1]
        assert items[0]=='设置' and '设' in items,items
        keypress(' ')
        assert commit()=='设置'
        for raw,goal in [('sz','设置'),('hxk','候选框')]:
            start('shurufa','输入法')
            items=type_keys(raw)
            assert items.count(goal)==1,(raw,items)
            keypress(str(items.index(goal)+1))
            assert commit()==goal
        if '--learning-off' not in sys.argv:
            assert start('shurufa','输入法',fresh=False)[0]=='候选框'
            items=type_keys('hxk')
            assert '候选框' in items,items
        start('shurufa','输入法')
        keypress('s')
        assert keypress('h')[1][1]=='设置'
        keypress(0xff54) # Down
        keypress(' ')
        assert commit()=='设置'
        assert property_value('miro_preceding').endswith('shezhi:设置|')
        if '--learning-off' not in sys.argv:
            start('shurufa','输入法')
            items=type_keys('she')
            keypress(str(items.index('设')+1))
            assert commit()=='设'
            start('shurufa','输入法',fresh=False)
            items=type_keys('she')
            assert items[0]=='设',items
        start('jintian','今天')
        items=type_keys('xia')
        assert items[0]=='下' and '下午' in items,items
        start('woxiang','我想')
        items=type_keys('shi')
        assert items[0]=='是' and '试试' in items,items
        start('shurufa','输入法')
        items=type_keys('shengyin')
        assert items[0]=='声音' and '设置' not in items,items
        for code,left in [('shurufa','输入法'),('younaxie','有哪些')]:
            start(code,left)
            keypress('j')
            assert not property_value('miro_prefix'),left
        assert '水器' in start('dianre','电热')
        items=type_keys('shuiqi')
        assert '水器' in items and '水汽' in items,items
        keypress(str(items.index('水器')+1))
        assert commit()=='水器'
        for code,word,raw,goal in [('zhongguo','中国','kexue','科学'),
                                    ('renli','人力','ziyuan','资源')]:
            start(code,word)
            items=type_keys(raw)
            assert items[0]==goal,(word,items)
        assert '公司' in start('shangshi','上市')
        assert '公司' in keypress('g')[1]
        assert '公司' in keypress('o')[1]
        if '--learning-off' not in sys.argv:
            choices=enter('huifu','系统')
            keypress(str(choices.index('回复')+1))
            assert commit()=='回复'
            assert start('xitong','系统',fresh=False)[0]=='回复'
            assert '回复' in keypress('h')[1]
            assert 'hui.fu:回复|' in property_value('miro_prefix')
            assert '回复' in keypress('u')[1]
        start('shurufa','输入法')
        assert '设置' in keypress('s')[1]
        assert '设置' in keypress('h')[1]
        assert '设置' not in keypress('i')[1]
        assert '设置' in keypress(0xff08)[1]
        api.RimeSetProperty(session,b'miro_previous','其他'.encode())
        assert '设置' not in keypress('e')[1],'Prediction survived a changed context'
        for cancel in (0xff1b,0xff08):
            start('shurufa','输入法')
            keypress('s')
            keypress(cancel)
            assert '设置' not in keypress('s')[1]
        start('shurufa','输入法')
        api.RimeClearComposition(session)
        assert '设置' not in keypress('s')[1],'Host dismissed the pending suggestions'
        start('shurufa','输入法')
        keypress('s')
        api.RimeSetOption(session,b'miro_local_context',0)
        assert not property_value('miro_prefix')
        assert '设置' not in keypress('h')[1]
        print('PASS post-commit predictions remain selectable through matching prefixes')
        return
    if '--personal' in sys.argv:
        assert root.parent.name.startswith('Miro-Test-case-')
        words=root/'miro_words.tsv'
        assert enter('miroab')[0]=='首份'
        enter('x')
        reused=ct.create_string_buffer(8)
        assert api.RimeGetProperty(session,b'test_reused',reused,len(reused))
        assert reused.value==b'1','Unchanged personal words were parsed again'
        words.write_text('最新\tmiroab\t100\n','utf8')
        assert enter('miroab')[0]=='最新'
        words.write_text('','utf8')
        assert '最新' not in enter('miroab')
        print('PASS personal phrase reuse, equal-size replace, empty list')
        return
    if '--relearn' in sys.argv:
        def rewrite(bad,good,word,prior,interrupt=None):
            items=enter(bad,prior)
            start=len(os.path.commonprefix((bad,good)))
            for _ in bad[start:]:
                _,items=keypress(0xff08)
            if interrupt=='move':
                keypress(0xff51)
                keypress(0xff53)
            elif interrupt=='field':
                api.RimeSetOption(session,b'miro_local_context',0)
                api.RimeSetOption(session,b'miro_local_context',1)
            for ch in good[start:]:
                _,items=keypress(ch)
            if interrupt=='refresh':
                api.RimeSetProperty(session,b'miro_refresh',b'1')
                _,items=keypress(0xffcd)
            assert word in items,(good,items)
            n=items.index(word)
            keypress(str(n+1) if n else ' ')
            assert commit()==word

        if '--learning-off' in sys.argv:
            rewrite('dyoqian','duoqian','多钱','酒店房费')
            assert enter('dyoqian','酒店房费')[0]!='多钱'
            print('PASS disabled spelling memory')
            return
        for bad,good,word,prior in [('dyoqian','duoqian','多钱','酒店房费'),
                                    ('gonngji','gongji','供给','增加'),
                                    ('suibin','suibian','随便','一般人能'),
                                    ('bianzhibne','bianzhiben','编制本','原稿')]:
            rewrite(bad,good,word,prior)
            items=enter(bad,prior)
            assert items[0]==word and items.count(word)==1,(bad,items)
            keypress(' ')
            assert commit()==word,('unconsumed letters',bad)
            readings=ct.create_string_buffer(512)
            api.RimeGetProperty(session,b'miro_preceding',readings,len(readings))
            assert readings.value.decode().endswith(f'{good}:{word}|'),(bad,readings.value.decode())
            assert enter(bad,prior)[0]==word
        assert enter('suibin','黑龙江')[0]!='随便'
        # A later manual selection of the original reading supersedes the repair.
        items=enter('suibin','一般人能')
        assert items[0]=='随便' and '绥滨' in items
        keypress(str(items.index('绥滨')+1))
        assert commit()=='绥滨'
        assert enter('suibin','一般人能')[0]=='绥滨'
        api.RimeSetOption(session,b'miro_local_context',0)
        api.RimeSetOption(session,b'miro_local_context',1)
        assert enter('dyoqian','酒店房费')[0]!='多钱'
        rewrite('shang','shan','山','登顶')
        assert enter('shang','登顶')[0]!='山', 'Trimming g is also an ordinary edit'
        rewrite('api','ali','阿里','腾讯')
        assert enter('api','腾讯')[0]=='API', 'Do not replace a configured acronym'
        for boundary in ('move','field'):
            rewrite('dyoqian','duoqian','多钱','酒店价格',boundary)
            assert enter('dyoqian','酒店价格')[0]!='多钱',boundary
        rewrite('dyoqian','duoqian','多钱','酒店价格','refresh')
        assert enter('dyoqian','酒店价格')[0]=='多钱', 'Scorer refresh interrupted a correction'
        enter('suibin','取消测试')
        keypress(0xff08)
        keypress(0xff1b)
        enter('suibian','取消测试')
        keypress(' ')
        assert commit()=='随便'
        assert enter('suibin','取消测试')[0]!='随便'
        print('PASS edited spelling, same-context recall, whole commit, changed field and cancellation')
        return
    if '--repair-commit' in sys.argv:
        # A complete final syllable can break a near tie. Do not lose
        # either reading when there is no such evidence.
        assert enter('zhwnshi')[:1]==['真是']
        assert {'进入','金额'} <= set(enter('jineu'))
        assert enter('sanweituxian')[:1]==['三维图像']
        for raw,word in [('dittie','地铁'),('toruu','投入'),('busgu','部署'),
                         ('haokna','好看'),('shuiliffang','水立方'),('mianxxiang','面向'),
                         ('cahngpian','唱片'),('xixning','新型'),('cahngjiang','长江'),('diaanxing','典型')]:
            api.RimeSetOption(session,b'miro_local_context',0)
            api.RimeSetOption(session,b'miro_local_context',1)
            items=enter(raw)
            assert word in items,(raw,items)
            index=items.index(word)
            _,remaining=keypress(str(index+1) if index else ' ')
            assert commit()==word,(raw,items,remaining)
            ctx=Context(ct.sizeof(Context)-4)
            assert api.RimeGetContext(session,ct.byref(ctx))
            try:
                assert (ctx.f or b'').strip() in (b'',b'~'),(raw,ctx.f)
            finally:
                api.RimeFreeContext(ct.byref(ctx))
        for raw,prefix,rest in [('nihaoma','你好','吗'),('shuruf','输入','法')]:
            items=enter(raw)
            _,remaining=keypress(str(items.index(prefix)+1))
            assert not commit() and rest in remaining,(raw,remaining)
        for raw,prefix,rest in [('jijuffazhan','集聚','发展'),('jijuffazhan','几句','发展'),
                                ('gaoxiaodeuha','搞笑','的话')]:
            api.RimeSetOption(session,b'miro_local_context',0)
            api.RimeSetOption(session,b'miro_local_context',1)
            items=enter(raw)
            _,remaining=keypress(str(items.index(prefix)+1))
            assert not commit() and remaining[:1]==[rest],(raw,prefix,remaining)
            keypress(' ')
            assert commit()==prefix+rest,(raw,prefix)
        print('PASS correction consumes all mistyped keys, intentional prefix selection preserves the rest')
        return
    if '--repair-order' in sys.argv:
        for raw,expected in [('shwnme','什么'),('xinnxi','信息'),('haokna','好看'),
                             ('jijuffazhan','集聚发展'),('xiangcnuzhenxing','乡村振兴')]:
            items=enter(raw)
            assert items[:1]==[expected] and len(items)>1,(raw,items)
            keypress(' ')
            assert commit()==expected
        api.RimeSetOption(session,b'miro_local_context',0)
        api.RimeSetOption(session,b'miro_local_context',1)
        for raw,expected in [('mdidi','目的地'),('zouchqu','走出去'),('nidei','你得'),
                             ('shuruf','输入法'),('zdj','战斗机')]:
            items=enter(raw)
            assert items[:1]==[expected],(raw,items)
        assert '香酥鸭' in enter('xiangsy')
        for prior,raw,goal in [('请结合','shanxiawen','上下文'),('请切换','shurufaa','输入法'),
                               ('请参考','shangxiwaen','上下文')]:
            items=enter(raw,prior)
            assert items[:1]==[goal],(raw,items)
        print('PASS unique corrections, ambiguous readings, abbreviations and strong cues')
        return
    if '--unmarked' in sys.argv:
        # These errors are also legal syllable sequences. Preserve the
        # literal interpretation and make the correction selectable.
        for raw,target in [('goutonglanluo','沟通联络'),('dongzuolixing','动作类型'),
                           ('pieyuyipi','培育一批'),('shengtaihunajingbu','生态环境部')]:
            items=enter(raw)
            assert target in items[1:] and items.count(target)==1,(raw,items)
            keypress(str(items.index(target)+1))
            assert commit()==target
            api.RimeSetOption(session,b'miro_local_context',0)
            api.RimeSetOption(session,b'miro_local_context',1)
        missing=[]
        for raw,target in [('meilanfangdajuuyan','梅兰芳大剧院'),('zsihennuli','自身努力'),
                           ('tonfyifuwu','统一服务'),('jijuffazhan','集聚发展'),
                           ('gaoxiaodeuha','搞笑的话'),('ixetongjizhi','协同机制')]:
            values=enter(raw)
            if target not in values:
                missing.append((raw,values[:3]))
                continue
            idx=values.index(target)
            keypress(str(idx+1) if idx else ' ')
            assert commit()==target
        assert not missing,missing
        print('PASS unmarked public words after missing, swapped, doubled and neighbouring keys')
        return
    if '--short-repair' in sys.argv:
        # A bad initial must be recoverable even if the base menu is empty.
        cases_short=[('ianying','电影'),('iushi','就是'),('uhida','回答'),
                     ('jaige','价格'),('jineu','进入'),('tiuzi','投资'),
                     ('xhenghe','整合'),('chiu','持续')]
        missed=[]
        for raw,word in cases_short:
            items=enter(raw)
            if word not in items:
                missed.append((raw,word,items[:3]))
                continue
            index=items.index(word)
            keypress(' ' if not index else str(index+1))
            assert commit()==word,(raw,word)
        assert not missed,missed
        for raw,word in [('shuru','输入'),('jiage','价格'),('daka','打卡'),('xianz','现在')]:
            assert enter(raw)[0]==word,raw
        print('PASS bad initials, omitted, swapped and neighbouring letters, literal readings and Space')
        return
    if '--tail' in sys.argv:
        # Same abbreviated reading, different evidence. Without matching
        # commits, Rime must still allow choosing only the prefix.
        for prior,proof in [('',''),('一般情况','yibanqingkuang:一般情况|'),
                            ('室内保持','shineibaochi:室内保持|'),('无关前文','zijidele:自己得了|'),
                            ('我的父亲怀疑自己得了','zijidele:自己得了|dele:得了|')]:
            api.RimeSetProperty(session,b'miro_preceding',proof.encode())
            items=enter('tongfe',prior)
            assert '痛风' in items and '通风' in items,items
            _,remaining=keypress(str(items.index('痛风')+1))
            actual=commit()
            if prior.endswith('得了'):
                assert actual=='痛风' and '饿' not in remaining,(actual,remaining)
            else:
                assert not actual and '饿' in remaining,(actual,remaining)
        api.RimeSetProperty(session,b'miro_preceding','qingkaichuang:请开窗|kaichuang:开窗|'.encode())
        items=enter('tongfe','请开窗')
        keypress(str(items.index('通风')+1))
        assert commit()=='通风',items
        api.RimeSetProperty(session,b'miro_preceding',b'')
        for raw,literal,ending in [('pinyi','拼一','拼音'),('ruanjia','软甲','软件'),
                                   ('douzhen','斗阵','斗争'),('baoba','爆吧','宝宝')]:
            items=enter(raw)
            assert items[:1]==[literal] and ending in items[1:],(raw,items)
        assert '噬骨' in enter('shigu')
        probes=[
            ('pinyin','拼音','shuru','输入法','输入'),
            ('piny','拼音','shuru','输入法','输入'),
            ('pinyi','拼音','shuru','输入法','输入'),
            ('pinyiin','拼音','shuru','输入法','输入'),
            ('ruanjian','软件','gengxi','更新','更细'),
            ('ruanjia','软件','gengxi','更新','更细'),
            ('ruanjina','软件','gengxi','更新','更细'),
            ('bianyi','编译','daba','打包',None),
            ('gongjiao','公交','daba','大巴',None),
            ('zuihou','最后','pinche','拼成','拼车'),
            ('shangban','上班','daka','打卡',None),
            ('xiatian','夏天','jiaqi','假期',None),
            ('xianlu','线路','gengxi','更细',None),
            ('zhongguo','中国','guojia','国家',None),
            ('zhongguo','中国','kexue','科学',None),
            ('ruguo','如果','nimei','你没',None),
            ('nihai','你还','jide','记得',None),
        ]
        failures=[]
        for code,left,raw,desired,literal in probes:
            api.RimeSetOption(session,b'miro_local_context',0)
            api.RimeSetOption(session,b'miro_local_context',1)
            options=enter(code)
            assert left in options,(code,options)
            idx=options.index(left)
            keypress(' ' if not idx else str(idx+1))
            actual=commit()
            assert actual==left,(actual,left)
            items=enter(raw,actual)
            if not items or items[0]!=desired or literal and literal not in items[:3]:
                failures.append((left,raw,items[:3]))
        for prior,raw,word in [('','shuru','输入'),('请在这里','shuru','输入'),
                               ('拼音。','shuru','输入'),('','shuruf','输入法'),
                               ('下班一起','pinche','拼车')]:
            items=enter(raw,prior)
            if items[:1]!=[word]:failures.append((prior,raw,items[:3]))
        assert not failures,failures
        print('PASS contextual abbreviated endings, literal alternatives, neutral and competing readings')
        return
    if any(arg in sys.argv for arg in ('--rank-policy','--priority','--single-context','--repair-model','--mixed-model')):
        def pool(raw, prior):
            enter(raw[:-1],prior)
            api.RimeSetProperty(session,b'miro_pool',b'')
            api.RimeSetProperty(session,b'miro_best',b'')
            items=keypress(raw[-1])[1]
            value=ct.create_string_buffer(256)
            api.RimeGetProperty(session,b'miro_pool',value,len(value))
            return items,value.value.decode()
        def refresh(request,word):
            api.RimeSetProperty(session,b'miro_best',(request+'|'+word).encode())
            api.RimeSetProperty(session,b'miro_refresh',b'1')
            return keypress(0xffcd)[1]
        def generation():
            value=ct.create_string_buffer(32)
            assert api.RimeGetProperty(session,b'test_menu',value,len(value))
            return int(value.value)
        api.RimeSetOption(session,b'miro_neural',1)
        if '--mixed-model' in sys.argv:
            code,first,second='womenyqcf','我们要求出发','我们一起吃饭'
            api.RimeSetOption(session,b'miro_neural',0)
            page,request=pool(code,'')
            assert not request and page[0]==first and second in page,(page,request)
            api.RimeSetOption(session,b'miro_neural',1)
            api.RimeSetOption(session,b'miro_local_context',0)
            assert not pool(code,'')[1]
            api.RimeSetOption(session,b'miro_local_context',1)
            pinned,request=pool('jintiantqyb','')
            assert pinned[0]=='今天安排有变化' and not request
            assert not pool('nihao','')[1] and not pool('womentongxueyiqikandianying','')[1]
            for raw,term in [('beijingqjude','北京全聚德'),('gongwfubcuo','恭王府不错')]:
                page,request=pool(raw,'')
                assert page[0]==term and (not request or request.startswith(raw+'|!')),(page,request)
            page,request=pool(code,'')
            assert request==code+'|!'+first+'|'+second,(page,request)
            assert refresh('x'+request,second)==page
            assert refresh(request,'无关答案')==page
            serial=generation()
            changed=refresh(request,second)
            assert changed[:2]==[second,first] and sorted(changed)==sorted(page),changed
            assert generation()==serial,'The model rebuilt the entire menu'
            assert refresh(request,second)==changed
            more=keypress(0xff56)[1]
            assert more and first not in more and second not in more
            assert keypress(0xff55)[1]==changed
            keypress('2')
            assert commit()==first
            print('PASS mixed model gates, protected terms, stale scores, in-place ranking and selection')
            return
        if '--repair-model' in sys.argv:
            raw='wnagfu'
            prior='最大的一座'
            items,request=pool(raw,prior)
            assert items[:2]==['往复','王府'] and request=='wnagfu|往复|王府',(items,request)
            assert refresh('wangfu|往复|王府','王府')==items
            assert refresh(request,'王府')==['王府','往复']+items[2:]
            keypress(' ')
            assert commit()=='王府'
            items,request=pool(raw,prior)
            assert refresh(request,'王府')[0]=='王府'
            keypress('2')
            assert commit()=='往复'
            items,request=pool(raw,prior)
            assert items[0]=='往复' and not request,(items,request)
            assert pool('chognzhi','设备')[0][0]=='重置'
            for code,left in [('chognzhi','余额'),('ernjie','这是'),('wenhia','这个'),
                              ('pingug','风险'),('jiuddianma','预订'),(raw,''),(raw,'去')]:
                assert not pool(code,left)[1],(code,left)
            api.RimeSetOption(session,b'miro_local_context',0)
            assert not pool(raw,'参观一座')[1]
            api.RimeSetOption(session,b'miro_local_context',1)
            api.RimeSetOption(session,b'miro_neural',0)
            items,request=pool(raw,'参观一座')
            assert items[0]=='往复' and not request,(items,request)
            print('PASS verified two-word model pool, stale score, manual choice and disabled states')
            return
        if '--single-context' in sys.argv:
            def confirmed(*parts):
                api.RimeSetOption(session,b'miro_local_context',0)
                api.RimeSetOption(session,b'miro_local_context',1)
                prior=''
                for raw,word in parts:
                    items=enter(raw,prior)
                    assert word in items,(prior,raw,word,items)
                    index=items.index(word)
                    keypress(str(index+1) if index else ' ')
                    assert commit()==word
                    prior+=word
                return prior

            # Start with a cold dictionary bucket before any other wen... lookups.
            prior=confirmed(('kexue','科学'),('wenhua','文化'))
            items,_=pool('yu',prior)
            assert items[0]=='与' and items[-1]=='娱',items
            keypress('7')
            assert commit()=='娱'
            prior=confirmed(('zuijia','最佳'))
            items,request=pool('dao',prior)
            assert '导' in items[3:7] and request.split('|')[:4]==['dao',*items[:2],'导'],(items,request)
            assert refresh(request,'导')==['导']+[x for x in items if x!='导']
            keypress(' ')
            assert commit()=='导'
            prior=confirmed(('qing','请'),('zunzhao','遵照'))
            items,request=pool('zhi',prior)
            assert items[0]=='执' and not request,(items,request)
            keypress(' ')
            assert commit()=='执'
            prior=confirmed(('fujin','附近'))
            items,request=pool('jing',prior)
            assert '景' in items[3:] and items.count('景')==1,(items,request)
            prior=confirmed(('fujin','附近'),('you','有'),('naxie','哪些'))
            items,request=pool('jing',prior)
            assert items[0]=='景' and '经' in items and not request,(items,request)
            keypress(str(items.index('经')+1))
            assert commit()=='经'
            assert pool('jing',prior)[0][0]=='经'
            prior=confirmed(('zhoubian','周边'),('you','有'),('shenme','什么'))
            assert pool('jing',prior)[0][0]=='景'
            assert pool('jing',prior+'。')[0][0]!='景'
            assert pool('jing','其他')[0][0]!='景'
            assert '景' not in enter('j',prior)[:1]
            prior=confirmed(('gongsi','公司'))
            assert pool('ye',prior)[0][0]=='也'
            prior=confirmed(('qianghua','强化'),('gao','高'))
            items,request=pool('zhi',prior)
            assert '质' in items and '质' in request.split('|')[1:],(items,request)
            assert refresh(request,'质')[0]=='质'
            prior=confirmed(('duochang','多长'))
            items,request=pool('shi',prior)
            assert items[0]=='时' and items.count('时')==1,(items,request)
            prior=confirmed(('chufa','出发'))
            items,request=pool('shi',prior)
            assert '是' in items[:3] and '时' in items,items
            prior=confirmed(('lianxi','联系'))
            items,request=pool('dian',prior)
            # 联系点 and 联系电话 are both dictionary entries. Keep the exact one.
            assert items[0]=='点' and '电' in items and not request,(items,request)
            prior=confirmed(('wangluo','网络'),('anquan','安全'))
            items,request=pool('guan',prior)
            assert '管' in items and '管' in request.split('|')[1:4] and len(request.split('|'))<=len(items)+1,(items,request)
            assert all(len(w)==1 for w in request.split('|')[1:]),request
            assert refresh(request,'管')[0]=='管'
            prior=confirmed(('zhongguo','中国'),('kexue','科学'),('jishu','技术'))
            items,request=pool('guan',prior)
            assert items[0]=='馆' and not request,(items,request)
            assert '官' in items and items.count('馆')==1
            keypress(str(items.index('官')+1))
            assert commit()=='官'
            assert pool('guan',prior)[0][0]=='官','Respect the explicit choice'
            prior=confirmed(('chengshi','城市'),('guanli','管理'))
            items,request=pool('wei',prior)
            assert items[0]=='委' and not request,(items,request)
            assert pool('wei','城市管理。')[0][0]!='委'
            assert pool('wei','别的前文')[0][0]!='委'
            prior=confirmed(('baohu','保护'))
            assert pool('he',prior)[0][0]=='和'
            for raw,left,code,goal in [('shi','是','shen','什'),('na','那','er','儿')]:
                prior=confirmed((raw,left))
                items,request=pool(code,prior)
                assert items[0]==goal and not request,(prior,code,items,request)
                assert pool(code,prior+'。')[0][0]!=goal
                assert pool(code,'其他')[0][0]!=goal
            prior=confirmed(('ni','你'),('zhidao','知道'),('juti','具体'),('dizhi','地址'))
            items,request=pool('ma',prior)
            assert items[:2]==['码','吗'] and request.startswith('ma|码|吗'),(items,request)
            assert refresh(request,'吗')[0]=='吗'
            prior=confirmed(('dizhi','地址'))
            items,request=pool('ma',prior)
            assert items[0]=='码' and not request,(items,request)
            assert not pool('ma','IP地址')[1],'A non-Han prefix does not add Chinese context'
            assert not pool('ma','刚才。地址')[1]
            prior=confirmed(('zhichi','支持'),('wenyi','文艺'))
            items,request=pool('yuan',prior)
            assert '院' in items[3:7] and request.split('|')[:4]==['yuan',*items[:2],'院'],(items,request)
            assert not {'预案','裕安'}.intersection(request.split('|'))
            assert refresh('yuan|原|远|员','员')==items,'Stale third score must not reorder the page'
            promoted=refresh(request,'院')
            assert promoted==['院']+[word for word in items if word!='院'],(items,promoted)
            keypress(' ')
            assert commit()=='院'
            prior=confirmed(('can','餐'))
            items,_=pool('guan',prior)
            assert items[0]=='馆' and '关' in items,items
            keypress(' ')
            assert commit()=='馆'
            prior=confirmed(('di','地'))
            assert pool('zhi',prior)[0][0]=='址'
            prior=confirmed(('zhuanke','专科'))
            items,_=pool('yi',prior)
            assert '医' in items and items.count('医')==1 and '医院' in items,items
            keypress(str(items.index('医')+1))
            assert commit()=='医'
            items,_=pool('yuan',prior+'医')
            assert items[0]=='院',items
            prior=confirmed(('dizhi','地址'),('zai','在'),('he','和'),('ping','平'),('li','里'),('xijie','西街'))
            items,request=pool('di',prior)
            assert items[0]=='地' and '的' in request.split('|')[1:],(items,request)
            assert refresh(request,'的')==items,'A rare reading overruled the normal pronunciation'
            keypress(str(items.index('的')+1))
            assert commit()=='的' and pool('di',prior)[0][0]=='的'
            prior=confirmed(('kanlai','看来'),('nihen','你很'))
            items,request=pool('liao',prior)
            assert '了' in request.split('|')[1:],(items,request)
            assert refresh(request,'了')[0]=='了','A confirmed word should support a less common reading'
            keypress(' ')
            assert commit()=='了'
            prior=confirmed(('nani','那你'),('dui','对'),('zhe','这'),('geren','个人'),('you','有'))
            items,request=pool('liao',prior)
            assert '了' in request.split('|')[1:],(items,request)
            assert refresh(request,'了')[0]=='了','A verified reading need not be the most frequent compound'
            prior=confirmed(('yangzhi','养殖'),('weishui','尾水'))
            before=pool('xun','其他内容')[0]
            assert '循' not in before,before
            items,_=pool('xun',prior)
            assert items==before[:-1]+['循'],(before,items)
            more=keypress(0xff56)[1]
            assert before[-1] in more and '循' not in more,more
            assert keypress(0xff55)[1]==items
            keypress('7')
            assert commit()=='循'
            prior=confirmed(('feifa','非法'),('tigong','提供'),('suozhi','所知'))
            items,_=pool('xi',prior)
            assert items[-1]=='悉' and items.count('悉')==1,items
            api.RimeSetOption(session,b'miro_local_context',0)
            assert '悉' not in pool('xi',prior)[0]
            api.RimeSetOption(session,b'miro_local_context',1)
            assert '悉' not in pool('xi',prior)[0]
            prior=confirmed(('yinwei','因为'),('zhuan','专'))
            items,request=pool('ji',prior)
            assert '辑' in items[3:] and request.split('|')[:4]==['ji',*items[:2],'辑'],(items,request)
            assert refresh(request,'辑')==['辑']+[t for t in items if t!='辑']
            prior=confirmed(('jianshe','建设'),('you','有'),('guangong','关公'))
            items,request=pool('gong',prior)
            assert '共' in items[3:] and request.split('|')[:4]==['gong',*items[:2],'共'],(items,request)
            assert refresh(request,'共')[0]=='共'
            print('PASS confirmed compounds, homophone alternatives and changed context')
            return
        if '--priority' in sys.argv:
            for raw,preferred,plain in [('hai','孩','还'),('he','合','和')]:
                assert enter(raw)[0]==preferred,raw
                api.RimeSetOption(session,b'miro_local_context',0)
                assert enter(raw)[0]==plain,raw
                api.RimeSetOption(session,b'miro_local_context',1)
            assert enter('shurufa')[0]=='输入法'
            assert '设置' in keypress(' ')[1] and commit()=='输入法'
            api.RimeSetProperty(session,b'miro_previous','输入法'.encode())
            for key in 'she':
                _,items=keypress(key)
            assert items[0]=='舍' and '设置' in items,items
            api.RimeSetProperty(session,b'miro_preceding','kexuejishu:科学技术|jishu:技术|'.encode())
            items,request=pool('guan','中国科学技术')
            assert items[0]=='关' and not request,(items,request)
            for raw,word in [('de','的'),('ni','你')]:
                items=enter(raw)
                assert items[0]==word and items.count(word)==1,(raw,items)
            items,request=pool('jingdian','周边有哪些')
            assert items[:2]==['经典','景点'] and request=='jingdian|经典|景点',(items,request)
            assert refresh(request,'景点')[:2]==['景点','经典']
            keypress('2')
            assert commit()=='经典'
            items,request=pool('jingdian','周边有哪些')
            assert items[0]=='经典' and not request,(items,request)
            assert pool('jingdian','附近有哪些')[1]=='jingdian|经典|景点'
            assert pool('jingdian','')[0][0]=='经典'
            for raw,prior,word in [('beijing','明天出差去','背景'),('shi','那就','市'),
                                   ('shijian','突发','时间'),('webview2','下载','WebView2'),
                                   ('chongzhi','密码','重置'),('chognzhi','话费','重制'),
                                   ('huiffu','系统','汇付'),('chonghzi','设备','重置'),
                                   ('shijain','突发','事件')]:
                items,request=pool(raw,prior)
                assert items[0]==word and not request,(raw,items,request)
            items,request=pool('zhineng','这次')
            assert items[0]=='智能' and request=='zhineng|智能|只能',(items,request)
            assert refresh(request,'只能')[:2]==['只能','智能']
            # The original winner must stay in the two-word comparison.
            # Only a confirmed reading can nominate the later entry.
            api.RimeSetProperty(session,b'miro_preceding','zhide:值得|'.encode())
            items,request=pool('yiqu','值得')
            assert '一去' in items[2:] and request=='yiqu|一曲|一去',(items,request)
            assert refresh('yiqu|一曲|一区','一区')==items
            assert refresh(request,'一去')==['一去']+[x for x in items if x!='一去']
            keypress(' ')
            assert commit()=='一去'
            api.RimeSetProperty(session,b'miro_preceding','zhide:值得|'.encode())
            assert pool('yiqu','其他')[1]=='yiqu|一曲|一区'
            print('PASS soft favorites and preferences, explicit choice, personal and imported pins, shortcuts')
            return
        assert not pool('zhineng','')[1]
        assert not pool('shi','一')[1], 'One-character context must not trigger reranking'
        assert not pool('chongzhi','密码')[1], 'Explicit topic must win'
        assert not pool('sh','我知道')[1], 'Incomplete syllable'
        for code,left,goal in [('shi','这个','实'),('zhineng','机器人等','智能')]:
            original,request=pool(code,left)
            assert goal in request.split('|')[2:],(original,request)
            pages=[keypress(0xff56)[1] for _ in range(2)]
            assert pool(code,left)==(original,request)
            before=generation()
            assert refresh(request,goal)==[goal]+[w for w in original if w!=goal]
            assert before==generation(),'A complete homophone rebuilt the whole menu'
            assert [keypress(0xff56)[1] for _ in range(2)]==pages
            for _ in range(2):keypress(0xff55)
            keypress(' ')
            assert commit()==goal
        original,request=pool('shiyanqu','用好自贸')
        assert '试验区' in request.split('|')[2:],(original,request)
        before=generation()
        assert refresh(request,'试验区')[0]=='试验区' and generation()>before
        original,request=pool('duoshao','这车二等座')
        assert '多烧' in request.split('|')[2:] and '多少啊' in original
        before=generation()
        changed=refresh(request,'多烧')
        assert changed[0]=='多烧' and '多少啊' not in changed and generation()>before,changed
        original,request=pool('shi','这个')
        api.RimeSetProperty(session,b'miro_span',b'shi|0:3')
        before=generation()
        refresh(request,'实')
        assert generation()>before,'An active spelling repair must rebuild the menu'
        items,request=pool('re','你知道')
        assert request.split('|')[:3]==['re','热','惹'] and 're' not in request.split('|')[1:]
        items,request=pool('ta','你知道')
        assert request.split('|')[:4]==['ta','他','她','它'],(items,request)
        assert request.split('|')[1:]==items and len(items)==7,(items,request)
        assert refresh('ta|他|她','她')==items, 'Stale pair replaced a different menu'
        assert refresh(request,'错')==items, 'Word outside the request'
        assert refresh(request,items[-1])==[items[-1],*items[:-1]]
        reordered=refresh(request,'它')
        assert reordered==[items[2],items[0],items[1],*items[3:]],reordered
        keypress('3')
        assert commit()=='她'
        items,request=pool('ta','你知道')
        assert items[0]=='她' and not request,(items,request)
        prefix=''
        for raw in ('jiqiren','deng'):
            enter(raw,prefix)
            keypress(' ')
            prefix+=commit()
        assert prefix=='机器人等',prefix
        items,request=pool('zhineng','机器人等')
        assert request=='|'.join(['zhineng']+items[:2]),(request,items)
        assert '智能' in items[:2]
        reordered=refresh(request,items[1])
        assert reordered[:2]==items[:2][::-1],reordered
        keypress(' ')
        assert commit()==reordered[0]
        api.RimeSetOption(session,b'miro_local_context',0)
        assert not pool('jingdian','附近有哪些')[1]
        print('PASS protected topic, bounded pools, stale result, disabled context, displayed and committed choice')
        return
    if '--imports' in sys.argv:
        for raw,goal in [('feilanxingzhan','绯蓝星栈'),('lanxiyunzhan','蓝汐云栈'),('huiyuan','灰原')]:
            values=enter(raw)
            print('import',raw,values[:3])
            assert values and values[0]==goal,(raw,values)
            if raw=='feilanxingzhan':assert '飞岚星站' in values,values
            keypress(' ')
            assert commit()==goal,raw
        return
    if '--stream-mode' in sys.argv:
        from streams import measure_streams
        measure_streams(root,api,session,keypress,commit,sys.argv[-1])
        sys.exit(0)
    if "--suite" in sys.argv:
        import time
        rows=json.loads(Path(__file__).with_name('suite.json').read_text('utf8'))
        assert len(rows)==653 and sum(r[0]=='holdout' for r in rows)==225
        api.RimeSetOption(session,b'miro_local_context',0)
        values=[]
        latencies=[]
        for group,code,text in rows:
            api.RimeClearComposition(session)
            for ch in code:
                start=time.perf_counter_ns()
                _,opts=keypress(ch)
                latencies.append((time.perf_counter_ns()-start)/1e6)
            values.append([group,code,text,opts[0] if opts else '',opts.index(text)+1 if text in opts else 0])
        times=sorted(latencies[20:])
        mem=(ct.c_size_t*10)()
        assert ct.windll.psapi.GetProcessMemoryInfo(ptr(-1),ct.byref(mem),80)
        stats={'variant':os.environ['MIRO_TEST_VERSION'],'weasel':bundle['weasel'],'librime':bundle['librime'],'engine_sha256':digest,'RSS_MiB':mem[2]>>20,'p50':round(times[len(times)//2],3),'p95':round(times[int(.95*len(times))],3),
               'p99':round(times[int(.99*len(times))],3)}
        for group in ('core','holdout','all'):
            part=[x for x in values if group=='all' or x[0]==group]
            stats[group]=[sum(x[4]==1 for x in part),sum(x[4]>0 for x in part),len(part)]
            stats[group+'_top3']=sum(0<x[4]<=3 for x in part)
        print(stats)
        (root/'accuracy.json').write_text(json.dumps([stats,values],ensure_ascii=False),'utf8')
        assert stats['all'][0]>=613 and stats['all_top3']>=622
        # Case-preserving exact spellings from the enabled mixed table.
        for word in ('CMake','Rust','Qwen'):
            assert enter(word.lower())[0]==word,word
        sys.exit(0)
    if "--long" in sys.argv:
        rescued=0
        for code in ['wojintianxiangqudianyingyuan','woxiangmaiyitaidiannao','woxianghuanyigeshurufa',
                     'qingbangwojianchayixiazhegechengxu','woxiangzaijialikanjingcaiyidiandedianying']:
            expected=enter(code)[0]
            at=code.index('xiang') if 'xiang' in code else code.index('jian')
            for raw in [code[:at]+code[at]+code[at:],code[:at+1]+code[at+2]+code[at+1]+code[at+3:]]:
                options=enter(raw)
                rescued+=expected in options[:3]
                print(raw,expected,options[:3])
        assert rescued>=8,rescued
        for raw in ["wojintianxxiangquddianyingyuan","wojintianxxiangqudianyingyyuan"]:
            result=enter(raw)
            print("two errors",raw,result[:3])
            assert "我今天想去电影院" in result[:3],result
        for code,expected in [('fangan','方案'),('shangxia','上下'),('nihao','你好'),('dou','都')]:
            assert expected in enter(code)[:3]
        for _ in range(5):
            enter('nihaoo')
            assert keypress(0xff08)[1][0]=='你好'
            keypress(' ')
            assert commit()=='你好'
        sys.exit(0)
    if "--local" in sys.argv:
        for raw,prior in [('nihao',''),('dou',''),('tishiyix','帮我'),('jishi','没办法'),('haiy','除此之外')]:
            visible=enter(raw,prior)
            assert visible,raw
            keypress(' ')
            assert commit()==visible[0],raw
        for _ in range(2):
            assert enter('xuexi','蓝莓')[0]=='学习'
            keypress(' ')
            assert commit()=='学习'
            assert enter('shouji','蓝莓')[0]=='手机'
            keypress(' ')
            assert commit()=='手机'
        assert enter('lanmei')[0]=='蓝莓'
        suggestions=keypress(' ')[1]
        assert {'学习','手机'}.issubset(suggestions),suggestions
        commit()
        enter('xuexi','蓝莓')
        recent=ct.create_string_buffer(128)
        assert api.RimeGetProperty(session,b'miro_recent',recent,len(recent))
        assert '学习' in recent.value.decode()
        api.RimeClearComposition(session)
        api.RimeSetOption(session,b'miro_local_context',0)
        assert not api.RimeGetProperty(session,b'miro_recent',recent,len(recent)) or not recent.value
        api.RimeSetOption(session,b'miro_local_context',1)
        enter('lanmei')
        assert '学习' not in keypress(' ')[1]
        commit()
        # Deliberate corrections of the same sound in one field must remain
        # distinguishable even though Rime itself also learns across commits.
        for _ in range(2):
            for prefix,goal in [('蓝莓','经历'),('柠檬','经理')]:
                choices=enter('jingli',prefix)
                assert goal in choices,choices
                keypress(str(choices.index(goal)+1))
                assert commit()==goal
        for prefix,goal in [('蓝莓','经历'),('柠檬','经理')]:
            assert enter('jingli',prefix)[0]==goal,(prefix,goal)
        choices=enter('huifu','系统')
        assert choices[0]=='恢复' and '回复' in choices,choices
        keypress(str(choices.index('回复')+1))
        assert commit()=='回复'
        assert enter('huifu','系统')[0]=='回复'
        assert enter('huifu','备份系统')[0]=='恢复'
        assert enter('huifu','备份')[0]=='恢复'
        assert enter('xitong')[0]=='系统'
        predicted=keypress(' ')[1]
        assert commit()=='系统' and predicted[:1]==['回复'],predicted
        assert enter('huifu','系统')[0]=='回复'
        print('PASS single manual selection, same-context prediction and different context with shared suffix')
        api.RimeSetOption(session,b'miro_local_context',0)
        api.RimeSetOption(session,b'miro_local_context',1)
        assert enter('huifu','系统')[0]=='恢复'
        api.RimeClearComposition(session)
        api.RimeSetProperty(session,b'miro_previous','蓝莓'.encode())
        keypress(0xff08)
        assert not api.RimeGetProperty(session,b'miro_previous',recent,len(recent)) or not recent.value
        print('commit order and per-focus prediction isolation OK')
        original=enter('pinchen')[0]
        revised=enter('pinchen','最后')
        assert revised[0]=='拼成' and original in revised, (original,revised)
        assert enter('pinchen','最后。')[0]==original
        assert enter('pinchen','最后，')[0]==original
        assert enter('pinchen','最后')[0]=='拼成'
        api.RimeClearComposition(session)
        api.RimeSetOption(session,b'miro_local_context',0)
        assert enter('pinchen','最后')[0]==original
        api.RimeSetOption(session,b'miro_local_context',1)
        print('short repair, original reading and context reset OK')
        raw="woxihuanxuexi"
        def click(code,offset):
            api.RimeSetProperty(session,b"miro_click",f"{code}:{offset}".encode())
            result=keypress(0xffcd)
            assert result[0] and not commit(),result
            return result[1]
        for prefix,code in [('还需要全部','chadiao'),('','chadiao'),('实时','jishi'),('没办法','jishi'),('','shangxiwaen')]:
            print(prefix,code,enter(code,prefix)[:4])
        for _ in range(12):
            for prior,expected in [('还需要全部','插掉'),('','茶调'),('演唱','茶调')]:
                values=enter("chadiao",prior)
                assert values[0]==expected and "茶调" in values, (prior,values)
        for prior,code,goal in [('办完','haiy','还要'),('实时','jishi','即时'),('没办法','jishi','及时'),
                                ('结果','queshi','却是'),('刚看完柯南','huiyuan','灰原'),
                                ('除此之外','haiy','还有'),('这','queshi','确实'),('开通','huiyuan','会员')]:
            values=enter(code,prior)
            assert values and values[0]==goal,(prior,code,values)
            keypress(' ')
            assert commit()==goal,(prior,code)
        api.RimeSetOption(session,b'miro_local_context',0)
        assert enter('chadiao','还需要全部')[0]=='茶调'
        api.RimeSetOption(session,b'miro_local_context',1)
        for pos in (0,3,len(raw)-1):
            first=enter(raw)[0]
            assert click(raw,pos)
            assert keypress(0xff1b)[1][0]==first and not commit()
        first=enter(raw)[0]
        choices=click(raw,2)
        assert choices and choices[0]!=first,choices
        surround=ct.create_string_buffer(512)
        assert api.RimeGetProperty(session,b"miro_surround",surround,len(surround))
        assert surround.value.replace(b" ",b"")==b"wo|huanxuexi",surround.value
        keypress("a")
        assert "爱" in keypress("i")[1]
        changed=keypress(" ")[1]
        assert changed[0]==first[0]+"爱"+first[2:] and not commit(),changed
        keypress(" ")
        assert commit()==changed[0]
        print("local selection and commit OK")
        sys.exit(0)
    if "--independent" in sys.argv:
        cases={
            "ordinary":"woxiangchidianxin:我想吃点心 woxiangmaidianxin:我想买点心 shanxiayouyitiaohe:山下有一条河 woyaochongzhihuiyuan:我要充值会员 kaishijishi:开始计时 zhequeshihenhao:这确实很好 jintianxiayu:今天下雨 jishihuifu:及时回复 shijianbuduo:时间不多 xingqitian:星期天 dianyingyuan:电影院 zhongguoren:中国人 jieshuyouxi:结束游戏 dakailanqiu:打开篮球 chongxinqidong:重新启动 wozaixiang:我在想",
            "errors":"woyaozaipingduoduomaishu:我要在拼多多买书 bangwofenxishanxiawen:帮我分析上下文 qinggenghuanshurufaa:请更换输入法 shurufaa:输入法 pingduoduoshang:拼多多上 shangxiwaen:上下文 shujukuu:数据库 chongxinqidogn:重新启动 kaifahuanjingg:开发环境",
            "alternate":"woqumaidianxindongxi:我去买点新东西 qingjishichuli:请及时处理 zaixian/jishi:即时 根据/yujing:语境 地震/yujing:预警 下载完/haiy:还要 开通/huiyuan:会员 原以为/queshi:却是 shangxw:上下文 yuyilj:语义理解"
        }
        measure()
        sys.exit(0)
    if "--cleared" in sys.argv:
        assert enter("shenxiawen")[0]!="上下文"
        assert not (root/"miro_choices.stats").exists() or len((root/"miro_choices.stats").read_text("utf8").splitlines())==1
        print("cleared: no learned priority")
        sys.exit(0)
    if "--reject" in sys.argv:
        assert enter("shenxiawen")[0]=="上下文"
        for repeat in range(5):
            values=enter("shenxiawen")
            assert "神下文" in values,values
            keypress(str(values.index("神下文")+1))
            assert commit()=="神下文"
        print("rejected",enter("shenxiawen")[:3])
        assert enter("shenxiawen")[0]!="上下文"
        sys.exit(0)
    measure()
    for char in ["1"," ","n",0xff1b,"9"]:
        enter("dashuju")
        accepted,options=keypress(" ")
        text=commit()
        result=keypress(char)
        chosen=commit()
        print("prediction",text,options,char,result,chosen)
        if "--verify" in sys.argv:
            assert text=="大数据" and options==["分析","平台"]
            if char=="1": assert chosen=="分析" and result[0]
            elif char in (" ","9"): assert not result[0] and not chosen
            elif char=="n": assert result[1] and not chosen
            else: assert not result[1] and not chosen
    if "--verify" in sys.argv:
        api.RimeSetOption(session,b"miro_local_context",0)
        enter("dashuju")
        assert not keypress(" ")[1]
        commit()
        api.RimeSetOption(session,b"miro_local_context",1)
        for repeat in range(3):
            values=enter("shenxiawen")
            assert "上下文" in values,values
            keypress(str(values.index("上下文")+1))
            assert commit()=="上下文"
        print("learned",enter("shenxiawen"))
        assert (root/"miro_choices.stats").exists()
        assert enter("shenxiawen")[0]=="上下文"
if __name__=="__main__":
    try: main()
    finally:
        api.RimeDestroySession(session)
        api.RimeFinalize()

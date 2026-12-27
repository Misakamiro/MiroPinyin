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

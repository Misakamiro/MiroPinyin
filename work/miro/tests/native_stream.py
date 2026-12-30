"""Replay the extracted runtime. Status windows use an unselected test desktop."""
import argparse
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from streams import SCENES, phrases


def replay(binary, lab, probe, prompts, policy, notifications=False, selection='space', favorites='', check_pairs=False):
    with tempfile.TemporaryDirectory(prefix='Miro-Test-service-') as folder:
        data, runtime = Path(folder)/'data', Path(folder)/'runtime'
        shutil.copytree(lab, data, ignore=shutil.ignore_patterns(
            '*.userdb*', 'user.yaml', 'miro_choices.stats*', '*.log'))
        if favorites:
            (data/'miro_words.tsv').write_text(favorites,'utf8')
        missing=policy=='missing'
        shutil.copytree(binary,runtime,ignore=shutil.ignore_patterns('rerank-6x256.ort') if missing else None)
        exe = runtime / probe.name
        shutil.copy2(probe, exe)
        if notifications:
            result=subprocess.run([exe],cwd=runtime,env=dict(os.environ,MIRO_STAGE_DATA=str(data),
                APPDATA=folder),capture_output=True,timeout=90,creationflags=subprocess.CREATE_NO_WINDOW)
            events=result.stdout.decode('utf8').splitlines()
            if result.returncode or not events or events[-1]!='notification failures=0':
                raise RuntimeError(f'Notification probe exited {result.returncode}: {events}')
            return dict(stats={'checks':len(events)-1},events=events)
        settings = data/'rime_ice.custom.yaml'
        config = json.loads(settings.read_text('utf8'))
        if policy in ('on','off'):
            config['patch']['miro/neural'] = policy=='on'
            settings.write_text(json.dumps(config,ensure_ascii=False),encoding='utf8')
        active = config['patch'].get('miro/neural', False)
        assert active==(policy!='off'), 'Unexpected smart-mode default'
        lines = prompts if selection!='space' else [
            ' '.join(part.split(':')[0] for part in scene.split()) for scene in prompts]
        command = [exe,'--click'] if selection=='click' else [exe]
        result = subprocess.run(command, cwd=runtime, env=dict(os.environ,MIRO_STAGE_DATA=str(data)),
                                input=('\n'.join(lines)+'\n').encode('utf8'),
                                capture_output=True, timeout=240, check=True)
        if check_pairs:
            # The service has finalized and published the pending generation.
            lines=(data/'miro_choices.stats').read_text('utf8').splitlines()[1:]
            saved=[r for line in lines if len(r:=line.split('\t'))==6 and r[5]=='专' and r[:2]==['ji','辑']]
            assert len(saved)==1 and saved[0][2:4]==['3','0'],saved
            fragments={'酒店吗','地址是','你去过','门票是','餐馆的','电话吗'}
            assert not any(row.split('\t')[1] in fragments for row in lines),'Learned a transient combination'
        records = result.stdout.decode('utf8').splitlines()
        assert records[0] == f'loaded\t{int(active)}\t{int(active and not missing)}',records[:1]
        assert records[-1].startswith('peak\t')
        _,peak,cpu_ms=records[-1].split('\t')
        assert ('  neural: true' in (data/'build/rime_ice.schema.yaml').read_text('utf8')) == active
        scenes = [[] for _ in prompts]
        times, confirms = [], []
        for row in records[1:-1]:
            idx,code,actual,us,confirm,selected,*choices = row.split('\t')
            scene = scenes[int(idx)]
            request,goal = prompts[int(idx)].split()[len(scene)].split(':')
            assert code == request and len(us.split(',')) == len(code.lstrip('!'))
            pos=choices.index(goal) if selection!='space' and goal in choices else 0
            assert int(selected)==pos and (actual==choices[pos] or (not actual and not pos)),(code,actual,choices,pos)
            times.extend(map(int,us.split(',')))
            confirms.append(int(confirm))
            scene.append(dict(raw=code,goal=goal,actual=actual,items=choices,selected=pos))
        assert all(len(seq)==len(prompt.split()) for seq,prompt in zip(scenes,prompts))
        flat = [item for seq in scenes for item in seq]
        def pct(values,p):
            return sorted(values)[math.ceil(len(values)*p)-1]/1000
        stats = dict(model=active and not missing,policy=policy,scenes=len(scenes),segments=len(flat),
                     complete=sum(all(r['actual']==r['goal'] for r in seq) for seq in scenes),
                     top1=sum(not r['selected'] and r['actual']==r['goal'] for r in flat),
                     top3=sum(r['goal'] in r['items'][:3] for r in flat),
                     selection=selection,committed=sum(r['actual']==r['goal'] for r in flat),
                     missing=sum(r['goal'] not in r['items'] for r in flat),
                     number_keys=sum(r['selected']>0 for r in flat) if selection=='number' else 0,
                     keys=len(times),p95=pct(times,.95),p99=pct(times,.99),
                     over10=sum(t>10000 for t in times),peak_mib=round(int(peak)/1048576,1),cpu_ms=int(cpu_ms),
                     confirm_p95=pct(confirms,.95))
        return dict(stats=stats,scenes=scenes)


if __name__ == '__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('probe',type=Path)
    parser.add_argument('output',type=Path)
    parser.add_argument('--mode',choices=('smoke','space','phrases','extra','choices','notifications'),default='smoke')
    parser.add_argument('--model',choices=('default','on','off','missing'),default='default')
    parser.add_argument('--selection',choices=('space','number','click'),default='space')
    args=parser.parse_args()
    binary,lab=(Path(os.environ[v]).resolve() for v in ('IME_BIN','MIRO_LAB'))
    for folder,expected in [(binary,'runtime'),(lab,'data')]:
        if folder.name!=expected or not folder.parent.name.startswith('Miro-Test-'):
            raise SystemExit('Use a disposable extracted runtime and public profile')
    prompts=SCENES
    if args.mode in ('phrases','extra'):
        corpus=Path(__file__).resolve().parents[3]/'dist/miro15-models/holdout.json'
        prompts=phrases(lab,corpus) if args.mode=='phrases' else phrases(lab,corpus,120,520)
    elif args.mode=='choices':
        verified=['jiaotong:交通 anqan:安全','zhidu:制度 chuangxn:创新','lianhe:联合 gogguan:攻关',
                  'fujin:附近 you:有 naxie:哪些 jing:景','zhoubian:周边 you:有 shenme:什么 jing:景',
                  'dianji:点击 jineu:进入','peichang:赔偿 jineu:金额','zhengquan:证券 tiuzi:投资',
                  'shebei:设备 chonghzi:重置','huafei:话费 chognzhi:充值',
                  'xitong:系统 huiffu:恢复','xiaoxi:消息 huiffu:回复','zaocan:早餐 doujiiang:豆浆',
                  'tufa:突发 shijain:事件','zhufangbtuie:住房补贴','fnayingdui:反应堆','xijuipan:喜剧片',
                  'lishi:历史 shijain:事件','renmin:人民 yiyyuan:医院','shuru:输入 shouuji:手机']
        prompts=['geyou:各有 guanji:关机 gou:'+word for word in '构够狗']
        prompts+=['ni:你 zhidao:知道 ta:他','zhoubian:周边 younaxie:有哪些 jingdian:景点',
                  'zheben:这本 shu:书 hen:很 jingdian:经典','mingtian:明天 chuchai:出差 qu:去 beijing:北京',
                  'zhege:这个 anniu:按钮 de:的 beijing:背景',
                  'shurufa:输入法 sh:设置','shurufa:输入法 hxk:候选框','xianka:显卡 qu:驱动',
                  'shangshi:上市 go:公司','dianre:电热 shuiqi:水器',
                  'zhongguo:中国 kexue:科学 jishu:技术 guan:馆','chengshi:城市 guanli:管理 wei:委',
                  'ni:你 zhidao:知道 juti:具体 dizhi:地址 ma:吗','lianxiang:联想 de:的 diannao:电脑 shi:是',
                  'can:餐 guan:馆','zhuanke:专科 yi:医 yuan:院',
                  'wode:我的 fuqin:父亲 huaiyi:怀疑 ziji:自己 dele:得了 tongfe:痛风',
                  'zhaozhemchongzhixiaqu:照这么重置下去','zhaozhemchongzhixiaqu:照这么充值下去',
                  'zhaozhmchongzhixiaqu:照这么重置下去','zhaozhemchongzxq:照这么重置下去',
                  'zhaozhem:照这么 chongzhixiaqu:重置下去','yue:余额 zhaozhemchongzhixiaqu:照这么充值下去',
                  'diianmen:地安门','shenqibg:申请','juguang:激光','xiaqou:校区',
                  'jiuddianma:酒店吗','dizhisgi:地址是','niqugyo:你去过','mepniaoshi:门票是',
                  'cangaunde:餐馆的','danhuama:电话吗','biyexiaoypu:毕业校友',
                  'jishuzhaii:技术债','liubinjjie:柳斌杰','gongxueyyi:工学椅',
                  'dizhi:地址 .dizhii:地址','zhineng:智能 .zhinwng:智能','quwi:区位',
                  'yizuo:一座 wnagfu:王府','shangpin:商品 goongji:供给',
                  'fujin:附近 jing:景','jing:景','duochang:多长 shi:时','zuijia:最佳 dao:导',
                  'sixiang:思想 guandiann:观点','baoming:报名 didiann:地点','min:民 fadain:法典',
                  'yangzhou:扬州 chaofah:炒饭','yunqian:孕前 jian:检','chengguo:成果 shen:申',
                  'shi:是','shi:是','shi:是','wangluo:网络 shiping:视频','dangwei:党委 weiyuna:委员',
                  'beijing:北京 zicheng:西城','zhongguo:中国 sizhi:地质',
                  'lianxi:联系 dian:电','gongsi:公司 ye:也','qing:请 zunzhao:遵照 zhi:执',
                  'wangluo:网络 anquan:安全 guan:管',*verified,
                  'zhuan:专 ji:辑 .zhuan:专 ji:辑 .zhuan:专 ji:辑','gao:高 zhi:质',
                  'xitong:系统 huifu:恢复 !!huifu:回复 .xitong:系统 huifu:回复',
                  'xitong:系统 huifu:恢复',
                  'jiudian:酒店 fangfei:房费 dyoqian<<<<<<uoqian:多钱 .jiudian:酒店 fangfei:房费 dyoqian:多钱',
                  'zengjia:增加 gonngji<<<<gji:供给 .zengjia:增加 gonngji:供给',
                  'wo:我 jiao:叫 lin:潾']
    elif args.mode=='smoke':
        prompts=['zhengzai:正在 da:打 zhed:这段','ni:你 kan:看 zhed:这都',
                 'jiqiren:机器人 deng:等 zhineng:智能','mima:密码 chongzhi:重置',
                 'pinyin:拼音 shuru:输入法','toruu:投入','jijuffazhan:集聚发展',
                 'zhaozhemchongzhixiaqu:照这么重置下去']
    favorites='潾\tlin\t10\n' if args.mode=='choices' else ''
    report=replay(binary,lab,args.probe.resolve(),prompts,args.model,args.mode=='notifications',args.selection,favorites,
                  check_pairs=args.mode=='choices' and args.selection!='space')
    print(args.mode,report['stats'])
    if args.mode=='choices':
        # The model may legitimately skip a busy key. Regardless of the
        # deadline, the same visible position must commit the same text.
        assert report['scenes'][0][-1]['items'][:3] in (list('构够狗'),list('够狗构'))
        assert report['scenes'][3][-1]['items'][:3]==list('他她它')
        assert report['scenes'][-1][-1]['items'][0]=='潾',report['scenes'][-1]
        if args.selection!='space':
            for seq in report['scenes'][-7-len(verified):-7]:
                assert seq[-1]['items'][0]==seq[-1]['actual']==seq[-1]['goal'],seq
            repeated=report['scenes'][-7]
            assert repeated[-1]['items'][0]==repeated[-1]['actual']=='辑',repeated
            for seq in report['scenes'][-5:-1]:
                assert seq[-1]['items'][0]==seq[-1]['actual']==seq[-1]['goal'],seq
            assert report['stats']['complete']==len(prompts),[
                (i,row) for i,scene in enumerate(report['scenes']) for row in scene if row['actual']!=row['goal']]
    if args.mode=='smoke':
        assert report['scenes'][0][-1]['actual']=='这段'
        assert report['scenes'][1][-1]['actual']=='这都'
        assert report['scenes'][3][-1]['actual']=='重置'
        assert all(s[-1]['actual']==s[-1]['goal'] for s in report['scenes'][4:]),report['scenes'][4:]
        if args.model in ('off','missing'):
            assert report['scenes'][2][-1]['actual']=='只能'
    args.output.write_text(json.dumps(report,ensure_ascii=False),encoding='utf8')

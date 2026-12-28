"""Causal replay: only a real Rime commit can extend the next segment's context."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time


SCENES = [
    'zhengzai:正在 da:打 zhed:这段',
    'zuihou:最后 pinchen:拼成',
    'biru:比如 woxianzai:我现在 luping:录屏 de:的 jiushi:就是 yiduan:一段 wo:我 zhengzai:正在 da:打 zhed:这段 hua:话',
    'bingbushi:并不是 zhengge:整个 hua:话 zhijie:直接 da:打 chulai:出来 de:的',
    'ershi:而是 bufen:部分 duanyu:短语 cihui:词汇 yigege:一个个 zuihou:最后 pinchen:拼成 yiju:一句 hua:话',
    'woxiang:我想 kaitong:开通 huiyuan:会员',
    'kenan:柯南 he:和 huiyuan:灰原',
    'jieguo:结果 queshi:却是',
    'zhe:这 queshi:确实',
    'banwan:办完 haiy:还要',
    'chucizhiwai:除此之外 haiy:还有',
    'meibanfa:没办法 jishi:及时',
    'shishi:实时 jishi:即时',
    'bangwo:帮我 tishiyix:提示一下',
    'fuzhi:复制 zhedu:这段',
    'huifu:回复 nihao:你好',
    'jintian:今天 dou:都',
    'ni:你 kan:看 zhed:这都',
    'dakai:打开 ruanjian:软件 shezhi:设置',
    'gongzuo:工作 shijian:时间',
    'fasheng:发生 shijian:事件',
    'kaishi:开始 jishi:计时',
    'wo:我 xiang:想 shishi:试试',
    'zhengshi:正式 shishi:实施',
    'dianji:点击 huifu:恢复',
    'chongzhi:充值 huiyuan:会员',
    'women:我们 dou:都 keyi:可以',
    'zuihou:最后 pincheng:拼成 le:了',
    'jintian:今天 doujiang:豆浆 maiguang:卖光 le:了',
    'nihao:你好 wo:我 xiang:想 wen:问 yixia:一下',
    'wo:我 zai:在 yong:用 shurufa:输入法',
    'zhege:这个 wenjian:文件 zenme:怎么 dakai:打开',
    'xianzai:现在 haiyou:还有 shenme:什么 wenti:问题',
    'yijing:已经 wanchen:完成 le:了 gengxin:更新',
    'xiexie:谢谢 ni:你 de:的 bangzhu:帮助',
    'yinyue:音乐 he:和 youxi:游戏',
    'xiugai:修改 daima:代码 yihou:以后',
    'qing:请 bangwo:帮我 jiancha:检查 yixia:一下',
    'tamen:他们 dou:都 zai:在 xuexi:学习',
    'qing:请 jiehe:结合 shanxiawen:上下文 lijie:理解',
]


# "number" policy on these pairs makes every next prompt depend on what
# actually reached the input box. Report the last segment separately.
CONTRAST = [
    'qing:请 jishi:及时 huifu:回复',
    'cong:从 beifen:备份 huifu:恢复',
    'duifang:对方 haimei:还没 huifu:回复',
    'xitong:系统 yijing:已经 huifu:恢复',
    'youjian:邮件 qing:请 jinkuai:尽快 huifu:回复',
    'shuju:数据 xuyao:需要 huifu:恢复',
    'qing:请 nin:您 huifu:回复',
    'wangluo:网络 guzhang:故障 huifu:恢复',
    'huafei:话费 chongzhi:充值',
    'mima:密码 chongzhi:重置',
    'yue:余额 buzu:不足 qing:请 chongzhi:充值',
    'wangji:忘记 mima:密码 chongzhi:重置',
    'shouci:首次 chongzhi:充值',
    'duanwei:段位 chongzhi:重置',
    'dianka:点卡 chongzhi:充值',
    'peizhi:配置 xuyao:需要 chongzhi:重置',
    'zaixian:在线 shishi:实时',
    'fangan:方案 zhengshi:正式 shishi:实施',
    'wo:我 xiang:想 shishi:试试',
    'zunzhong:尊重 shishi:事实',
    'jiankong:监控 xuyao:需要 shishi:实时',
    'fenqi:分期 shishi:实施',
    'chakan:查看 shishi:实时',
    'juedui:绝对 shi:是 shishi:事实',
    'zaocan:早餐 he:喝 doujiang:豆浆',
    'tamen:他们 doujiang:都将',
    'hebei:喝杯 doujiang:豆浆',
    'women:我们 doujiang:都将',
    'banshi:办事 shouxu:手续',
    'weichi:维持 zhixu:秩序',
    'jingji:经济 huifu:恢复',
    'kuaisu:快速 huifu:回复',
    'tufa:突发 shijian:事件',
    'yuyue:预约 shijian:时间',
    'qing:请 zaishi:再试 yixia:一下',
    'dakai:打开 dian:电 shi:视 ju:剧',
    'kaishi:开始 jishi:计时',
    'meibanfa:没办法 jishi:及时',
    'shoudao:收到 qing:请 huifu:回复',
    'wenjian:文件 huifu:恢复',
]


def phrases(root, path, skip=0, count=120):
    # Segment only the test prompts. The reference text is never sent to Rime.
    words = {}
    with (root/'cn_dicts/base.dict.yaml').open(encoding='utf8') as source:
        for line in source:
            fields = line.rstrip().split('\t')
            if len(fields)==3 and 2<=len(fields[0])<=3 and fields[2].isdigit() and int(fields[2])>=500:
                words[fields[0]] = fields[1].replace(' ','')
    from pypinyin import lazy_pinyin
    samples = []
    for _,kind,raw,text,_,level in json.loads(Path(path).read_text('utf8')):
        if kind!='clean' or level!='clause' or not 5<=len(text)<=16 or not all('一'<=c<='鿿' for c in text):
            continue
        sounds = lazy_pinyin(text)
        if ''.join(sounds)!=raw or len(sounds)!=len(text):
            continue
        parts = []
        pos = 0
        while pos<len(text):
            for size in (3,2,1):
                term = text[pos:pos+size]
                code = ''.join(sounds[pos:pos+size])
                if len(term)==size and (size==1 or words.get(term)==code):
                    break
            parts.append(code+':'+term)
            pos += size
        samples.append(' '.join(parts))
        if len(samples)==skip+count:
            break
    assert len(samples)==skip+count
    return samples[skip:]


def replay(root, baseline):
    report = {}
    modes = ['space','number','contrast']
    corpus = Path(__file__).resolve().parents[3]/'dist/miro15-models/holdout.json'
    if corpus.is_file():
        modes.append('phrases')
    for mode in modes:
        # Each policy starts with identical compiled public data and no history.
        with tempfile.TemporaryDirectory(prefix='Miro-Test-streams-') as folder:
            lab = Path(folder) / 'data'
            shutil.copytree(root, lab, ignore=shutil.ignore_patterns(
                '*.userdb*', 'user.yaml', 'miro_choices.stats*', '*.log'))
            subprocess.run([sys.executable, '-X', 'utf8', str(Path(__file__).with_name('engine.py')),
                            '--stream-mode', mode], env=dict(os.environ, MIRO_LAB=str(lab), MIRO_CORPUS=str(corpus)), check=True)
            report[mode] = json.loads((lab/'stream.json').read_text('utf8'))
    (root/'words.json').write_text(json.dumps(report, ensure_ascii=False, indent=1), 'utf8')
    if not baseline:
        scenes = report['space']['scenes']
        assert all(row['actual']==row['goal'] for scene in scenes[:2] for row in scene), scenes[:2]
        assert scenes[17][-1]['actual'] == '这都', scenes[17]
        assert report['space']['stats']['top1'] >= 127
        assert report['space']['stats']['complete'] >= 36
        assert report['contrast']['stats']['top1'] >= 36
        assert report['space']['scenes'][35][1]['actual']=='和'
        assert all(scene[-1]['actual']==scene[-1]['goal'] for scene in report['contrast']['scenes'][:6])
        if 'phrases' in report:
            assert report['phrases']['stats']['top1']>=525


def measure_streams(root, api, session, keypress, commit, mode):
    scenes, times, confirms = [], [], []
    prompts = CONTRAST if mode=='contrast' else SCENES
    if mode=='phrases':
        prompts = phrases(root, os.environ['MIRO_CORPUS'])
    for spec in prompts:
        api.RimeClearComposition(session)
        commit()
        api.RimeSetOption(session, b'miro_local_context', 0)
        api.RimeSetOption(session, b'miro_local_context', 1)
        prior, scene = '', []
        for part in spec.split():
            raw, goal = part.split(':')
            api.RimeSetProperty(session, b'miro_previous', prior.encode())
            for key in raw:
                start = time.perf_counter_ns()
                _, items = keypress(key)
                times.append((time.perf_counter_ns()-start)/1e6)
            assert items, (raw, prior)
            rank = items.index(goal)+1 if goal in items else 0
            select = str(rank) if mode in ('number','contrast') and rank>1 else ' '
            start = time.perf_counter_ns()
            keypress(select)
            actual = commit()
            confirms.append((time.perf_counter_ns()-start)/1e6)
            if actual:
                assert actual == items[0 if select==' ' else rank-1], (raw, actual, items)
            else:
                # A prefix-only choice may still be composing. Count it as a miss.
                api.RimeClearComposition(session)
            scene.append(dict(prior=prior, raw=raw, goal=goal, items=items,
                              rank=rank, select=select, actual=actual))
            prior = (prior+actual).encode()[-96:].decode('utf8','ignore')
            if '\r' in prior or '\n' in prior:
                prior = ''
        scenes.append(scene)
    rows = [scene[-1] for scene in scenes] if mode=='contrast' else [r for scene in scenes for r in scene]
    times.sort()
    confirms.sort()
    misses = [r for r in rows if r['rank']!=1 or r['actual']!=r['goal']]
    stats = dict(segments=len(rows), top1=len(rows)-len(misses),
                 top3=sum(0<r['rank']<=3 for r in rows), page=sum(bool(r['rank']) for r in rows),
                 number_keys=sum(r['select']!=' ' for r in rows), scenes=len(scenes),
                 complete=sum(all(r['actual']==r['goal'] for r in scene) for scene in scenes),
                 interventions_per_100=round(100*len(misses)/sum(len(r['goal']) for r in rows),2),
                 confirm_p95=round(confirms[int(.95*len(confirms))],3),
                 keys=len(times), p95=round(times[int(.95*len(times))],3),
                 p99=round(times[int(.99*len(times))],3))
    print(mode, stats)
    if mode!='phrases':
        print('missed', [(r['prior'][-4:],r['raw'],r['goal'],r['items'][:3],r['rank']) for r in misses])
    (root/'stream.json').write_text(json.dumps(dict(stats=stats, scenes=scenes),ensure_ascii=False),'utf8')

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


def replay(binary, lab, probe, prompts, policy, notifications=False):
    with tempfile.TemporaryDirectory(prefix='Miro-Test-service-') as folder:
        data, runtime = Path(folder)/'data', Path(folder)/'runtime'
        shutil.copytree(lab, data, ignore=shutil.ignore_patterns(
            '*.userdb*', 'user.yaml', 'miro_choices.stats*', '*.log'))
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
        lines = [' '.join(part.split(':')[0] for part in scene.split()) for scene in prompts]
        result = subprocess.run([exe], cwd=runtime, env=dict(os.environ,MIRO_STAGE_DATA=str(data)),
                                input=('\n'.join(lines)+'\n').encode('ascii'),
                                capture_output=True, timeout=240, check=True)
        records = result.stdout.decode('utf8').splitlines()
        assert records[0] == f'loaded\t{int(active)}\t{int(active and not missing)}',records[:1]
        assert records[-1].startswith('peak\t')
        peak=int(records[-1].split('\t')[1])
        assert ('  neural: true' in (data/'build/rime_ice.schema.yaml').read_text('utf8')) == active
        scenes = [[] for _ in prompts]
        times, confirms = [], []
        for row in records[1:-1]:
            idx,code,actual,us,confirm,*choices = row.split('\t')
            scene = scenes[int(idx)]
            request,goal = prompts[int(idx)].split()[len(scene)].split(':')
            assert code == request and len(us.split(',')) == len(code)
            assert not actual or actual == choices[0],(code,actual,choices)
            times.extend(map(int,us.split(',')))
            confirms.append(int(confirm))
            scene.append(dict(raw=code,goal=goal,actual=actual,items=choices))
        assert all(len(seq)==len(prompt.split()) for seq,prompt in zip(scenes,prompts))
        flat = [item for seq in scenes for item in seq]
        def pct(values,p):
            return sorted(values)[math.ceil(len(values)*p)-1]/1000
        stats = dict(model=active and not missing,policy=policy,scenes=len(scenes),segments=len(flat),
                     complete=sum(all(r['actual']==r['goal'] for r in seq) for seq in scenes),
                     top1=sum(r['actual']==r['goal'] for r in flat),
                     top3=sum(r['goal'] in r['items'][:3] for r in flat),
                     keys=len(times),p95=pct(times,.95),p99=pct(times,.99),
                     over10=sum(t>10000 for t in times),peak_mib=round(peak/1048576,1),
                     confirm_p95=pct(confirms,.95))
        return dict(stats=stats,scenes=scenes)


if __name__ == '__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('probe',type=Path)
    parser.add_argument('output',type=Path)
    parser.add_argument('--mode',choices=('smoke','space','phrases','extra','notifications'),default='smoke')
    parser.add_argument('--model',choices=('default','on','off','missing'),default='default')
    args=parser.parse_args()
    binary,lab=(Path(os.environ[v]).resolve() for v in ('IME_BIN','MIRO_LAB'))
    for folder,expected in [(binary,'runtime'),(lab,'data')]:
        if folder.name!=expected or not folder.parent.name.startswith('Miro-Test-'):
            raise SystemExit('Use a disposable extracted runtime and public profile')
    prompts=SCENES
    if args.mode in ('phrases','extra'):
        corpus=Path(__file__).resolve().parents[3]/'dist/miro15-models/holdout.json'
        prompts=phrases(lab,corpus) if args.mode=='phrases' else phrases(lab,corpus,120,520)
    elif args.mode=='smoke':
        prompts=['zhengzai:正在 da:打 zhed:这段','ni:你 kan:看 zhed:这都',
                 'jiqiren:机器人 deng:等 zhineng:智能','mima:密码 chongzhi:重置',
                 'pinyin:拼音 shuru:输入法','toruu:投入','jijuffazhan:集聚发展']
    report=replay(binary,lab,args.probe.resolve(),prompts,args.model,args.mode=='notifications')
    print(args.mode,report['stats'])
    if args.mode=='smoke':
        assert report['scenes'][0][-1]['actual']=='这段'
        assert report['scenes'][1][-1]['actual']=='这都'
        assert report['scenes'][3][-1]['actual']=='重置'
        assert all(s[-1]['actual']==s[-1]['goal'] for s in report['scenes'][4:]),report['scenes'][4:]
        if args.model in ('off','missing'):
            assert report['scenes'][2][-1]['actual']=='只能'
    args.output.write_text(json.dumps(report,ensure_ascii=False),encoding='utf8')

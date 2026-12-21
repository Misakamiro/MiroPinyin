from collections import defaultdict

extra = {
    'general': '语境语义 语义理解 语境不同 上下文 语义分析 还有什么 还要多久 除此之外 提示一下 提示一些 提醒一下 帮忙看看 稍等一下 等我一下 稍微等一下 等一下再说 顺便问一下 我想问一下 我刚才说的 没太明白 能不能再说一遍 你说得对 原来如此 问题在于 实际上 并不是 结果却是 反而是 话虽如此 一般来说 说实话 要不这样 怎么回事 怎么解决 还有没有 没关系 没问题 知道了 麻烦你了 不好意思 辛苦了 拼多多',
    'anime': '灰原 灰原哀 柯南 毛利兰 工藤新一 小哀 小兰 怪盗基德 御坂 黑子 美琴 炮姐 芙莉莲 约尔 阿尼亚 波奇酱 初音 洛天依 蕾姆',
    'game': '瓦罗兰特 无畏契约 星铁 原神 绝区零 鸣潮 排位赛 急停 预瞄 补枪 拆包 全屏窗口 帧时间',
    'dev': '代码补全 代码重构 自动补全 异步调用 版本回退 依赖冲突 接口文档 编译失败 日志输出',
    'ai': '提示词 上下文长度 上下文管理 语义检索 本地模型 推理速度 工具调用 智能体 多模态输入',
    'internet': '名场面 热搜榜 直播间 弹幕互动 收藏夹 评论区 一键三连 网盘链接 网络延迟'
}

extra["general"] += " 及时纠正 即使如此 及时处理 即时通信 即时消息 输入方式 输入法 学点新东西 学点东西 新东西 新功能 这一季 这一集 结合上下文 结合语境 根据上下文 分析一下 解决问题 有点问题 这个问题 突发事件 工作时间 及时回复 实时更新 即时通讯 我想在 我在用 上买东西 什么时候更新"

def build(files, dicts):
    from pypinyin import lazy_pinyin
    candidates = defaultdict(dict)
    contexts = defaultdict(dict)
    for row in files['cn_dicts/base.dict.yaml'].decode('utf8').splitlines():
        fields = row.split('\t')
        if len(fields) != 3 or not fields[2].isdigit():
            continue
        text, code, weight = fields
        if 3 <= len(text) <= 7 and int(weight) >= 800 and code.isascii():
            candidates['general'][text] = (code, int(weight))
            for split in range(2,min(5,len(text)-1)):
                if 2<=len(text)-split<=3 and text.isalpha() and not text.isascii():
                    contexts[text[:split]][text[split:]]=int(weight)
    candidates['general']=dict(sorted(candidates['general'].items(),key=lambda pair:-pair[1][1])[:6400])
    for group, phrases in extra.items():
        rows = []
        for word in phrases.split():
            code = ' '.join(lazy_pinyin(word))
            weight = 3000 if group=='general' else 400
            rows.append(f'{word}\t{code}\t{weight}')
            candidates[group][word] = (code, max(weight, candidates[group].get(word, ('',0))[1]))
        name = f'cn_dicts/miro_{group}.dict.yaml'
        header = f'---\nname: miro_{group}\nversion: "1.4"\nsort: by_weight\n...\n'
        delta = ('\n'.join(rows)+'\n').encode()
        dicts[name] = dicts[name].rstrip()+b'\n'+delta
        dicts['delta/'+name] = header.encode()+delta
    rows = []
    for group, words in candidates.items():
        for word,(code,weight) in sorted(words.items(),key=lambda pair:(pair[0] not in extra[group].split(),-pair[1][1])):
            rows.append(f'{group}\t{word}\t{code}\t{weight}')
    for left, options in sorted(contexts.items(),key=lambda pair:-max(pair[1].values()))[:3200]:
        ordered=sorted(options,key=options.get,reverse=True)
        right=' '.join(ordered[:6])
        if len(left)>=2 and options[ordered[0]]>=20000 and options[ordered[0]]>=sum(options.values())*0.70:
            suggestions=' '.join(word for word in ordered[:3] if options[word]>=options[ordered[0]]*0.15)
            rows.append(f'general\t!{left}\t{suggestions}')
        rows.append(f'general\t@{left}\t{right}')
    return '\n'.join(rows)+'\n'

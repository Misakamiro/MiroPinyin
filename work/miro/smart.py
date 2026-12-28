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

def short_links(files):
    from pypinyin import lazy_pinyin
    # Keep the readings attached to the source compound. A word boundary can
    # fall anywhere in a compound when people confirm a few characters at once.
    pairs = defaultdict(dict)
    for row in files['cn_dicts/base.dict.yaml'].decode('utf8').splitlines():
        fields = row.split('\t')
        if len(fields) != 3 or not fields[2].isdigit() or int(fields[2]) < 12000:
            continue
        text, spelling, weight = fields
        parts = spelling.split()
        if not 3 <= len(text) <= 7 or len(parts) != len(text) or not all('一' <= c <= '鿿' for c in text):
            continue
        for cut in range(max(2,len(parts)-3),min(5,len(parts))):
            prefix, word = text[:cut], text[cut:]
            if len(word) == 1 and int(weight) < 45000:
                continue
            pairs[prefix][word] = (int(weight), parts[cut:])
    # Small vocabulary classes for conversational fragments that are rarely
    # standalone dictionary compounds. They supply candidates, never commits.
    for cues, words in [
        ('编辑 修改 删除 复制 摘录 输入 朗读 翻译 转发 选中 在打 刚打 想打 在写 在读', '这段 那段 一段 这句 那句 一句 这行 这篇 那篇'),
        ('你看 看看 你说 大家看 算算 想想', '这都 这也 这就 这还 那就 那也'),
        ('今天 昨天 明天 最近 以前 以后 这次 我们 你们 他们 大家 双方', '都 也 会 可以 需要'),
        ('请先 怎么 如何 无法 手动 自动 直接 试着', '打开 关闭 保存 安装 修改 删除 恢复 登录'),
        ('编辑 复制 摘录 朗读 翻译 转发 选中 这段 那段 这一句', '文字 内容 文本 原文'),
        ('最终 最后 重新 可以 合起来 组合 试着 逐渐 慢慢', '合成 组成 拼成 变成 做成 改成 写成 排成 连成'),
        ('语言 单词 短语 拼音 常用 专业 记忆 学习', '词汇 词语 词组 词库 句子 语法'),
        ('观看 回放 分享 开始 结束 正在 保存 游戏', '录屏 录像 录音 视频'),
        ('运行 重启 部署 启动 安装 卸载 打开 更新', '程序 软件 驱动 服务 系统 应用'),
        ('修改 修复 合并 运行 提交 调试', '代码 补丁 接口 模块 版本'),
        ('绑定 登入 登录 切换 注册 创建 注销 找回', '账号 账户 密码 用户'),
        ('比赛 组队 好友 加入 邀请', '队友 对手 房间 频道 游戏'),
        ('录制 拍摄 导出 剪辑 播放 这段 那段', '视频 录音 画面 台词 素材 音频'),
    ]:
        for cue in cues.split():
            for word in words.split():
                pairs[cue][word] = (1000000,lazy_pinyin(word))
    for left, choices in sorted(pairs.items(),key=lambda v:-max(x[0] for x in v[1].values()))[:6400]:
        rows=[]
        for word,(weight,parts) in sorted(choices.items(),key=lambda x:-x[1][0])[:18]:
            if all(s.isascii() and s.isalpha() for s in parts):
                rows.append(''.join(parts[:-1])+'.'+parts[-1]+':'+word)
        if rows:
            yield 'general\t&'+left+'\t'+';'.join(rows)

def build(files, dicts):
    from pypinyin import lazy_pinyin
    candidates = defaultdict(dict)
    contexts = defaultdict(dict)
    ambiguous = set()
    for row in files['cn_dicts/base.dict.yaml'].decode('utf8').splitlines():
        fields = row.split('\t')
        if len(fields) != 3 or not fields[2].isdigit():
            continue
        text, code, weight = fields
        if 3 <= len(text) <= 7 and int(weight) >= 800 and code.isascii():
            if text in candidates['general'] and candidates['general'][text][0]!=code:
                ambiguous.add(text)
            candidates['general'][text] = (code, int(weight))
            for split in range(2,min(5,len(text)-1)):
                if 2<=len(text)-split<=3 and text.isalpha() and not text.isascii():
                    contexts[text[:split]][text[split:]]=int(weight)
    compounds=candidates['general']
    candidates['general']=dict(sorted(compounds.items(),key=lambda pair:-pair[1][1])[:6400])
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
    # Conversational openers compete with nouns under two-letter initials.
    # Keep ambiguous initials out of the fast path rather than guessing.
    openers = defaultdict(set)
    for word in '你好 谢谢 早安 晚安 拜拜 再见 抱歉 收到 好的 没事 明白 辛苦'.split():
        parts = lazy_pinyin(word)
        if len(parts) == 2:
            openers[''.join(s[0] for s in parts)].add(word)
    for initials, words in sorted(openers.items()):
        if len(words) == 1 and not any(c in 'aeiouv' for c in initials):
            rows.append(f'general\t^{initials}\t{next(iter(words))}')
    for group, words in candidates.items():
        for word,(code,weight) in sorted(words.items(),key=lambda pair:(pair[0] not in extra[group].split(),-pair[1][1])):
            rows.append(f'{group}\t{word}\t{code}\t{weight}')
        # Omission of an entire syllable needs a second, domain-specific
        # signal. Do not treat every common longer compound as intentional.
        for word in extra[group].split():
            if 3 <= len(word) <= 4:
                rows.append(f'{group}\t+{word}\t{words[word][0].replace(" ", "")}')
    readings=defaultdict(set)
    for left, options in sorted(contexts.items(),key=lambda pair:-max(pair[1].values()))[:9000]:
        ordered=sorted(options,key=options.get,reverse=True)
        right=' '.join(ordered[:6])
        suggestions=''
        if len(left)>=2 and options[ordered[0]]>=6000 and options[ordered[0]]>=sum(options.values())*0.75:
            suggestions=' '.join(word for word in ordered[:3] if options[word]>=options[ordered[0]]*0.15)
            rows.append(f'general\t!{left}\t{suggestions}')
        if options[ordered[0]]>=12000:
            rows.append(f'general\t@{left}\t{right}')
            suggestions=right
        for word in suggestions.split():
            parts=compounds[left+word][0].split()
            if left+word in ambiguous or len(parts)!=len(left+word):
                readings[word].add('')
            else:
                readings[word].add('.'.join(parts[len(left):]))
    rows.extend(short_links(files))
    # Keep the visible ! rows readable by older clients. Only carry a
    # spelling into active input when the source compounds agree.
    for word,codes in sorted(readings.items()):
        if len(codes)==1 and '' not in codes:
            rows.append(f'general\t?{word}\t{next(iter(codes))}')
    return '\n'.join(rows)+'\n'

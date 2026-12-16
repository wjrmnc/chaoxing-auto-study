# -*- coding: utf-8 -*-
"""AI 答题模块：使用 OpenAI 兼容接口（DeepSeek / 智谱 / 通义等）。"""
from __future__ import annotations

import random
import re
import time
import unicodedata

import requests


def _norm(text):
    """全角转半角 + 去零宽字符，避免「Ｂ」「Ａ、Ｂ」这类输出解析不到。"""
    text = unicodedata.normalize("NFKC", str(text or ""))
    return re.sub(r"[\u200b-\u200f\ufeff]", "", text)


# 判断题：否定词优先。按「最早出现位置」判定，因此「不正确」不会被当成「正确」。
# 注意：不能用裸「是」「对」当肯定词 —— 说明句里「是1956年提出」「《井冈山》是电视剧」
# 这类正常叙述会把结论判反（实测踩过）。只在明确的肯定表述上认。
_JUDGE_NEG = re.compile(
    r"不正确|不对|并非|不是|不符合|有误|不准确|不成立|不符合史实|错误|错的|错|否|×|✗|✘|false|wrong|incorrect|\bno\b",
    re.I,
)
_JUDGE_POS = re.compile(r"正确|✓|√|true|right|correct|\byes\b", re.I)
# 整行只写了「对/错」这种极简回答时单独认，避免上面收紧后漏掉
_JUDGE_BARE_NEG = re.compile(r"^\s*(?:错|不对|否)\s*[。.!！]?\s*$")
_JUDGE_BARE_POS = re.compile(r"^\s*(?:对|是|正确)\s*[。.!！]?\s*$")


class AISolver:
    def __init__(self, cfg: dict):
        cfg = cfg or {}
        self.api_key = cfg.get("api_key") or ""
        self.model = cfg.get("model") or "deepseek-chat"
        self.base_url = (cfg.get("base_url") or "https://api.deepseek.com").rstrip("/")
        self.hint = cfg.get("knowledge_hint") or ""
        self.proxy = cfg.get("proxy") or ""
        self.max_retries = int(cfg.get("max_retries", 3))
        # 推理模型开关：填空/计算题用 deepseek-reasoner（实测 chat 版连 2^3+9-4 都算错，
        # reasoner 版 2.8s 就给出正确答案 13；列举题也必须完整枚举）。
        # 代价：单题 5~25s（choice 可能 60s+），比 chat 慢但正确率是硬需求。
        self.reasoner_model = cfg.get("reasoner_model") or "deepseek-reasoner"
        self.use_reasoner_fill = bool(cfg.get("use_reasoner_fill", True))
        # 自洽投票次数：同一题多采样后取多数票，能明显压下模型的随机抖动。
        # 实测（5 道有真值的判断题）：单次 3/5 → 5 次投票 4/5，9 次无进一步收益。
        self.vote_n = max(1, int(cfg.get("vote_n", 3) or 1))
        self.vote_n_judge = max(1, int(cfg.get("vote_n_judge", 5) or 1))
        self._down_until = 0.0  # 熔断：仅临时性故障（网络/5xx/429）才触发，且时间很短
        self._fatal = ""         # 致命错误（key 无效、模型不存在等）：重试无意义，每次立即失败
        self.ok_count = 0
        self.fail_count = 0
        self.last_error = ""

    # ---------- 基础请求 ----------
    def _endpoint(self):
        base = self.base_url
        if base.endswith("/chat/completions"):
            return base
        return base + "/chat/completions"

    def _chat(self, messages, temperature=0.1, max_tokens=800, timeout=30, model=None):
        if not self.api_key:
            raise RuntimeError("未配置 AI API key（config.json 的 ai.api_key），无法自动答题")
        if self._fatal:
            raise RuntimeError("AI 配置有误，已停止重试：%s" % self._fatal)
        if time.time() < self._down_until:
            raise RuntimeError("AI 服务暂时不可用（熔断 %ds 内），跳过本次请求" % int(self._down_until - time.time()))
        headers = {"Authorization": "Bearer " + self.api_key, "Content-Type": "application/json"}
        payload = {
            "model": model or self.model,
            "messages": messages,
            "temperature": temperature,
            "max_tokens": max_tokens,
        }
        last_err = None
        waits = [2, 5, 10]
        proxies = {"http": self.proxy, "https": self.proxy} if self.proxy else None
        for i in range(self.max_retries):
            try:
                resp = requests.post(self._endpoint(), headers=headers, json=payload, timeout=timeout, proxies=proxies)
                if resp.status_code == 429 or resp.status_code >= 500:
                    # 临时性故障：退避后重试；整轮重试都失败才熔断
                    last_err = "HTTP %d %s" % (resp.status_code, (resp.text or "")[:160])
                    self.last_error = last_err
                    time.sleep(waits[i] if i < len(waits) else 10)
                    continue
                if resp.status_code in (401, 403):
                    # 永久性故障：key 无效/无权限。重试与熔断都没意义，直接暴露给用户
                    self._fatal = "API key 无效或无权限(%d)，请检查 config.json 的 ai.api_key" % resp.status_code
                    raise RuntimeError(self._fatal)
                if resp.status_code == 404:
                    self._fatal = "接口或模型不存在(404)：%s / model=%s" % (self._endpoint(), self.model)
                    raise RuntimeError(self._fatal)
                if resp.status_code == 400:
                    # 400 多为请求体问题（模型名错误等），重试也不会变
                    self._fatal = "请求被拒绝(400)：%s" % (resp.text or "")[:200]
                    raise RuntimeError(self._fatal)
                resp.raise_for_status()
                data = resp.json()
                content = str(data["choices"][0]["message"]["content"]).strip()
                if not content:
                    raise RuntimeError("AI 返回空内容")
                self.ok_count += 1
                self._down_until = 0.0
                return content
            except Exception as e:  # noqa: BLE001
                last_err = e
                self.last_error = str(e)
                if self._fatal:
                    # 配置类错误，不再休眠、不再重试
                    raise
                if i + 1 < self.max_retries:
                    time.sleep(waits[i] if i < len(waits) else 10)
        self.fail_count += 1
        # 只有「重试全部失败」才熔断，且只熔断 60 秒，避免一次抖动废掉整门课
        self._down_until = time.time() + 60
        raise RuntimeError("AI 请求失败(已重试 %d 次): %s" % (self.max_retries, last_err))

    def fallback(self, qtype, options=None, blank_count=0, stem=""):
        """AI 离线时的兜底答案，保证题目能提交、任务点能解锁（答案可能不准确）。"""
        letters = [o.get("letter", "").upper() or chr(65 + i) for i, o in enumerate(options or [])]
        if qtype == "judge":
            # 兜底：对/错 随机，答错会触发"回看"后重答，避免一直踩同一答案
            return "对" if random.random() < 0.5 else "错"
        if qtype == "multi":
            return letters[:2] if letters else ["A", "B"]
        if qtype == "fill":
            return [""] * max(blank_count, 1)
        if qtype == "text":
            return "（AI 暂时不可用，请人工补充作答）"
        return letters[0] if letters else "A"

    def _sys(self):
        hint = (" 课程背景：" + self.hint) if self.hint else ""
        return (
            "你是课程助教，负责给出可以直接提交的正确答案。%s\n"
            "答题要求：先在内部核对关键事实（时间、人物、作品、概念定义、方针归属），"
            "特别注意题干中细微的偷换（年代错位、主体错位、把甲的主张安到乙身上）。"
            "核对完成后给出结论，结论必须明确、不含糊。" % hint
        )

    # ---------- 自洽投票 ----------
    def _sample(self, messages, temperature=1.0, max_tokens=300, model=None):
        """单次采样；失败返回 (None, 异常) 而不抛出，让投票继续跑。

        调用方需要拿到异常：致命错误（key 无效/模型不存在）必须冒泡到 _solve，
        否则会静默地拿兜底答案去提交，用户根本不知道 AI 根本没工作。
        """
        try:
            return self._chat(messages, temperature=temperature, max_tokens=max_tokens, model=model), None
        except Exception as e:  # noqa: BLE001
            return None, e

    def _vote(self, build_messages, parse, n, temperature=1.0, max_tokens=300, model=None):
        """多采样后把 parse() 的结果投票。parse 返回可哈希值或 None（弃票）。

        返回 (winner, votes, err)：winner 为 None 表示全部采样失败，
        此时 err 是最后一次的异常（若有），供上层决定是否走兜底/告警。
        """
        votes = []
        last_err = None
        for _ in range(max(1, n)):
            text, err = self._sample(build_messages(), temperature=temperature, max_tokens=max_tokens, model=model)
            if text is None:
                last_err = err
                if self._fatal:
                    # 配置类致命错误：再多采样也没用，立刻停止
                    break
                continue
            val = parse(text)
            if val is not None:
                votes.append(val)
        if not votes:
            return None, [], last_err
        tally = {}
        for v in votes:
            tally[v] = tally.get(v, 0) + 1
        # 平票时取「先出现的那一票」，保证结果稳定可复现
        best = max(tally.values())
        winner = next(v for v in votes if tally[v] == best)
        return winner, votes, last_err

    # ---------- 各题型 ----------
    def solve_choice(self, question, options, multi):
        opts_text = "\n".join(
            "%s. %s" % (o.get("letter", chr(65 + i)), o.get("text", "") or "(无文本)")
            for i, o in enumerate(options)
        )
        kind = "多选题" if multi else "单选题"
        prompt = (
            "题目（%s）：\n%s\n\n选项：\n%s\n\n"
            "请先用一句话说明选择依据（不超过30字），最后一行只输出答案对应的字母。"
            "单选只输出一个字母；多选连续输出多个字母（如 ABD）。"
            % (kind, question, opts_text)
        )
        valid = [o.get("letter", "").upper() for o in options]
        if not valid:
            valid = [chr(65 + i) for i in range(len(options))]
        sys_msg = {"role": "system", "content": self._sys()}

        def build():
            return [sys_msg, {"role": "user", "content": prompt}]

        def parse(text):
            found = self._parse_letters(text, valid, multi)
            if not found:
                return None
            # 多选把组合作为整体投票（顺序无关），单选取首个字母
            return tuple(sorted(found)) if multi else found[0]

        winner, _, err = self._vote(build, parse, self.vote_n)
        if winner is None:
            # 致命错误（key 无效、模型不存在）必须让调用方知道，不能静默兜底
            if self._fatal:
                raise RuntimeError(self._fatal)
            # 所有采样都失败：退回一次直答，再不行才给默认值
            try:
                found = self._parse_letters(
                    self._chat(build()), valid, multi)
                winner = tuple(sorted(found)) if multi else (found[0] if found else None)
            except Exception as e:  # noqa: BLE001
                if self._fatal:
                    raise
                self.last_error = str(e)
                winner = None
        if multi:
            return list(winner) if winner else [valid[0]]
        return winner or valid[0]

    @staticmethod
    def _parse_letters(content, valid, multi):
        """从模型输出里抠出选项字母。只认「答案段」，不把解释里的字母算进来。"""
        text = _norm(content)
        valid = set(valid)
        candidates = []

        # 1) 优先取显式答案段：答案：B / 正确答案是 ABD / 应选 C
        #    - 用「答案」优先，避免题干里的「选」误命中
        #    - 字母串里不允许出现换行，否则 "答案：ABC\n解析：D" 会把 D 也算进来
        for m in re.finditer(
            r"(?:正确答案|答案|应选|选择)\s*(?:是|为|[:：])?\s*([A-Ha-h](?:[\s,、，/和及]*[A-Ha-h])*)",
            text,
        ):
            candidates.append(m.group(1))

        # 1b) 英文答案段：answer is B / correct answer: ABD
        for m in re.finditer(
            r"(?:answers?\s*(?:is|are|:)|correct\s+(?:answer|option|choice)s?\s*(?:is|are|:)?)\s*([A-Ha-h][\s,&/]*(?:[A-Ha-h][\s,&/]*)*)",
            text,
            re.I,
        ):
            candidates.append(m.group(1))

        # 2) 逐行看「以字母开头的行」，取第一行（通常是裸答案）
        for line in text.splitlines():
            line = line.strip(" \t*·-—.)、:：")
            if not line:
                continue
            m = re.match(r"^([A-Ha-h](?:[\s,、，/和及]*[A-Ha-h])*)", line)
            if m:
                candidates.append(m.group(1))
                break

        # 先按候选段落依次解析（显式答案段优先于整段扫字母）
        for chunk in candidates:
            found = [c.upper() for c in re.findall(r"[A-Ha-h]", chunk)]
            found = [c for c in found if c in valid]
            if found:
                out = list(dict.fromkeys(found))
                return out if multi else out[:1]

        # 3) 兜底：只认「独立的单个字母」，避免把英文单词里的 a/c 当成选项
        found = [c.upper() for c in re.findall(r"(?<![A-Za-z])[A-Ha-h](?![A-Za-z])", text)]
        found = [c for c in found if c in valid]
        if found:
            out = list(dict.fromkeys(found))
            return out if multi else out[:1]

        # 4) 最后才退回到「全文任意字母」
        found = [c.upper() for c in re.findall(r"[A-Ha-h]", text)]
        found = [c for c in found if c in valid]
        if found:
            out = list(dict.fromkeys(found))
            return out if multi else out[:1]
        return []

    def solve_judge(self, question):
        prompt = (
            "判断题：\n%s\n\n"
            "请先用一句话点明判断依据（不超过30字），最后一行只输出「正确」或「错误」。" % question
        )
        sys_msg = {"role": "system", "content": self._sys()}

        def build():
            return [sys_msg, {"role": "user", "content": prompt}]

        winner, _, err = self._vote(build, self._parse_judge, self.vote_n_judge)
        if winner is not None:
            return winner
        if self._fatal:
            raise RuntimeError(self._fatal)
        try:
            return self._parse_judge(self._chat(build()))
        except Exception as e:  # noqa: BLE001
            if self._fatal:
                raise
            self.last_error = str(e)
            return "正确"

    @staticmethod
    def _parse_judge(content):
        """抽取判断结论。

        CoT 输出形如「判断依据：…\n错误」，说明句里常出现「是1956年」「非1978年」
        这类正常叙述，整段扫关键词会把结论判反。因此依次尝试：
          1) 最后一行（prompt 约定的结论行）
          2) 「答案：/结论：」之后的片段
          3) 全文（含整行只有「对/错」的极简回答）
        每一层都等到「有明确结论」才返回，避免被说明文字带偏。
        """
        text = _norm(content).strip()
        if not text:
            return "正确"

        def verdict(seg):
            """从片段中取结论；取不到返回 None。否定优先，按最早出现位置。"""
            seg = seg.strip()
            if not seg:
                return None
            if _JUDGE_BARE_NEG.match(seg):
                return "错误"
            if _JUDGE_BARE_POS.match(seg):
                return "正确"
            neg = _JUDGE_NEG.search(seg)
            pos = _JUDGE_POS.search(seg)
            if neg and (not pos or neg.start() <= pos.start()):
                return "错误"
            if pos:
                return "正确"
            return None

        lines = [ln.strip() for ln in text.splitlines() if ln.strip()]
        # 1) 最后一行优先：这是 prompt 指定的结论位置
        for line in reversed(lines[-3:]):
            got = verdict(line)
            if got:
                return got

        # 2) 显式答案段
        m = re.search(r"(?:答案|回答|结论)\s*(?:是|为|[:：])?\s*(.{0,12})", text)
        if m:
            got = verdict(m.group(1))
            if got:
                return got

        # 3) 全文兜底
        got = verdict(text)
        if got:
            return got
        # 完全没有可判词：判断题无从猜测，默认给「正确」（多数陈述句为真）
        return "正确"

    def solve_fill(self, question, count, avoid=""):
        # avoid（历史错答案提示）只进 prompt，不进 question：解析器会把「与题干
        # 重复的行」当抄题干丢弃，而 avoid 文本里恰好含有错答案（如 9、8），
        # 模型照抄错答案行会被误删导致交空白（实测 bug）。
        full = question + avoid if avoid else question
        prompt = (
            "填空题：\n%s\n\n"
            "题干中共有 %d 个空（括号处）。请按顺序给出每个空里应当填入的内容。\n"
            "解题要求：\n"
            "1. 若是计算/数学题：先在草稿区分步计算（展开、移项、合并、开方都要写出来），"
            "算完后再验算一遍，最后才把结果填入空里；数值注意正负号与运算顺序（如先乘方后加减）。\n"
            "2. 若是列举型（如「所有可能值」）：必须完整枚举并逐一验证后全部列出，"
            "多个答案用英文逗号分隔写在同一行，不要只写一部分。\n"
            "3. 若是概念/记忆型：先核对关键事实（时间、人物、定义、归属），再填最标准的表述。\n"
            "输出格式：每个空只填最简短的词、数字或短语（通常 2~8 个字），"
            "不要重复题干里已有的文字，不要写成完整句子，不要编号，不要任何解释。"
            "每行一个空的答案。"
            % (full, max(count, 1))
        )
        sys_msg = {"role": "system", "content": self._sys()}

        def build():
            return [sys_msg, {"role": "user", "content": prompt}]

        def parse(text):
            lines = [ln.strip() for ln in text.splitlines() if ln.strip()]
            lines = [re.sub(r"^\d+[.、．)]\s*", "", ln) for ln in lines]
            lines = [re.sub(r"^(?:答案|答)\s*[:：]\s*", "", ln) for ln in lines]
            # 模型常无视「不要重复题干」，把整句抄进来。这里把题干里已有的片段剥掉，
            # 只留真正的填空内容，否则提交上去等于白填。
            stem = re.sub(r"\s+", "", question)
            cleaned = []
            for ln in lines:
                s = ln.strip().strip("。；;，,")
                if not s:
                    continue
                for prefix in ("应当是", "应该是", "填入", "填", "答：", "答案为"):
                    if s.startswith(prefix):
                        s = s[len(prefix):].strip()
                # 整句抄题干时，取括号位置对应的那一段
                compact = re.sub(r"\s+", "", s)
                if compact and compact in stem:
                    # 说明这一行就是题干的一部分，不是答案
                    continue
                cleaned.append(s)
            if not cleaned:
                return None
            # 按「每空答案」整体投票，避免不同采样行数不一致时逐空拼出怪答案
            return tuple(cleaned[:max(count, 1)])

        # 填空题常见计算/列举：chat 版算错率高（实测 2^3+9-4 连错两次），
        # 用 reasoner 推理模型。低温度保证多采样一致性。
        fill_model = self.reasoner_model if self.use_reasoner_fill else None
        # reasoner 单次调用就要 5~25s，投票次数压到 1（它的推理已内含自洽）
        n = 1 if fill_model else self.vote_n
        winner, _, err = self._vote(build, parse, n, temperature=0.1, max_tokens=800, model=fill_model)
        if winner is None:
            if self._fatal:
                raise RuntimeError(self._fatal)
            self.last_error = str(err) if err else self.last_error
            lines = []
        else:
            lines = list(winner)
        while len(lines) < count:
            lines.append("")
        return lines[:count]

    def solve_text(self, question):
        prompt = (
            "简答题/论述题：\n%s\n\n请给出完整、准确的参考答案（用于提交作业），"
            "不要任何开场白和解释，直接输出答案正文。"
            "若是数学/计算类简答题：先写清每一步推导（去括号、移项、合并、定理应用），"
            "最后给出明确结论并验算一遍。" % question
        )
        sys_msg = {"role": "system", "content": self._sys()}
        # 简答题不走投票：答案文本没有可投票的「唯一正确形式」，多采样只浪费额度
        # 数学/计算类简答同样用 reasoner（chat 版推导不可靠），文字类 chat 版足够
        use_r = self.use_reasoner_fill and re.search(r"计算|求解|求证|证明|解方程|化简|求值", question or "")
        return self._chat([sys_msg, {"role": "user", "content": prompt}],
                          temperature=0.3, max_tokens=1200,
                          model=self.reasoner_model if use_r else None)

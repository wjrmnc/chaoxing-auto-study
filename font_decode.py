# -*- coding: utf-8 -*-
"""学习通 font-cxsecret 字体反爬解码器。

原理
----
cxsecret 是一份「码位与字形无关」的子集字体：U+4ECF 这个码位实际画的是「创」。
它是 Source Han Sans（思源黑体）的子集，所以可以把每个字形渲染出来，
和系统里的同族字体做像素比对，反查出该码位真正的汉字。

两级匹配（numpy 矢量化）：
  1) 32×32 粗筛：在 GB2312 全字集（6763 字）上算汉明距离，取 top-N
  2) 64×64 精筛：只对候选做细比对
映射按字体 md5 缓存到 font_map_cache.json，同一字体只算一次。
"""
from __future__ import annotations

import base64
import hashlib
import io
import json
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFont

CACHE_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "font_map_cache.json")

# 与 cxsecret 同为思源黑体的系统字体，形状最接近
REF_FONTS = [
    r"C:\Windows\Fonts\NotoSansSC-VF.ttf",
    r"C:\Windows\Fonts\msyh.ttc",
    r"C:\Windows\Fonts\simhei.ttf",
]

COARSE = 24
FINE = 56
TOP_N = 12
# 渲染字号：子集字体与参考字体都用这个尺寸生成位图，再裁边缩放，避免 size 不一致导致变形差异
RENDER_PX = 200


def gb2312_chars():
    """GB2312 汉字全集（6763 字），一级常用字在前，二级次用字在后。"""
    out = []
    for hi in range(0xB0, 0xF8):
        for lo in range(0xA1, 0xFF):
            try:
                ch = bytes([hi, lo]).decode("gb2312")
            except Exception:
                continue
            if "\u4e00" <= ch <= "\u9fff":
                out.append(ch)
    # 补充 ASCII 与常用符号（选项字母、数字、标点）
    extra = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
    extra += ".,;:!?()[]{}<>+-=*/%&@#\"' \u3001\u3002\uff0c\uff1b\uff1a\uff01\uff1f\uff08\uff09\u300a\u300b\u201c\u201d"
    seen = set(out)
    for c in extra:
        if c not in seen:
            out.append(c)
            seen.add(c)
    return out


def _bitmap(font, ch, size):
    """渲染单字为 size×size 的二值图（裁空白边后缩放）。None 表示该字体无此字形。

    注意：必须用足够大的画布渲染（字体是按 RENDER_PX 生成的），
    否则小 size 时画布装不下字形，会被裁掉。
    """
    pad = RENDER_PX
    canvas = RENDER_PX * 3
    img = Image.new("L", (canvas, canvas), 0)
    d = ImageDraw.Draw(img)
    try:
        d.text((pad, pad), ch, fill=255, font=font)
    except Exception:
        return None
    bbox = img.getbbox()
    if not bbox:
        return None
    w = bbox[2] - bbox[0]
    h = bbox[3] - bbox[1]
    if w < 4 or h < 4:
        return None
    img = img.crop(bbox).resize((size, size), Image.LANCZOS)
    a = np.asarray(img, dtype=np.uint8)
    return (a >= 110).astype(np.uint8)


class FontDecoder:
    def __init__(self, ref_fonts=None):
        self.ref_paths = [p for p in (ref_fonts or REF_FONTS) if os.path.exists(p)]
        self.cache = self._load_cache()
        self._coarse = None   # (numpy matrix [n, COARSE*COARSE], chars list)
        self._fine_cache = {}  # char -> np.array
        self._ref_font = None
        self._ref_font_path = None

    # ---------- 缓存 ----------
    def _load_cache(self):
        try:
            with open(CACHE_FILE, "r", encoding="utf-8") as f:
                d = json.load(f)
            return d if isinstance(d, dict) else {}
        except Exception:
            return {}

    def _save_cache(self):
        try:
            with open(CACHE_FILE, "w", encoding="utf-8") as f:
                json.dump(self.cache, f, ensure_ascii=False)
        except Exception:
            pass

    # ---------- 参考字库 ----------
    def _pick_ref_font(self):
        for p in self.ref_paths:
            try:
                f = ImageFont.truetype(p, RENDER_PX)
                # 能用「创」渲染出来才认为可用
                if _bitmap(f, "创", COARSE) is not None:
                    return p, f
            except Exception:
                continue
        return None, None

    def _build_coarse(self):
        if self._coarse is not None:
            return self._coarse
        path, font = self._pick_ref_font()
        if font is None:
            self._coarse = (None, [])
            return self._coarse
        self._ref_font_path = path
        self._ref_font = font
        chars, vecs = [], []
        for ch in gb2312_chars():
            bm = _bitmap(font, ch, COARSE)
            if bm is None:
                continue
            chars.append(ch)
            vecs.append(bm.reshape(-1))
        self._coarse = (np.array(vecs, dtype=np.uint8) if vecs else None, chars)
        return self._coarse

    def _fine_ref(self, ch):
        if ch in self._fine_cache:
            return self._fine_cache[ch]
        bm = _bitmap(self._ref_font, ch, FINE)
        self._fine_cache[ch] = bm
        return bm

    # ---------- 核心 ----------
    def build_mapping(self, font_bytes):
        """返回 {码位:int -> 汉字}。"""
        md5 = hashlib.md5(font_bytes).hexdigest()
        hit = self.cache.get(md5)
        if hit:
            return {int(k): v for k, v in hit.items()}

        from fontTools.ttLib import TTFont
        tt = TTFont(io.BytesIO(font_bytes))
        cmap = tt.getBestCmap()
        try:
            sub = ImageFont.truetype(io.BytesIO(font_bytes), RENDER_PX)
        except Exception:
            return {}

        mat, chars = self._build_coarse()
        mapping = {}
        for code in sorted(cmap):
            target_c = _bitmap(sub, chr(code), COARSE)
            if target_c is None:
                continue
            target_f = _bitmap(sub, chr(code), FINE)
            mapping[code] = self._match(target_c, target_f, mat, chars)
        mapping = {k: v for k, v in mapping.items() if v}
        self.cache[md5] = {str(k): v for k, v in mapping.items()}
        self._save_cache()
        return mapping

    def _match(self, target_coarse, target_fine, mat, chars):
        if mat is None or not chars:
            return None
        tv = target_coarse.reshape(-1).astype(np.int16)
        # 粗筛：汉明距离
        dist = np.abs(mat.astype(np.int16) - tv).sum(axis=1)
        idx = np.argsort(dist)[:TOP_N]
        # 精筛：只对这 TOP_N 个候选做 56×56 细比对；同分时取 GB2312 顺序靠前（常用字优先）
        best, best_d = None, -1
        for i in idx:
            ch = chars[i]
            ref = self._fine_ref(ch)
            if ref is None:
                continue
            if target_fine is not None:
                d = int(np.abs(ref.astype(np.int16) - target_fine.astype(np.int16)).sum())
            else:
                d = int(dist[i]) * 4  # 无精图时退化为粗距离（×4 粗略对齐量纲）
            if best_d < 0 or d < best_d:
                best_d, best = d, ch
        return best

    def decode_font(self, data):
        """data: base64 字符串或 ttf 字节 → {码位 -> 汉字}"""
        if isinstance(data, str):
            data = base64.b64decode(data)
        return self.build_mapping(data)

    @staticmethod
    def apply(text, mapping):
        if not mapping:
            return text
        return "".join(mapping.get(ord(c), c) for c in text)

# -*- coding: utf-8 -*-
"""学习通课程自动学习脚本入口。

用法：
    python main.py                     # 使用 config.json
    python main.py --course 课程名      # 指定课程（可多次指定多个课程）
    python main.py --headless           # 无头模式（不建议，无法扫码）
"""
from __future__ import annotations

import argparse
import json
import os
import sys


def load_config(path):
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


def main():
    ap = argparse.ArgumentParser(description="学习通课程自动学习脚本（视频+AI答题+OCR）")
    ap.add_argument("--config", default="config.json", help="配置文件路径（默认 config.json）")
    ap.add_argument("--headless", action="store_true", help="无头模式")
    ap.add_argument("--course", action="append", default=None, help="指定课程名称关键字，可多次指定")
    args = ap.parse_args()

    if not os.path.exists(args.config):
        print("未找到配置文件：%s" % args.config)
        print("请先复制 config.example.json 为 config.json 并填写账号、AI key。")
        sys.exit(1)

    cfg = load_config(args.config)
    if args.headless:
        cfg["headless"] = True
    if args.course:
        cfg["course_name"] = args.course[0] if len(args.course) == 1 else ""
        extra = [c for c in args.course if c]
        if len(args.course) > 1:
            cfg["course_names"] = (cfg.get("course_names") or []) + extra

    if not (cfg.get("ai") or {}).get("api_key"):
        print("警告：未配置 AI api_key，题目将无法自动作答（视频照常刷）。")
    else:
        # 启动自检：真发一次最小请求。之前「接了 AI 但正确率极低」就是因为在用坏 key/
        # 错模型默默走兜底答案，日志只写「AI 不可用」，用户看不出是配置问题。
        from ai import AISolver

        _s = AISolver(cfg.get("ai") or {})
        try:
            _r = _s.solve_judge("1+1=2")
            print("AI 自检通过：model=%s，判断样例返回 %s" % (_s.model, _r))
        except Exception as _e:  # noqa: BLE001
            print("=" * 60)
            print("AI 自检失败：%s" % _e)
            print("AI 不可用时所有题目都会用随机兜底答案，正确率会非常低。")
            print("请检查 config.json 的 ai.base_url / ai.api_key / ai.model。")
            print("=" * 60)
            ans = input("仍要继续（题目基本靠猜）？[y/N] ").strip().lower()
            if ans != "y":
                sys.exit(1)

    from chaoxing import ChaoxingBot

    bot = ChaoxingBot(cfg)
    try:
        bot.run()
    except KeyboardInterrupt:
        print("\n用户中断，进度已保存。")
    except Exception as e:  # noqa: BLE001
        import traceback

        traceback.print_exc()
    finally:
        bot.shutdown()


if __name__ == "__main__":
    main()

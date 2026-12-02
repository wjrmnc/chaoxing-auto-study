# tools/ — 开发与调试脚本

这里的脚本**不会**进入发布包 `学习通自动刷课一键包.zip`，仅用于开发、排障与自测。

## 使用方式

脚本假定工作目录是**仓库根目录**（需要读写根目录的 `config.json`、`progress.json`、`login_state.json`），并按需自行 `import chaoxing`。因此请这样运行：

```bash
cd chaoxing-auto-study
PYTHONPATH=. ./venv/bin/python tools/test_env.py
PYTHONPATH=. ./venv/bin/python tools/peek_progress.py
```

`tools/legacy/` 存放旧部署方式（Kylin 本地运行、Windows 运行、systemd 旧单元）的脚本，仅作存档，当前发布包不再使用。

## 脚本一览

| 脚本 | 类型 | 用途 |
|---|---|---|
| `test_env.py` | 自检 | Python / Playwright / Chromium / OCR 环境是否就绪 |
| `_selftest.py` | 自检 | 核心纯函数单元自测（不联网、不动账号） |
| `check_config.py` | 自检 | 校验 `config.json` 的字段、类型与取值 |
| `check_net.sh` / `check_urls.py` | 网络 | 平台域名连通性与 HTTP 可达性 |
| `diag_nav.py` | 诊断 | dump 课程/章节导航结构，排查 selector 失效 |
| `launch_test.py` / `launch_headed_test.py` | 诊断 | 浏览器启动冒烟测试（无头 / 有头） |
| `login_debug.py` / `login_save.py` | 诊断 | 登录流程调试、会话状态保存 |
| `peek_progress.py` | 诊断 | 查看 `progress.json` 完成情况 |
| `test_ai.py` | 诊断 | 单独验证 AI 接口连通性与答题质量 |
| `test_extract_dump.py` / `shot_ocr.sh` | 诊断 | 题目 HTML 结构 dump、OCR 截图验证 |
| `run_ocr.py` | 诊断 | 独立运行 OCR，判断是识别问题还是答题问题 |
| `apply_ip.sh` / `set_proxy.py` | 环境 | 网络环境相关辅助（IP/代理） |
| `sshfile.py` / `sshrun.py` | 运维 | 通过 SSH 上传文件 / 执行命令（凭据请改成本地环境变量，勿提交） |
| `legacy/run_kylin.sh` | 存档 | 旧 Kylin 本地启动方式 |
| `legacy/run_win.bat` | 存档 | 旧 Windows 启动方式 |
| `legacy/start_bot.sh` / `legacy/kill_bot.sh` | 存档 | 旧 systemd 启停脚本（现由根目录 `start.sh` / `stop.sh` 取代） |

> 这些脚本属于开发辅助，接口与行为可能随主程序调整而变化；发现问题时优先看 `run.log` 与根目录 README 的 FAQ。

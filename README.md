# 学习通（超星）自动学习脚本

基于 **Python + Playwright** 的学习通课程辅助工具：自动登录 → 遍历章节 → 播放视频 → AI 作答插入题 / 章节测验 / 作业 → 批阅判定 → 答题记忆积累 → 断点续学。

> ⚠️ **仅供个人学习交流使用**。使用前请自行确认是否符合所在学校与平台的规定，一切后果由使用者承担（见文末免责声明）。

| 项 | 内容 |
|---|---|
| 最新版本 | **v1.2.2**（2026-12-16） |
| 下载 | [Releases](https://github.com/wjrmnc/chaoxing-auto-study/releases/latest) — `chaoxing-auto-study-v1.2.2.zip`，15 个文件平铺在 zip 根目录，无需编译 |
| 运行环境 | Linux（含无桌面服务器）、Windows 均可；Python 3.8+ |
| 许可证 | CC BY-NC-SA 4.0（非商业 · 署名 · 相同方式共享） |

---

## v1.2.2 相对 v1.2.1 的变化

**AI 答题准确率与提交可靠性全面重构**（真机多课程实测：章节测验从大量错题提升到接近全对）：

- **自洽投票**：选择 / 判断 / 填空题同一题 AI 采样多次取多数票（`ai.vote_n` / `ai.vote_n_judge`，判断题默认 5 次）。实测单次作答判断题 3/5 正确，5 次投票后 4/5；继续加到 9 次无额外提升。
- **推理模型兜底计算题**：填空 / 计算 / 列举类简答自动改用推理模型（`ai.reasoner_model`，默认 `deepseek-reasoner`）。实测 chat 版连 `2^3+9-4` 都算错，reasoner 版直接给对。
- **AI 启动自检**：启动时真发一次最小请求验证 key / 模型可用，坏 key、错模型不再默默走兜底答案。
- **答题记忆**：批阅后把「题干 → 正确答案」写入 `answer_memory.json`（上限 2000 条），下次遇到原题直接命中，不再调用 AI；答错过的题记录为「避开项」，判断题自动翻转、选择题主动避开。
- **提交完整性**：多选 / 填空 / 简答的提交链路修复（多选答案拼接、填空编辑器逐空写入、简答题 `answer<id>` 编辑器定位），并加死循环保护（同一小节最多重答 3 次）。
- **文档**：`使用教程.md` 补全 Windows 双击安装、配置字段说明（含投票与推理模型）、FAQ。

---

## 特性

| 能力 | 说明 |
|---|---|
| 自动登录 | 账号密码登录，`login_state.json` 复用会话；遇到验证码自动转为手动处理 |
| 课程遍历 | `course_name` / `course_names` 关键字模糊匹配，多门课程依次处理 |
| 视频播放 | 默认 **1 倍速真实播放**（真实点击播放按钮），以服务端「任务点清零」判定完成，而不是前端进度条 |
| 多视频课时 | 同一小节包含多个视频时按顺序逐个播放，全部完成才算整节完成 |
| 自动答题 | 单选 / 多选 / 判断 / 填空 / 简答；支持任意 OpenAI 兼容接口（DeepSeek、智谱、通义、OpenAI 等） |
| 自洽投票 | 每题多次采样多数票定答案，判断题独立配置更高采样（v1.2.2） |
| 答题记忆 | 批阅后记录正确答案，原题下次直接命中不调 AI（v1.2.2） |
| 图片题 OCR | `rapidocr` 3.x 与 `rapidocr-onnxruntime` 双 API 自适应，图片题可识别选项 |
| 断点续学 | `progress.json` 记录已完成课时，重启后自动跳过 |
| 异常兜底 | AI 不可用时熔断 5 分钟并改用兜底答案，保证能提交、能解锁任务点 |
| 一键安装 | Debian / Ubuntu / 麒麟(Kylin) / CentOS / RHEL / Rocky / Alma / Fedora / openSUSE / Arch / Alpine；**Windows 双击 `install.bat`** 同样一键（见「快速开始 · 方式三」） |
| 后台运行 | `start.sh` 使用 systemd 托管，SSH 断开不中断，崩溃 15 秒自动重启 |

---

## 快速开始

### 方式一：Releases 一键包（推荐）

```bash
unzip chaoxing-auto-study-v1.2.2.zip -d chaoxing
cd chaoxing
bash install.sh                 # 普通用户运行即可，脚本内部按需调用 sudo
vim config.json                 # 填写账号密码与 AI key（首次由 config.example.json 自动生成）
./run.sh                        # 前台运行，便于观察日志 / 手动过验证码
```

### 方式二：git clone 本仓库

仓库根目录的 15 个文件与 Releases 一键包完全一致，因此也可以直接：

```bash
git clone https://github.com/wjrmnc/chaoxing-auto-study.git
cd chaoxing-auto-study
bash install.sh
vim config.json
./run.sh
```

> **国内网络**：安装脚本内置 PyPI / Chromium 镜像回退，境外源超时会自动切换；也可直接 `bash install.sh --cn` 强制国内源。

### 方式三：Windows（双击安装）

一键包内自带 Windows 安装脚本：解压后**双击 `install.bat`**，自动完成「检测 Python → 建 `venv` → 装依赖 → 装 OCR → 下载 Chromium → 生成 `config.json`」六步（日志 `install.log`）。

Chromium 装在包内 `browsers/`（约 750 MB），不污染系统 `%LOCALAPPDATA%`，整个文件夹可整体搬迁；安装临时目录 `.install-tmp/` 完成后自动删除，`run.bat` 会自动指向 `browsers/`。

```powershell
.\install.bat                       # 或直接双击
notepad config.json                 # 填 username / password / ai.api_key
.\run.bat                           # 启动
```

- 需要 64 位 Python **3.10 ~ 3.12**（3.13+ 可用，OCR 走新版接口）；安装时勾 `Add python.exe to PATH`。
- 解压到**纯英文路径**（如 `D:\chaoxing`），中文或带空格的路径容易让浏览器 profile 出问题。
- 可选参数：`-SkipOcr`（不装 OCR）、`-SkipBrowser`（不下载 Chromium）、`-ForceMirror`（强制国内镜像）、`-PythonExe "C:\Python312\python.exe"`、`-DryRun`（只检查）。
- 一键安装失败时，按 `使用教程.md` 第三章「3.7 手动安装」逐条执行：`python -m venv venv` → `pip install -r requirements.txt` → `playwright.exe install chromium`（**不要加 `--with-deps`**，那是 Linux 装系统库用的）。
- 后台常驻：任务计划程序（触发器「登录时」，程序 `venv\Scripts\python.exe`，参数 `main.py`），或 `Start-Process -WindowStyle Hidden`；日志中文乱码先 `chcp 65001`（`run.bat` 已自动处理）。
- 在 Git Bash 里跑 `install.sh` 不行——它按 Linux 发行版设计，Windows 用 `install.bat`。

---

## 安装说明

`install.sh` 会自动完成：系统依赖 → Python 虚拟环境 → 依赖包 → Chromium 浏览器 → 环境自检。

> 本节仅适用于 **Linux / 麒麟服务器**。Windows 请双击包内 `install.bat`（见「快速开始 · 方式三」），无需运行 `install.sh`。

- **必须以普通用户身份运行**：`bash install.sh`。不要 `sudo bash install.sh`（sudo 下创建的文件属主会是 root），需要提权时脚本内部自行 `sudo`。
- 首次运行时若不存在 `config.json`，脚本会自动从 `config.example.json` 复制生成；已存在则跳过，不会覆盖。
- 国内网络可加 `--cn` 强制使用国内镜像加速（pip / Chromium 下载）。

<details>
<summary>依赖要点</summary>

- 浏览器：Playwright + Chromium；`CHROMIUM_OK` 为自检通过标志。
- OCR：Python 3.8+ 走 `rapidocr>=3.0`（新 API）；Python < 3.13 且新 API 安装失败时自动回退 `rapidocr-onnxruntime`（旧 API）。两条路径在 `ocr.py` 内统一封装。
- 无桌面环境（无显示器）：`headless` 必须为 `true`；如需有头排障可安装 `xvfb` 后 `xvfb-run -a ./run.sh`。
</details>

---

## 配置（config.json）

复制 `config.example.json` 为 `config.json` 后修改。示例：

```json
{
  "username": "你的手机号或学号",
  "password": "你的密码",
  "headless": false,
  "browser": "chromium",
  "course_name": "",
  "course_names": [],
  "max_courses": 5,
  "skip_done": true,
  "video_rate": 1.0,
  "finish_mode": "watch",
  "fast_jump": false,
  "poll_interval": 3.0,
  "idle_timeout": 30,
  "ended_grace": 120,
  "per_lesson_timeout": 5400,
  "per_course_timeout": 100000,
  "per_knowledge_timeout": 900,
  "wait_timeout": 60,
  "debug_html": false,
  "ai": {
    "base_url": "https://api.deepseek.com/v1",
    "api_key": "",
    "model": "deepseek-chat",
    "vote_n": 3,
    "vote_n_judge": 5,
    "reasoner_model": "deepseek-reasoner",
    "use_reasoner_fill": true,
    "max_retries": 3,
    "knowledge_hint": "你的课程名称",
    "proxy": ""
  },
  "ocr": { "enabled": true },
  "progress_file": "progress.json"
}
```

### 关键字段

| 字段 | 默认 | 说明 |
|---|---|---|
| `username` / `password` | — | 学习通账号密码（手机号 / 学号） |
| `headless` | `false` | 无桌面环境必须设为 `true`，否则启动即失败 |
| `course_name` | `""` | 单课程关键字；留空则按 `course_names`，再空则按 `max_courses` 顺序刷 |
| `course_names` | `[]` | 多课程关键字列表，可配 `./run.sh --course A --course B` |
| `max_courses` | `5` | 未指定课程时最多处理几门 |
| `skip_done` | `true` | 跳过 `progress.json` 中已完成课时 |
| `video_rate` | `1.0` | **保持 1.0**；脚本内部按 `max(1.0, video_rate)` 取值，调高只会增加风控概率 |
| `finish_mode` | `"watch"` | 历史字段，当前仅被赋值，不影响行为 |
| `fast_jump` | `false` | 历史字段，当前仅被赋值，不影响行为 |
| `poll_interval` | `3.0` | 视频进度轮询间隔（秒） |
| `idle_timeout` | `30` | 播放器无进度多久（秒）判定卡住并尝试恢复 |
| `ended_grace` | `120` | 视频结束后等待任务点结算的宽限时间（秒） |
| `per_lesson_timeout` | `5400` | 单个小节最长处理时间（秒） |
| `per_course_timeout` | `100000` | 单门课程最长处理时间（秒） |
| `per_knowledge_timeout` | `900` | 单个知识点/题目最长处理时间（秒） |
| `wait_timeout` | `60` | 页面元素等待超时（秒） |
| `debug_html` | `false` | 调试开关，保存页面 HTML 快照 |
| `ai.base_url` | `https://api.deepseek.com/v1` | OpenAI 兼容接口地址 |
| `ai.api_key` | `""` | 留空则跳过 AI 答题、走兜底（视频照常刷） |
| `ai.model` | `deepseek-chat` | 选择/判断题模型 |
| `ai.vote_n` | `3` | 选择 / 填空题每题采样次数（多数票）；1 = 省钱模式 |
| `ai.vote_n_judge` | `5` | 判断题每题采样次数；实测 5→9 无提升，不建议更高 |
| `ai.reasoner_model` | `deepseek-reasoner` | 填空 / 计算题推理模型 |
| `ai.use_reasoner_fill` | `true` | 填空 / 计算题改用推理模型，正确率明显更高 |
| `ai.max_retries` | `3` | 单题 AI 重试次数 |
| `ai.knowledge_hint` | — | 给模型的课程背景提示，可提高答案质量 |
| `ai.proxy` | `""` | 仅 AI 请求走代理时填写 |
| `ocr.enabled` | `true` | 是否启用 OCR 识别图片题 |

> **准确率与费用**：投票次数越多越准也越贵。默认 `vote_n=3, vote_n_judge=5` 是实测平衡点；简答/论述题不走投票。数学/计算类简答自动用 `reasoner_model`，其单次调用 5~25 秒但推理内含自洽，不再额外投票。

---

## 运行与控制

| 命令 | 用途 |
|---|---|
| `./run.sh` | 前台运行（推荐首次使用，便于扫码 / 手动过验证码） |
| `./run.sh --course "课程名"` | 只刷指定课程，可多次 `--course` 叠加 |
| `./run.sh --headless` | 强制无头模式 |
| `./start.sh --course "课程名"` | 后台运行（systemd 托管，崩溃自动重启，日志 `run.log`） |
| `./status.sh` | 查看进程、最近日志、已完成课时数 |
| `./stop.sh` | 停止运行（进度已保存在 `progress.json`，下次自动续学） |
| `.\venv\Scripts\python.exe main.py --course "课程名"` | Windows 前台运行；`--course` 可写多次 |

- 上表前 6 行是 **Linux** 脚本；Windows 直接用 `venv\Scripts\python.exe main.py`（或双击 `run.bat`），没有 start/stop/status 脚本。
- **无桌面服务器**：`config.json` 中 `headless: true`，否则会因缺少图形界面直接报错。
- 扫码 / 滑块验证：首次登录建议有头运行一次，人工完成后会生成 `login_state.json`，后续可无头复用。

---

## 工作方式（重要）

1. **1 倍速真实播放**：脚本点击播放器真实播放按钮，按 1 倍速推进，不做前端快进。完成判定看服务端 `jobcount`（任务点是否清零），而不是 `video.currentTime`。
2. **多视频课时**：一个知识点下有多个视频时，逐个播放并分别校验任务点；全部清零才算整节完成。
3. **断点续学**：每完成一个课时写入 `progress.json`（key 形如 `课程ID|知识点ID`），重启后跳过。
4. **答题链路**：读取题目 → 图片题先 OCR → 查答题记忆（命中直接用）→ AI 多次采样多数票 → 计算类改推理模型 → 置信度低或失败走兜底 → 提交并读取批阅结果 → 把判定出的正确答案写回记忆。
5. **死循环保护**：同一小节最多自动重答 3 次，超过即跳过，防止异常页面导致无限刷题。
6. **风控提示**：不要调高 `video_rate`、不要多设备同时登录同一账号、不要把 `poll_interval` 设得过小。脚本已按「正常观看节奏」设计，人为提速只会增加异常判定风险。

---

## 常见问题

| 问题 | 处理 |
|---|---|
| `ModuleNotFoundError: No module named 'playwright'` | 未在虚拟环境中运行：Linux 先 `bash install.sh` 再用 `./run.sh`；Windows 用 `venv\Scripts\python.exe` 启动 |
| 启动直接报 `缺少图形界面` | 服务器无桌面：`headless` 改为 `true`；如需有头调试先装 `xvfb` 再 `xvfb-run -a ./run.sh` |
| 登录后卡在验证码 / 滑块 | 改有头模式运行，手动完成一次；生成 `login_state.json` 后即可复用 |
| 视频不动、进度条不走 | 查看 `run.log` 是否卡在 `idle_timeout`；确认未被平台要求重新登录；必要时 `./stop.sh` 后重启 |
| 题目标记为「跳过 AI」 | `ai.api_key` 为空。填写后重跑，只补未完成课时 |
| 启动时「AI 自检失败」 | `ai.base_url` / `ai.api_key` / `ai.model` 配置有误（坏 key、错模型名、网络不通），按提示修正；选 `y` 继续则题目基本靠猜 |
| 题目答案不对 | 填好 `ai.knowledge_hint`；确认 `use_reasoner_fill: true`（计算题必须靠推理模型）；不要用 `deepseek-v4-pro`（实测长 prompt 下常返回空内容） |
| 图片题识别失败 | 确认 `ocr.enabled: true`；查看启动自检输出的 `OCR_MODULE` 是否为 `rapidocr.main` 或 `rapidocr_onnxruntime` |
| 后台跑了但进程没起来 | `./status.sh` 看进程；systemd 方式失败时 `journalctl -u cxbot` 查原因 |
| 想从头重跑某门课 | 删除 `progress.json` 中对应课程的 key（或整文件改名备份） |
| 端口/代理相关报错 | `ai.proxy` 仅作用于 AI 请求；确认代理地址可用，或清空该字段直连 |
| Windows：`python` 打开微软商店 | 是 Store 别名，改用 `py -3`，或在「设置 → 应用 → 应用执行别名」关闭 `python.exe` |
| Windows：`playwright install` 后仍提示没有浏览器 | 一键安装会把内核放在包内 `browsers\`，确认它没被杀软删；重跑 `install.bat` 即可 |
| Windows：`playwright install` 卡住不动 | 旧的 `%LOCALAPPDATA%\ms-playwright` 残留会卡死安装：删掉该目录，或 `$env:PLAYWRIGHT_BROWSERS_PATH="$PWD\browsers"` 后重装 |
| Windows：日志中文乱码 | 先 `chcp 65001`，或设 `$env:PYTHONIOENCODING="utf-8"` |
| Windows：想后台常驻 | 用任务计划程序（触发器「登录时」），或 `Start-Process -WindowStyle Hidden` |

---

## 目录结构

```
chaoxing-auto-study/
├── ai.py                  # AI 答题：投票采样、推理模型调度、记忆读写、重试
├── chaoxing.py            # 主逻辑：登录、遍历、视频播放、任务点校验、答题与批阅编排
├── ocr.py                 # OCR 封装：rapidocr 3.x / rapidocr-onnxruntime 双 API
├── main.py                # 入口：读配置、命令行参数、AI 自检、启动/收尾
├── install.bat            # Windows 一键安装入口（双击即用）
├── install.ps1            # Windows 一键安装实现（6 步，含镜像/OCR 回退）
├── run.bat                # Windows 前台运行（自动 UTF-8）
├── install.sh             # 一键安装，仅 Linux（系统依赖、venv、Chromium、自检）
├── run.sh                 # 前台运行
├── start.sh               # 后台运行（systemd-run 托管，回退 nohup）
├── status.sh              # 查看状态与日志
├── stop.sh                # 停止运行
├── config.example.json    # 配置模板（含投票/推理模型字段）
├── requirements.txt       # Python 依赖
├── 使用教程.md             # 面向新手的图文步骤（Linux + Windows 全流程）
├── tools/                 # 开发与调试脚本（不随一键包发布）
└── venv/ browsers/        # （安装后生成）虚拟环境与 Chromium 内核，别手动删
```

> 仓库根目录只放「发布用」的 15 个文件（12 个跨平台/Linux + 3 个 Windows 脚本），与 Releases 的 zip 一一对应；开发调试脚本统一放在 `tools/`，避免新手误执行。

---

## 开发与维护

调试脚本（`tools/`）：

| 脚本 | 用途 |
|---|---|
| `test_env.py` | 环境自检：Python / Playwright / Chromium / OCR |
| `check_config.py` | 校验 `config.json` 字段与取值 |
| `check_net.sh` / `check_urls.py` | 网络连通性与平台 URL 可达性 |
| `_selftest.py` | 核心函数单元自测 |
| `diag_nav.py` | 课程 / 章节导航结构诊断 |
| `launch_test.py` / `launch_headed_test.py` | 浏览器启动冒烟测试（无头 / 有头） |
| `login_debug.py` / `login_save.py` | 登录流程调试与会话保存 |
| `peek_progress.py` | 查看 `progress.json` 完成情况 |
| `test_ai.py` | 单独验证 AI 接口连通性与答题效果 |
| `test_extract_dump.py` / `shot_ocr.sh` | HTML 结构 dump 与 OCR 截图验证 |
| `apply_ip.sh` / `set_proxy.py` | 网络环境相关辅助 |

发布前确认：

- 15 个文件平铺在 zip 根目录，`.sh` 权限 755、`.bat`/`.ps1` 用 CRLF（`install.ps1` 带 UTF-8 BOM）、其余 644；
- 不含 `config.json`、`progress.json`、`login_state.json`、`answer_memory.json`、`font_map_cache.json`、`run.log`、`install.log`、`user_data/`、`__pycache__`；
- 对 zip 内所有文件跑一遍隐私扫描（手机号 / `sk-` key / 内网地址 / PAT 正则），不只扫 `.py`。

---

## 许可证与免责声明

本项目采用 [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/) 许可：允许非商业性使用、修改与再分发，需署名并以相同方式共享。

本项目仅用于个人学习与技术研究，**不提供任何形式的可用性保证**。使用本工具可能违反学习通平台服务条款或所在学校规定，请在使用前自行评估风险；因使用本工具产生的一切后果（包括但不限于账号封禁、成绩作废、纪律处分）由使用者自行承担，作者不承担任何责任。

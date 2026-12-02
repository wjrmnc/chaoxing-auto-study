#!/bin/bash
# =============================================================================
#  学习通（超星）课程自动学习脚本 —— 一键安装脚本
#
#  适用：Debian / Ubuntu / 麒麟(Kylin) / CentOS / RHEL / Rocky / Alma /
#        Fedora / openSUSE / Arch / Alpine 等主流 Linux
#
#  用法：
#      bash install.sh                # 普通安装（自动检测发行版）
#      bash install.sh --cn           # 使用国内镜像加速（pip / Chromium）
#
#  说明：
#      - 图片题 OCR 组件会根据系统自带的 Python 版本自动选择：
#          Python >= 3.8  优先用新版 rapidocr 3.x + onnxruntime
#          Python <= 3.12 失败时回退旧版 rapidocr-onnxruntime
#        OCR 安装失败不会影响看视频与普通题目。
#      - 安装完成后：编辑 config.json 填账号/课程，再运行 ./run.sh
# =============================================================================
set -e

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$BASE_DIR"

USE_CN=0
for arg in "$@"; do
  case "$arg" in
    --cn|--china) USE_CN=1 ;;
    *) ;;
  esac
done

RED='\033[1;31m'; GREEN='\033[1;32m'; YELLOW='\033[1;33m'; BLUE='\033[1;36m'; NC='\033[0m'
info()  { echo -e "${BLUE}[安装]${NC} $*"; }
ok()    { echo -e "${GREEN}[完成]${NC} $*"; }
warn()  { echo -e "${YELLOW}[提示]${NC} $*"; }
fail()  { echo -e "${RED}[失败]${NC} $*"; }

# ---------------------------------------------------------------------------
# 0. 环境检查
# ---------------------------------------------------------------------------
if ! command -v python3 >/dev/null 2>&1; then
  warn "未检测到 python3，将随系统依赖一起安装。"
fi

# root 检测（非 root 时用 sudo）
SUDO=""
if [ "$(id -u)" != "0" ]; then
  if command -v sudo >/dev/null 2>&1; then
    SUDO="sudo"
    info "非 root 用户，使用 sudo 执行系统级操作。"
  else
    fail "需要 root 权限（当前非 root 且无 sudo），请切换 root 用户后重试。"
    exit 1
  fi
fi

# ---------------------------------------------------------------------------
# 1. 检测发行版与包管理器
# ---------------------------------------------------------------------------
DISTRO="未知"
PKG=""
INSTALL=""
if command -v apt-get >/dev/null 2>&1; then
  PKG="apt"; DISTRO="Debian/Ubuntu/麒麟(Kylin)系"
  INSTALL="apt-get install -y"
elif command -v dnf >/dev/null 2>&1; then
  PKG="dnf"; DISTRO="RHEL/Rocky/Alma/Fedora系"
  INSTALL="dnf install -y"
elif command -v yum >/dev/null 2>&1; then
  PKG="yum"; DISTRO="CentOS/RHEL系"
  INSTALL="yum install -y"
elif command -v zypper >/dev/null 2>&1; then
  PKG="zypper"; DISTRO="openSUSE系"
  INSTALL="zypper install -y --no-recommends"
elif command -v pacman >/dev/null 2>&1; then
  PKG="pacman"; DISTRO="Arch系"
  INSTALL="pacman -Sy --noconfirm"
elif command -v apk >/dev/null 2>&1; then
  PKG="apk"; DISTRO="Alpine系"
  INSTALL="apk add"
else
  fail "无法识别系统包管理器，请手动安装依赖后重试。"
  exit 1
fi
info "检测到发行版：${DISTRO}"

# ---------------------------------------------------------------------------
# 2. 安装系统依赖
# ---------------------------------------------------------------------------
SYS_DEPS="python3 python3-venv python3-pip wget curl git ca-certificates"
case "$PKG" in
  apt)
    info "apt 更新源并安装基础依赖（可能需要几分钟）..."
    $SUDO apt-get update -y >/dev/null 2>&1 || true
    $SUDO $INSTALL $SYS_DEPS
    ;;
  dnf|yum)
    info "$PKG 安装基础依赖..."
    $SUDO $INSTALL python3 python3-pip wget curl git ca-certificates
    $SUDO $INSTALL python3-devel gcc-c++ || true
    ;;
  zypper)
    info "zypper 安装基础依赖..."
    $SUDO $INSTALL python3 python3-pip python3-setuptools wget curl git ca-certificates
    ;;
  pacman)
    info "pacman 安装基础依赖..."
    $SUDO $INSTALL python python-pip python-virtualenv wget curl git ca-certificates
    ;;
  apk)
    info "apk 安装基础依赖..."
    $SUDO $INSTALL python3 py3-pip py3-virtualenv wget curl git ca-certificates
    ;;
esac

if ! command -v python3 >/dev/null 2>&1; then
  fail "python3 安装失败，请手动安装 python3 后重试。"
  exit 1
fi
info "系统 python3 版本：$(python3 -c 'import sys;print("%d.%d.%d"%sys.version_info[:3])' 2>/dev/null || echo 未知)"

# ---------------------------------------------------------------------------
# 3. 创建（或修复）虚拟环境
# ---------------------------------------------------------------------------
venv_usable() {
  [ -x venv/bin/python ] || return 1
  venv/bin/python -c 'import sys' >/dev/null 2>&1 || return 1
  venv/bin/python -c 'import os, sysconfig; raise SystemExit(0 if os.access(sysconfig.get_paths()["purelib"], os.W_OK) else 1)' >/dev/null 2>&1
}

if [ -d venv ]; then
  if venv_usable; then
    info "已检测到可用的 venv，复用。"
  else
    warn "检测到 venv 不可用或不可写（常见于之前用 root 运行过安装），正在重建..."
    $SUDO rm -rf venv
    python3 -m venv venv
  fi
else
  info "创建 Python 虚拟环境 venv ..."
  python3 -m venv venv
fi

if [ ! -x venv/bin/python ]; then
  fail "虚拟环境创建失败（可能缺少 python3-venv / ensurepip）。"
  fail "请先安装对应系统的 venv 组件后重试：apt install python3-venv / dnf install python3-pip"
  exit 1
fi

PYVER=$(./venv/bin/python -c 'import sys;print("%d.%d"%sys.version_info[:2])')
PY_MAJOR=${PYVER%%.*}
PY_MINOR=${PYVER#*.}
info "虚拟环境 Python 版本：${PYVER}"

# 国内镜像加速（可选）
PIP_EXTRA=""
if [ "$USE_CN" = "1" ]; then
  PIP_EXTRA="-i https://pypi.tuna.tsinghua.edu.cn/simple"
  info "使用清华 PyPI 镜像加速。"
fi

pipi() { ./venv/bin/pip install "$@" $PIP_EXTRA; }

# ---------------------------------------------------------------------------
# 4. 基础 Python 依赖（必须成功）
# ---------------------------------------------------------------------------
info "升级 pip ..."
./venv/bin/pip install --upgrade pip $PIP_EXTRA -q || warn "pip 升级失败，继续使用现有版本。"

info "安装基础依赖（playwright / requests / Pillow / numpy）..."
if ! pipi -r requirements.txt; then
  fail "基础依赖安装失败，请检查网络或换镜像后重试：bash install.sh --cn"
  exit 1
fi

# ---------------------------------------------------------------------------
# 5. 图片题 OCR 组件（可选，按 Python 版本自动适配）
# ---------------------------------------------------------------------------
OCR_OK=0
if [ "$PY_MAJOR" -eq 3 ] && [ "$PY_MINOR" -ge 8 ]; then
  info "安装图片题 OCR 组件：rapidocr 3.x + onnxruntime（Python ${PYVER}）..."
  if pipi "rapidocr>=3.0" "onnxruntime" && \
     ./venv/bin/python -c 'import onnxruntime; from rapidocr import RapidOCR' >/dev/null 2>&1; then
    OCR_OK=1
  fi
fi
if [ "$OCR_OK" -eq 0 ] && { [ "$PY_MAJOR" -lt 3 ] || [ "$PY_MINOR" -lt 13 ]; }; then
  warn "新版 OCR 组件不可用，回退旧版 rapidocr-onnxruntime（支持 Python 3.6 ~ 3.12）..."
  if pipi "rapidocr-onnxruntime>=1.3.24" && \
     ./venv/bin/python -c 'from rapidocr_onnxruntime import RapidOCR' >/dev/null 2>&1; then
    OCR_OK=1
  fi
fi
if [ "$OCR_OK" -eq 1 ]; then
  ok "图片题 OCR 组件已就绪。"
else
  warn "图片题 OCR 组件未安装成功（不影响看视频与普通题目，后续可手动补装）。"
fi

# ---------------------------------------------------------------------------
# 6. 安装 Playwright 浏览器（Chromium）
# ---------------------------------------------------------------------------
install_chromium() {
  ./venv/bin/playwright install --with-deps chromium
}

info "安装 Playwright Chromium 浏览器（首次下载约 150MB）..."
if [ "$USE_CN" = "1" ]; then
  export PLAYWRIGHT_DOWNLOAD_HOST="${PLAYWRIGHT_DOWNLOAD_HOST:-https://npmmirror.com/mirrors/playwright/}"
  info "Chromium 使用国内镜像：${PLAYWRIGHT_DOWNLOAD_HOST}"
fi

if ! install_chromium; then
  warn "playwright install --with-deps 失败，尝试拆分为两步安装..."
  $SUDO ./venv/bin/playwright install-deps chromium || {
    warn "无法自动安装浏览器系统库（如受限环境/离线），可后续手动执行："
    warn "  ./venv/bin/playwright install-deps chromium"
  }
  if ! ./venv/bin/playwright install chromium; then
    if [ "$USE_CN" = "1" ] && [ -n "$PLAYWRIGHT_DOWNLOAD_HOST" ]; then
      warn "国内镜像下载失败，改用官方源重试..."
      unset PLAYWRIGHT_DOWNLOAD_HOST
      if ./venv/bin/playwright install chromium; then
        :
      else
        fail "Chromium 下载失败。"
        warn "国内网络可尝试：bash install.sh --cn"
        exit 1
      fi
    else
      fail "Chromium 下载失败。"
      warn "国内网络可设置镜像后重试："
      warn "  export PLAYWRIGHT_DOWNLOAD_HOST=https://npmmirror.com/mirrors/playwright/"
      warn "  bash install.sh"
      exit 1
    fi
  fi
fi

# ---------------------------------------------------------------------------
# 7. 生成配置文件
# ---------------------------------------------------------------------------
if [ ! -f config.json ]; then
  cp config.example.json config.json
  ok "已生成 config.json（请务必编辑填写账号！）"
else
  info "已存在 config.json，跳过生成。"
fi

# ---------------------------------------------------------------------------
# 8. 自检
# ---------------------------------------------------------------------------
echo
info "自检安装结果..."
./venv/bin/python - <<'PY'
import importlib
import sys

print("  Python %s" % sys.version.split()[0])
ok = True
for mod in ("playwright", "requests", "PIL", "numpy"):
    try:
        importlib.import_module(mod)
        print("  [OK] %s" % mod)
    except Exception as e:
        ok = False
        print("  [缺失] %s -> %s" % (mod, e))
for name in ("rapidocr", "rapidocr_onnxruntime"):
    try:
        importlib.import_module(name)
        print("  [OK] OCR 组件: %s" % name)
        break
    except Exception:
        pass
else:
    print("  [提示] 图片题 OCR 未安装（仅图片题需要，不影响看视频与普通题目）")
print("基础依赖全部就绪。" if ok else "存在缺失依赖，请检查上方提示。")
sys.exit(0 if ok else 1)
PY

./venv/bin/python - <<'PY' || true
try:
    from playwright.sync_api import sync_playwright
    with sync_playwright() as p:
        b = p.chromium.launch(headless=True, args=["--no-sandbox"])
        b.close()
    print("  [OK] Chromium 无头模式启动正常")
except Exception as e:
    print("  [提示] Chromium 启动测试失败：%s" % e)
    print("         可尝试手动执行：./venv/bin/playwright install-deps chromium")
PY

echo
ok "安装完成！"
echo "------------------------------------------------------------"
echo " 下一步："
echo "  1) 编辑 config.json：填账号(手机号/学号)和密码、指定课程"
echo "  2) 运行：./run.sh             # 前台运行"
echo "  3) 或：./start.sh             # 后台运行(自动重启)，日志 run.log"
echo "  4) 查看进度：./status.sh"
echo "  5) 停止：./stop.sh"
echo "------------------------------------------------------------"
echo "  《使用教程.md》中有详细的课程指定与答疑说明。"
echo "------------------------------------------------------------"

#Requires -Version 5.1
<#
    学习通（超星）自动学习脚本 —— Windows 一键安装

    用法：
        双击 install.bat                       （推荐，自动以 Bypass 策略调用本脚本）
        或：powershell -ExecutionPolicy Bypass -File install.ps1

    可选参数：
        -SkipOcr        不安装图片题 OCR 组件（视频、文字题不受影响）
        -SkipBrowser    不下载 Chromium（已装过可跳过，省 150MB 流量）
        -ForceMirror    强制使用国内镜像（pip / Chromium）
        -PythonExe      指定 Python 解释器路径
        -DryRun         只检测环境并打印计划，不做任何修改

    本脚本只做「装环境」，不改动系统设置，不写注册表，不改 PATH。
    安装日志：install.log（与本脚本同目录）
#>
[CmdletBinding()]
param(
    [switch]$SkipOcr,
    [switch]$SkipBrowser,
    [switch]$ForceMirror,
    [switch]$DryRun,
    [string]$PythonExe = ''
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
try { chcp 65001 | Out-Null } catch { }
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

$Root      = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$LogFile   = Join-Path $Root 'install.log'
$VenvDir   = Join-Path $Root 'venv'
$VenvPy    = Join-Path $VenvDir 'Scripts\python.exe'
$VenvPip   = Join-Path $VenvDir 'Scripts\pip.exe'
$ReqFile   = Join-Path $Root 'requirements.txt'
$CfgExample = Join-Path $Root 'config.example.json'
$CfgFile   = Join-Path $Root 'config.json'
$PipMirror = 'https://pypi.tuna.tsinghua.edu.cn/simple'
$PwMirror  = 'https://npmmirror.com/mirrors/playwright/'
$TmpDir    = Join-Path $Root '.install-tmp'
$BrowsersDir = Join-Path $Root 'browsers'

$script:PyInfo = $null
$script:OcrModule = '未安装'
$script:BrowserOk = $false

# ------------------------------------------------------------------ 输出
function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $stamp = Get-Date -Format 'HH:mm:ss'
    $line = "[$stamp][$Level] $Message"
    switch ($Level) {
        'OK'    { Write-Host $line -ForegroundColor Green }
        'WARN'  { Write-Host $line -ForegroundColor Yellow }
        'ERR'   { Write-Host $line -ForegroundColor Red }
        'STEP'  { Write-Host ''; Write-Host $line -ForegroundColor Cyan }
        default { Write-Host $line }
    }
    try { Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 } catch { }
}

function Write-Banner {
    Write-Host ''
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host '  学习通（超星）自动学习脚本 · Windows 一键安装' -ForegroundColor Cyan
    Write-Host '  仅用于个人学习交流，请遵守学校与平台规定' -ForegroundColor DarkGray
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host ''
}

# ------------------------------------------------------------------ 临时目录
function Initialize-InstallTemp {
    # 部分机器上系统 TEMP 不可写（企业策略、杀软、权限异常），pip / ensurepip /
    # Playwright 的 node 会报 EPERM。这里统一切到包内临时目录，安装结束自动删除。
    try {
        if (-not (Test-Path $TmpDir)) { New-Item -ItemType Directory -Force -Path $TmpDir -ErrorAction Stop | Out-Null }
        $env:TMP = $TmpDir
        $env:TEMP = $TmpDir
        $env:TMPDIR = $TmpDir
        Write-Log ('临时目录：' + $TmpDir) 'INFO'

        # 浏览器装在包内 browsers\ 目录：不污染系统目录，也避开 %LOCALAPPDATA%\ms-playwright 的
        # 历史残留（旧版本/被杀软锁定会让 playwright 安装卡死）。run.bat 会设置同样的变量。
        if (-not (Test-Path $BrowsersDir)) { New-Item -ItemType Directory -Force -Path $BrowsersDir -ErrorAction Stop | Out-Null }
        $env:PLAYWRIGHT_BROWSERS_PATH = $BrowsersDir
        Write-Log ('浏览器目录：' + $BrowsersDir) 'INFO'
    } catch {
        Write-Log ('无法使用包内临时目录，继续用系统 TEMP：' + $_.Exception.Message) 'WARN'
    }
}

function Remove-InstallTemp {
    try { if (Test-Path $TmpDir) { Remove-Item $TmpDir -Recurse -Force -ErrorAction SilentlyContinue } } catch { }
}

# ------------------------------------------------------------------ 执行原生命令
function Format-NativeArg {
    param([string]$Value)
    if ($null -eq $Value -or $Value -eq '') { return '""' }
    if ($Value -notmatch '[\s"]') { return $Value }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $bs = 0
    foreach ($ch in $Value.ToCharArray()) {
        if ($ch -eq [char]0x5C) { $bs++; continue }
        if ($ch -eq '"') {
            [void]$sb.Append([string][char]0x5C * ($bs * 2 + 1))
            [void]$sb.Append('"')
            $bs = 0
            continue
        }
        if ($bs -gt 0) { [void]$sb.Append([string][char]0x5C * $bs); $bs = 0 }
        [void]$sb.Append($ch)
    }
    if ($bs -gt 0) { [void]$sb.Append([string][char]0x5C * ($bs * 2)) }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Invoke-Native {
    param(
        [Parameter(Mandatory = $true)][string]$Exe,
        [Parameter(Mandatory = $false)][string[]]$Arguments = @(),
        [string]$Label = '',
        [int]$TimeoutSec = 0,
        [switch]$IgnoreExitCode
    )
    if ($Label) { Write-Log ("  > " + $Label) }
    Write-Log ("    " + $Exe + " " + ($Arguments -join ' ')) 'INFO'

    $argLine = (($Arguments | ForEach-Object { Format-NativeArg $_ }) -join ' ')
    $tmpRoot = [IO.Path]::GetTempPath()
    $outFile = Join-Path $tmpRoot ("cx-out-" + [guid]::NewGuid().ToString('N') + ".log")
    $errFile = Join-Path $tmpRoot ("cx-err-" + [guid]::NewGuid().ToString('N') + ".log")
    $code = -1
    $timedOut = $false
    try {
        $proc = Start-Process -FilePath $Exe -ArgumentList $argLine -WorkingDirectory $Root `
            -NoNewWindow -PassThru -RedirectStandardOutput $outFile -RedirectStandardError $errFile
        # PowerShell 5.1 的已知问题：不先取一次 Handle，WaitForExit 后 ExitCode 会是空值
        try { $null = $proc.Handle } catch { }
        if ($TimeoutSec -gt 0) {
            if (-not $proc.WaitForExit($TimeoutSec * 1000)) {
                $timedOut = $true
                try { $proc.Kill() } catch { }
                try { $proc.WaitForExit(5000) | Out-Null } catch { }
            }
        } else {
            $proc.WaitForExit()
        }
        if (-not $timedOut) {
            $proc.WaitForExit()
            try { $proc.Refresh() } catch { }
            $code = $proc.ExitCode
            if ($null -eq $code) { $code = 0 }
        }
    } finally {
        foreach ($f in @($outFile, $errFile)) {
            if ($f -and (Test-Path $f)) {
                try {
                    Get-Content $f -ErrorAction SilentlyContinue | ForEach-Object { if ($_ -ne '') { Write-Host ("    " + $_) } }
                } catch { }
                Remove-Item $f -Force -ErrorAction SilentlyContinue
            }
        }
    }
    if ($timedOut) { throw ("步骤超时（" + $TimeoutSec + " 秒）") }
    if ($code -ne 0 -and -not $IgnoreExitCode) { throw ("命令失败（退出码 " + $code + "）") }
    return $code
}

function Invoke-Pip {
    param([string[]]$PipArgs, [bool]$Required = $true, [string]$What = '依赖', [int]$TimeoutSec = 900)
    if (-not (Test-Path $VenvPy)) { throw ("找不到虚拟环境 Python：" + $VenvPy) }
    $full = @('-m', 'pip') + @($PipArgs) + @('--disable-pip-version-check', '--no-input')
    $attempts = New-Object System.Collections.ArrayList
    if ($ForceMirror) {
        [void]$attempts.Add(@{ Extra = @('-i', $PipMirror); Name = '国内镜像' })
        [void]$attempts.Add(@{ Extra = @('-i', $PipMirror, '--no-cache-dir'); Name = '国内镜像 + 清空缓存' })
    } else {
        [void]$attempts.Add(@{ Extra = @(); Name = '默认源' })
        [void]$attempts.Add(@{ Extra = @('-i', $PipMirror); Name = '国内镜像' })
        [void]$attempts.Add(@{ Extra = @('--no-cache-dir'); Name = '清空缓存' })
        [void]$attempts.Add(@{ Extra = @('-i', $PipMirror, '--no-cache-dir'); Name = '国内镜像 + 清空缓存' })
    }
    $i = 0
    foreach ($a in $attempts) {
        $i++
        $label = '安装' + $What
        if ($i -gt 1) { $label = $label + '（第 ' + $i + ' 次尝试：' + $a.Name + '）' }
        try {
            Invoke-Native -Exe $VenvPy -Arguments (@($full) + $a.Extra) -Label $label -TimeoutSec $TimeoutSec | Out-Null
            Write-Log ('安装' + $What + ' 完成') 'OK'
            return $true
        } catch {
            Write-Log ($a.Name + ' 失败：' + $_.Exception.Message) 'WARN'
        }
    }
    if ($Required) { throw ('安装' + $What + ' 失败（已依次尝试默认源、国内镜像、清空缓存）') }
    Write-Log ('安装' + $What + ' 失败，已跳过（不影响其它功能）') 'WARN'
    return $false
}

# ------------------------------------------------------------------ Python 检测
function Get-PythonCandidates {
    $list = New-Object System.Collections.ArrayList
    if ($PythonExe) { [void]$list.Add(@{ Exe = $PythonExe; Pre = @() }) }
    $py = Get-Command py -ErrorAction SilentlyContinue
    if ($py) {
        [void]$list.Add(@{ Exe = $py.Source; Pre = @('-3') })
        [void]$list.Add(@{ Exe = $py.Source; Pre = @('-3.12') })
        [void]$list.Add(@{ Exe = $py.Source; Pre = @('-3.11') })
        [void]$list.Add(@{ Exe = $py.Source; Pre = @('-3.10') })
    }
    foreach ($name in @('python', 'python3')) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd -and $cmd.Source) { [void]$list.Add(@{ Exe = $cmd.Source; Pre = @() }) }
    }
    return $list
}

function Get-PythonInfo {
    $tried = @()
    foreach ($cand in Get-PythonCandidates) {
        $exe = $cand.Exe
        $pre = $cand.Pre
        $label = (Split-Path $exe -Leaf) + ' ' + ($pre -join ' ')
        try {
            $ver = (& $exe @pre '-c' 'import sys;print(sys.version.split()[0])' 2>$null | Select-Object -Last 1)
            if ($LASTEXITCODE -ne 0 -or -not $ver) { $tried += ($label + '（无法运行）'); continue }
            $ver = ([string]$ver).Trim()
        } catch {
            $tried += ($label + '（无法运行）')
            continue
        }
        try {
            $bits = (& $exe @pre '-c' 'import sys;print(64 if sys.maxsize>2**32 else 32)' 2>$null | Select-Object -Last 1)
            $bits = ([string]$bits).Trim()
        } catch { $bits = '?' }

        if ([version]$ver -lt [version]'3.8') {
            $tried += ($label + "（Python $ver 太旧，需 3.8+）")
            continue
        }
        if ($bits -ne '64') {
            $tried += ($label + "（$bits 位，需要 64 位）")
            continue
        }
        return @{ Exe = $exe; Pre = $pre; Version = $ver; Bitness = $bits; Label = $label }
    }
    $msg = "没有找到可用的 64 位 Python 3.8+。已尝试：`n"
    if ($tried.Count -eq 0) { $tried = @('（系统里没有 python / py 命令）') }
    foreach ($t in $tried) { $msg += "  - $t`n" }
    $msg += @"

请先安装 Python（推荐 3.10 ~ 3.12）：
  1. 打开 https://www.python.org/downloads/windows/
  2. 下载 "Windows installer (64-bit)"
  3. 安装时勾选 "Add python.exe to PATH"

装好后新开一个 PowerShell 窗口，重新双击 install.bat。

若已装好但仍报此错，通常是 PATH 没生效：注销一次或重启，或手动指定
  powershell -ExecutionPolicy Bypass -File install.ps1 -PythonExe "C:\Python312\python.exe"
"@
    throw $msg
}

# ------------------------------------------------------------------ 各安装步骤
function Ensure-Venv {
    if (Test-Path $VenvPy) {
        $old = (& $VenvPy '-c' 'import sys;print(sys.version.split()[0])' 2>$null | Select-Object -Last 1)
        if ($LASTEXITCODE -eq 0 -and $old) {
            Write-Log ("已存在虚拟环境：Python " + ([string]$old).Trim()) 'OK'
            return
        }
        Write-Log '现有 venv 无法运行，删除后重建' 'WARN'
        Remove-Item -LiteralPath $VenvDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    $py = $script:PyInfo
    Write-Log ("使用 " + $py.Label + "（Python " + $py.Version + "，64 位）创建虚拟环境") 'INFO'
    try {
        Invoke-Native $py.Exe ($py.Pre + @('-m', 'venv', $VenvDir)) '创建 venv'
    } catch {
        Write-Log 'venv 创建失败，尝试不带 pip 的兜底方案' 'WARN'
        Remove-Item -LiteralPath $VenvDir -Recurse -Force -ErrorAction SilentlyContinue
        Invoke-Native $py.Exe ($py.Pre + @('-m', 'venv', '--without-pip', $VenvDir)) '创建 venv（--without-pip）'
        try {
            Invoke-Native $VenvPy @('-m', 'ensurepip', '--upgrade', '--default-pip') '补装 pip'
        } catch {
            $msg = ([string]$_.Exception.Message -split "`n" | Where-Object { $_ -match 'Error' } | Select-Object -Last 1)
            Write-Log ('ensurepip 失败：' + $msg) 'WARN'
        }
        if (-not (Test-Path $VenvPip)) {
            throw ('虚拟环境里没有 pip（ensurepip 也没成功）。最常见的原因是 TEMP 临时目录不可写、杀毒软件拦截，或 Python 安装不完整。排查方法：1) 关闭杀毒/安全卫士后重跑 install.bat；2) 在系统设置里对 Python 执行 Repair；3) 手动执行 venv\Scripts\python.exe -m ensurepip --upgrade')
        }
    }

    if (-not (Test-Path $VenvPy)) {
        throw @"
虚拟环境创建后找不到 $VenvPy

常见原因与处理：
  - 杀毒软件拦截了 venv 目录：把项目目录加入白名单后重试
  - Python 安装不完整（缺 pip/venv 组件）：重装 Python，勾选 "pip" 与 "tcl/tk"
  - 路径含中文或空格：换到 D:\chaoxing 这类纯英文目录再试
"@
    }
    Write-Log '虚拟环境创建完成' 'OK'
}

function Ensure-Requirements {
    if (-not (Test-Path $ReqFile)) { throw "缺少 requirements.txt，请确认解压完整：$ReqFile" }
    Write-Log '升级 pip' 'INFO'
    try { Invoke-Native $VenvPy @('-m', 'pip', 'install', '-U', 'pip', '--no-cache-dir', '--disable-pip-version-check') '升级 pip' -TimeoutSec 240 | Out-Null } catch { Write-Log ('pip 升级失败，继续使用现有版本：' + $_.Exception.Message) 'WARN' }
    Invoke-Pip @('install', '-r', $ReqFile) $true '项目依赖' | Out-Null
    Write-Log '项目依赖安装完成' 'OK'
}

function Ensure-Ocr {
    if ($SkipOcr) { Write-Log '按参数跳过 OCR 组件' 'WARN'; return }
    Write-Log '安装 OCR 组件（图片题才需要，装不上不影响其它功能）' 'INFO'
    $ok = Invoke-Pip @('install', 'rapidocr>=3.0', 'onnxruntime') $false 'OCR（rapidocr 3.x）'
    if ($ok) {
        $mod = (& $VenvPy '-c' 'import rapidocr; print("rapidocr")' 2>$null | Select-Object -Last 1)
        if ($LASTEXITCODE -eq 0) { $script:OcrModule = 'rapidocr.main'; Write-Log 'OCR 就绪：rapidocr 3.x' 'OK'; return }
    }
    Write-Log '改试旧版 OCR 包（rapidocr-onnxruntime）' 'INFO'
    $ok = Invoke-Pip @('install', 'rapidocr-onnxruntime') $false 'OCR（旧版）'
    if ($ok) {
        $null = & $VenvPy '-c' 'import rapidocr_onnxruntime' 2>$null
        if ($LASTEXITCODE -eq 0) { $script:OcrModule = 'rapidocr_onnxruntime'; Write-Log 'OCR 就绪：rapidocr-onnxruntime' 'OK'; return }
    }
    Write-Log 'OCR 未安装成功：图片题会用兜底答案，其它功能正常' 'WARN'
}

function Ensure-Browser {
    if ($SkipBrowser) { Write-Log '按参数跳过 Chromium 下载' 'WARN'; return }
    Write-Log '下载 Playwright 的 Chromium 内核（约 150MB，首次较慢）' 'INFO'

    # 上次安装被中断时会残留 __dirlock，导致后面每次安装都报 EPERM
    $lock = Join-Path $env:LOCALAPPDATA 'ms-playwright\__dirlock'
    if (Test-Path $lock) {
        try {
            $age = (Get-Date) - (Get-Item $lock -Force).LastWriteTime
            if ($age.TotalMinutes -gt 5) {
                Remove-Item $lock -Recurse -Force -ErrorAction SilentlyContinue
                Write-Log '已清理上次中断残留的浏览器目录锁' 'WARN'
            }
        } catch { }
    }

    $done = $false
    try {
        Invoke-Native $VenvPy @('-m', 'playwright', 'install', 'chromium') 'playwright install chromium' -TimeoutSec 1800
        $done = $true
    } catch {
        Write-Log '默认源下载失败，改用 npmmirror 镜像重试' 'WARN'
        $env:PLAYWRIGHT_DOWNLOAD_HOST = $PwMirror
        try {
            Invoke-Native $VenvPy @('-m', 'playwright', 'install', 'chromium') 'playwright install chromium（镜像）' -TimeoutSec 1800
            $done = $true
        } finally {
            Remove-Item Env:\PLAYWRIGHT_DOWNLOAD_HOST -ErrorAction SilentlyContinue
        }
    }
    if (-not $done) { throw 'Chromium 下载失败，请检查网络后重跑 install.bat（或加 -ForceMirror）' }

    # 只看目录不够（版本可能对不上），真正启动一次才算装好
    $probe = "from playwright.sync_api import sync_playwright;p=sync_playwright().start();b=p.chromium.launch();print('CHROMIUM_OK ' + b.version);b.close();p.stop()"
    try {
        Invoke-Native $VenvPy @('-c', $probe) '检测 Chromium 能否启动' -TimeoutSec 300 | Out-Null
        $script:BrowserOk = $true
        Write-Log 'Chromium 可以正常启动' 'OK'
    } catch {
        Write-Log ('Chromium 已下载但启动失败：' + $_.Exception.Message) 'WARN'
        Write-Log '常见原因：被杀软删除、缺少 VC++ 运行库、系统版本过老；可加 -SkipBrowser 后手动处理' 'WARN'
    }
}

function Ensure-Config {
    if (Test-Path $CfgFile) {
        Write-Log ("已存在配置文件：" + $CfgFile) 'OK'
        return
    }
    if (-not (Test-Path $CfgExample)) { Write-Log '缺少 config.example.json，跳过配置生成' 'WARN'; return }
    Copy-Item -LiteralPath $CfgExample -Destination $CfgFile
    Write-Log '已从模板生成 config.json' 'OK'
}

function Show-Summary {
    $pyVer = '?'
    if (Test-Path $VenvPy) {
        $pyVer = (& $VenvPy '-c' 'import sys;print(sys.version.split()[0])' 2>$null | Select-Object -Last 1)
        $pyVer = ([string]$pyVer).Trim()
    }
    $pwVer = ''
    try { $pwVer = (& $VenvPy '-m' 'playwright' '--version' 2>$null | Select-Object -Last 1) } catch { $pwVer = '' }

    Write-Host ''
    Write-Host '---------------- 安装结果 ----------------' -ForegroundColor Cyan
    Write-Host ("  项目目录   " + $Root)
    Write-Host ("  虚拟环境   " + $(if (Test-Path $VenvPy) { "venv（Python $pyVer）" } else { '缺失' }))
    Write-Host ("  Playwright " + $(if ($pwVer) { ([string]$pwVer).Trim() } else { '未检测到版本号' }))
    Write-Host ("  Chromium   " + $(if ($script:BrowserOk) { '已就绪' } else { '未确认（见 install.log）' }))
    Write-Host ("  OCR        " + $script:OcrModule)
    Write-Host ("  配置文件   " + $(if (Test-Path $CfgFile) { 'config.json（记得填账号密码）' } else { '缺失' }))
    Write-Host '------------------------------------------' -ForegroundColor Cyan
    Write-Host ''
    Write-Host '接下来：' -ForegroundColor Green
    Write-Host ('  1. 用记事本打开 ' + $CfgFile + '，填 username / password / ai.api_key')
    Write-Host '  2. 双击 run.bat 启动（第一次建议前台运行，方便过验证码）'
    Write-Host '  3. 想后台挂机：右键“任务计划程序”新建任务，程序指向 venv\Scripts\python.exe，参数 main.py'
    Write-Host ''
    Write-Host ('安装日志：' + $LogFile) -ForegroundColor DarkGray
}

# ------------------------------------------------------------------ 主流程
function Main {
    Write-Banner
    if (Test-Path $LogFile) { Remove-Item -LiteralPath $LogFile -Force -ErrorAction SilentlyContinue }
    Write-Log ("开始安装，目录：" + $Root) 'STEP'

    Write-Log '1/6 检测 Python' 'STEP'
    $script:PyInfo = Get-PythonInfo
    if (-not $script:PyInfo) { throw '未找到可用的 Python' }
    Write-Log ("找到 Python " + $script:PyInfo.Version + "（64 位）：" + $script:PyInfo.Exe) 'OK'
    if ([version]$script:PyInfo.Version -ge [version]'3.13') {
        Write-Log 'Python 3.13+ 也能用，但 3.10~3.12 兼容性最好；OCR 可能装不上（会自动回退）' 'WARN'
    }

    if ($DryRun) {
        Write-Log 'DryRun 模式：只检测，不做修改' 'STEP'
        Write-Log ("venv 将创建于：" + $VenvDir) 'INFO'
        Write-Log ("将安装依赖：" + $ReqFile) 'INFO'
        Write-Log ("OCR：" + $(if ($SkipOcr) { '跳过' } else { '安装 rapidocr>=3.0（失败回退 rapidocr-onnxruntime）' })) 'INFO'
        Write-Log ("Chromium：" + $(if ($SkipBrowser) { '跳过' } else { 'playwright install chromium' })) 'INFO'
        Write-Log ("镜像：" + $(if ($ForceMirror) { '强制国内镜像' } else { '默认源，失败自动回退镜像' })) 'INFO'
        return 0
    }

    Initialize-InstallTemp

    Write-Log '2/6 创建虚拟环境' 'STEP'
    Ensure-Venv

    Write-Log '3/6 安装 Python 依赖' 'STEP'
    Ensure-Requirements

    Write-Log '4/6 安装 OCR 组件（可选）' 'STEP'
    Ensure-Ocr

    Write-Log '5/6 下载 Chromium 内核' 'STEP'
    Ensure-Browser

    Write-Log '6/6 生成配置文件' 'STEP'
    Ensure-Config

    Show-Summary
    Write-Log '安装完成' 'OK'
    Remove-InstallTemp
    return 0
}

$exitCode = 1
try {
    $exitCode = Main
} catch {
    $err = [string]$_.Exception.Message
    if ($err -match 'Traceback') {
        $tail = ($err -split "`r?`n" | Where-Object { $_ -match '^[A-Za-z_.]*Error' -or $_ -match '^\s*Error' } | Select-Object -Last 1)
        if ($tail) { $err = $tail.Trim() }
    }
    Write-Log $err 'ERR'
    Write-Host ''
    Write-Host '安装未完成。按上面的提示处理后重跑 install.bat。' -ForegroundColor Yellow
    Write-Host ('完整日志：' + $LogFile) -ForegroundColor DarkGray
    $exitCode = 1
}
if ($DryRun) { exit 0 }
exit $exitCode

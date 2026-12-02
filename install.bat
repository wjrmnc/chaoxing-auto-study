@echo off
setlocal
cd /d "%~dp0"

echo ============================================================
echo  Chaoxing Auto Study - Windows installer
echo ============================================================
echo.

where powershell >nul 2>nul
if errorlevel 1 (
    echo [ERROR] PowerShell not found. Windows 7 SP1 or later is required.
    echo.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
set "RC=%ERRORLEVEL%"

echo.
if "%RC%"=="0" (
    echo [DONE] Install finished. Edit config.json, then run run.bat
) else (
    echo [FAILED] Install did not finish. Exit code %RC%, see install.log
)
echo.
pause
exit /b %RC%

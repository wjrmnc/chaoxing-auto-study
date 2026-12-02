@echo off
setlocal
cd /d "%~dp0"

if exist "%~dp0browsers" set "PLAYWRIGHT_BROWSERS_PATH=%~dp0browsers"
if not exist "venv\Scripts\python.exe" (
    echo [ERROR] venv not found. Please run install.bat first.
    echo.
    pause
    exit /b 1
)

chcp 65001 >nul
set PYTHONUTF8=1
set PYTHONIOENCODING=utf-8

echo ============================================================
echo  Chaoxing Auto Study
echo ============================================================
echo.

"%~dp0venv\Scripts\python.exe" "%~dp0main.py" %*
set "RC=%ERRORLEVEL%"

echo.
if not "%RC%"=="0" (
    echo [EXIT %RC%] See run.log / console output above.
) else (
    echo [EXIT 0] Finished.
)
echo.
pause
exit /b %RC%

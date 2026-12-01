@echo off
setlocal EnableExtensions

rem ============================================================
rem  Win10 Flypy Deploy Launcher
rem  - Double-click  interactive menu (press 1-5, no Enter)
rem  - With args     silent mode, e.g. Install.bat -Action 1 -Silent
rem ============================================================

set SCRIPT_DIR=%~dp0
set PS1=%SCRIPT_DIR%Deploy.ps1

if not exist %PS1% (
    echo [ERROR] Deploy.ps1 not found in
    echo         %SCRIPT_DIR%
    pause
    exit b 1
)

rem Launch Deploy.ps1 with Bypass policy; forward all arguments as-is.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File %PS1% %
set RC=%ERRORLEVEL%

if not %RC%==0 (
    echo.
    echo [ERROR] Deploy.ps1 exited with code %RC%
    pause
    exit b %RC%
)

rem Keep window open only when launched by double-click (no arguments).
if %~1== pause
exit b 0
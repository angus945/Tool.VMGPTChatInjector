@echo off
setlocal
chcp 65001 >nul

set "LAUNCHER=%~dp0scripts\Launcher.ps1"
if not exist "%LAUNCHER%" (
    echo [ERROR] Missing launcher: "%LAUNCHER%"
    pause
    exit /b 1
)

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%LAUNCHER%" -Action Status
set "EXIT_CODE=%ERRORLEVEL%"
pause
exit /b %EXIT_CODE%

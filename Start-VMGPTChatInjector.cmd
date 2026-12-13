@echo off
setlocal
chcp 65001 >nul

set "LAUNCHER=%~dp0scripts\Launcher.ps1"
if not exist "%LAUNCHER%" (
    echo [ERROR] Missing launcher: "%LAUNCHER%"
    pause
    exit /b 1
)

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%LAUNCHER%" -Action Start %*
set "EXIT_CODE=%ERRORLEVEL%"

if not "%EXIT_CODE%"=="0" (
    echo.
    echo [ERROR] VM GPT Chat Injector did not start successfully.
    pause
)

exit /b %EXIT_CODE%

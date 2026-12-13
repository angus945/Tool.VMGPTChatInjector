@echo off
setlocal
chcp 65001 >nul

set "LAUNCHER=%~dp0scripts\Launcher.ps1"
if not exist "%LAUNCHER%" (
    echo [ERROR] Missing launcher: "%LAUNCHER%"
    pause
    exit /b 1
)

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%LAUNCHER%" -Action Setup
set "EXIT_CODE=%ERRORLEVEL%"

echo.
if "%EXIT_CODE%"=="0" (
    echo Setup completed.
) else (
    echo [ERROR] Setup failed.
)
pause
exit /b %EXIT_CODE%

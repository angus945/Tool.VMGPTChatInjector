@echo off
setlocal
chcp 65001 >nul

set "MENU=%~dp0scripts\Menu.ps1"
if not exist "%MENU%" (
    echo [ERROR] Missing menu script: "%MENU%"
    pause
    exit /b 1
)

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%MENU%"
set "EXIT_CODE=%ERRORLEVEL%"

if not "%EXIT_CODE%"=="0" (
    echo.
    echo [ERROR] VM GPT Chat Injector exited with code %EXIT_CODE%.
    pause
)

exit /b %EXIT_CODE%

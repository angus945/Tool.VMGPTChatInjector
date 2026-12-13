@echo off
setlocal
chcp 65001 >nul

set "CLI=%~dp0scripts\Cli.ps1"
if not exist "%CLI%" (
    echo [ERROR] Missing CLI script: "%CLI%"
    exit /b 1
)

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%CLI%" %*
exit /b %ERRORLEVEL%
